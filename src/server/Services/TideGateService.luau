--!strict
--[[
	The Tide Gate start place (design doc, section 11): a light place that loads fast for the
	Destiny Roll and then sends players on to their sea. It's also where closed tests are switched
	on and off: with the closedTest flag on, only members of testGroup get through.
	Runs when the place's role is "TideGate".
]]

local Players = game:GetService("Players")
local TeleportService = game:GetService("TeleportService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Places = require(ReplicatedStorage:WaitForChild("Shared").Config.Places)

local FeatureFlags = require(script.Parent.Parent.Util.FeatureFlags)
local IslandBuilder = require(script.Parent.Parent.World.IslandBuilder)
local DataService = require(script.Parent.DataService)
local AnnounceService = require(script.Parent.AnnounceService)
local DestinyService = require(script.Parent.DestinyService)

local TideGateService = {}

-- The furthest sea a player has reached, so they come back where they left off.
local function destination(data: DataService.PlayerData): string
	local order = { "TheFracture", "GalewindExpanse", "SunscarSea", "VerdantReach" }
	for _, sea in order do
		if data.visitedSeas[sea] and data.level >= (Places.SeaLevels[sea] or 1) then
			return sea
		end
	end
	return "VerdantReach"
end

local function send(player: Player, data: DataService.PlayerData)
	local sea = destination(data)
	local placeId = Places.Ids[sea] or 0
	if placeId == 0 then
		AnnounceService.toPlayer(player, { text = `{sea} isn't published yet (Places.luau).`, seconds = 5 })
		return
	end
	AnnounceService.toPlayer(player, { text = "The tides carry you out...", seconds = 3 })
	task.wait(2)
	pcall(TeleportService.TeleportAsync, TeleportService, placeId, { player })
end

function TideGateService.init() end

function TideGateService.start()
	if Places.role() ~= "TideGate" then
		return
	end
	-- A small, quick-loading hub island.
	local folder = Instance.new("Folder")
	folder.Name = "Islands"
	folder.Parent = workspace
	IslandBuilder.build({
		name = "The Tide Gate",
		biome = "tropical",
		seed = 7,
		center = Vector3.zero,
		radius = 90,
		houses = 3,
		palms = 10,
		rockClusters = 4,
		landmark = "watch_light",
		npcs = 0,
	} :: any).Parent = folder

	DataService.Loaded:Connect(function(player: Player, data: DataService.PlayerData)
		if FeatureFlags.get("closedTest") == true then
			local group = FeatureFlags.get("testGroup")
			local ok, inGroup = pcall(player.IsInGroup, player, group)
			if not ok or not inGroup then
				player:Kick("Tidebound is in a closed test right now. See the Discord for the next open test.")
				return
			end
		end
		if data.destiny ~= nil then
			send(player, data)
		end
	end)
	DestinyService.Rolled:Connect(function(player: Player)
		local data = DataService.get(player)
		if data then
			task.wait(6) -- let them enjoy the reading
			send(player, data)
		end
	end)
end

return TideGateService
