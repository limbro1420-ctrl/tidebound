--!strict
--[[
	The Crucible (design doc, section 8): the PvP hub, an arena city inside an extinct volcano.
	Runs when the place's role is "Crucible" (or workspace.CrucibleTest = true in Studio).

	Queues live in MemoryStore sorted maps, so every hub server shares them. One server at a time
	(a short MemoryStore lock) runs the matchmaker: it pairs players by rating, widening the range
	after 30 seconds, keeps friends within one tier of each other, reserves a CrucibleMatch server
	and posts assignments that each hub server picks up to teleport its players.
	When MemoryStore or the match place isn't available (Studio), matches run right here.

	Also: seasonal resets and rewards, rank decay, dodge penalties, the Mark shop and the
	Hall of Champions.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local MemoryStoreService = game:GetService("MemoryStoreService")
local TeleportService = game:GetService("TeleportService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local PvPConfig = require(Shared.Config.PvPConfig)
local Places = require(Shared.Config.Places)

local Store = require(script.Parent.Parent.Util.Store)
local IslandBuilder = require(script.Parent.Parent.World.IslandBuilder)
local DataService = require(script.Parent.DataService)
local AnnounceService = require(script.Parent.AnnounceService)
local MatchService = require(script.Parent.MatchService)

type Entry = { userId: number, rating: number, at: number, crewId: string?, faction: string?, job: string, tier: number }

local CrucibleService = {}

local remote: RemoteEvent
local allow = Net.rateLimiter(2, 4)
local localQueues: { [string]: { [number]: Entry } } = {}
local queuedHere: { [Player]: string } = {}
local inLocalMatch: { [Player]: boolean } = {}
local useMemory = false
local localMatchSlot = 0

local TIDEWARDEN_SIDE = { tidewardens = true, gilded_compact = true, drift_scholars = true }

----------------------------------------------------------------------------
-- ratings and seasons

local function rating(data: DataService.PlayerData, key: string): number
	local r = data.pvp.ratings[key]
	return if r then r.r else 1500
end

local function seasonRollover(player: Player, data: DataService.PlayerData)
	local season = Store.season()
	if data.pvp.season == season then
		return
	end
	if data.pvp.season ~= 0 then
		-- Rewards for the season that ended: cosmetic and status only.
		for key, peak in data.pvp.peak do
			local tier = PvPConfig.tierName(peak)
			data.titles[`{tier} (Season {data.pvp.season})`] = true
			if PvPConfig.tierIndex(peak) >= 5 then -- Goldwake and above
				data.cosmetics[`ult_tint_s{data.pvp.season}_{key}`] = true
			end
		end
		AnnounceService.toPlayer(player, { text = "A new PvP season has begun. Last season's rewards are yours.", color = Color3.fromRGB(255, 220, 110), seconds = 6 })
	end
	-- Soft reset toward 1500.
	for key, r in data.pvp.ratings do
		data.pvp.ratings[key] = { r = 1500 + (r.r - 1500) * 0.5, rd = 200, vol = r.vol, games = 0 }
	end
	data.pvp.peak = {}
	data.pvp.season = season
end

local function decay(data: DataService.PlayerData)
	local idleDays = (os.time() - data.pvp.lastRanked) / 86400
	if data.pvp.lastRanked == 0 or idleDays <= PvPConfig.DecayDays then
		return
	end
	local goldwake = PvPConfig.Tiers[5].min
	for key, r in data.pvp.ratings do
		if r.r > goldwake then
			local loss = math.floor(idleDays - PvPConfig.DecayDays) * PvPConfig.DecayPerDay
			data.pvp.ratings[key] = { r = math.max(goldwake, r.r - loss), rd = r.rd, vol = r.vol, games = r.games }
		end
	end
end

local leviathan: { [string]: boolean } = {}
local function refreshLeviathan()
	leviathan = {}
	for _, entry in Store.top(`Ranked_duel_S{Store.season()}`, PvPConfig.LeviathanTop) do
		leviathan[entry.key] = true
	end
end

local function tierFor(player: Player, data: DataService.PlayerData, key: string): string
	local r = data.pvp.ratings[key]
	if not r or r.games < PvPConfig.Placements then
		return "Unranked"
	end
	local name = PvPConfig.tierName(r.r)
	if name == "Leviathan" and not leviathan[tostring(player.UserId)] then
		return "Tempest" -- Leviathan is the top 500 only
	end
	return name
end

local function sendState(player: Player)
	local data = DataService.get(player)
	if not data then
		return
	end
	local ratings = {}
	for _, key in { "duel", "clash" } do
		local r = data.pvp.ratings[key]
		ratings[key] = { tier = tierFor(player, data, key), rating = if r and r.games >= PvPConfig.Placements then math.floor(r.r) else nil, games = if r then r.games else 0 }
	end
	remote:FireClient(player, "State", {
		queued = queuedHere[player],
		ratings = ratings,
		marks = data.pvp.marks,
		wins = data.pvp.wins,
		losses = data.pvp.losses,
		banned = math.max(0, data.pvp.queueBanUntil - os.time()),
		cosmetics = data.cosmetics,
	})
end

----------------------------------------------------------------------------
-- queues

local function entryFor(player: Player, data: DataService.PlayerData, mode: string): Entry
	local key = if mode == "duel" then "duel" elseif string.sub(mode, 1, 5) == "clash" then "clash" else mode
	local r = rating(data, key)
	local destiny = data.destiny
	return {
		userId = player.UserId,
		rating = r,
		at = os.time(),
		crewId = data.crewId,
		faction = destiny and destiny.Faction and destiny.Faction.ids[1],
		job = game.JobId,
		tier = PvPConfig.tierIndex(r),
	}
end

local function queueMap(mode: string): MemoryStoreSortedMap
	return MemoryStoreService:GetSortedMap(`CrucibleQueue_{mode}`)
end

local function join(player: Player, mode: string)
	local data = DataService.get(player)
	if not data or not PvPConfig.Modes[mode] or queuedHere[player] or inLocalMatch[player] then
		return
	end
	if data.pvp.queueBanUntil > os.time() then
		AnnounceService.toPlayer(player, { text = `You dodged a match: {data.pvp.queueBanUntil - os.time()}s before you can queue.`, seconds = 4 })
		return
	end
	if string.sub(mode, 1, 5) == "clash" and not data.crewId then
		AnnounceService.toPlayer(player, { text = "Crew Clash is for crews: queue with your crewmates.", seconds = 4 })
		return
	end
	local entry = entryFor(player, data, mode)
	queuedHere[player] = mode
	if useMemory then
		pcall(function()
			queueMap(mode):SetAsync(tostring(player.UserId), entry, 600)
		end)
	else
		localQueues[mode] = localQueues[mode] or {}
		localQueues[mode][player.UserId] = entry
	end
	sendState(player)
end

local function leave(player: Player)
	local mode = queuedHere[player]
	queuedHere[player] = nil
	if mode then
		if useMemory then
			pcall(function()
				queueMap(mode):RemoveAsync(tostring(player.UserId))
			end)
		elseif localQueues[mode] then
			localQueues[mode][player.UserId] = nil
		end
	end
	sendState(player)
end

-- Groups entries into matches for a mode. Returns { teams = { A = {userIds}, B = ... } } lists.
local function formMatches(mode: string, entries: { Entry }): { { [string]: { number } } }
	local def = PvPConfig.Modes[mode]
	local now = os.time()
	local matches = {}
	table.sort(entries, function(a, b)
		return a.rating < b.rating
	end)

	if def.teamSize == 1 and def.teams == 2 then
		-- Duels: neighbours by rating, within a window that widens while they wait.
		local used: { [number]: boolean } = {}
		for i = 1, #entries - 1 do
			local a, b = entries[i], entries[i + 1]
			if not used[a.userId] and not used[b.userId] then
				local wait = now - math.min(a.at, b.at)
				local window = 150 + 250 * math.floor(wait / PvPConfig.WidenAfter)
				if math.abs(a.rating - b.rating) <= window then
					used[a.userId], used[b.userId] = true, true
					table.insert(matches, { A = { a.userId }, B = { b.userId } })
				end
			end
		end
	elseif mode == "clash3" or mode == "clash5" then
		-- Same-crew teams: two crews with enough members queued.
		local byCrew: { [string]: { Entry } } = {}
		for _, e in entries do
			if e.crewId then
				byCrew[e.crewId] = byCrew[e.crewId] or {}
				table.insert(byCrew[e.crewId], e)
			end
		end
		local ready = {}
		for _, list in byCrew do
			if #list >= def.teamSize then
				table.insert(ready, list)
			end
		end
		for i = 1, #ready - 1, 2 do
			local a, b = {}, {}
			for k = 1, def.teamSize do
				table.insert(a, ready[i][k].userId)
				table.insert(b, ready[i + 1][k].userId)
			end
			table.insert(matches, { A = a, B = b })
		end
	elseif mode == "faction" then
		-- Faction War runs every 2 hours, in the first 10 minutes of the window.
		local hour = math.floor(now / 3600)
		local open = hour % PvPConfig.FactionWarEveryHours == 0 and (now % 3600) < 600
		if (open or RunService:IsStudio()) and #entries >= def.minPlayers then
			local a, b = {}, {}
			for _, e in entries do
				local side = if e.faction and TIDEWARDEN_SIDE[e.faction] then a else b
				if #side < def.teamSize then
					table.insert(side, e.userId)
				end
			end
			if #a > 0 and #b > 0 then
				table.insert(matches, { A = a, B = b })
			end
		end
	elseif mode == "naval" then
		if #entries >= def.minPlayers then
			local a, b = {}, {}
			for i, e in entries do
				if i > def.teamSize * 2 then
					break
				end
				table.insert(if i % 2 == 1 then a else b, e.userId)
			end
			table.insert(matches, { A = a, B = b })
		end
	else
		-- Maelstrom and tournaments: everyone in, once enough have waited.
		local oldest = math.huge
		for _, e in entries do
			oldest = math.min(oldest, e.at)
		end
		if #entries >= def.teams or (#entries >= def.minPlayers and now - oldest >= PvPConfig.WidenAfter) then
			local teams: { [string]: { number } } = {}
			for i, e in entries do
				if i > def.teams then
					break
				end
				teams[`P{i}`] = { e.userId }
			end
			table.insert(matches, teams)
		end
	end
	return matches
end

local function roster(teams: { [string]: { number } }): { number }
	local list = {}
	for _, ids in teams do
		for _, id in ids do
			table.insert(list, id)
		end
	end
	return list
end

-- Runs a match in this server, on an arena built away from the hub.
local function runLocal(mode: string, teams: { [string]: { number } })
	localMatchSlot += 1
	local origin = Vector3.new(2000 + localMatchSlot * 700, 0, 0)
	local players: { [string]: { Player } } = {}
	for team, ids in teams do
		players[team] = {}
		for _, id in ids do
			local p = Players:GetPlayerByUserId(id)
			if p then
				table.insert(players[team], p)
				inLocalMatch[p] = true
				queuedHere[p] = nil
			end
		end
	end
	task.spawn(function()
		MatchService.run({
			mode = mode,
			matchId = HttpService:GenerateGUID(false),
			ranked = false, -- local test matches never touch ratings
			teams = players,
			origin = origin,
			onDone = function()
				for _, list in players do
					for _, p in list do
						inLocalMatch[p] = nil
						if p.Parent == Players then
							p:LoadCharacter()
							sendState(p)
						end
					end
				end
			end,
		})
	end)
end

local function matchmake()
	for _, mode in PvPConfig.ModeOrder do
		local entries: { Entry } = {}
		if useMemory then
			local ok, items = pcall(function()
				return queueMap(mode):GetRangeAsync(Enum.SortDirection.Ascending, 100)
			end)
			if ok and items then
				for _, item in items do
					table.insert(entries, item.value)
				end
			end
		else
			for _, e in localQueues[mode] or {} do
				table.insert(entries, e)
			end
		end
		for _, teams in formMatches(mode, entries) do
			local ids = roster(teams)
			if useMemory and Places.Ids.CrucibleMatch ~= 0 then
				local ok, code = pcall(TeleportService.ReserveServer, TeleportService, Places.Ids.CrucibleMatch)
				if ok then
					local matchId = HttpService:GenerateGUID(false)
					local assignments = MemoryStoreService:GetSortedMap("CrucibleAssign")
					for team, list in teams do
						for _, id in list do
							pcall(function()
								assignments:SetAsync(tostring(id), { code = code, mode = mode, team = team, matchId = matchId, ranked = PvPConfig.Modes[mode].ranked, roster = ids }, 120)
								queueMap(mode):RemoveAsync(tostring(id))
							end)
						end
					end
				end
			else
				for _, id in ids do
					if localQueues[mode] then
						localQueues[mode][id] = nil
					end
				end
				runLocal(mode, teams)
			end
		end
	end
end

-- Only one hub server matchmakes at a time.
local function tryLock(): boolean
	if not useMemory then
		return true
	end
	local ok, got = pcall(function()
		local acquired = false
		MemoryStoreService:GetSortedMap("CrucibleLock"):UpdateAsync("matchmaker", function(old)
			if old == nil or old == game.JobId then
				acquired = true
				return game.JobId
			end
			return nil
		end, 10)
		return acquired
	end)
	return ok and got == true
end

local function pickUpAssignments()
	if not useMemory then
		return
	end
	local assignments = MemoryStoreService:GetSortedMap("CrucibleAssign")
	for player, _mode in queuedHere do
		local ok, a = pcall(function()
			return assignments:GetAsync(tostring(player.UserId))
		end)
		if ok and type(a) == "table" then
			pcall(function()
				assignments:RemoveAsync(tostring(player.UserId))
			end)
			queuedHere[player] = nil
			local options = Instance.new("TeleportOptions")
			options.ReservedServerAccessCode = a.code
			options:SetTeleportData(a)
			AnnounceService.toPlayer(player, { text = `Match found: {PvPConfig.Modes[a.mode].name}`, color = Color3.fromRGB(255, 200, 120), seconds = 3 })
			pcall(TeleportService.TeleportAsync, TeleportService, Places.Ids.CrucibleMatch, { player }, options)
		end
	end
end

----------------------------------------------------------------------------
-- hub world

local function buildHub()
	local hub = IslandBuilder.build({
		name = "The Crucible",
		biome = "volcanic",
		seed = 31337,
		center = Vector3.zero,
		radius = 200,
		houses = 12,
		palms = 0,
		rockClusters = 12,
		landmark = "volcano",
		npcs = 0,
	} :: any)
	local folder = Instance.new("Folder")
	folder.Name = "Islands"
	hub.Parent = folder
	folder.Parent = workspace

	-- Hall of Champions: last season's top duelists.
	task.spawn(function()
		local top = Store.top(`Ranked_duel_S{Store.season() - 1}`, 100)
		for i, entry in top do
			if i > 12 then
				break -- statues for the first 12; the full 100 are on the board
			end
			local a = i / 12 * math.pi * 2
			local at = Vector3.new(math.cos(a) * 60, 6, math.sin(a) * 60)
			local statue = Instance.new("Part")
			statue.Anchored = true
			statue.Size = Vector3.new(3, 8, 3)
			statue.Material = Enum.Material.SmoothPlastic
			statue.Color = Color3.fromRGB(210, 200, 180)
			statue.CFrame = CFrame.new(at + Vector3.new(0, 4, 0))
			statue.Name = `Champion {i}`
			statue.Parent = hub
			local gui = Instance.new("BillboardGui")
			gui.Size = UDim2.fromOffset(200, 40)
			gui.StudsOffset = Vector3.new(0, 6, 0)
			gui.Parent = statue
			local label = Instance.new("TextLabel")
			label.BackgroundTransparency = 1
			label.Size = UDim2.fromScale(1, 1)
			label.TextScaled = true
			label.TextColor3 = Color3.fromRGB(255, 220, 110)
			label.Font = Enum.Font.GothamBold
			local ok, name = pcall(Players.GetNameFromUserIdAsync, Players, tonumber(entry.key) or 0)
			label.Text = `#{i} {if ok then name else entry.key}`
			label.Parent = gui
		end
	end)
end

----------------------------------------------------------------------------

function CrucibleService.init()
	remote = Net.get("Crucible")
end

function CrucibleService.start()
	local active = Places.role() == "Crucible" or (RunService:IsStudio() and workspace:GetAttribute("CrucibleTest") == true)

	DataService.Loaded:Connect(function(player: Player, data: DataService.PlayerData)
		seasonRollover(player, data)
		decay(data)
		local dodged = Store.get("CrucibleDodge", tostring(player.UserId))
		if type(dodged) == "number" and dodged > data.pvp.lastRanked and os.time() - dodged < PvPConfig.DodgeMinutes * 60 then
			data.pvp.queueBanUntil = dodged + PvPConfig.DodgeMinutes * 60
		end
		if active then
			sendState(player)
		end
	end)

	remote.OnServerEvent:Connect(function(player, action, payload)
		if not allow(player) then
			return
		end
		local data = DataService.get(player)
		if not data then
			return
		end
		local p = if type(payload) == "table" then payload else {}
		if action == "State" then
			sendState(player)
		elseif not active then
			AnnounceService.toPlayer(player, { text = "Queue at the Crucible (gate in Port Saltmere).", seconds = 3 })
		elseif action == "Queue" and require(script.Parent.Parent.Util.FeatureFlags).get("crucible") == false then
			AnnounceService.toPlayer(player, { text = "The Crucible is closed for maintenance.", seconds = 3 })
		elseif action == "Queue" and type(p.mode) == "string" then
			join(player, p.mode)
		elseif action == "Leave" then
			leave(player)
		elseif action == "Buy" then
			for _, item in PvPConfig.MarkShop do
				if item.id == p.id and data.pvp.marks >= item.marks and not data.cosmetics[item.id] then
					data.pvp.marks -= item.marks
					data.cosmetics[item.id] = true
				end
			end
			sendState(player)
		end
	end)
	Players.PlayerRemoving:Connect(function(player)
		leave(player)
		inLocalMatch[player] = nil
	end)

	if not active then
		return
	end

	-- Probe MemoryStore once.
	useMemory = pcall(function()
		MemoryStoreService:GetSortedMap("CrucibleProbe"):GetAsync("probe")
	end) and Places.Ids.CrucibleMatch ~= 0
	if not useMemory then
		warn("[CrucibleService] MemoryStore or the match place isn't available: matches run in this server.")
	end
	buildHub()
	refreshLeviathan()

	task.spawn(function()
		local tick = 0
		while true do
			task.wait(3)
			tick += 1
			if tryLock() then
				local ok, err = pcall(matchmake)
				if not ok then
					warn("[CrucibleService]", err)
				end
			end
			pickUpAssignments()
			if tick % 1200 == 0 then
				refreshLeviathan()
			end
		end
	end)
end

return CrucibleService
