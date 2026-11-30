--!strict
--[[
	Live events on the open sea (design doc, sections 9 and 14):

	  World bosses     the Abyssal Leviathan, Glacier Titan Prime and the Storm Hydra take turns
	                   every 2–4 hours, out at sea. Damage is shared; rewards scale by contribution.
	  Ocean events     about every 30 minutes: the Ghost Fleet (at night), a treasure whirlpool,
	                   a merchant convoy ambush, Meteor Rain (relic shards) and the Kraken's Wake.
	  Crew invasions   twice a week, an NPC armada attacks each claimed island of crews with 8+
	                   members. Hold for 3 waves, or the tower's income stops for 24 hours.
	  Eclipse hunt     during an eclipse, a chain of three riddles leads to a Mythical fruit.
	                   The first to solve it gets the fruit and a world announcement.
	  Seasonal event   each 10-week season has a theme: town decorations and a themed boss.

	In Studio the timers run every few minutes so everything can be seen.
]]

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local EndgameConfig = require(Shared.Config.EndgameConfig)
local Enemies = require(Shared.Config.Enemies)
local Abilities = require(Shared.Config.Abilities)
local FruitConfig = require(Shared.Config.FruitConfig)

local Store = require(script.Parent.Parent.Util.Store)
local FeatureFlags = require(script.Parent.Parent.Util.FeatureFlags)
local Islands = require(script.Parent.Parent.World.Islands)
local DataService = require(script.Parent.DataService)
local ProgressionService = require(script.Parent.ProgressionService)
local EnemyService = require(script.Parent.EnemyService)
local AnnounceService = require(script.Parent.AnnounceService)
local FxService = require(script.Parent.FxService)
local CrewService = require(script.Parent.CrewService)
local TerritoryService = require(script.Parent.TerritoryService)
local EndgameService = require(script.Parent.EndgameService)
local FruitSpawnService = require(script.Parent.FruitSpawnService)

local WorldEventsService = {}

local rng = Random.new()
local studio = RunService:IsStudio()

local DIRECTIONS = { "north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west" }

local function seaLevelBand(): (number, number)
	local sea = Islands.Seas[Islands.currentSea()]
	return sea.levels[1], sea.levels[2]
end

