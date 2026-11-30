--!strict
-- Every island has a SpawnLocation named "Spawn" in its Gameplay folder. Players respawn
-- at the last island town they set foot in; new players start at their Destiny's
-- starting island when it exists in this place, else Driftwood Cove.

local Players = game:GetService("Players")

local DataService = require(script.Parent.DataService)

local RespawnService = {}

local STARTING_ISLANDS = {
	driftwood_cove = "Driftwood Cove",
	mossjaw_isle = "Mossjaw Isle",
	lanternreef = "Lanternreef",
	port_saltmere = "Port Saltmere",
}

local function spawnOf(islandName: string): SpawnLocation?
	local islands = workspace:FindFirstChild("Islands")
	local island = islands and islands:FindFirstChild(islandName)
	local gameplay = island and island:FindFirstChild("Gameplay")
	local spawn = gameplay and gameplay:FindFirstChild("Spawn")
	return if spawn and spawn:IsA("SpawnLocation") then spawn else nil
end

local function allSpawns(): { SpawnLocation }
	local list = {}
	local islands = workspace:FindFirstChild("Islands")
	for _, island in if islands then islands:GetChildren() else {} do
		local gameplay = island:FindFirstChild("Gameplay")
		local spawn = gameplay and gameplay:FindFirstChild("Spawn")
		if spawn and spawn:IsA("SpawnLocation") then
			table.insert(list, spawn)
		end
	end
	return list
end

function RespawnService.init() end

function RespawnService.start()
	DataService.Loaded:Connect(function(player: Player, data: DataService.PlayerData)
		local start = "Driftwood Cove"
		local destiny = data.destiny
		local island = destiny and destiny.StartingIsland and destiny.StartingIsland.ids[1]
		if island and STARTING_ISLANDS[island] and spawnOf(STARTING_ISLANDS[island]) then
			start = STARTING_ISLANDS[island]
		end
		local spawn = spawnOf(start) or allSpawns()[1]
		if spawn then
			player.RespawnLocation = spawn
			if player.Character then
				player:LoadCharacter()
			end
		end
	end)

	-- Touching an island's spawn pad makes it your respawn point.
	for _, spawn in allSpawns() do
		spawn.Touched:Connect(function(hit)
			local player = Players:GetPlayerFromCharacter(hit.Parent)
			if player and player.RespawnLocation ~= spawn then
				player.RespawnLocation = spawn
			end
		end)
	end
end

return RespawnService
