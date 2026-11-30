--!strict
--[[
	Long-term retention (design doc, section 14). Nothing here punishes a missed day.

	  Daily Bounty Board  3 small tasks a day (about 15 minutes) paying Fate Shards and gold;
	                      unfinished tasks wait up to 3 days
	  Tide Calendar       28 days of login rewards; missed days pause it, never reset it
	  Ship logbook        studs sailed, ships sunk, storms survived; milestones unlock ship cosmetics
	  Mentors             a level 150+ player who helps a new player to 50 earns Mentor tokens
	  Comeback Tide       away 21+ days: a catch-up task chain and 2x XP for 3 days
	  New Tide            at level 250, start a new character with a new Destiny roll; keep the
	                      Codex, cosmetics, titles and one Heirloom item, and earn a legacy star
	  News and votes      the in-game update log, the Discord link and the community vote

	Remote "Retention": "State", "ClaimDaily" { index }, "ClaimCalendar", "ClaimLog" { reward },
	"Mentor" { userId }, "AcceptMentor", "MentorBuy" { id }, "NewTide" { heirloom }, "Vote" { option }
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local EndgameConfig = require(Shared.Config.EndgameConfig)
local UpdateLog = require(Shared.Config.UpdateLog)
local ShipParts = require(Shared.Config.ShipParts)

local Store = require(script.Parent.Parent.Util.Store)
local DataService = require(script.Parent.DataService)
local ProgressionService = require(script.Parent.ProgressionService)
local AnnounceService = require(script.Parent.AnnounceService)
local EnemyService = require(script.Parent.EnemyService)
local GatherService = require(script.Parent.GatherService)
local QuestService = require(script.Parent.QuestService)
local ProfessionService = require(script.Parent.ProfessionService)
local ShipService = require(script.Parent.ShipService)
local CombatService = require(script.Parent.CombatService)
local FruitSpawnService = require(script.Parent.FruitSpawnService)

local RetentionService = {}

local remote: RemoteEvent
local allow = Net.rateLimiter(3, 6)
local mentorOffers: { [Player]: { from: Player, expires: number } } = {}
local stormTime: { [Player]: number } = {}
local rng = Random.new()

local function today(): string
	return os.date("!%Y%m%d") :: string
end

----------------------------------------------------------------------------
-- dailies

local function newTask(day: string, comeback: boolean?): { [string]: any }
	local t = EndgameConfig.DailyTasks[rng:NextInteger(1, #EndgameConfig.DailyTasks)]
	local count = rng:NextInteger(t.min, t.max)
	if comeback then
		count = math.floor(count * 0.7)
	end
	return {
		kind = t.kind,
		text = string.format(t.text, count),
		count = count,
		progress = 0,
		day = day,
		expires = os.time() + EndgameConfig.DailyKeepDays * 86400,
		done = false,
		comeback = comeback == true,
	}
end

local function rollDailies(data: DataService.PlayerData)
	local day = today()
	-- Drop tasks older than 3 days; keep unfinished ones.
	for i = #data.dailies.list, 1, -1 do
		local t = data.dailies.list[i]
		if t.expires < os.time() or t.done then
			table.remove(data.dailies.list, i)
		end
	end
	if data.dailies.day ~= day then
		data.dailies.day = day
		for _ = 1, 3 do
			table.insert(data.dailies.list, newTask(day))
		end
		while #data.dailies.list > 9 do
			table.remove(data.dailies.list, 1)
		end
	end
end

function RetentionService.progress(player: Player, kind: string, amount: number)
	local data = DataService.get(player)
	if not data then
		return
	end
	for _, t in data.dailies.list do
		if not t.done and t.kind == kind then
			t.progress = math.min(t.count, t.progress + amount)
		end
	end
end

----------------------------------------------------------------------------

local function sendState(player: Player)
	local data = DataService.get(player)
	if not data then
		return
	end
	rollDailies(data)
	local tallies = {}
	for _, option in UpdateLog.Poll.options do
		local n = Store.get(`Poll_{UpdateLog.Poll.id}`, option)
		tallies[option] = if type(n) == "number" then n else 0
	end
	remote:FireClient(player, "State", {
		dailies = data.dailies.list,
		calendar = data.calendar,
		calendarReady = data.calendar.lastClaim ~= today() and data.calendar.day < 28,
		logbook = data.logbook,
		logMilestones = EndgameConfig.Logbook,
		mentor = data.mentor,
		mentorShop = EndgameConfig.MentorShop,
		comebackUntil = data.comebackUntil,
		legacyStars = data.legacyStars,
		level = data.level,
		news = UpdateLog.Entries,
		discord = UpdateLog.Discord,
		poll = UpdateLog.Poll,
		myVote = data.votes[UpdateLog.Poll.id],
		tallies = tallies,
		heirlooms = data.items,
	})
end

local function grantCosmetic(player: Player, data: DataService.PlayerData, id: string, label: string)
	if not data.cosmetics[id] then
		data.cosmetics[id] = true
		AnnounceService.toPlayer(player, { text = `Unlocked: {label}`, color = Color3.fromRGB(255, 220, 110), seconds = 4 })
	end
end

local handlers: { [string]: (Player, DataService.PlayerData, any) -> () } = {}

handlers.State = function(player)
	sendState(player)
end

handlers.ClaimDaily = function(player, data, p)
	local t = data.dailies.list[tonumber(p.index) or 0]
	if not t or t.done or t.progress < t.count then
		return
	end
	t.done = true
	local mult = if t.comeback then 3 else 1
	ProgressionService.addGold(player, EndgameConfig.DailyReward.gold * mult)
	data.fateShards += EndgameConfig.DailyReward.shards
	AnnounceService.toPlayer(player, { text = `Bounty done: +{EndgameConfig.DailyReward.gold * mult} gold, +{EndgameConfig.DailyReward.shards} Fate Shard`, color = Color3.fromRGB(255, 220, 110), seconds = 3 })
	sendState(player)
end

handlers.ClaimCalendar = function(player, data)
	if data.calendar.lastClaim == today() or data.calendar.day >= 28 then
		return
	end
	data.calendar.day += 1
	data.calendar.lastClaim = today()
	local reward = EndgameConfig.calendarReward(data.calendar.day)
	ProgressionService.addGold(player, reward.gold)
	data.fateShards += reward.shards
	if reward.cosmetic then
		grantCosmetic(player, data, reward.cosmetic, "Tidewheel sail (28-day calendar)")
	end
	AnnounceService.toPlayer(player, { text = `Tide Calendar day {data.calendar.day}: +{reward.gold} gold{if reward.shards > 0 then ", +1 Fate Shard" else ""}`, seconds = 3 })
	if data.calendar.day >= 28 then
		data.calendar = { day = 0, lastClaim = today() } -- a fresh calendar starts tomorrow
	end
	sendState(player)
end

handlers.ClaimLog = function(player, data, p)
	for _, m in EndgameConfig.Logbook do
		if m.reward == p.reward and (data.logbook :: any)[m.stat] >= m.at and not data.logbook.claimed[m.reward] then
			data.logbook.claimed[m.reward] = true
			grantCosmetic(player, data, m.reward, m.name)
		end
	end
	sendState(player)
end

handlers.Mentor = function(player, data, p)
	local target = type(p.userId) == "number" and Players:GetPlayerByUserId(p.userId)
	local tData = target and DataService.get(target)
	if not target or not tData then
		return
	end
	if data.level < EndgameConfig.MentorLevel then
		AnnounceService.toPlayer(player, { text = `Mentors need level {EndgameConfig.MentorLevel}.`, seconds = 3 })
		return
	end
	if tData.level > EndgameConfig.MenteeMaxLevel or tData.mentor.mentorId then
		AnnounceService.toPlayer(player, { text = `{target.DisplayName} can't take a mentor.`, seconds = 3 })
		return
	end
	mentorOffers[target] = { from = player, expires = os.clock() + 60 }
	remote:FireClient(target, "MentorOffer", { from = player.DisplayName })
end

handlers.AcceptMentor = function(player, data)
	local offer = mentorOffers[player]
	mentorOffers[player] = nil
	if not offer or offer.expires < os.clock() or data.mentor.mentorId then
		return
	end
	data.mentor.mentorId = offer.from.UserId
	AnnounceService.toPlayers({ player, offer.from }, { text = `{offer.from.DisplayName} is now mentoring {player.DisplayName}.`, color = Color3.fromRGB(150, 220, 255), seconds = 4 })
	sendState(player)
end

handlers.MentorBuy = function(player, data, p)
	for _, item in EndgameConfig.MentorShop do
		if item.id == p.id and data.mentor.tokens >= item.tokens and not data.cosmetics[item.id] then
			data.mentor.tokens -= item.tokens
			grantCosmetic(player, data, item.id, item.name)
		end
	end
	sendState(player)
end

handlers.NewTide = function(player, data, p)
	if data.level < EndgameConfig.LegacyLevel then
		AnnounceService.toPlayer(player, { text = `A New Tide opens at level {EndgameConfig.LegacyLevel}.`, seconds = 3 })
		return
	end
	local heirloom = p.heirloom
	local keep: { [string]: number } = {}
	if type(heirloom) == "string" and (data.items[heirloom] or 0) > 0 then
		keep[heirloom] = 1
	end
	-- Kept: Codex, cosmetics, titles, crew, PvP record, purchases. Everything else starts over.
	data.level = 1
	data.xp = 0
	data.gold = 0
	data.items = keep
	data.fruit = { eaten = nil, stored = {} }
	data.mastery = {}
	data.destiny = nil
	data.destinyPresets = {}
	data.quests = { active = {}, done = {} }
	data.reputation = {}
	data.discovered = {}
	data.ships = { slots = { ["1"] = ShipParts.defaultBuild() }, active = "1", cargo = {}, sunkUntil = 0, builtFirstPart = true }
	data.gear = {}
	data.professions = { chosen = {}, levels = {}, respecAt = 0 }
	data.disciplines = { blade = { level = 1, xp = 0 }, gun = { level = 1, xp = 0 }, fist = { level = 1, xp = 0 }, harpoon = { level = 1, xp = 0 } }
	data.tutorial = 0
	data.legacyStars += 1
	data.fateShards += 3
	data.titles[`Legacy {data.legacyStars}`] = true
	player:SetAttribute("LegacyStars", data.legacyStars)
	ShipService.despawn(player)
	AnnounceService.crossServer({ text = `{player.DisplayName} begins a New Tide (legacy star {data.legacyStars}).`, color = Color3.fromRGB(150, 220, 255), seconds = 6 })
	DataService.save(player)
	ProgressionService.addGold(player, 0)
	ProgressionService.addXp(player, 0)
	FruitSpawnService.refreshInventory(player)
	CombatService.sendProfile(player)
	player:LoadCharacter()
	remote:FireClient(player, "NewTide", {})
end

handlers.Vote = function(player, data, p)
	local option = p.option
	if type(option) ~= "string" or not table.find(UpdateLog.Poll.options, option) or data.votes[UpdateLog.Poll.id] then
		return
	end
	data.votes[UpdateLog.Poll.id] = option
	Store.update(`Poll_{UpdateLog.Poll.id}`, option, function(old)
		return (if type(old) == "number" then old else 0) + 1
	end)
	sendState(player)
end

----------------------------------------------------------------------------

function RetentionService.init()
	remote = Net.get("Retention")
end

function RetentionService.start()
	remote.OnServerEvent:Connect(function(player, action, payload)
		if type(action) ~= "string" or not allow(player) then
			return
		end
		local data = DataService.get(player)
		local handler = handlers[action]
		if data and handler then
			handler(player, data, if type(payload) == "table" then payload else {})
		end
	end)

	DataService.Loaded:Connect(function(player: Player, data: DataService.PlayerData)
		local now = os.time()
		-- Comeback Tide.
		if data.lastLogin > 0 and now - data.lastLogin >= EndgameConfig.ComebackDays * 86400 then
			data.comebackUntil = now + EndgameConfig.ComebackBoostDays * 86400
			for _ = 1, 3 do
				table.insert(data.dailies.list, newTask(today(), true))
			end
			AnnounceService.toPlayer(player, { text = "Welcome back! The Comeback Tide: 2x XP for 3 days and catch-up bounties.", color = Color3.fromRGB(150, 220, 255), seconds = 8 })
		end
		data.lastLogin = now
		rollDailies(data)
		player:SetAttribute("LegacyStars", data.legacyStars)
		-- Mentor tokens earned while offline.
		local owed = nil
		Store.update("MentorTokens_v1", tostring(player.UserId), function(old)
			owed = old
			return if type(old) == "number" and old > 0 then 0 else nil
		end)
		if type(owed) == "number" and owed > 0 then
			data.mentor.tokens += owed
		end
		sendState(player)
	end)
	Players.PlayerRemoving:Connect(function(player)
		mentorOffers[player] = nil
		stormTime[player] = nil
	end)

	ProgressionService.addXpProvider(function(player: Player): number
		local data = DataService.get(player)
		return if data and data.comebackUntil > os.time() then 1 else 0
	end)

	-- Mentees reaching level 50 pay their mentor.
	ProgressionService.LevelUp:Connect(function(player: Player, level: number)
		local data = DataService.get(player)
		if not data or level ~= EndgameConfig.MenteeGoal or not data.mentor.mentorId or data.mentor.menteesDone > 0 then
			return
		end
		data.mentor.menteesDone = 1 -- marks this mentee as paid out
		local mentor = Players:GetPlayerByUserId(data.mentor.mentorId)
		local mData = mentor and DataService.get(mentor)
		if mentor and mData then
			mData.mentor.tokens += EndgameConfig.MentorTokens
			AnnounceService.toPlayer(mentor, { text = `{player.DisplayName} reached level 50! +{EndgameConfig.MentorTokens} Mentor tokens`, color = Color3.fromRGB(255, 220, 110), seconds = 5 })
		else
			Store.update("MentorTokens_v1", tostring(data.mentor.mentorId), function(old)
				return (if type(old) == "number" then old else 0) + EndgameConfig.MentorTokens
			end)
		end
	end)

	-- Daily bounty progress.
	EnemyService.Killed:Connect(function(_id: string, players: { Player })
		for _, p in players do
			RetentionService.progress(p, "kill", 1)
		end
	end)
	GatherService.Gathered:Connect(function(p: Player, _r: string, amount: number)
		RetentionService.progress(p, "gather", amount)
	end)
	ProfessionService.Fished:Connect(function(p: Player, count: number)
		RetentionService.progress(p, "fish", count)
	end)
	ProfessionService.Crafted:Connect(function(p: Player)
		RetentionService.progress(p, "craft", 1)
	end)
	QuestService.QuestDone:Connect(function(p: Player)
		RetentionService.progress(p, "quest", 1)
	end)
	ShipService.Sunk:Connect(function(_owner: Player, attacker: Player?)
		local data = attacker and DataService.get(attacker)
		if data then
			data.logbook.sunk += 1
		end
	end)

	-- Ship logbook and sailing bounties: distance at the helm, and storms ridden out.
	local lastPos: { [Player]: Vector3 } = {}
	task.spawn(function()
		while true do
			task.wait(2)
			local storm = workspace:GetAttribute("Weather") == "Storm"
			for _, p in Players:GetPlayers() do
				local humanoid = p.Character and p.Character:FindFirstChildOfClass("Humanoid")
				local seat = humanoid and humanoid.SeatPart
				local data = DataService.get(p)
				if data and seat and seat.Name == "Helm" then
					local pos = seat.Position
					if lastPos[p] then
						local d = math.floor((pos - lastPos[p]).Magnitude)
						if d < 300 then -- ignore teleports
							data.logbook.studs += d
							RetentionService.progress(p, "sail", d)
						end
					end
					lastPos[p] = pos
					if storm then
						stormTime[p] = (stormTime[p] or 0) + 2
						if stormTime[p] == 120 then
							data.logbook.storms += 1
							AnnounceService.toPlayer(p, { text = "Storm survived (logbook).", seconds = 2 })
						end
					else
						stormTime[p] = 0
					end
				else
					lastPos[p] = nil
				end
			end
		end
	end)
end

return RetentionService
