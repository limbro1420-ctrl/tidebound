--!strict
--[[
	The team's admin panel (design doc, section 11): spawn fruits, set the weather, start events,
	look at a player's profile, give test items, jump between islands and flip feature flags.
	Everyone is an admin in Studio; in live servers only the game's owner and the ADMINS list.
	Every admin action is logged to the "AdminLog_v1" store.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local Rarity = require(Shared.Config.Rarity)

local Store = require(script.Parent.Parent.Util.Store)
local FeatureFlags = require(script.Parent.Parent.Util.FeatureFlags)
local DataService = require(script.Parent.DataService)
local ProgressionService = require(script.Parent.ProgressionService)
local WeatherService = require(script.Parent.WeatherService)
local FruitSpawnService = require(script.Parent.FruitSpawnService)
local VagrantService = require(script.Parent.VagrantService)
local WorldEventsService = require(script.Parent.WorldEventsService)
local AnnounceService = require(script.Parent.AnnounceService)

local ADMINS: { number } = {} -- add the team's user IDs here

local AdminService = {}

local remote: RemoteEvent

local function isAdmin(player: Player): boolean
	if RunService:IsStudio() then
		return true
	end
	if table.find(ADMINS, player.UserId) then
		return true
	end
	if game.CreatorType == Enum.CreatorType.User and game.CreatorId == player.UserId then
		return true
	end
	if game.CreatorType == Enum.CreatorType.Group then
		local ok, rank = pcall(player.GetRankInGroup, player, game.CreatorId)
		return ok and rank >= 254
	end
	return false
end

local function log(player: Player, action: string, payload: any)
	task.spawn(function()
		Store.update("AdminLog_v1", HttpService:GenerateGUID(false), function()
			return { t = os.time(), admin = player.UserId, action = action, payload = payload }
		end)
	end)
end

local function rootOf(player: Player): BasePart?
	return player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local handlers: { [string]: (Player, any) -> () } = {
	SpawnFruit = function(player, p)
		local rarity = p.rarity
		local root = rootOf(player)
		if root and type(rarity) == "string" then
			pcall(Rarity.indexOf, Rarity.Fruit, rarity)
			FruitSpawnService.spawnAt(root.Position + root.CFrame.LookVector * 10, rarity)
		end
	end,
	Weather = function(_player, p)
		if p.weather == "Eclipse" then
			workspace:SetAttribute("ForceEclipse", true)
		else
			workspace:SetAttribute("ForceEclipse", false)
			WeatherService.set(tostring(p.weather))
		end
	end,
	Time = function(_player, p)
		local hour = tonumber(p.hour)
		if hour then
			game:GetService("Lighting").ClockTime = math.clamp(hour, 0, 24)
		end
	end,
	Event = function(_player, p)
		if p.event == "world_boss" then
			WorldEventsService.spawnWorldBoss()
		elseif p.event == "vagrant" then
			VagrantService.spawn()
		elseif p.event == "invasion" then
			workspace:SetAttribute("ForceInvasion", true)
		else
			WorldEventsService.oceanEvent(tostring(p.event))
		end
	end,
	Give = function(_player, p)
		local target = Players:FindFirstChild(tostring(p.target)) :: Player?
		local data = target and DataService.get(target)
		if not target or not data then
			return
		end
		if p.kind == "gold" then
			ProgressionService.addGold(target, tonumber(p.amount) or 0, true)
		elseif p.kind == "xp" then
			ProgressionService.addXp(target, tonumber(p.amount) or 0)
		elseif p.kind == "item" and type(p.item) == "string" then
			data.items[p.item] = (data.items[p.item] or 0) + (tonumber(p.amount) or 1)
		elseif p.kind == "shards" then
			data.fateShards += tonumber(p.amount) or 0
		elseif p.kind == "pass" and type(p.item) == "string" then
			-- Test a game pass for this session only (item = DoubleGold, TripleBlade...).
			target:SetAttribute(`Pass_{p.item}`, true)
		end
	end,
	Inspect = function(player, p)
		local target = Players:FindFirstChild(tostring(p.target)) :: Player?
		local data = target and DataService.get(target)
		if data then
			remote:FireClient(player, "Profile", {
				name = (target :: Player).Name,
				level = data.level,
				gold = data.gold,
				fruit = data.fruit,
				destiny = data.destiny,
				crewId = data.crewId,
				pvp = data.pvp,
				items = data.items,
				ships = data.ships.slots,
			})
		end
	end,
	Teleport = function(player, p)
		local islands = workspace:FindFirstChild("Islands")
		local island = islands and islands:FindFirstChild(tostring(p.island))
		if island and player.Character then
			player.Character:PivotTo((island :: Model):GetPivot() + Vector3.new(0, 12, 0))
			player:SetAttribute("ServerMovedAt", os.clock())
		end
	end,
	Flag = function(_player, p)
		if type(p.name) == "string" then
			FeatureFlags.set(p.name, p.value)
		end
	end,
	Announce = function(_player, p)
		if type(p.text) == "string" then
			AnnounceService.crossServer({ text = string.sub(p.text, 1, 200), seconds = 8 })
		end
	end,
	State = function(player)
		local islands = {}
		local folder = workspace:FindFirstChild("Islands")
		for _, island in if folder then folder:GetChildren() else {} do
			table.insert(islands, island.Name)
		end
		remote:FireClient(player, "State", { flags = FeatureFlags.all(), islands = islands })
	end,
}

function AdminService.isAdmin(player: Player): boolean
	return isAdmin(player)
end

function AdminService.init()
	remote = Net.get("Admin")
end

function AdminService.start()
	remote.OnServerEvent:Connect(function(player, action, payload)
		if type(action) ~= "string" or not isAdmin(player) then
			return
		end
		local handler = handlers[action]
		if handler then
			if action ~= "State" and action ~= "Inspect" then
				log(player, action, payload)
			end
			local ok, err = pcall(handler, player, if type(payload) == "table" then payload else {})
			if not ok then
				warn("[AdminService]", err)
			end
			if action == "Flag" then
				handlers.State(player, {})
			end
		end
	end)
	-- Event-weekend multipliers from the feature flags.
	ProgressionService.addXpProvider(function(): number
		local m = FeatureFlags.get("xpMultiplier")
		return if type(m) == "number" then m - 1 else 0
	end)
	ProgressionService.addGoldHook(function(_player: Player, amount: number): number
		local m = FeatureFlags.get("goldMultiplier")
		return if type(m) == "number" then amount * m else amount
	end)

	DataService.Loaded:Connect(function(player: Player)
		player:SetAttribute("IsAdmin", isAdmin(player))
		local banner = FeatureFlags.get("banner")
		if type(banner) == "string" and banner ~= "" then
			AnnounceService.toPlayer(player, { text = banner, seconds = 8 })
		end
	end)
end

return AdminService
