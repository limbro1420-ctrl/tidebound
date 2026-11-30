--!strict
--[[
	Destiny Roll (design doc, section 4.1). Every roll happens here, never on the client.

	Client -> server ("Destiny" remote), action + payload:
	  "Request"                      send my current state
	  "Roll"                         the free first roll (only while destiny is nil)
	  "Reroll"    { slot: string? }  1 Fate Shard per slot, 3 for all five
	  "SavePreset"{ index: number }  copy the current destiny into preset 1-3
	  "LoadPreset"{ index: number }  only near the Driftwood Cove shrine
	Server -> client: "State" { destiny, fateShards, presets }, "Error" { message }
]]

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local Rarity = require(Shared.Config.Rarity)
local DestinyPools = require(Shared.Config.DestinyPools)
local DestinyRoller = require(Shared.Rolls.DestinyRoller)
local TableUtil = require(Shared.Util.TableUtil)

local DataService = require(script.Parent.DataService)
local AnnounceService = require(script.Parent.AnnounceService)

local DestinyService = {}

local rolledEvent = Instance.new("BindableEvent")
DestinyService.Rolled = rolledEvent.Event -- (player)

local remote: RemoteEvent
local allow = Net.rateLimiter(3, 6)
local rng = Random.new()

local function presetSummary(data: DataService.PlayerData): { boolean }
	local list = {}
	for i = 1, DestinyPools.MaxPresets do
		list[i] = data.destinyPresets[tostring(i)] ~= nil
	end
	return list
end

local function sendState(player: Player, data: DataService.PlayerData, extra: { [string]: any }?)
	local payload: { [string]: any } = {
		destiny = data.destiny,
		fateShards = data.fateShards,
		presets = presetSummary(data),
	}
	for k, v in extra or {} do
		payload[k] = v
	end
	remote:FireClient(player, "State", payload)
end

local function fail(player: Player, message: string)
	remote:FireClient(player, "Error", { message = message })
end

local function announceMythicals(player: Player, results: { [string]: DestinyRoller.SlotResult })
	for slot, result in results do
		if result.rarity == "Mythical" then
			local option = DestinyRoller.describe(slot, result.ids[1])
			AnnounceService.crossServer({
				text = `The tides foretell a legend: {player.DisplayName} rolled a Mythical destiny ({if option then option.name else slot})!`,
				color = Rarity.get(Rarity.Destiny, "Mythical").color,
				seconds = 8,
			})
		end
	end
end

local function nearShrine(player: Player): boolean
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root then
		return false
	end
	for _, shrine in CollectionService:GetTagged(DestinyPools.PresetShrineTag) do
		if shrine:IsA("BasePart") and (shrine.Position - root.Position).Magnitude <= DestinyPools.PresetShrineRadius then
			return true
		end
	end
	return false
end

local function presetIndex(payload: any): number?
	local index = type(payload) == "table" and payload.index
	if type(index) == "number" and index % 1 == 0 and index >= 1 and index <= DestinyPools.MaxPresets then
		return index
	end
	return nil
end

local handlers: { [string]: (Player, DataService.PlayerData, any) -> () } = {
	Request = function(player, data)
		sendState(player, data)
	end,

	Roll = function(player, data)
		if data.destiny ~= nil then
			return fail(player, "You already have a destiny. Use a reroll instead.")
		end
		data.destiny = DestinyRoller.rollAll(rng, data.destinyPity)
		sendState(player, data, { rolled = DestinyPools.SlotOrder })
		announceMythicals(player, data.destiny)
		rolledEvent:Fire(player)
	end,

	Reroll = function(player, data, payload)
		if data.destiny == nil then
			return fail(player, "Roll your destiny first.")
		end
		local slot = type(payload) == "table" and payload.slot
		if slot ~= nil then
			if type(slot) ~= "string" or DestinyPools.Slots[slot] == nil then
				return fail(player, "Unknown slot.")
			end
			if data.fateShards < DestinyPools.SlotRerollCost then
				return fail(player, `You need {DestinyPools.SlotRerollCost} Fate Shard.`)
			end
			data.fateShards -= DestinyPools.SlotRerollCost
			local result = DestinyRoller.rollSlot(rng, slot, data.destinyPity)
			data.destiny[slot] = result
			sendState(player, data, { rolled = { slot } })
			announceMythicals(player, { [slot] = result })
		else
			if data.fateShards < DestinyPools.FullRerollCost then
				return fail(player, `You need {DestinyPools.FullRerollCost} Fate Shards.`)
			end
			data.fateShards -= DestinyPools.FullRerollCost
			data.destiny = DestinyRoller.rollAll(rng, data.destinyPity)
			sendState(player, data, { rolled = DestinyPools.SlotOrder })
			announceMythicals(player, data.destiny)
		end
	end,

	SavePreset = function(player, data, payload)
		local index = presetIndex(payload)
		if not index or data.destiny == nil then
			return fail(player, "Nothing to save there.")
		end
		data.destinyPresets[tostring(index)] = TableUtil.deepCopy(data.destiny)
		sendState(player, data)
	end,

	LoadPreset = function(player, data, payload)
		local index = presetIndex(payload)
		local preset = index and data.destinyPresets[tostring(index)]
		if not preset then
			return fail(player, "That preset is empty.")
		end
		if not nearShrine(player) then
			return fail(player, "Switch destinies at the shrine in Driftwood Cove.")
		end
		data.destiny = TableUtil.deepCopy(preset)
		sendState(player, data)
	end,
}

-- For quests, levelling and bounties to call.
function DestinyService.grantFateShards(player: Player, amount: number)
	local data = DataService.get(player)
	if data and amount > 0 then
		data.fateShards += amount
		sendState(player, data)
	end
end

function DestinyService.init()
	remote = Net.get("Destiny")
end

function DestinyService.start()
	remote.OnServerEvent:Connect(function(player, action, payload)
		if type(action) ~= "string" or not allow(player) then
			return
		end
		local handler = handlers[action]
		local data = DataService.get(player)
		if handler and data then
			handler(player, data, payload)
		end
	end)

	DataService.Loaded:Connect(function(player: Player, data: DataService.PlayerData)
		if RunService:IsStudio() then
			-- Play-test convenience: enough shards to try rerolls.
			data.fateShards = math.max(data.fateShards, 10)
		end
		sendState(player, data)
	end)
	-- Players who loaded before this connected.
	for _, player in Players:GetPlayers() do
		local data = DataService.get(player)
		if data then
			sendState(player, data)
		end
	end
end

return DestinyService
