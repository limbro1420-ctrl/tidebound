--!strict
--[[
	Shipwright build mode (design doc, section 5). At any Shipwright's yard the player edits
	their saved ships: hull class, material, sails (style and two-tone colour), figurehead,
	cannons, cabins, decorations, stat upgrades (rank 1–10) and the one legendary component.
	Every change is checked and paid for here; the client only shows a holographic preview.

	Also at the yard: switch the active ship, rename it, repair it fully for gold, and load or
	unload cargo for trade runs.

	Remote "Shipwright": action + payload; the server answers with "State".
]]

local CollectionService = game:GetService("CollectionService")
local TextService = game:GetService("TextService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local ShipConfig = require(Shared.Config.ShipConfig)
local ShipParts = require(Shared.Config.ShipParts)

local DataService = require(script.Parent.DataService)
local ProgressionService = require(script.Parent.ProgressionService)
local AnnounceService = require(script.Parent.AnnounceService)
local ShipService = require(script.Parent.ShipService)

type Build = ShipParts.ShipBuild

local ShipwrightService = {}

local partBuiltEvent = Instance.new("BindableEvent")
ShipwrightService.PartBuilt = partBuiltEvent.Event -- (player)
-- The tutorial listens on ShipService.PartBuilt.
;(ShipService :: any).PartBuilt = partBuiltEvent.Event

local remote: RemoteEvent
local allow = Net.rateLimiter(4, 8)

local YARD_RANGE = 30
local HULL_COST = { Skiff = 0, Sloop = 5000, Brigantine = 25000, Galleon = 80000, Dreadnought = 200000 }
local REPAIR_COST_PER_LEVEL = 4 -- gold x level: a sink for the economy

----------------------------------------------------------------------------

local function nearYard(player: Player): BasePart?
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root then
		return nil
	end
	for _, yard in CollectionService:GetTagged("Shipwright") do
		if yard:IsA("BasePart") and (yard.Position - root.Position).Magnitude <= YARD_RANGE then
			return yard
		end
	end
	return nil
end

local function canPay(data: DataService.PlayerData, cost: ShipParts.Cost): (boolean, string?)
	if data.gold < cost.gold then
		return false, `You need {cost.gold} gold.`
	end
	for item, count in cost.items or {} do
		if (data.items[item] or 0) < count then
			return false, `You need {count} {(string.gsub(item, "_", " "))}.`
		end
	end
	return true, nil
end

local function pay(player: Player, data: DataService.PlayerData, cost: ShipParts.Cost): boolean
	local ok, err = canPay(data, cost)
	if not ok then
		remote:FireClient(player, "Error", { message = err })
		return false
	end
	ProgressionService.addGold(player, -cost.gold)
	for item, count in cost.items or {} do
		data.items[item] -= count
	end
	return true
end

local function current(data: DataService.PlayerData): Build
	return ShipService.activeBuild(data)
end

local function built(player: Player, data: DataService.PlayerData)
	if not data.ships.builtFirstPart then
		data.ships.builtFirstPart = true
	end
	partBuiltEvent:Fire(player)
end

local function sendState(player: Player, data: DataService.PlayerData, yard: BasePart?)
	local level = ProgressionService.level(player)
	local build = current(data)
	remote:FireClient(player, "State", {
		ships = data.ships.slots,
		active = data.ships.active,
		slotCount = ShipParts.slotCount(level),
		level = level,
		gold = data.gold,
		items = data.items,
		cargo = data.ships.cargo,
		capacity = ShipService.capacity(build),
		sunkUntil = data.ships.sunkUntil,
		preview = if yard then yard:GetAttribute("PreviewCFrame") else nil,
	})
end

local function cargoUsed(data: DataService.PlayerData): number
	local used = 0
	for _, n in data.ships.cargo do
		used += n
	end
	return used
end

-- Changes only take effect on the next summon; despawn the ship at sea so it's rebuilt.
local function rebuildAtSea(player: Player)
	if ShipService.shipOf(player) then
		ShipService.despawn(player)
		AnnounceService.toPlayer(player, { text = "Your ship is in the yard. Summon it again at the dock.", seconds = 3 })
	end
end

local handlers: { [string]: (Player, DataService.PlayerData, any) -> boolean? } = {}

handlers.SetActive = function(_player, data, p)
	local slot = tostring(p.slot)
	if data.ships.slots[slot] then
		data.ships.active = slot
		return true
	end
	return false
end

handlers.NewShip = function(player, data, p)
	local slot = tostring(p.slot)
	local hull = p.hull
	local index = tonumber(slot)
	local cfg = type(hull) == "string" and ShipConfig.Hulls[hull]
	local level = ProgressionService.level(player)
	if not cfg or not index or index < 1 or index > ShipParts.slotCount(level) then
		return false
	end
	if level < cfg.unlockLevel then
		remote:FireClient(player, "Error", { message = `{hull} unlocks at level {cfg.unlockLevel}.` })
		return false
	end
	if hull == "Dreadnought" and (player:GetAttribute("CrewLevel") or 0) < 10 then
		remote:FireClient(player, "Error", { message = "A Dreadnought needs a crew of level 10 or higher." })
		return false
	end
	if not pay(player, data, { gold = HULL_COST[hull] or 0 }) then
		return false
	end
	local build = ShipParts.defaultBuild(hull)
	build.name = hull
	-- Keep the cannons in range of the new hull's slots.
	build.cannons = { ["1"] = "light_culverin", ["2"] = "light_culverin" }
	data.ships.slots[slot] = build
	data.ships.active = slot
	built(player, data)
	return true
end

handlers.SetMaterial = function(player, data, p)
	local def = ShipParts.Materials[p.material]
	local build = current(data)
	if not def or build.material == p.material then
		return false
	end
	if not pay(player, data, def.cost) then
		return false
	end
	build.material = p.material
	built(player, data)
	return true
end

handlers.SetSail = function(player, data, p)
	local build = current(data)
	local def = ShipParts.Sails[p.style]
	local a, b = tonumber(p.colorA), tonumber(p.colorB)
	if not def or not a or not b or not ShipParts.Colors[a] or not ShipParts.Colors[b] then
		return false
	end
	if build.sail.style ~= p.style and not pay(player, data, def.cost) then
		return false
	end
	build.sail = { style = p.style, colorA = a, colorB = b }
	built(player, data)
	return true
end

handlers.SetFigurehead = function(player, data, p)
	local def = ShipParts.Figureheads[p.id]
	local build = current(data)
	if not def or build.figurehead == p.id or not pay(player, data, def.cost) then
		return false
	end
	build.figurehead = p.id
	built(player, data)
	return true
end

local function slotPart(kind: string, catalog: { [string]: any }, limitKey: string)
	return function(player: Player, data: DataService.PlayerData, p: any): boolean
		local build = current(data)
		local cfg = ShipConfig.Hulls[build.hull]
		local index = tonumber(p.slot)
		if not cfg or not index or index % 1 ~= 0 or index < 1 or index > (cfg.slots :: any)[limitKey] then
			return false
		end
		local key = tostring(index)
		local list = (build :: any)[kind] :: { [string]: string }
		if p.id == false or p.id == nil then
			list[key] = nil -- removing is free; parts aren't refunded
			return true
		end
		local def = catalog[p.id]
		if not def or list[key] == p.id then
			return false
		end
		if def.needsTrophy then
			local has = false
			for item in data.items do
				if string.sub(item, 1, 7) == "trophy_" then
					has = true
				end
			end
			if not has then
				remote:FireClient(player, "Error", { message = "You need a boss trophy first." })
				return false
			end
		end
		if not pay(player, data, def.cost) then
			return false
		end
		list[key] = p.id
		built(player, data)
		return true
	end
end

handlers.SetCannon = slotPart("cannons", ShipParts.Cannons, "cannon")
handlers.SetCabin = slotPart("cabins", ShipParts.Cabins, "cabin")
handlers.SetDecor = slotPart("decor", ShipParts.Decor, "deco")

handlers.Upgrade = function(player, data, p)
	local build = current(data)
	local stat = p.stat
	if type(stat) ~= "string" or not ShipParts.Stats[stat] then
		return false
	end
	local rank = build.ranks[stat] or 1
	if rank >= ShipParts.MaxRank then
		return false
	end
	if not pay(player, data, ShipParts.rankCost(stat, rank + 1)) then
		return false
	end
	build.ranks[stat] = rank + 1
	built(player, data)
	return true
end

-- Legendary components are items: equipping moves one from the inventory onto the ship.
handlers.Equip = function(player, data, p)
	local build = current(data)
	if build.legendary then
		data.items[build.legendary] = (data.items[build.legendary] or 0) + 1
		build.legendary = nil
	end
	if type(p.id) == "string" and ShipParts.Legendary[p.id] then
		if (data.items[p.id] or 0) < 1 then
			remote:FireClient(player, "Error", { message = "You don't have that component." })
			return true
		end
		data.items[p.id] -= 1
		build.legendary = p.id
		built(player, data)
	end
	return true
end

handlers.Rename = function(player, data, p)
	local build = current(data)
	if type(p.name) ~= "string" or #p.name < 1 or #p.name > 24 then
		return false
	end
	local ok, filtered = pcall(function()
		local result = TextService:FilterStringAsync(p.name, player.UserId)
		return result:GetNonChatStringForBroadcastAsync()
	end)
	if ok and type(filtered) == "string" then
		build.name = filtered
		return true
	end
	return false
end

handlers.Repair = function(player, data, _p)
	if data.ships.sunkUntil <= os.time() then
		return false
	end
	-- Paying the yard halves the wait.
	local cost = REPAIR_COST_PER_LEVEL * ProgressionService.level(player)
	if not pay(player, data, { gold = cost }) then
		return false
	end
	data.ships.sunkUntil = math.max(os.time(), data.ships.sunkUntil - math.floor(ShipParts.SinkRepairSeconds / 2))
	return true
end

handlers.LoadCargo = function(player, data, p)
	local item, count = p.item, tonumber(p.count)
	if type(item) ~= "string" or not count or count < 1 or count % 1 ~= 0 then
		return false
	end
	if (data.items[item] or 0) < count then
		return false
	end
	if cargoUsed(data) + count > ShipService.capacity(current(data)) then
		remote:FireClient(player, "Error", { message = "The hold is full." })
		return false
	end
	data.items[item] -= count
	data.ships.cargo[item] = (data.ships.cargo[item] or 0) + count
	return true
end

handlers.UnloadCargo = function(_player, data, p)
	local item, count = p.item, tonumber(p.count)
	if type(item) ~= "string" or not count or count < 1 then
		return false
	end
	local have = data.ships.cargo[item] or 0
	count = math.min(count, have)
	data.ships.cargo[item] = if have - count > 0 then have - count else nil
	data.items[item] = (data.items[item] or 0) + count
	return true
end

----------------------------------------------------------------------------

local function setupYard(yard: Instance)
	if not yard:IsA("BasePart") or yard:FindFirstChildOfClass("ProximityPrompt") then
		return
	end
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Build"
	prompt.ObjectText = "Shipwright"
	prompt.MaxActivationDistance = 12
	prompt.RequiresLineOfSight = false
	prompt.Parent = yard
	prompt.Triggered:Connect(function(player)
		local data = DataService.get(player)
		if data then
			sendState(player, data, yard)
			remote:FireClient(player, "Open", {})
		end
	end)
end

function ShipwrightService.init()
	remote = Net.get("Shipwright")
end

function ShipwrightService.start()
	for _, yard in CollectionService:GetTagged("Shipwright") do
		setupYard(yard)
	end
	CollectionService:GetInstanceAddedSignal("Shipwright"):Connect(setupYard)

	remote.OnServerEvent:Connect(function(player, action, payload)
		if type(action) ~= "string" or not allow(player) then
			return
		end
		local data = DataService.get(player)
		local yard = nearYard(player)
		if not data then
			return
		end
		if not yard then
			remote:FireClient(player, "Error", { message = "Visit a Shipwright's yard to work on ships." })
			return
		end
		local handler = handlers[action]
		if handler and type(payload) == "table" then
			local changed = handler(player, data, payload)
			if changed and action ~= "Repair" and action ~= "LoadCargo" and action ~= "UnloadCargo" and action ~= "SetActive" then
				rebuildAtSea(player)
			end
		end
		sendState(player, data, yard)
	end)
end

return ShipwrightService
