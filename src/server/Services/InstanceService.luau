--!strict
--[[
	Instanced content (design doc, section 9), run on floating arenas high above the sea:

	  Legendary raids      Eye of the Fracture (Fallen Sky-Engine), Sunken Throne (King Oruun
	                       Unbound) and the Hollowmoon Crypt. 6–10 players, weekly lockout, 3–4
	                       phase bosses with mechanics:
	                         adds    waves of minions while the boss fights
	                         pylons  the boss is shielded until three elemental pylons break,
	                                 each only to its own element (bring the right fruits)
	                         bridge  the fight is on a bridge that collapses behind you
	                         enrage  after 3 minutes the boss hits harder and calls help
	                       Loot: a raid Relic Gear piece, Awakening essence and a raid title.
	  Endless Depths       a 50-floor climb, 3 attempts a day, random modifiers each run,
	                       a weekly ranking of the deepest floor reached.
	  Shipwreck Labyrinth  a 5x5 maze of rooms rebuilt every run: fights, treasure and traps,
	                       with the exit guarded.

	Raid portals stand on the three Fracture islands; dungeon entrances on Wrecker's Graveyard
	(Labyrinth) and the Sunken Throne (Depths). Parties are the players standing at the portal.
	If the Raid place is published, raids run in reserved servers of it; otherwise here.
]]

