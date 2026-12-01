--!strict
--[[
	The first hour (design doc, section 2):
	  0–3 min    the Destiny Roll, then waking on the starting island
	  3–10 min   a first fight, then the player's first Skiff
	  10–20 min  the first sail, a scripted storm, and a guaranteed Common fruit they see and claim
	  20–45 min  the first island boss, then building a first part at the Shipwright
	  45–60 min  a server-wide Rare spawn pulls them into a hunt with other players,
	             and a crew invite prompt appears
	Progress lives in data.tutorial (0 = finished). The tracker shows on the quest HUD.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net = require(ReplicatedStorage:WaitForChild("Shared").Net)

local DataService = require(script.Parent.DataService)
local ProgressionService = require(script.Parent.ProgressionService)
local AnnounceService = require(script.Parent.AnnounceService)
local DestinyService = require(script.Parent.DestinyService)
local EnemyService = require(script.Parent.EnemyService)
local ShipService = require(script.Parent.ShipService)
local FruitSpawnService = require(script.Parent.FruitSpawnService)

type Step = { text: string, count: number, gold: number, xp: number }

local STEPS: { Step } = {
	{ text = "Read the Tides: roll your Destiny (Destiny button)", count = 1, gold = 50, xp = 50 },
	{ text = "Defeat 3 Cove Crabs on the beach", count = 3, gold = 60, xp = 120 },
	{ text = "Summon your first Skiff at the lantern on the pier", count = 1, gold = 60, xp = 80 },
	{ text = "Take the helm and sail out: a storm is coming", count = 1, gold = 40, xp = 60 },
	{ text = "Find and claim the Relic Fruit glowing nearby (Compass in the menu)", count = 1, gold = 100, xp = 200 },
	{ text = "Defeat Brinejaw, the giant crab", count = 1, gold = 200, xp = 400 },
	{ text = "Build your first part at a Shipwright", count = 1, gold = 100, xp = 200 },
	{ text = "A Rare Relic Fruit has appeared! Hunt it with the others", count = 1, gold = 150, xp = 300 },
}

local TutorialService = {}

local stepEvent = Instance.new("BindableEvent")
TutorialService.Step = stepEvent.Event -- (player, stepCompleted): the onboarding funnel

local remote: RemoteEvent
local progress: { [Player]: number } = {}

local function send(player: Player)
	local data = DataService.get(player)
	if not data then
		return
	end
	local step = STEPS[data.tutorial]
	remote:FireClient(player, "Tutorial", if step
		then { step = data.tutorial, total = #STEPS, text = step.text, progress = progress[player] or 0, count = step.count }
		else { done = true })
end

local function rootPosition(player: Player): Vector3?
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
	return root and root.Position
end

local onEnter: { [number]: (Player) -> () } = {}

local function advance(player: Player, step: number)
	local data = DataService.get(player)
	if not data or data.tutorial ~= step then
		return
	end
	local done = STEPS[step]
	progress[player] = 0
	stepEvent:Fire(player, step)
	ProgressionService.addGold(player, done.gold)
	ProgressionService.addXp(player, done.xp)
	data.tutorial = if step >= #STEPS then 0 else step + 1
	if data.tutorial == 0 then
		data.fateShards += 1
		AnnounceService.toPlayer(player, { text = "The sea is yours now. +1 Fate Shard", color = Color3.fromRGB(255, 220, 110), seconds = 6 })
	end
	local enter = onEnter[data.tutorial]
	if enter then
		enter(player)
	end
	send(player)
end

local function bump(player: Player, step: number)
	local data = DataService.get(player)
	if not data or data.tutorial ~= step then
		return
	end
	progress[player] = (progress[player] or 0) + 1
	if progress[player] >= STEPS[step].count then
		advance(player, step)
	else
		send(player)
	end
end

-- Step 4: the scripted storm while sailing.
onEnter[5] = function(player)
	remote:FireClient(player, "TutorialStorm", { seconds = 60 })
	local pos = rootPosition(player)
	if pos then
		FruitSpawnService.spawnNear(pos, "Common")
	end
end

-- Step 8: a server-wide Rare spawn and a crew invite prompt.
onEnter[8] = function(player)
	local pos = rootPosition(player)
	if pos and not FruitSpawnService.hasLive("Rare") then
		FruitSpawnService.spawnNear(pos, "Rare")
	end
	remote:FireClient(player, "CrewPrompt", {})
	-- If someone else claims it first, the step still ends after a while.
	task.delay(600, function()
		advance(player, 8)
	end)
end

function TutorialService.init()
	remote = Net.get("Quest")
end

function TutorialService.start()
	DataService.Loaded:Connect(function(player: Player, data: DataService.PlayerData)
		if data.tutorial == 1 and data.destiny ~= nil then
			data.tutorial = 2
		end
		send(player)
	end)
	Players.PlayerRemoving:Connect(function(player)
		progress[player] = nil
	end)

	DestinyService.Rolled:Connect(function(player: Player)
		advance(player, 1)
	end)
	EnemyService.Killed:Connect(function(enemyId: string, players: { Player })
		for _, player in players do
			if enemyId == "cove_crab" then
				bump(player, 2)
			elseif enemyId == "brinejaw" then
				advance(player, 6)
			end
		end
	end)
	ShipService.Summoned:Connect(function(player: Player)
		advance(player, 3)
	end)
	ShipService.TookHelm:Connect(function(player: Player)
		advance(player, 4)
	end)
	FruitSpawnService.Claimed:Connect(function(player: Player)
		advance(player, 5)
		advance(player, 8)
	end)
	-- Step 7 ends when the Shipwright builds a part (ShipService.PartBuilt, chunk 3).
	local partBuilt = (ShipService :: any).PartBuilt
	if partBuilt then
		partBuilt:Connect(function(player: Player)
			advance(player, 7)
		end)
	end
end

-- Lets other systems finish a step (e.g. the Shipwright).
function TutorialService.complete(player: Player, step: number)
	advance(player, step)
end

return TutorialService
