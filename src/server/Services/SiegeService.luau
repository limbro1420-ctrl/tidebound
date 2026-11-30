--!strict
--[[
	The siege battle (design doc, section 6), in a reserved server of the Raid place
	(PlaceRole "Siege", or workspace.PlaceRole = "Siege" to test in Studio).

	45 minutes, 10–20 players a side. Objectives:
	  * hold the tower zone: 5 points every 5 seconds for the side alone in it
	  * destroy enemy supply crates: 100 points each
	  * sink the enemy flagship: instant win
	Points decide the winner if no flagship falls. The winner takes the contested tower (if any),
	a share of the loser's weekly territory income and Crew Ladder rating. Then everyone sails home.
]]

local Players = game:GetService("Players")
local Teams = game:GetService("Teams")
local CollectionService = game:GetService("CollectionService")
local TeleportService = game:GetService("TeleportService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CrewConfig = require(Shared.Config.CrewConfig)
local Places = require(Shared.Config.Places)
local Progression = require(Shared.Config.Progression)

local IslandBuilder = require(script.Parent.Parent.World.IslandBuilder)
local CrewService = require(script.Parent.CrewService)
local CombatService = require(script.Parent.CombatService)
local TerritoryService = require(script.Parent.TerritoryService)
local WarService = require(script.Parent.WarService)
local AnnounceService = require(script.Parent.AnnounceService)

local SiegeService = {}

local warId: string? = nil
local returnSea = "VerdantReach"
local score = { attacker = 0, defender = 0 }
local ended = false
local towerCenter = Vector3.zero
local setupWorld: (() -> ())? = nil
local worldReady = false

local SIDES = {
	attacker = { team = "Attackers", color = BrickColor.new("Bright red"), at = Vector3.new(-160, 0, 0) },
	defender = { team = "Defenders", color = BrickColor.new("Bright blue"), at = Vector3.new(160, 0, 0) },
}

local function objective(name: string, side: string, at: Vector3, health: number, size: Vector3, color: Color3): Model
	local model = Instance.new("Model")
	model.Name = name
	local body = Instance.new("Part")
	body.Name = "HumanoidRootPart"
	body.Anchored = true
	body.Size = size
	body.Material = Enum.Material.SmoothPlastic
	body.Color = color
	body.CFrame = CFrame.new(at + Vector3.new(0, size.Y / 2, 0))
	body.Parent = model
	local head = body:Clone()
	head.Name = "Head"
	head.Size = Vector3.new(1, 1, 1)
	head.Transparency = 1
	head.CFrame = body.CFrame * CFrame.new(0, size.Y / 2 + 1, 0)
	head.Parent = model
	local humanoid = Instance.new("Humanoid")
	humanoid.MaxHealth = health
	humanoid.Health = health
	humanoid.WalkSpeed = 0
	humanoid.DisplayName = name
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOn
	humanoid.Parent = model
	model.PrimaryPart = body
	model:SetAttribute("SiegeSide", side)
	model.Parent = workspace
	CollectionService:AddTag(model, "Enemy")
	CombatService.register(humanoid, Progression.MaxLevel)
	return model
end

local function finish(winner: string)
	if ended or not warId then
		return
	end
	ended = true
	local war = WarService.get(warId)
	if not war then
		return
	end
	local winnerId = if winner == "attacker" then war.attacker else war.defender
	local loserId = if winner == "attacker" then war.defender else war.attacker
	WarService.finish(war.id, winnerId, score)

	if winner == "attacker" and war.tower then
		TerritoryService.claim(war.tower, winnerId)
	end
	-- Income share and Crew Ladder (Elo, K = 32).
	local winnerCrew, loserCrew = CrewService.get(winnerId), CrewService.get(loserId)
	local share = if loserCrew then math.floor(loserCrew.weeklyIncome * CrewConfig.IncomeShare) else 0
	local expected = if winnerCrew and loserCrew then 1 / (1 + 10 ^ ((loserCrew.ladder - winnerCrew.ladder) / 400)) else 0.5
	local delta = math.floor(32 * (1 - expected) + 0.5)
	CrewService.mutate(loserId, function(c)
		c.treasury = math.max(0, c.treasury - share)
		c.ladder -= delta
		table.insert(c.ledger, { t = os.time(), who = "War", what = "Siege lost", amount = -share })
		return true
	end)
	CrewService.mutate(winnerId, function(c)
		c.treasury += share
		c.ladder += delta
		c.xp += 3000
		table.insert(c.ledger, { t = os.time(), who = "War", what = "Siege won", amount = share })
		return true
	end)
	AnnounceService.toAll({
		text = `{if winnerCrew then winnerCrew.name else "?"} wins the siege! ({score.attacker} – {score.defender})`,
		color = Color3.fromRGB(255, 220, 110),
		seconds = 10,
	})

	task.delay(20, function()
		local placeId = Places.Ids[returnSea] or 0
		if placeId ~= 0 then
			pcall(TeleportService.TeleportAsync, TeleportService, placeId, Players:GetPlayers())
		end
	end)
end

local function onJoin(player: Player)
	local join = player:GetJoinData()
	local data = join and join.TeleportData
	if type(data) ~= "table" or type(data.war) ~= "string" then
		return
	end
	warId = warId or data.war
	-- Sieges share the Raid place with raids: build the battlefield on the first warrior.
	if setupWorld and not worldReady then
		worldReady = true
		setupWorld()
	end
	returnSea = if type(data.returnSea) == "string" then data.returnSea else returnSea
	local side = if data.side == "defender" then "defender" else "attacker"
	player:SetAttribute("SiegeSide", side)
	player:SetAttribute("PvPFlag", true)
	player.Team = Teams:FindFirstChild(SIDES[side].team) :: Team
	player:LoadCharacter()
end

function SiegeService.init() end

function SiegeService.start()
	local role = Places.role()
	if role ~= "Siege" and role ~= "Raid" then
		return
	end

	setupWorld = function()
	-- Teams and spawns.
	for side, info in SIDES do
		local team = Instance.new("Team")
		team.Name = info.team
		team.TeamColor = info.color
		team.AutoAssignable = false
		team.Parent = Teams
		local spawn = Instance.new("SpawnLocation")
		spawn.Anchored = true
		spawn.TeamColor = info.color
		spawn.Neutral = false
		spawn.Size = Vector3.new(10, 1, 10)
		spawn.CFrame = CFrame.new(info.at + Vector3.new(0, 6, 0))
		spawn.Parent = workspace
		local _ = side
	end

	-- The battlefield: a fortress island with the tower in the middle.
	local arena = IslandBuilder.build({
		name = "Siege Isle",
		biome = "fortress",
		seed = 777,
		center = Vector3.zero,
		radius = 220,
		houses = 6,
		palms = 10,
		rockClusters = 10,
		landmark = "keep",
		npcs = 0,
		noSpawn = true,
		decor = false, -- keep the siege field clear
	} :: any)
	arena.Parent = workspace
	towerCenter = Vector3.new(0, 5, 0)

	-- Objectives: 5 supply crates and a flagship per side.
	for side, info in SIDES do
		for i = 1, 5 do
			local a = i * math.pi * 2 / 5
			local crate = objective(`{side} supply crate`, side, info.at + Vector3.new(math.cos(a) * 30, 5, math.sin(a) * 30), 2500, Vector3.new(5, 5, 5), Color3.fromRGB(150, 110, 70))
			local humanoid = crate:FindFirstChildOfClass("Humanoid") :: Humanoid
			humanoid.Died:Connect(function()
				local other = if side == "attacker" then "defender" else "attacker"
				score[other] += 100
				task.delay(1, function()
					crate:Destroy()
				end)
			end)
		end
		local flagship = objective(`{side} flagship`, side, info.at * 1.8 + Vector3.new(0, 1, 0), 40000, Vector3.new(14, 18, 50), Color3.fromRGB(110, 80, 60))
		local fh = flagship:FindFirstChildOfClass("Humanoid") :: Humanoid
		fh.Died:Connect(function()
			finish(if side == "attacker" then "defender" else "attacker")
		end)
	end

	end

	Players.PlayerAdded:Connect(onJoin)
	for _, player in Players:GetPlayers() do
		onJoin(player)
	end

	-- Tower points and the clock.
	task.spawn(function()
		local started = os.clock()
		while not ended do
			task.wait(5)
			if not worldReady then
				started = os.clock()
				continue
			end
			local present = { attacker = 0, defender = 0 }
			for _, player in Players:GetPlayers() do
				local side = player:GetAttribute("SiegeSide")
				local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
				if root and (side == "attacker" or side == "defender") and (root.Position - towerCenter).Magnitude < 35 then
					present[side] += 1
				end
			end
			if present.attacker > 0 and present.defender == 0 then
				score.attacker += 5
			elseif present.defender > 0 and present.attacker == 0 then
				score.defender += 5
			end
			workspace:SetAttribute("SiegeScore", `Attackers {score.attacker}  ·  Defenders {score.defender}`)
			if os.clock() - started >= CrewConfig.SiegeMinutes * 60 then
				finish(if score.attacker > score.defender then "attacker" else "defender")
			end
		end
	end)
end

return SiegeService