local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local TeleportService = game:GetService("TeleportService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local EndgameConfig = require(Shared.Config.EndgameConfig)
local Enemies = require(Shared.Config.Enemies)
local Abilities = require(Shared.Config.Abilities)
local Places = require(Shared.Config.Places)

local Store = require(script.Parent.Parent.Util.Store)
local Arena = require(script.Parent.Parent.World.Arena)
local DataService = require(script.Parent.DataService)
local ProgressionService = require(script.Parent.ProgressionService)
local EnemyService = require(script.Parent.EnemyService)
local AnnounceService = require(script.Parent.AnnounceService)
local CombatService = require(script.Parent.CombatService)
local WeatherService = require(script.Parent.WeatherService)

local InstanceService = {}

local remote: RemoteEvent
local allow = Net.rateLimiter(2, 4)
local busy: { [Player]: boolean } = {}
local rng = Random.new()

local function week(): string
	return tostring(math.floor((os.time() - 4 * 86400) / (7 * 86400)))
end

local function today(): string
	return os.date("!%Y%m%d") :: string
end

local function hud(players: { Player }, text: string)
	for _, p in players do
		remote:FireClient(p, "Hud", { text = text })
	end
end

local function alive(p: Player): boolean
	local h = p.Character and p.Character:FindFirstChildOfClass("Humanoid")
	return h ~= nil and h.Health > 0
end

local function standing(players: { Player }, minY: number): { Player }
	local list = {}
	for _, p in players do
		local root = p.Character and p.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if p.Parent == Players and alive(p) and root and root.Position.Y > minY then
			table.insert(list, p)
		end
	end
	return list
end

local function npc(name: string, level: number, element: string, health: number, scale: number, isBoss: boolean): Enemies.Enemy
	local def: Enemies.Enemy = {
		id = `inst_{string.lower((string.gsub(name, "%W", "")))}`,
		name = name,
		level = level,
		health = health,
		color = Abilities.ElementColors[element] or Color3.new(1, 1, 1),
		scale = scale,
		speed = 15,
		aggro = 200,
		basic = { id = "inst_hit", name = "Hit", kind = "Strike", element = element, unlock = 1, damage = if isBoss then 11 else 7, cooldown = 1.6, energy = 0, range = 9, radius = 7 } :: any,
		abilities = if isBoss
			then {
				{ id = "inst_nova", name = "Nova", kind = "Nova", element = element, unlock = 1, damage = 14, cooldown = 9, energy = 0, radius = 18, effects = { knockback = 50 } } :: any,
				{ id = "inst_beam", name = "Beam", kind = "Beam", element = element, unlock = 1, damage = 12, cooldown = 7, energy = 0, range = 90, width = 4 } :: any,
				{ id = "inst_zone", name = "Zone", kind = "Zone", element = element, unlock = 1, damage = 4, cooldown = 13, energy = 0, range = 70, radius = 14, duration = 3, tick = 0.5 } :: any,
			}
			else nil,
		boss = isBoss,
		respawn = 0,
	}
	return def
end

local function sendHome(players: { Player }, homes: { [Player]: CFrame })
	for _, p in players do
		busy[p] = nil
		if p.Parent == Players then
			if not alive(p) then
				p:LoadCharacter()
			elseif homes[p] and p.Character then
				p:SetAttribute("ServerMovedAt", os.clock()) -- not a cheat (SecurityService)
				p.Character:PivotTo(homes[p])
			end
			remote:FireClient(p, "Hud", { text = "" })
		end
	end
end

----------------------------------------------------------------------------
-- raids

local function runPhase(phase: EndgameConfig.Phase, arena: Arena.Built, party: { Player }, parent: Instance): boolean
	local level = EndgameConfig.RaidLevel
	local center = arena.center
	local bossAt = center + Vector3.new(0, 6, 0)
	local segments: { BasePart } = {}
	local floorY = center.Y - 40

	if phase.mechanic == "bridge" then
		-- Move the party to a bridge start; the boss waits at the far end.
		local from = center + Vector3.new(-arena.radius, 0, 0)
		local to = center + Vector3.new(arena.radius * 2.5, 0, 0)
		segments = Arena.bridge(parent, from, to, 16)
		bossAt = to + Vector3.new(0, 6, 0)
		for i, p in party do
			if p.Character then
				p:SetAttribute("ServerMovedAt", os.clock()) -- not a cheat (SecurityService)
				p.Character:PivotTo(CFrame.new(from + Vector3.new(0, 6, (i - #party / 2) * 3)))
			end
		end
	end

	local health = phase.health * (0.4 + 0.25 * #party)
	local done = false
	local boss = EnemyService.spawnCustom(npc(phase.name, level, phase.element, health, 4, true), bossAt, {
		parent = parent,
		leash = 400,
		onDeath = function()
			done = true
		end,
	})
	if not boss then
		return false
	end

	-- Elemental pylons: the boss is shielded until all three break.
	if phase.mechanic == "pylons" then
		boss:SetAttribute("Shielded", true)
		local elements = {}
		for _, p in party do
			table.insert(elements, CombatService.elementOf(p))
		end
		local left = 3
		for i = 1, 3 do
			local element = elements[rng:NextInteger(1, math.max(1, #elements))] or "physical"
			local a = i / 3 * math.pi * 2
			local pylon = EnemyService.spawnCustom(npc(`{element} pylon`, level, element, 3, 1.8, false), center + Vector3.new(math.cos(a) * arena.radius * 0.7, 6, math.sin(a) * arena.radius * 0.7), {
				parent = parent,
				leash = 1,
				onDeath = function()
					left -= 1
					if left <= 0 and boss.Parent then
						boss:SetAttribute("Shielded", false)
						hud(party, `{phase.name}'s shield shatters!`)
					end
				end,
			})
			if pylon then
				pylon:SetAttribute("RequiresElement", element)
				local h = pylon:FindFirstChildOfClass("Humanoid")
				if h then
					h.WalkSpeed = 0
					h:SetAttribute("BaseWalkSpeed", 0)
					h.DisplayName = `Pylon: break with {element}`
				end
			end
		end
		hud(party, "The boss is shielded: break the three pylons, each with its own element!")
	end

	local started = os.clock()
	local nextAdds = started + 15
	local nextCollapse = started + 8
	local collapseIndex = 0
	while not done do
		task.wait(1)
		if #standing(party, floorY) == 0 then
			return false -- the party wiped
		end
		local now = os.clock()
		if (phase.mechanic == "adds" or (phase.mechanic == "enrage" and now - started > 180)) and now >= nextAdds then
			nextAdds = now + 20
			for i = 1, 3 do
				EnemyService.spawnCustom(npc("Raid add", level - 10, phase.element, 0.6, 1.1, false), bossAt + Vector3.new(i * 6 - 12, 0, 8), { parent = parent, leash = 200 })
			end
		end
		if phase.mechanic == "enrage" and now - started > 180 and not boss:GetAttribute("Enraged") then
			boss:SetAttribute("Enraged", true)
			hud(party, `{phase.name} is enraged!`)
		end
		if phase.mechanic == "bridge" and now >= nextCollapse and collapseIndex < #segments - 2 then
			nextCollapse = now + 6
			collapseIndex += 1
			Arena.collapse(segments[collapseIndex])
		end
		if now - started > 600 then
			return false -- 10-minute phase limit
		end
	end
	return true
end

local function rewardRaid(raidId: string, party: { Player })
	local raid = EndgameConfig.Raids[raidId]
	for _, p in party do
		local data = DataService.get(p)
		if data then
			local slot = EndgameConfig.GearSlots[rng:NextInteger(1, #EndgameConfig.GearSlots)]
			local item = `gear_{raid.gear}_{slot}`
			data.items[item] = (data.items[item] or 0) + 1
			data.items.awakening_essence = (data.items.awakening_essence or 0) + 3
			data.titles[`Conqueror: {raid.name}`] = true
			data.raidLockouts[raidId] = week()
			ProgressionService.addGold(p, 10000)
			AnnounceService.toPlayer(p, { text = `Raid cleared! {(string.gsub(item, "_", " "))} and Awakening essence.`, color = Color3.fromRGB(255, 220, 110), seconds = 6 })
		end
	end
end

function InstanceService.runRaid(raidId: string, party: { Player })
	local raid = EndgameConfig.Raids[raidId]
	if not raid then
		return
	end
	local homes: { [Player]: CFrame } = {}
	for _, p in party do
		busy[p] = true
		local root = p.Character and p.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if root then
			homes[p] = root.CFrame
		end
	end
	local arena = Arena.build(raid.name, Arena.nextCenter(1500), 80, Abilities.ElementColors[raid.phases[1].element])
	local folder = Instance.new("Folder")
	folder.Name = "RaidEnemies"
	folder.Parent = arena.model
	AnnounceService.toPlayers(party, { text = raid.name, color = Color3.fromRGB(255, 200, 120), seconds = 5 })

	local cleared = true
	for i, phase in raid.phases do
		for k, p in party do
			if p.Parent == Players then
				if not alive(p) then
					p:LoadCharacter()
					task.wait(0.5)
				end
				if p.Character then
					p:SetAttribute("ServerMovedAt", os.clock()) -- not a cheat (SecurityService)
					p.Character:PivotTo(CFrame.new(Arena.spawnPoint(arena, k, #party)))
				end
			end
		end
		hud(party, `Phase {i}/{#raid.phases}: {phase.name}`)
		task.wait(4)
		if not runPhase(phase, arena, party, folder) then
			cleared = false
			break
		end
		EnemyService.despawnAll(folder)
	end
	EnemyService.despawnAll(arena.model)
	if cleared then
		rewardRaid(raidId, party)
		AnnounceService.crossServer({ text = `A party has cleared {raid.name}!`, color = Color3.fromRGB(255, 220, 110), seconds = 6 })
	else
		AnnounceService.toPlayers(party, { text = "The raid has beaten you this time.", seconds = 5 })
	end
	task.wait(5)
	arena.model:Destroy()
	sendHome(party, homes)
end

----------------------------------------------------------------------------
-- Endless Depths

function InstanceService.runDepths(party: { Player })
	local homes: { [Player]: CFrame } = {}
	local level = 0
	for _, p in party do
		busy[p] = true
		level += ProgressionService.level(p)
		local root = p.Character and p.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if root then
			homes[p] = root.CFrame
		end
	end
	level = math.floor(level / #party)
	local mods = {}
	local pool = table.clone(EndgameConfig.DepthsModifiers)
	for _ = 1, 2 do
		table.insert(mods, table.remove(pool, rng:NextInteger(1, #pool)))
	end
	local names = {}
	for _, m in mods do
		table.insert(names, m.name)
	end
	AnnounceService.toPlayers(party, { text = `Endless Depths. Modifiers: {table.concat(names, ", ")}`, seconds = 6 })
	local has = function(id: string): boolean
		for _, m in mods do
			if m.id == id then
				return true
			end
		end
		return false
	end

	local arena = Arena.build("Endless Depths", Arena.nextCenter(1800), 55, Color3.fromRGB(60, 120, 160))
	local reached = 0
	for floor = 1, EndgameConfig.DepthsFloors do
		for k, p in party do
			if p.Parent == Players then
				if not alive(p) then
					break
				end
				if p.Character then
					p:SetAttribute("ServerMovedAt", os.clock()) -- not a cheat (SecurityService)
					p.Character:PivotTo(CFrame.new(Arena.spawnPoint(arena, k, #party)))
				end
			end
		end
		hud(party, `Floor {floor}/{EndgameConfig.DepthsFloors}`)
		local count = 3 + math.floor(floor / 5)
		local health = 0.6 + floor * 0.04
		if has("swarm") then
			count *= 2
			health /= 2
		end
		local left = count
		local isBossFloor = floor % 10 == 0
		if isBossFloor then
			left = 1
			EnemyService.spawnCustom(npc(`Depth Warden {floor / 10}`, level + floor, "water", 6 + floor * 0.2, 3, true), arena.center + Vector3.new(0, 6, 0), {
				parent = arena.model,
				leash = 200,
				onDeath = function()
					left = 0
				end,
			})
		else
			for i = 1, count do
				local a = i / count * math.pi * 2
				local model = EnemyService.spawnCustom(npc("Drowned Thrall", level + floor, "water", health, 1, false), arena.center + Vector3.new(math.cos(a) * 30, 6, math.sin(a) * 30), {
					parent = arena.model,
					leash = 200,
					onDeath = function()
						left -= 1
					end,
				})
				if model and has("haste") then
					local h = model:FindFirstChildOfClass("Humanoid")
					if h then
						h:SetAttribute("BaseWalkSpeed", 20)
					end
				end
			end
		end
		local started = os.clock()
		while left > 0 do
			task.wait(1)
			if #standing(party, arena.center.Y - 40) == 0 or os.clock() - started > 240 then
				break
			end
			if has("burning") then
				for _, p in standing(party, arena.center.Y - 40) do
					local h = p.Character and p.Character:FindFirstChildOfClass("Humanoid")
					local root = h and h.RootPart
					if h and root and root.AssemblyLinearVelocity.Magnitude < 2 then
						h:TakeDamage(h.MaxHealth * 0.02) -- standing still burns
					end
				end
			end
		end
		if left > 0 then
			break
		end
		reached = floor
		EnemyService.despawnAll(arena.model)
		for _, p in party do
			ProgressionService.addGold(p, 50 * floor)
			if isBossFloor then
				local data = DataService.get(p)
				if data then
					local tier = if floor >= 40 then "stormwrought" else "tidecaller"
					local item = `gear_{tier}_{EndgameConfig.GearSlots[rng:NextInteger(1, 5)]}`
					data.items[item] = (data.items[item] or 0) + 1
					if floor == 50 then
						data.cosmetics.depths_conqueror = true
						data.titles["Bottom of the Depths"] = true
					end
				end
			end
		end
		task.wait(4)
	end
	EnemyService.despawnAll(arena.model)
	for _, p in party do
		local data = DataService.get(p)
		if data then
			data.depths.best = math.max(data.depths.best, reached)
			Store.setScore(`Depths_W{week()}`, tostring(p.UserId), reached)
		end
	end
	AnnounceService.toPlayers(party, { text = `Endless Depths: you reached floor {reached}.`, color = Color3.fromRGB(150, 210, 255), seconds = 6 })
	task.wait(3)
	arena.model:Destroy()
	sendHome(party, homes)
end

----------------------------------------------------------------------------
-- Shipwreck Labyrinth

function InstanceService.runLabyrinth(party: { Player })
	local homes: { [Player]: CFrame } = {}
	local level = 0
	for _, p in party do
		busy[p] = true
		level += ProgressionService.level(p)
		local root = p.Character and p.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if root then
			homes[p] = root.CFrame
		end
	end
	level = math.floor(level / #party)
	local n = EndgameConfig.LabyrinthSize
	local origin = Arena.nextCenter(2100)
	local model = Instance.new("Model")
	model.Name = "Shipwreck Labyrinth"
	model.Parent = workspace
	local spacing = 60
	local function roomPos(x: number, z: number): Vector3
		return origin + Vector3.new(x * spacing, 0, z * spacing)
	end
	-- A random spanning tree gives every run a different maze.
	local visited: { [string]: boolean } = {}
	local stack = { { 0, 0 } }
	visited["0,0"] = true
	while #stack > 0 do
		local cur = stack[#stack]
		local options = {}
		for _, d in { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } } do
			local nx, nz = cur[1] + d[1], cur[2] + d[2]
			if nx >= 0 and nz >= 0 and nx < n and nz < n and not visited[`{nx},{nz}`] then
				table.insert(options, { nx, nz })
			end
		end
		if #options == 0 then
			table.remove(stack)
		else
			local nxt = options[rng:NextInteger(1, #options)]
			visited[`{nxt[1]},{nxt[2]}`] = true
			Arena.bridge(model, roomPos(cur[1], cur[2]), roomPos(nxt[1], nxt[2]), 8)
			table.insert(stack, nxt)
		end
	end
	local exitDone = false
	for x = 0, n - 1 do
		for z = 0, n - 1 do
			local pos = roomPos(x, z)
			local floor = Instance.new("Part")
			floor.Anchored = true
			floor.Size = Vector3.new(30, 2, 30)
			floor.CFrame = CFrame.new(pos) * CFrame.Angles(0, rng:NextNumber(-0.2, 0.2), 0)
			floor.Material = Enum.Material.SmoothPlastic
			floor.Color = Color3.fromRGB(110, 86, 64)
			floor.Parent = model
			local isStart, isExit = x == 0 and z == 0, x == n - 1 and z == n - 1
			if isExit then
				EnemyService.spawnCustom(npc("Wreck Lord", level + 5, "shadow", 8, 2.6, true), pos + Vector3.new(0, 5, 0), {
					parent = model,
					leash = 40,
					onDeath = function()
						exitDone = true
					end,
				})
			elseif not isStart then
				local roll = rng:NextNumber()
				if roll < 0.45 then
					for i = 1, 3 do
						EnemyService.spawnCustom(npc("Wreck Ghoul", level, "shadow", 0.7, 1, false), pos + Vector3.new(i * 4 - 8, 5, 0), { parent = model, leash = 30 })
					end
				elseif roll < 0.7 then
					local chest = Instance.new("Part")
					chest.Anchored = true
					chest.Size = Vector3.new(3, 2.4, 2.4)
					chest.Color = Color3.fromRGB(170, 120, 60)
					chest.Position = pos + Vector3.new(0, 2.2, 0)
					chest.Parent = model
					local prompt = Instance.new("ProximityPrompt")
					prompt.ActionText = "Open"
					prompt.ObjectText = "Wreck chest"
					prompt.RequiresLineOfSight = false
					prompt.Parent = chest
					prompt.Triggered:Connect(function(p)
						if chest.Parent then
							chest:Destroy()
							ProgressionService.addGold(p, 300 + level * 10)
						end
					end)
				elseif roll < 0.85 then
					-- A trap: the floor here burns.
					local trap = Instance.new("Part")
					trap.Anchored = true
					trap.CanCollide = false
					trap.Size = Vector3.new(26, 0.4, 26)
					trap.Position = pos + Vector3.new(0, 1.2, 0)
					trap.Material = Enum.Material.Neon
					trap.Color = Color3.fromRGB(255, 110, 50)
					trap.Transparency = 0.5
					trap.Parent = model
					trap.Touched:Connect(function(hit)
						local h = hit.Parent and hit.Parent:FindFirstChildOfClass("Humanoid")
						if h and Players:GetPlayerFromCharacter(hit.Parent) then
							h:TakeDamage(h.MaxHealth * 0.01)
						end
					end)
				end
			end
		end
	end
	for k, p in party do
		if p.Character then
			p:SetAttribute("ServerMovedAt", os.clock()) -- not a cheat (SecurityService)
			p.Character:PivotTo(CFrame.new(roomPos(0, 0) + Vector3.new(k * 3, 5, 0)))
		end
	end
	hud(party, "Find the exit (far corner) and defeat the Wreck Lord.")
	local started = os.clock()
	while not exitDone and os.clock() - started < 900 do
		task.wait(1)
		if #standing(party, origin.Y - 40) == 0 then
			break
		end
	end
	if exitDone then
		for _, p in party do
			ProgressionService.addGold(p, 2000 + level * 20)
			local data = DataService.get(p)
			if data then
				data.relicShards += 5
			end
		end
		AnnounceService.toPlayers(party, { text = "The Labyrinth is beaten!", color = Color3.fromRGB(255, 220, 110), seconds = 5 })
	end
	EnemyService.despawnAll(model)
	model:Destroy()
	sendHome(party, homes)
end

----------------------------------------------------------------------------
-- portals and parties

local function partyAt(part: BasePart, radius: number): { Player }
	local list = {}
	for _, p in Players:GetPlayers() do
		local root = p.Character and p.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if root and alive(p) and not busy[p] and (root.Position - part.Position).Magnitude <= radius then
			table.insert(list, p)
		end
	end
	return list
end

local function portal(island: Instance, kind: string, label: string, color: Color3)
	if island:FindFirstChild(`Portal_{kind}`) then
		return
	end
	local pivot = (island :: Model):GetPivot().Position
	local part = Instance.new("Part")
	part.Name = `Portal_{kind}`
	part.Anchored = true
	part.CanCollide = false
	part.Size = Vector3.new(10, 14, 1)
	part.Material = Enum.Material.Neon
	part.Color = color
	part.Transparency = 0.4
	part.CFrame = CFrame.new(pivot + Vector3.new(25, 12, -25))
	part.Parent = island
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Enter with party"
	prompt.ObjectText = label
	prompt.HoldDuration = 1.5
	prompt.MaxActivationDistance = 14
	prompt.RequiresLineOfSight = false
	prompt.Parent = part
	prompt.Triggered:Connect(function(leader)
		if busy[leader] then
			return
		end
		local party = partyAt(part, 30)
		if kind == "depths" then
			local data = DataService.get(leader)
			if data then
				if data.depths.day ~= today() then
					data.depths.day, data.depths.attempts = today(), 0
				end
				if data.depths.attempts >= EndgameConfig.DepthsDailyAttempts then
					AnnounceService.toPlayer(leader, { text = "No Endless Depths attempts left today.", seconds = 3 })
					return
				end
				data.depths.attempts += 1
			end
			while #party > 4 do
				table.remove(party)
			end
			task.spawn(InstanceService.runDepths, party)
		elseif kind == "labyrinth" then
			while #party > 4 do
				table.remove(party)
			end
			task.spawn(InstanceService.runLabyrinth, party)
		else
			-- Raids: level 200+, not locked out this week.
			local eligible = {}
			for _, p in party do
				local data = DataService.get(p)
				if data and data.level >= EndgameConfig.RaidMinLevel and data.raidLockouts[kind] ~= week() then
					table.insert(eligible, p)
				end
			end
			if #eligible < EndgameConfig.RaidSize.min then
				AnnounceService.toPlayer(leader, { text = `Raids need level {EndgameConfig.RaidMinLevel}+ and no lockout this week.`, seconds = 4 })
				return
			end
			while #eligible > EndgameConfig.RaidSize.max do
				table.remove(eligible)
			end
			if Places.Ids.Raid ~= 0 then
				local ok, code = pcall(TeleportService.ReserveServer, TeleportService, Places.Ids.Raid)
				if ok then
					local options = Instance.new("TeleportOptions")
					options.ReservedServerAccessCode = code
					local roster = {}
					for _, p in eligible do
						table.insert(roster, p.UserId)
					end
					options:SetTeleportData({ raid = kind, roster = roster, id = HttpService:GenerateGUID(false) })
					pcall(TeleportService.TeleportAsync, TeleportService, Places.Ids.Raid, eligible, options)
					return
				end
			end
			task.spawn(InstanceService.runRaid, kind, eligible)
		end
	end)
end

local function placePortals()
	local islands = workspace:FindFirstChild("Islands")
	if not islands then
		return
	end
	for raidId, raid in EndgameConfig.Raids do
		local island = islands:FindFirstChild(raid.island)
		if island then
			portal(island, raidId, raid.name, Color3.fromRGB(255, 170, 90))
		end
	end
	local throne = islands:FindFirstChild("Sunken Throne of Oruun")
	if throne then
		portal(throne, "depths", "Endless Depths", Color3.fromRGB(80, 160, 220))
	end
	local wreck = islands:FindFirstChild("Wrecker's Graveyard")
	if wreck then
		portal(wreck, "labyrinth", "Shipwreck Labyrinth", Color3.fromRGB(150, 230, 200))
	end
end

function InstanceService.init()
	remote = Net.get("Instance")
end

function InstanceService.start()
	placePortals()
	WeatherService.IslandToggled:Connect(function(_island: Model, visible: boolean)
		if visible then
			placePortals()
		end
	end)
	Players.PlayerRemoving:Connect(function(p)
		busy[p] = nil
	end)

	-- In a reserved Raid server: run the raid for whoever arrives.
	if Places.role() == "Raid" then
		local started = false
		local function arrive(p: Player)
			local join = p:GetJoinData()
			local td = join and join.TeleportData
			if started or type(td) ~= "table" or type(td.raid) ~= "string" then
				return
			end
			task.delay(15, function()
				if started then
					return
				end
				started = true
				InstanceService.runRaid(td.raid, Players:GetPlayers())
			end)
		end
		Players.PlayerAdded:Connect(arrive)
		for _, p in Players:GetPlayers() do
			arrive(p)
		end
	end
end

return InstanceService
