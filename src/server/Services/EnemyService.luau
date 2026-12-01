--!strict
--[[
	Enemies and island bosses: spawning, simple AI and rewards.

	Spawn points are parts tagged "EnemySpawn" (IslandBuilder places camps) with attributes
	EnemyId and Count. Each enemy is an R15 rig built from a HumanoidDescription, coloured and
	scaled per type, with its level in its name and an always-on health bar.

	AI (4 Hz): idle wander -> aggro on the nearest player in range (and call nearby camp-mates
	in) -> chase and attack, sidestepping between swings; ranged enemies keep their distance ->
	leash back home (and heal) if pulled too far. Hits make them flinch. Bosses also cast their
	abilities and enrage at half health with a roar. Blinded enemies lose their target.

	Rewards: every player who did at least 5% of the damage gets the kill's XP (reduced for
	big level gaps). Gold and drops are shared by contribution, like the doc's world bosses.
	Other systems (quests, codex, bounties) listen to EnemyService.Killed.
]]

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local ServerStorage = game:GetService("ServerStorage")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Enemies = require(Shared.Config.Enemies)
local Progression = require(Shared.Config.Progression)
local FruitConfig = require(Shared.Config.FruitConfig)

local DataService = require(script.Parent.DataService)
local ProgressionService = require(script.Parent.ProgressionService)
local CombatService = require(script.Parent.CombatService)
local AnnounceService = require(script.Parent.AnnounceService)
local FxService = require(script.Parent.FxService)
local NpcStyle = require(script.Parent.Parent.World.NpcStyle)
local Net = require(Shared.Net)

local cutsceneRemote: RemoteEvent
local introduced: { [string]: number } = {} -- "userId:bossModel" -> time, for boss intros

type Npc = {
	def: Enemies.Enemy,
	spawn: BasePart?,
	model: Model,
	humanoid: Humanoid,
	root: BasePart,
	home: Vector3,
	target: Humanoid?,
	nextBasic: number,
	cooldowns: { [string]: number },
	nextWander: number,
	enraged: boolean,
	leash: number?,
	swing: () -> (),
	nextStep: number, -- next sidestep between attacks
	stepSide: number,
	lastFlinch: number,
}

local EnemyService = {}

local killedEvent = Instance.new("BindableEvent")
EnemyService.Killed = killedEvent.Event -- (enemyId: string, contributors: { Player }, position: Vector3)

local npcs: { [Model]: Npc } = {}
local folder: Folder
local templates: Folder
local rng = Random.new()

local LEASH = 120
local PACK_CALL = 30 -- camp-mates this close join a fight
local CONTRIBUTION_SHARE = 0.05

----------------------------------------------------------------------------
-- rigs