local function middle(): Vector3
	local specs = Islands.forCurrentSea()
	local m = Vector3.zero
	for _, s in specs do
		m += s.center
	end
	return m / math.max(1, #specs)
end

local function bearing(v: Vector3): string
	local degrees = math.deg(math.atan2(v.X, -v.Z)) % 360
	return DIRECTIONS[math.floor((degrees + 22.5) / 45) % 8 + 1]
end

-- A point of open sea, away from every island.
local function openSea(): Vector3
	local specs = Islands.forCurrentSea()
	for _ = 1, 40 do
		local base = specs[rng:NextInteger(1, #specs)].center
		local a = rng:NextNumber(0, math.pi * 2)
		local pos = base + Vector3.new(math.cos(a), 0, math.sin(a)) * rng:NextNumber(400, 700)
		local clear = true
		for _, s in specs do
			if (pos - s.center).Magnitude < s.radius + 200 then
				clear = false
			end
		end
		if clear then
			return Vector3.new(pos.X, 0, pos.Z)
		end
	end
	return middle() + Vector3.new(0, 0, 900)
end

-- A low rock platform at sea for fights.
local function platform(name: string, at: Vector3, radius: number): Model
	local model = Instance.new("Model")
	model.Name = name
	for i = 0, 6 do
		local p = Instance.new("Part")
		p.Anchored = true
		p.Material = Enum.Material.SmoothPlastic
		p.Color = Color3.fromRGB(110 + i * 6, 104 + i * 6, 98 + i * 6)
		local r = if i == 0 then 0 else radius * 0.55
		local a = i / 6 * math.pi * 2
		p.Size = Vector3.new(radius * 0.9, 6, radius * 0.9)
		p.CFrame = CFrame.new(at + Vector3.new(math.cos(a) * r, 2, math.sin(a) * r)) * CFrame.Angles(0, rng:NextNumber(0, math.pi), 0)
		p.Parent = model
	end
	model.Parent = workspace
	return model
end

local function rewardAll(players: { Player }, gold: number, shards: number)
	for _, p in players do
		ProgressionService.addGold(p, gold)
		local data = DataService.get(p)
		if data then
			data.relicShards += shards
		end
	end
end

----------------------------------------------------------------------------
-- world bosses

local bossIndex = 0
function WorldEventsService.spawnWorldBoss()
	bossIndex = bossIndex % #EndgameConfig.WorldBosses + 1
	local info = EndgameConfig.WorldBosses[bossIndex]
	local _, top = seaLevelBand()
	local at = openSea()
	local stage = platform(info.name, at, 60)
	local def: Enemies.Enemy = {
		id = info.id,
		name = info.name,
		level = top,
		health = 60, -- a whole server's worth
		color = Abilities.ElementColors[info.element] or Color3.new(1, 1, 1),
		scale = info.scale,
		speed = 12,
		aggro = 120,
		basic = { id = "wb_slam", name = "Slam", kind = "Nova", element = info.element, unlock = 1, damage = 12, cooldown = 3, energy = 0, radius = 20, fx = `{info.element}_Nova` } :: any,
		abilities = {
			{ id = "wb_wave", name = "Wave", kind = "Beam", element = info.element, unlock = 1, damage = 16, cooldown = 8, energy = 0, range = 120, width = 10, fx = `{info.element}_Beam` } :: any,
			{ id = "wb_storm", name = "Storm", kind = "Zone", element = info.element, unlock = 1, damage = 6, cooldown = 14, energy = 0, range = 90, radius = 26, duration = 4, tick = 0.5, fx = `{info.element}_Zone` } :: any,
		},
		boss = true,
		respawn = 0,
		drops = info.drops,
	}
	AnnounceService.crossServer({ text = `{info.name} has risen to the {bearing(at - middle())} of {Islands.Seas[Islands.currentSea()].name}!`, color = Color3.fromRGB(255, 120, 90), seconds = 8 })
	EnemyService.spawnCustom(def, at + Vector3.new(0, 8, 0), {
		parent = stage,
		leash = 160,
		onDeath = function(_model, players)
			-- Shared rewards: everyone who helped, plus a chance at a fruit.
			rewardAll(players, 2000, 5)
			for _, p in players do
				local data = DataService.get(p)
				if data and rng:NextNumber() < EndgameConfig.WorldBossFruitChance and #data.fruit.stored < data.storageSlots then
					local pool = FruitConfig.Pools.Legendary
					table.insert(data.fruit.stored, { id = pool[rng:NextInteger(1, #pool)], rarity = "Legendary", foundAt = os.time(), boundUntil = os.time() + 86400 })
					AnnounceService.toAll({ text = `{p.DisplayName} found a Legendary fruit in {info.name}'s hoard!`, seconds = 6 })
				end
			end
			task.delay(20, function()
				stage:Destroy()
			end)
		end,
	})
end

----------------------------------------------------------------------------
-- ocean events

local function spawnGroup(name: string, at: Vector3, count: number, element: string, levelOffset: number, parent: Instance, onCleared: ({ Player }) -> ())
	local low, high = seaLevelBand()
	local level = math.floor((low + high) / 2) + levelOffset
	local alive = count
	local everyone: { [Player]: boolean } = {}
	for i = 1, count do
		local a = i / count * math.pi * 2
		local def: Enemies.Enemy = {
			id = `event_{name}`,
			name = name,
			level = level,
			health = 1,
			color = Abilities.ElementColors[element] or Color3.new(1, 1, 1),
			scale = 1.1,
			speed = 15,
			aggro = 60,
			basic = { id = "event_hit", name = "Hit", kind = "Strike", element = element, unlock = 1, damage = 7, cooldown = 1.6, energy = 0, range = 8, radius = 6 } :: any,
			respawn = 0,
		}
		EnemyService.spawnCustom(def, at + Vector3.new(math.cos(a) * 14, 8, math.sin(a) * 14), {
			parent = parent,
			leash = 80,
			onDeath = function(_m, players)
				for _, p in players do
					everyone[p] = true
				end
				alive -= 1
				if alive <= 0 then
					local list = {}
					for p in everyone do
						table.insert(list, p)
					end
					onCleared(list)
				end
			end,
		})
	end
end

local OCEAN_EVENTS: { [string]: () -> () } = {
	ghost_fleet = function()
		local at = openSea()
		local stage = platform("Ghost Fleet", at, 50)
		AnnounceService.toAll({ text = `The Ghost Fleet sails to the {bearing(at - middle())}...`, color = Color3.fromRGB(150, 230, 200), seconds = 6 })
		spawnGroup("Ghost Sailor", at, 8, "shadow", 0, stage, function(players)
			rewardAll(players, 800, 3)
			stage:Destroy()
		end)
	end,
	whirlpool = function()
		local at = openSea()
		local model = Instance.new("Model")
		model.Name = "Treasure Whirlpool"
		local ring = Instance.new("Part")
		ring.Anchored = true
		ring.CanCollide = false
		ring.Shape = Enum.PartType.Cylinder
		ring.Size = Vector3.new(1, 140, 140)
		ring.CFrame = CFrame.new(at + Vector3.new(0, 0.5, 0)) * CFrame.Angles(0, 0, math.pi / 2)
		ring.Material = Enum.Material.Neon
		ring.Color = Color3.fromRGB(80, 200, 230)
		ring.Transparency = 0.6
		ring.Parent = model
		for i = 1, 6 do
			local a = i / 6 * math.pi * 2
			local crate = Instance.new("Part")
			crate.Anchored = true
			crate.Size = Vector3.new(3, 3, 3)
			crate.Color = Color3.fromRGB(160, 110, 60)
			crate.Position = at + Vector3.new(math.cos(a) * 40, 2, math.sin(a) * 40)
			crate.Parent = model
			CollectionService:AddTag(crate, "Treasure")
			local prompt = Instance.new("ProximityPrompt")
			prompt.ActionText = "Haul up"
			prompt.ObjectText = "Whirlpool treasure"
			prompt.MaxActivationDistance = 16
			prompt.RequiresLineOfSight = false
			prompt.Parent = crate
			prompt.Triggered:Connect(function(p)
				if crate.Parent then
					crate:Destroy()
					rewardAll({ p }, 600, 2)
				end
			end)
		end
		model.Parent = workspace
		-- The whirlpool pulls ships in.
		local stop = false
		task.spawn(function()
			while not stop do
				task.wait(0.5)
				local ships = workspace:FindFirstChild("Ships")
				for _, ship in if ships then ships:GetChildren() else {} do
					if ship:IsA("Model") and (ship:GetPivot().Position - at).Magnitude < 160 then
						ship:SetAttribute("PullTo", at)
						ship:SetAttribute("PullUntil", workspace:GetServerTimeNow() + 1)
					end
				end
			end
		end)
		AnnounceService.toAll({ text = `A whirlpool full of treasure churns to the {bearing(at - middle())}!`, color = Color3.fromRGB(120, 220, 255), seconds = 6 })
		task.delay(600, function()
			stop = true
			model:Destroy()
		end)
	end,
	convoy = function()
		local at = openSea()
		local stage = platform("Merchant Convoy", at, 45)
		AnnounceService.toAll({ text = `A Gilded Compact convoy is under attack to the {bearing(at - middle())}!`, seconds = 6 })
		spawnGroup("Convoy Raider", at, 6, "physical", 2, stage, function(players)
			rewardAll(players, 1200, 1)
			AnnounceService.toPlayers(players, { text = "The convoy pays its rescuers.", seconds = 3 })
			stage:Destroy()
		end)
	end,
	meteor_rain = function()
		AnnounceService.toAll({ text = "Meteor Rain! Relic shards are falling across the sea.", color = Color3.fromRGB(255, 180, 90), seconds = 6 })
		for _ = 1, 14 do
			task.wait(rng:NextNumber(2, 6))
			local specs = Islands.forCurrentSea()
			local spec = specs[rng:NextInteger(1, #specs)]
			local a = rng:NextNumber(0, math.pi * 2)
			local at = spec.center + Vector3.new(math.cos(a), 0, math.sin(a)) * spec.radius * rng:NextNumber(0.3, 0.9) + Vector3.new(0, 6, 0)
			FxService.play("fire_Explosion", { from = at, radius = 10 })
			local shard = Instance.new("Part")
			shard.Anchored = true
			shard.Size = Vector3.new(1.5, 2.5, 1.5)
			shard.Material = Enum.Material.Neon
			shard.Color = Color3.fromRGB(255, 200, 120)
			shard.Position = at
			shard.Parent = workspace
			local prompt = Instance.new("ProximityPrompt")
			prompt.ActionText = "Collect"
			prompt.ObjectText = "Meteor shard"
			prompt.RequiresLineOfSight = false
			prompt.Parent = shard
			prompt.Triggered:Connect(function(p)
				if shard.Parent then
					shard:Destroy()
					rewardAll({ p }, 100, 3)
				end
			end)
			task.delay(300, function()
				if shard.Parent then
					shard:Destroy()
				end
			end)
		end
	end,
	krakens_wake = function()
		local at = openSea()
		local stage = platform("Kraken's Wake", at, 40)
		local _, top = seaLevelBand()
		AnnounceService.toAll({ text = `The Kraken stirs to the {bearing(at - middle())}!`, color = Color3.fromRGB(150, 90, 200), seconds = 6 })
		local def: Enemies.Enemy = {
			id = "event_kraken",
			name = "The Kraken",
			level = top,
			health = 25,
			color = Color3.fromRGB(130, 70, 160),
			scale = 4.5,
			speed = 10,
			aggro = 100,
			basic = { id = "kraken_lash", name = "Lash", kind = "Strike", element = "water", unlock = 1, damage = 12, cooldown = 2, energy = 0, range = 20, radius = 14 } :: any,
			abilities = { { id = "kraken_ink", name = "Ink", kind = "Zone", element = "shadow", unlock = 1, damage = 3, cooldown = 12, energy = 0, range = 60, radius = 20, duration = 4, tick = 0.5, effects = { blind = 1 } } :: any },
			boss = true,
			respawn = 0,
		}
		EnemyService.spawnCustom(def, at + Vector3.new(0, 8, 0), {
			parent = stage,
			leash = 120,
			onDeath = function(_m, players)
				rewardAll(players, 1500, 4)
				task.delay(10, function()
					stage:Destroy()
				end)
			end,
		})
	end,
}

function WorldEventsService.oceanEvent(id: string?)
	local list = {}
	for _, e in EndgameConfig.OceanEvents do
		-- The Ghost Fleet only sails at night.
		if e ~= "ghost_fleet" or game:GetService("Lighting").ClockTime < 6 or game:GetService("Lighting").ClockTime >= 18 then
			table.insert(list, e)
		end
	end
	local pick = id or list[rng:NextInteger(1, #list)]
	local fn = OCEAN_EVENTS[pick]
	if fn then
		task.spawn(fn)
	end
end

----------------------------------------------------------------------------
-- crew invasions

local invadedThisWindow: { [string]: boolean } = {}

local function invade(towerId: string, crewId: string)
	local towers = CollectionService:GetTagged("BeaconTower")
	local tower: Model? = nil
	for _, t in towers do
		if t:GetAttribute("TowerId") == towerId and t:IsA("Model") then
			tower = t
		end
	end
	if not tower then
		return
	end
	local crew = CrewService.get(crewId)
	local armada = EndgameConfig.Armadas[rng:NextInteger(1, #EndgameConfig.Armadas)]
	local at = (tower.PrimaryPart :: BasePart).Position + Vector3.new(30, 0, 30)
	local folder = Instance.new("Folder")
	folder.Name = `Invasion {towerId}`
	folder.Parent = workspace
	for _, p in Players:GetPlayers() do
		if p:GetAttribute("CrewId") == crewId then
			AnnounceService.toPlayer(p, { text = `The {armada} lands at your tower on {tower:GetAttribute("Island")}! Hold for 3 waves.`, color = Color3.fromRGB(255, 120, 100), seconds = 8 })
		end
	end
	local held = true
	for wave = 1, 3 do
		local cleared = false
		spawnGroup(`{armada} raider`, at, 4 + wave * 2, if armada == "Hollow Fleet" then "shadow" else "fire", wave * 3, folder, function()
			cleared = true
		end)
		local deadline = os.clock() + 240
		while not cleared and os.clock() < deadline do
			task.wait(1)
		end
		if not cleared then
			held = false
			break
		end
	end
	EnemyService.despawnAll(folder)
	folder:Destroy()
	if held then
		CrewService.mutate(crewId, function(c)
			c.xp += 1500
			c.tokens += 15
			c.trophies[`defence_{os.date("!%Y%m%d")}`] = true
			return true
		end)
		AnnounceService.toAll({ text = `{if crew then crew.name else "A crew"} held off the {armada}!`, seconds = 6 })
	else
		CrewService.mutate(crewId, function(c)
			local record = c :: any
			record.incomeBlockedUntil = os.time() + 86400
			return true
		end)
		AnnounceService.toAll({ text = `The {armada} overran a tower: its crew loses income for 24 hours.`, seconds = 6 })
	end
end

local function checkInvasions()
	local t = os.date("!*t") :: any
	local due = table.find(EndgameConfig.InvasionDays, t.wday) ~= nil and t.hour == EndgameConfig.InvasionHour
	if workspace:GetAttribute("ForceInvasion") == true then
		due = true
		workspace:SetAttribute("ForceInvasion", false)
	end
	if not due then
		return
	end
	local window = os.date("!%Y%m%d") :: string
	for _, model in CollectionService:GetTagged("BeaconTower") do
		local towerId = model:GetAttribute("TowerId")
		local crewId = type(towerId) == "string" and TerritoryService.ownerOf(towerId)
		local key = `{window}:{towerId}`
		if crewId and not invadedThisWindow[key] then
			local crew = CrewService.get(crewId)
			local members = 0
			for _ in if crew then crew.members else {} do
				members += 1
			end
			local online = 0
			for _, p in Players:GetPlayers() do
				if p:GetAttribute("CrewId") == crewId then
					online += 1
				end
			end
			if members >= EndgameConfig.InvasionMinCrew and online > 0 then
				invadedThisWindow[key] = true
				task.spawn(invade, towerId :: string, crewId)
			end
		end
	end
end

----------------------------------------------------------------------------
-- eclipse riddle hunt

local hunt: { clues: { BasePart }, progress: { [Player]: number }, done: boolean }? = nil

local function startHunt()
	local spots = {}
	for _, spot in CollectionService:GetTagged("HiddenSpot") do
		if spot:IsA("BasePart") and spot:IsDescendantOf(workspace) then
			table.insert(spots, spot)
		end
	end
	if #spots < 3 then
		return
	end
	local clues = {}
	for _ = 1, 3 do
		table.insert(clues, table.remove(spots, rng:NextInteger(1, #spots)) :: BasePart)
	end
	hunt = { clues = clues, progress = {}, done = false }
	local first = clues[1]
	AnnounceService.toAll({
		text = `Eclipse riddle: "Where the {first:GetAttribute("Island")} keeps its secret, {first:GetAttribute("SpotName")} remembers the moon."`,
		color = Color3.fromRGB(200, 180, 255),
		seconds = 10,
	})
	for i, clue in clues do
		clue.Touched:Connect(function(hit)
			local p = Players:GetPlayerFromCharacter(hit.Parent)
			local h = hunt
			if not p or not h or h.done or h.clues ~= clues then
				return
			end
			local at = h.progress[p] or 0
			if at ~= i - 1 then
				return
			end
			h.progress[p] = i
			local nextClue = clues[i + 1]
			if nextClue then
				AnnounceService.toPlayer(p, {
					text = `Next riddle: "On {nextClue:GetAttribute("Island")}, seek the {nextClue:GetAttribute("SpotName")}."`,
					color = Color3.fromRGB(200, 180, 255),
					seconds = 8,
				})
			else
				h.done = true
				local data = DataService.get(p)
				if data then
					local pool = FruitConfig.Pools.Mythical
					local fruitId = pool[rng:NextInteger(1, #pool)]
					table.insert(data.fruit.stored, { id = fruitId, rarity = "Mythical", foundAt = os.time(), boundUntil = os.time() + 86400 })
					FruitSpawnService.refreshInventory(p)
					EndgameService.codexAdd(p, "fruits", fruitId)
				end
				AnnounceService.crossServer({ text = `{p.DisplayName} solved the eclipse riddles and claimed a Mythical Relic Fruit!`, color = Color3.fromRGB(255, 80, 200), seconds = 10 })
			end
		end)
	end
end

----------------------------------------------------------------------------
-- seasonal event: town decorations and the themed boss

local function season()
	local themes = EndgameConfig.SeasonThemes
	local theme = themes[(Store.season() % #themes) + 1]
	workspace:SetAttribute("SeasonTheme", theme.name)
	for _, board in CollectionService:GetTagged("CrewBoard") do
		if board:IsA("BasePart") then
			for i = 1, 4 do
				local lantern = Instance.new("Part")
				lantern.Anchored = true
				lantern.CanCollide = false
				lantern.Size = Vector3.new(1.2, 1.6, 1.2)
				lantern.Material = Enum.Material.Neon
				lantern.Color = theme.color
				lantern.Position = board.Position + Vector3.new((i - 2.5) * 3, 5, 0)
				lantern.Parent = board.Parent
			end
		end
	end
	return theme
end

----------------------------------------------------------------------------

function WorldEventsService.init() end

function WorldEventsService.start()
	local theme = season()

	-- World bosses.
	task.spawn(function()
		while true do
			task.wait(if studio then rng:NextNumber(360, 480) else rng:NextNumber(EndgameConfig.WorldBossInterval.min, EndgameConfig.WorldBossInterval.max))
			if FeatureFlags.get("worldBosses") then
				pcall(WorldEventsService.spawnWorldBoss)
			end
		end
	end)
	-- Ocean events.
	task.spawn(function()
		while true do
			task.wait(if studio then rng:NextNumber(150, 240) else rng:NextNumber(EndgameConfig.OceanEventInterval.min, EndgameConfig.OceanEventInterval.max))
			if FeatureFlags.get("oceanEvents") then
				pcall(WorldEventsService.oceanEvent, nil)
			end
		end
	end)
	-- The season's themed boss shows up as a world boss each day at 20:00 UTC.
	task.spawn(function()
		local lastDay = ""
		while true do
			task.wait(60)
			local t = os.date("!*t") :: any
			local day = os.date("!%Y%m%d") :: string
			if t.hour == 20 and day ~= lastDay then
				lastDay = day
				AnnounceService.toAll({ text = `{theme.name}: {theme.boss} has arrived!`, color = theme.color, seconds = 8 })
				pcall(WorldEventsService.spawnWorldBoss)
			end
			checkInvasions()
		end
	end)
	-- Eclipse hunts.
	workspace:GetAttributeChangedSignal("Weather"):Connect(function()
		if workspace:GetAttribute("Weather") == "Eclipse" then
			task.delay(5, startHunt)
		else
			hunt = nil
		end
	end)
end

return WorldEventsService
