--!strict
--[[
	Crucible matches (design doc, section 8). Runs in a reserved CrucibleMatch server, or
	inside the hub itself when the match place isn't published (local test matches).

	  Duel Pit / Crew Clash  best of 3 rounds; a round ends when a side is wiped out
	  Faction War            3 capture points; 1 point a second per point held; first to 1000
	  Maelstrom              free-for-all inside a shrinking storm ring, with relic power-ups
	  Naval Skirmish         every player sails a Sloop at equal stats; last side afloat wins
	  Tournament             single-elimination duels, one after another, with spectators

	Ranked matches set everyone to level 250 with equal gear (workspace.NormalizedStats).
	Results update Glicko-2 ratings, Crucible Marks, the Crew Ladder (Crew Clash) and the
	per-fruit win rates the team reviews between seasons.
]]

local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local TeleportService = game:GetService("TeleportService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local PvPConfig = require(Shared.Config.PvPConfig)
local Places = require(Shared.Config.Places)
local ShipParts = require(Shared.Config.ShipParts)

local Store = require(script.Parent.Parent.Util.Store)
local Glicko2 = require(script.Parent.Parent.Util.Glicko2)
local IslandBuilder = require(script.Parent.Parent.World.IslandBuilder)
local DataService = require(script.Parent.DataService)
local CombatService = require(script.Parent.CombatService)
local AnnounceService = require(script.Parent.AnnounceService)
local CrewService = require(script.Parent.CrewService)
local ShipService = require(script.Parent.ShipService)

export type MatchConfig = {
	mode: string,
	matchId: string,
	ranked: boolean,
	teams: { [string]: { Player } },
	origin: Vector3, -- where the arena is built
	onDone: ((winners: { Player }) -> ())?,
}

local MatchService = {}

local remote: RemoteEvent
local powerUps: { [Player]: number } = {}

----------------------------------------------------------------------------
-- helpers

local function hud(players: { Player }, text: string)
	for _, p in players do
		remote:FireClient(p, "MatchHud", { text = text })
	end
end

local function all(config: MatchConfig): { Player }
	local list = {}
	for _, team in config.teams do
		for _, p in team do
			if p.Parent == Players then
				table.insert(list, p)
			end
		end
	end
	return list
end

local function alive(p: Player): boolean
	local h = p.Character and p.Character:FindFirstChildOfClass("Humanoid")
	return h ~= nil and h.Health > 0
end

local function place(p: Player, at: Vector3)
	if not p.Character or not alive(p) then
		p:LoadCharacter()
	end
	local character = p.Character or p.CharacterAdded:Wait()
	local humanoid = character:WaitForChild("Humanoid", 5) :: Humanoid?
	if humanoid then
		humanoid.Health = humanoid.MaxHealth
	end
	p:SetAttribute("ServerMovedAt", os.clock()) -- not a cheat (SecurityService)
	character:PivotTo(CFrame.new(at + Vector3.new(0, 6, 0)))
end

local function spawnPoints(config: MatchConfig, radius: number): { [string]: Vector3 }
	local points = {}
	local keys = {}
	for team in config.teams do
		table.insert(keys, team)
	end
	table.sort(keys)
	for i, team in keys do
		local a = (i - 1) / #keys * math.pi * 2
		points[team] = config.origin + Vector3.new(math.cos(a) * radius, 5, math.sin(a) * radius)
	end
	return points
end

local function arena(config: MatchConfig, biome: string, radius: number): Model
	local model = IslandBuilder.build({
		name = `Arena {config.matchId}`,
		biome = biome,
		seed = 900,
		center = config.origin,
		radius = radius,
		houses = 0,
		palms = 6,
		rockClusters = 8,
		mesa = false,
		npcs = 0,
		noSpawn = true,
		decor = false, -- keep the arena clear for fights
		props = 6,
	} :: any)
	model.Parent = workspace
	return model
end

local function setup(config: MatchConfig)
	for team, players in config.teams do
		for _, p in players do
			p:SetAttribute("MatchTeam", team)
			p:SetAttribute("PvPFlag", true)
		end
	end
end

local function teardown(config: MatchConfig)
	for _, p in all(config) do
		p:SetAttribute("MatchTeam", nil)
		powerUps[p] = nil
	end
end

----------------------------------------------------------------------------
-- results

local function ratingOf(data: DataService.PlayerData, key: string): Glicko2.Rating
	local r = data.pvp.ratings[key]
	if not r then
		r = Glicko2.new()
		data.pvp.ratings[key] = r
	end
	return r
end

local function average(players: { Player }, key: string): Glicko2.Rating
	local sum, n = 0, 0
	for _, p in players do
		local d = DataService.get(p)
		if d then
			sum += ratingOf(d, key).r
			n += 1
		end
	end
	return { r = if n > 0 then sum / n else 1500, rd = 80, vol = 0.06, games = 0 }
end

local function record(config: MatchConfig, winnerTeam: string?)
	local key = if config.mode == "duel" then "duel" elseif string.sub(config.mode, 1, 5) == "clash" then "clash" else config.mode
	local season = Store.season()
	local opponents: { [string]: { Player } } = {}
	for team in config.teams do
		local others = {}
		for other, players in config.teams do
			if other ~= team then
				for _, p in players do
					table.insert(others, p)
				end
			end
		end
		opponents[team] = others
	end
	for team, players in config.teams do
		local won = team == winnerTeam
		local oppRating = average(opponents[team], key)
		for _, p in players do
			local d = DataService.get(p)
			if d then
				if config.ranked then
					local before = ratingOf(d, key)
					local after = Glicko2.update(before, oppRating, if won then 1 else 0)
					d.pvp.ratings[key] = after
					d.pvp.lastRanked = os.time()
					d.pvp.peak[key] = math.max(d.pvp.peak[key] or 0, after.r)
					Store.setScore(`Ranked_{key}_S{season}`, tostring(p.UserId), after.r)
					local shown = if after.games >= PvPConfig.Placements then `{PvPConfig.tierName(after.r)} ({math.floor(after.r)})` else `placement {after.games}/{PvPConfig.Placements}`
					AnnounceService.toPlayer(p, { text = `{if won then "Victory" else "Defeat"}  ·  {shown}`, color = if won then Color3.fromRGB(255, 220, 110) else Color3.fromRGB(200, 200, 220), seconds = 5 })
				end
				d.pvp.marks += if won then PvPConfig.MarksPerMatch.win else PvPConfig.MarksPerMatch.loss
				if won then
					d.pvp.wins += 1
				else
					d.pvp.losses += 1
				end
				-- Win rates per fruit, reviewed between seasons (over 54% gets a look).
				if config.ranked then
					local fruit = d.fruit.eaten or "none"
					Store.update(`FruitWinRate_S{season}`, fruit, function(old)
						local t = if type(old) == "table" then old else { w = 0, l = 0 }
						if won then
							t.w += 1
						else
							t.l += 1
						end
						return t
					end)
				end
			end
		end
		-- Crew Clash counts toward the Crew Ladder.
		if string.sub(config.mode, 1, 5) == "clash" and players[1] then
			local crewId = players[1]:GetAttribute("CrewId")
			if type(crewId) == "string" then
				CrewService.mutate(crewId, function(c)
					c.ladder += if won then 16 else -16
					return true
				end)
			end
		end
	end
end

----------------------------------------------------------------------------
-- modes

local function rounds(config: MatchConfig): string?
	arena(config, "fortress", 90)
	local points = spawnPoints(config, 45)
	local wins: { [string]: number } = {}
	for team in config.teams do
		wins[team] = 0
	end
	for round = 1, 3 do
		for team, players in config.teams do
			for _, p in players do
				place(p, points[team])
			end
		end
		hud(all(config), `Round {round}`)
		task.wait(3)
		local deadline = os.clock() + 180
		local survivor: string? = nil
		while os.clock() < deadline do
			task.wait(0.5)
			local standing = {}
			for team, players in config.teams do
				for _, p in players do
					if p.Parent == Players and alive(p) and p:GetAttribute("MatchTeam") == team then
						standing[team] = true
					end
				end
			end
			local count, last = 0, nil
			for team in standing do
				count += 1
				last = team
			end
			if count <= 1 then
				survivor = last
				break
			end
		end
		if survivor then
			wins[survivor] += 1
			hud(all(config), `Round {round} to {survivor}`)
			if wins[survivor] >= 2 then
				return survivor
			end
		end
		task.wait(3)
	end
	local best, bestWins = nil, -1
	for team, w in wins do
		if w > bestWins then
			best, bestWins = team, w
		end
	end
	return best
end

local function factionWar(config: MatchConfig): string?
	arena(config, "ruins", 160)
	local points = spawnPoints(config, 120)
	for team, players in config.teams do
		for _, p in players do
			place(p, points[team])
		end
	end
	local caps = {}
	for i = 1, 3 do
		local a = i * math.pi * 2 / 3
		local at = config.origin + Vector3.new(math.cos(a) * 50, 5, math.sin(a) * 50)
		local marker = Instance.new("Part")
		marker.Anchored = true
		marker.CanCollide = false
		marker.Shape = Enum.PartType.Cylinder
		marker.Size = Vector3.new(0.4, 30, 30)
		marker.CFrame = CFrame.new(at) * CFrame.Angles(0, 0, math.pi / 2)
		marker.Material = Enum.Material.Neon
		marker.Transparency = 0.6
		marker.Parent = workspace
		table.insert(caps, { at = at, owner = nil :: string?, part = marker })
	end
	local score: { [string]: number } = {}
	for team in config.teams do
		score[team] = 0
	end
	local deadline = os.clock() + 15 * 60
	while os.clock() < deadline do
		task.wait(1)
		for _, cap in caps do
			local present: { [string]: number } = {}
			for team, players in config.teams do
				for _, p in players do
					local root = p.Character and p.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
					if root and alive(p) and (root.Position - cap.at).Magnitude < 16 then
						present[team] = (present[team] or 0) + 1
					end
				end
			end
			local holder, n = nil, 0
			for team in present do
				holder = team
				n += 1
			end
			if n == 1 then
				cap.owner = holder
				cap.part.Color = if holder == "A" then Color3.fromRGB(80, 140, 255) else Color3.fromRGB(255, 90, 70)
			end
			if cap.owner then
				score[cap.owner] += 1
			end
		end
		-- The dead come back at their side's spawn.
		for team, players in config.teams do
			for _, p in players do
				if p.Parent == Players and not alive(p) then
					task.spawn(place, p, points[team])
				end
			end
		end
		local parts = {}
		for team, s in score do
			table.insert(parts, `{team}: {s}`)
			if s >= 1000 then
				return team
			end
		end
		hud(all(config), table.concat(parts, "   "))
	end
	local best, top = nil, -1
	for team, s in score do
		if s > top then
			best, top = team, s
		end
	end
	return best
end

local function maelstrom(config: MatchConfig): Player?
	arena(config, "volcanic", 130)
	local players = all(config)
	for i, p in players do
		local a = i / #players * math.pi * 2
		place(p, config.origin + Vector3.new(math.cos(a) * 90, 5, math.sin(a) * 90))
	end
	local ring = Instance.new("Part")
	ring.Anchored = true
	ring.CanCollide = false
	ring.Shape = Enum.PartType.Cylinder
	ring.Material = Enum.Material.ForceField
	ring.Color = Color3.fromRGB(150, 80, 255)
	ring.Parent = workspace
	local out: { [Player]: boolean } = {}
	local started = os.clock()
	local nextPower = started + 20
	while true do
		task.wait(0.5)
		local t = math.clamp((os.clock() - started) / 240, 0, 1)
		local radius = 130 - 120 * t
		ring.Size = Vector3.new(200, radius * 2, radius * 2)
		ring.CFrame = CFrame.new(config.origin + Vector3.new(0, 60, 0)) * CFrame.Angles(0, 0, math.pi / 2)
		local standing = {}
		for _, p in players do
			if not out[p] then
				if p.Parent ~= Players or not alive(p) then
					out[p] = true
				else
					table.insert(standing, p)
					local h = p.Character and p.Character:FindFirstChildOfClass("Humanoid")
					local root = h and h.RootPart
					if h and root and ((root.Position - config.origin) * Vector3.new(1, 0, 1)).Magnitude > radius then
						h:TakeDamage(h.MaxHealth * 0.025) -- the storm
					end
				end
			end
		end
		hud(players, `{#standing} left  ·  storm radius {math.floor(radius)}`)
		if #standing <= 1 then
			ring:Destroy()
			return standing[1]
		end
		-- Relic power-ups: +25% damage for 15 seconds.
		if os.clock() >= nextPower then
			nextPower = os.clock() + 20
			local a = math.random() * math.pi * 2
			local r = math.random() * radius * 0.7
			local orb = Instance.new("Part")
			orb.Anchored = true
			orb.CanCollide = false
			orb.Shape = Enum.PartType.Ball
			orb.Size = Vector3.new(3, 3, 3)
			orb.Material = Enum.Material.Neon
			orb.Color = Color3.fromRGB(255, 200, 90)
			orb.Position = config.origin + Vector3.new(math.cos(a) * r, 8, math.sin(a) * r)
			orb.Parent = workspace
			local prompt = Instance.new("ProximityPrompt")
			prompt.ActionText = "Take"
			prompt.ObjectText = "Relic power-up"
			prompt.RequiresLineOfSight = false
			prompt.Parent = orb
			prompt.Triggered:Connect(function(p)
				if orb.Parent then
					orb:Destroy()
					powerUps[p] = os.clock() + 15
					AnnounceService.toPlayer(p, { text = "Relic power: +25% damage for 15s", color = Color3.fromRGB(255, 200, 90), seconds = 2 })
				end
			end)
			task.delay(25, function()
				if orb.Parent then
					orb:Destroy()
				end
			end)
		end
	end
end

local function naval(config: MatchConfig): string?
	local points = spawnPoints(config, 220)
	local build = ShipParts.defaultBuild("Sloop")
	build.cannons = { ["1"] = "light_culverin", ["2"] = "light_culverin", ["3"] = "heavy_carronade", ["4"] = "heavy_carronade" }
	local afloat: { [Player]: boolean } = {}
	for team, players in config.teams do
		for i, p in players do
			local dock = Instance.new("Part")
			dock.Anchored = true
			dock.Transparency = 1
			dock.CanCollide = false
			local at = points[team] + Vector3.new(i * 40, -5, 0)
			dock.Position = at
			dock:SetAttribute("SpawnCFrame", CFrame.lookAt(Vector3.new(at.X, 0, at.Z), Vector3.new(config.origin.X, 0, config.origin.Z)))
			dock.Parent = workspace
			place(p, at)
			ShipService.summonBuild(p, dock, build)
			afloat[p] = true
		end
	end
	local sunk = ShipService.Sunk:Connect(function(owner: Player)
		afloat[owner] = false
	end)
	local deadline = os.clock() + 8 * 60
	local winner: string? = nil
	while os.clock() < deadline do
		task.wait(1)
		local sides: { [string]: number } = {}
		for team, players in config.teams do
			for _, p in players do
				if afloat[p] and p.Parent == Players then
					sides[team] = (sides[team] or 0) + 1
				end
			end
		end
		local count, last = 0, nil
		for team in sides do
			count += 1
			last = team
		end
		local parts = {}
		for team, n in sides do
			table.insert(parts, `{team}: {n} afloat`)
		end
		hud(all(config), table.concat(parts, "   "))
		if count <= 1 then
			winner = last
			break
		end
	end
	sunk:Disconnect()
	for _, p in all(config) do
		ShipService.despawn(p)
	end
	return winner
end

local function tournament(config: MatchConfig): Player?
	local bracket = all(config)
	local round = 1
	while #bracket > 1 do
		local nextRound = {}
		for i = 1, #bracket, 2 do
			local a, b = bracket[i], bracket[i + 1]
			if not b then
				table.insert(nextRound, a)
			else
				AnnounceService.toPlayers(all(config), { text = `Round {round}: {a.DisplayName} vs {b.DisplayName}`, seconds = 4 })
				local duel: MatchConfig = {
					mode = "duel_casual",
					matchId = `{config.matchId}-{round}-{i}`,
					ranked = false,
					teams = { A = { a }, B = { b } },
					origin = config.origin,
				}
				setup(duel)
				local w = rounds(duel)
				teardown(duel)
				table.insert(nextRound, if w == "A" then a else b)
			end
		end
		bracket = nextRound
		round += 1
	end
	local champion = bracket[1]
	if champion then
		local d = DataService.get(champion)
		if d then
			d.titles["Cup Champion"] = true
			d.pvp.marks += 200
		end
		AnnounceService.crossServer({ text = `{champion.DisplayName} wins the Crucible Cup!`, color = Color3.fromRGB(255, 220, 110), seconds = 8 })
	end
	return champion
end

----------------------------------------------------------------------------

function MatchService.run(config: MatchConfig)
	setup(config)
	local mode = config.mode
	local winners: { Player } = {}
	local ok, err = pcall(function()
		if mode == "duel" or mode == "duel_casual" or mode == "clash3" or mode == "clash5" then
			local team = rounds(config)
			record(config, team)
			winners = if team then config.teams[team] else {}
		elseif mode == "faction" then
			local team = factionWar(config)
			record(config, team)
			winners = if team then config.teams[team] else {}
		elseif mode == "maelstrom" then
			local winner = maelstrom(config)
			local team = winner and winner:GetAttribute("MatchTeam") :: string?
			record(config, team)
			winners = if winner then { winner } else {}
		elseif mode == "naval" then
			local team = naval(config)
			record(config, team)
			winners = if team then config.teams[team] else {}
		elseif mode == "tournament" then
			local champion = tournament(config)
			winners = if champion then { champion } else {}
		end
	end)
	if not ok then
		warn("[MatchService]", err)
	end
	teardown(config)
	if config.onDone then
		config.onDone(winners)
	end
end

function MatchService.init()
	remote = Net.get("Crucible")
end

function MatchService.start()
	-- Relic power-ups feed CombatService.
	CombatService.addStatProvider(function(player: Player)
		local until_ = powerUps[player]
		return if until_ and until_ > os.clock() then { damage = 0.25 } else nil
	end)

	if Places.role() ~= "CrucibleMatch" then
		return
	end
	-- A reserved match server: wait for the roster, then play, then send everyone back.
	local config: MatchConfig? = nil
	local arrived: { Player } = {}
	local function join(p: Player)
		local data = p:GetJoinData()
		local td = data and data.TeleportData
		if type(td) ~= "table" or type(td.mode) ~= "string" then
			return
		end
		table.insert(arrived, p)
		if not config then
			config = { mode = td.mode, matchId = td.matchId or HttpService:GenerateGUID(false), ranked = td.ranked == true, teams = {}, origin = Vector3.zero }
		end
		local c = config :: MatchConfig
		c.teams[td.team] = c.teams[td.team] or {}
		table.insert(c.teams[td.team], p)
		c.expected = td.roster
	end
	Players.PlayerAdded:Connect(join)
	for _, p in Players:GetPlayers() do
		join(p)
	end

	task.spawn(function()
		local started = os.clock()
		while true do
			task.wait(1)
			local c = config :: any
			local expected = c and c.expected
			if c and expected and (#arrived >= #expected or os.clock() - started > 60) then
				-- Anyone who never arrived dodged: 15 minutes out of the queue.
				for _, uid in expected do
					if not Players:GetPlayerByUserId(uid) then
						Store.update("CrucibleDodge", tostring(uid), function()
							return os.time()
						end)
					end
				end
				workspace:SetAttribute("NormalizedStats", c.ranked)
				MatchService.run(c :: MatchConfig)
				task.wait(8)
				if Places.Ids.Crucible ~= 0 then
					pcall(TeleportService.TeleportAsync, TeleportService, Places.Ids.Crucible, Players:GetPlayers())
				end
				return
			end
		end
	end)
end

return MatchService