local function template(def: Enemies.Enemy): Model
	local cached = templates:FindFirstChild(def.id)
	if cached then
		return cached :: Model
	end
	local desc = Instance.new("HumanoidDescription")
	desc.HeadColor = def.color
	desc.TorsoColor = def.color:Lerp(Color3.new(0, 0, 0), 0.2)
	desc.LeftArmColor = def.color
	desc.RightArmColor = def.color
	desc.LeftLegColor = def.color:Lerp(Color3.new(0, 0, 0), 0.35)
	desc.RightLegColor = def.color:Lerp(Color3.new(0, 0, 0), 0.35)
	local model = Players:CreateHumanoidModelFromDescription(desc, Enum.HumanoidRigType.R15)
	model.Name = def.id
	-- Outfits go on before scaling, so they scale with the body.
	NpcStyle.dress(model, if def.boss then "boss" else "enemy", def.basic.element, #def.id * 31 + def.level)
	if def.scale ~= 1 then
		model:ScaleTo(def.scale)
	end
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			part.Material = Enum.Material.SmoothPlastic
		end
	end
	model.Parent = templates
	return model
end

export type SpawnOptions = { onDeath: ((Model, { Player }) -> ())?, leash: number?, parent: Instance?, aggro: number? }

local function spawnNpc(def: Enemies.Enemy, at: Vector3, spawn: BasePart?, options: SpawnOptions?): Model?
	if spawn and not spawn:IsDescendantOf(workspace) then
		return nil -- its island is hidden (Hollowmoon outside an eclipse)
	end
	local model = template(def):Clone()
	local humanoid = model:FindFirstChildOfClass("Humanoid") :: Humanoid
	local root = model:FindFirstChild("HumanoidRootPart") :: BasePart
	local maxHealth = Progression.maxHealth(def.level) * def.health
	humanoid.MaxHealth = maxHealth
	humanoid.Health = maxHealth
	humanoid.WalkSpeed = def.speed
	humanoid:SetAttribute("BaseWalkSpeed", def.speed)
	humanoid.DisplayName = `{def.name}  [Lv {def.level}]`
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOn
	humanoid.NameDisplayDistance = if def.boss then 150 else 60
	humanoid.HealthDisplayDistance = humanoid.NameDisplayDistance
	humanoid.BreakJointsOnDeath = true
	model:SetAttribute("EnemyId", def.id)
	model:SetAttribute("Level", def.level)
	model:SetAttribute("Boss", def.boss == true)
	model:PivotTo(CFrame.new(at + Vector3.new(0, 3 * def.scale, 0)))
	model.Parent = folder
	root:SetNetworkOwner(nil)
	CollectionService:AddTag(model, "Enemy")
	CombatService.register(humanoid, def.level)

	local npc: Npc = {
		def = def,
		spawn = spawn,
		model = model,
		humanoid = humanoid,
		root = root,
		home = at,
		target = nil,
		nextBasic = 0,
		cooldowns = {},
		nextWander = os.clock() + rng:NextNumber(2, 6),
		enraged = false,
		swing = NpcStyle.animate(humanoid, def.boss),
		nextStep = 0,
		stepSide = if rng:NextNumber() < 0.5 then 1 else -1,
		lastFlinch = 0,
	}
	npcs[model] = npc

	-- Each spawn's clothes vary a little, so a camp isn't a row of clones.
	local tint = Color3.fromHSV(rng:NextNumber(), 0.3, 1)
	for _, piece in model:GetChildren() do
		if piece:IsA("BasePart") and piece.Name == "Cloth" then
			piece.Color = piece.Color:Lerp(tint, 0.18)
		end
	end

	-- Flinch: a small knock back when hurt (bosses don't budge).
	local lastHealth = humanoid.Health
	humanoid.HealthChanged:Connect(function(health)
		local dropped = health < lastHealth - 0.5
		lastHealth = health
		local now = os.clock()
		if dropped and health > 0 and not def.boss and now - npc.lastFlinch > 0.6 then
			npc.lastFlinch = now
			local away = -root.CFrame.LookVector * Vector3.new(1, 0, 1)
			root:ApplyImpulse((away * 14 + Vector3.new(0, 6, 0)) * root.AssemblyMass)
			npc.nextBasic = math.max(npc.nextBasic, now + 0.25) -- staggered for a beat
		end
	end)

	if options then
		npc.leash = options.leash
		if options.parent then
			model.Parent = options.parent
		end
	end
	humanoid.Died:Connect(function()
		npcs[model] = nil
		local players = EnemyService.reward(npc)
		if options and options.onDeath then
			task.spawn(options.onDeath, model, players)
		end
		task.delay(3, function()
			model:Destroy()
		end)
		if spawn then
			task.delay(def.respawn, function()
				spawnNpc(def, at, spawn)
			end)
		end
	end)
	return model
end

-- Spawns a one-off enemy (raid phases, world bosses, dungeons, invasions, Awakening echoes).
-- It never respawns; options.onDeath runs with the players who earned the kill.
function EnemyService.spawnCustom(def: Enemies.Enemy, at: Vector3, options: SpawnOptions?): Model?
	return spawnNpc(def, at, nil, options)
end

function EnemyService.despawnAll(parent: Instance)
	for model in npcs do
		if model:IsDescendantOf(parent) then
			npcs[model] = nil
			model:Destroy()
		end
	end
end

----------------------------------------------------------------------------
-- rewards

function EnemyService.reward(npc: Npc): { Player }
	local def = npc.def
	local contributions = CombatService.contributions(npc.humanoid)
	local total = 0
	for _, amount in contributions do
		total += amount
	end
	if total <= 0 then
		return {}
	end
	local players: { Player } = {}
	for key, amount in contributions do
		if typeof(key) == "Instance" and key:IsA("Player") and key.Parent == Players then
			local share = amount / total
			if share >= CONTRIBUTION_SHARE then
				table.insert(players, key)
				local level = ProgressionService.level(key)
				ProgressionService.addXp(key, Enemies.xp(def.level, def.boss) * Progression.xpFactor(level, def.level))
				ProgressionService.addGold(key, math.max(1, math.floor(Enemies.gold(def.level, def.boss) * (if def.boss then share else 1))))
				-- Drops: everyone who contributed rolls on their own.
				local data = DataService.get(key)
				if data then
					for _, drop in def.drops or {} do
						if rng:NextNumber() < drop.chance then
							data.items[drop.item] = (data.items[drop.item] or 0) + 1
							AnnounceService.toPlayer(key, { text = `+1 {(string.gsub(drop.item, "_", " "))}`, seconds = 2 })
						end
					end
					if def.boss and not data.items[`trophy_{def.id}`] then
						data.items[`trophy_{def.id}`] = 1 -- for ship trophy mounts and the Codex
					end
					if def.boss and rng:NextNumber() < Enemies.BossFruitChance and #data.fruit.stored < data.storageSlots then
						local pool = FruitConfig.Pools.Rare
						local fruitId = pool[rng:NextInteger(1, #pool)]
						table.insert(data.fruit.stored, { id = fruitId, rarity = "Rare", foundAt = os.time() })
						AnnounceService.toAll({ text = `{key.DisplayName} found a Relic Fruit on {def.name}!`, seconds = 5 })
					end
				end
			end
		end
	end
	killedEvent:Fire(def.id, players, npc.root.Position)
	if def.boss then
		AnnounceService.toAll({ text = `{def.name} has been defeated!`, color = Color3.fromRGB(255, 220, 110), seconds = 5 })
	end
	return players
end

----------------------------------------------------------------------------
-- AI

local function nearestPlayer(npc: Npc, range: number): Humanoid?
	local best: Humanoid? = nil
	local bestDist = range
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local root = humanoid and humanoid.RootPart
		if humanoid and root and humanoid.Health > 0 then
			local d = (root.Position - npc.root.Position).Magnitude
			if d < bestDist then
				best, bestDist = humanoid, d
			end
		end
	end
	return best
end

local function think(npc: Npc, now: number)
	local def = npc.def
	if npc.humanoid.Health <= 0 or CombatService.isStunned(npc.humanoid) then
		return
	end
	if CombatService.isBlind(npc.humanoid) then
		npc.target = nil
	end

	-- Leash: too far from home, go back and heal.
	local fromHome = (npc.root.Position - npc.home).Magnitude
	if fromHome > (npc.leash or LEASH) then
		npc.target = nil
		npc.humanoid:MoveTo(npc.home)
		npc.humanoid.Health = npc.humanoid.MaxHealth
		table.clear(CombatService.contributions(npc.humanoid))
		return
	end

	local target = npc.target
	if target and (target.Health <= 0 or not target.RootPart or not target:IsDescendantOf(workspace)) then
		target = nil
	end
	if not target then
		target = nearestPlayer(npc, def.aggro)
		-- Anyone who hurt it also gets chased, from further away.
		if not target and next(CombatService.contributions(npc.humanoid)) then
			target = nearestPlayer(npc, def.aggro * 2.5)
		end
	end
	-- A fresh fight calls in camp-mates that are standing around.
	if target and not npc.target then
		for _, other in npcs do
			if other ~= npc and not other.target and other.humanoid.Health > 0 and (other.root.Position - npc.root.Position).Magnitude < PACK_CALL then
				other.target = target
			end
		end
	end
	npc.target = target

	-- Boss intro cutscene the first time a boss turns on someone (once per 5 minutes each).
	if target and def.boss then
		local player = Players:GetPlayerFromCharacter(target.Parent)
		local key = player and `{player.UserId}:{npc.model:GetDebugId()}`
		if player and key and (introduced[key] or 0) < now - 300 then
			introduced[key] = now
			cutsceneRemote:FireClient(player, "BossIntro", { boss = npc.model, name = def.name, level = def.level })
		end
	end

	if not target then
		if now >= npc.nextWander then
			npc.nextWander = now + rng:NextNumber(4, 8)
			local offset = Vector3.new(rng:NextNumber(-15, 15), 0, rng:NextNumber(-15, 15))
			npc.humanoid:MoveTo(npc.home + offset)
		end
		return
	end

	-- Bosses enrage at half health: faster, and their abilities come back sooner.
	if def.boss and not npc.enraged and npc.humanoid.Health < npc.humanoid.MaxHealth * 0.5 then
		npc.enraged = true
		npc.humanoid:SetAttribute("BaseWalkSpeed", def.speed * 1.25)
		NpcStyle.emote(npc.humanoid, "cheer")
		local element = def.basic.element or "physical"
		FxService.play(`{element}_Explosion`, { from = npc.root.Position, radius = 14 })
		FxService.play(`{element}_Reveal`, { from = npc.root.Position, radius = 60 })
		npc.nextBasic = os.clock() + 1.2 -- the roar takes a moment
		AnnounceService.toPlayers(Players:GetPlayers(), { text = `{def.name} is enraged!`, color = Color3.fromRGB(255, 90, 70), seconds = 3 })
	end

	local targetPos = (target.RootPart :: BasePart).Position
	local dist = (targetPos - npc.root.Position).Magnitude

	if def.abilities then
		for _, ability in def.abilities do
			local ready = npc.cooldowns[ability.id] or 0
			local reach = ability.range or ability.radius or 10
			if now >= ready and dist <= reach then
				npc.cooldowns[ability.id] = now + ability.cooldown * (if npc.enraged then 0.7 else 1)
				CombatService.npcCast(npc.humanoid, ability, targetPos)
				return
			end
		end
	end

	local reach = (def.basic.range or 8) * math.max(1, def.scale * 0.6)
	local ranged = reach > 14
	if dist > reach then
		npc.humanoid:MoveTo(targetPos)
	elseif ranged and dist < reach * 0.4 and now < npc.nextBasic then
		-- Archers and casters back off to keep their range.
		local away = (npc.root.Position - targetPos) * Vector3.new(1, 0, 1)
		if away.Magnitude > 0.1 then
			npc.humanoid:MoveTo(npc.root.Position + away.Unit * 8)
		end
	elseif now < npc.nextBasic and not def.boss and now >= npc.nextStep then
		-- Between swings, circle the target instead of standing still.
		npc.nextStep = now + rng:NextNumber(1.2, 2.2)
		if rng:NextNumber() < 0.35 then
			npc.stepSide = -npc.stepSide
		end
		local toTarget = (targetPos - npc.root.Position) * Vector3.new(1, 0, 1)
		if toTarget.Magnitude > 0.1 then
			local side = toTarget.Unit:Cross(Vector3.yAxis) * npc.stepSide
			npc.humanoid:MoveTo(npc.root.Position + side * (if ranged then 7 else 4) + toTarget.Unit * (if ranged then 0 else 1))
		end
	elseif now >= npc.nextBasic then
		npc.nextBasic = now + def.basic.cooldown
		npc.root.CFrame = CFrame.lookAt(npc.root.Position, Vector3.new(targetPos.X, npc.root.Position.Y, targetPos.Z))
		npc.swing()
		CombatService.npcCast(npc.humanoid, def.basic, targetPos)
	end
end

----------------------------------------------------------------------------

local function setupSpawn(spawn: Instance)
	if not spawn:IsA("BasePart") then
		return
	end
	local id = spawn:GetAttribute("EnemyId")
	local def = type(id) == "string" and Enemies.List[id]
	if not def then
		warn(`[EnemyService] unknown enemy at {spawn:GetFullName()}`)
		return
	end
	local count = spawn:GetAttribute("Count")
	for i = 1, if type(count) == "number" then count else 1 do
		local offset = if i == 1 then Vector3.zero else Vector3.new(rng:NextNumber(-10, 10), 0, rng:NextNumber(-10, 10))
		task.spawn(spawnNpc, def, spawn.Position + offset, spawn)
	end
end

-- Called when an island appears or disappears (WeatherService, Vagrant Isles).
function EnemyService.refreshIsland(island: Instance, visible: boolean)
	if visible then
		for _, spawn in island:GetDescendants() do
			if CollectionService:HasTag(spawn, "EnemySpawn") then
				setupSpawn(spawn)
			end
		end
	else
		for model, npc in npcs do
			if npc.spawn and npc.spawn:IsDescendantOf(island) then
				npcs[model] = nil
				model:Destroy()
			end
		end
	end
end

function EnemyService.init()
	cutsceneRemote = Net.get("Cutscene")
	folder = Instance.new("Folder")
	folder.Name = "Enemies"
	folder.Parent = workspace
	templates = Instance.new("Folder")
	templates.Name = "EnemyTemplates"
	templates.Parent = ServerStorage
end

function EnemyService.start()
	for _, spawn in CollectionService:GetTagged("EnemySpawn") do
		setupSpawn(spawn)
	end
	require(script.Parent.WeatherService).IslandToggled:Connect(EnemyService.refreshIsland)

	task.spawn(function()
		local nextPrune = 0
		while true do
			task.wait(0.25)
			local now = os.clock()
			-- Boss-intro records only matter for 5 minutes; drop older ones so the table
			-- doesn't grow for the whole life of a long-running server.
			if now >= nextPrune then
				nextPrune = now + 60
				for key, at in introduced do
					if at < now - 300 then
						introduced[key] = nil
					end
				end
			end
			for _, npc in npcs do
				local ok, err = pcall(think, npc, now)
				if not ok then
					warn("[EnemyService]", err)
				end
			end
		end
	end)
end

return EnemyService
