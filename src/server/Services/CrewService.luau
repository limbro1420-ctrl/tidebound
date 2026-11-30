--!strict
--[[
	Crews (design doc, section 6). Persistent groups of up to 30 with ranks, a treasury,
	a banner, perks, contracts, a stash and teamwork bonuses.

	Records live in the "Crews_v1" store (one key per crew), always written with UpdateAsync.
	Each server caches the crews of its online members and refreshes on cross-server notices.
	Frequent small changes (tithes, crew XP, contract progress) are batched and flushed
	every 30 seconds.

	Remote "Crew": the client sends actions; the server answers with "State" / "Invite" / "Error".
]]

local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local TextService = game:GetService("TextService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local CrewConfig = require(Shared.Config.CrewConfig)
local Enemies = require(Shared.Config.Enemies)
local TableUtil = require(Shared.Util.TableUtil)

local Store = require(script.Parent.Parent.Util.Store)
local DataService = require(script.Parent.DataService)
local ProgressionService = require(script.Parent.ProgressionService)
local AnnounceService = require(script.Parent.AnnounceService)
local CombatService = require(script.Parent.CombatService)
local EnemyService = require(script.Parent.EnemyService)
local QuestService = require(script.Parent.QuestService)
local FruitSpawnService = require(script.Parent.FruitSpawnService)
local ShipService = require(script.Parent.ShipService)

local STORE = "Crews_v1"
local NAMES = "CrewNames_v1"
local TOPIC = "Tidebound_Crew"

export type Member = { rank: string, name: string, joined: number }
export type Crew = {
	id: string,
	name: string,
	tag: string,
	created: number,
	captain: number,
	members: { [string]: Member },
	ranks: { [string]: { name: string, perms: { [string]: boolean } } },
	banner: CrewConfig.Banner,
	level: number,
	xp: number,
	treasury: number,
	tokens: number,
	ledger: { { t: number, who: string, what: string, amount: number } },
	perks: { [string]: string }, -- slot -> perk id
	hall: { [string]: boolean },
	stash: { [string]: number },
	towers: { string },
	ladder: number,
	bounty: number,
	contracts: { day: string, week: string, list: { [string]: { progress: number, done: boolean, participants: { [string]: boolean } } } },
	withdrawals: { [string]: { day: string, amount: number } },
	trophies: { [string]: boolean },
	fleet: { [string]: any },
	unlocks: { [string]: boolean },
	weeklyIncome: number,
}

local CrewService = {}

local changedEvent = Instance.new("BindableEvent")
CrewService.Changed = changedEvent.Event -- (crewId)

local remote: RemoteEvent
local allow = Net.rateLimiter(3, 6)

local cache: { [string]: Crew } = {}
local pending: { [string]: { treasury: number, xp: number, bounty: number, ledger: { any }, contracts: { [string]: { amount: number, who: { [string]: boolean } } } } } = {}
local invites: { [Player]: { crewId: string, from: string, expires: number } } = {}
local lastHits: { [Humanoid]: { player: Player, at: number, element: string } } = {}

----------------------------------------------------------------------------
-- records

local function today(): string
	return os.date("!%Y%m%d") :: string
end

local function thisWeek(): string
	return tostring(math.floor((os.time() - 4 * 86400) / (7 * 86400))) -- weeks start Monday
end

local function fresh(id: string, name: string, tag: string, captain: Player): Crew
	return {
		id = id,
		name = name,
		tag = tag,
		created = os.time(),
		captain = captain.UserId,
		members = { [tostring(captain.UserId)] = { rank = "Captain", name = captain.Name, joined = os.time() } },
		ranks = TableUtil.deepCopy(CrewConfig.DefaultRanks),
		banner = CrewConfig.defaultBanner(),
		level = 1,
		xp = 0,
		treasury = 0,
		tokens = 0,
		ledger = {},
		perks = {},
		hall = {},
		stash = {},
		towers = {},
		ladder = CrewConfig.LadderStart,
		bounty = 0,
		contracts = { day = "", week = "", list = {} },
		withdrawals = {},
		trophies = {},
		fleet = {},
		unlocks = {},
		weeklyIncome = 0,
	}
end

function CrewService.get(crewId: string?): Crew?
	if not crewId then
		return nil
	end
	local crew = cache[crewId]
	if crew then
		return crew
	end
	local loaded = Store.get(STORE, crewId)
	if type(loaded) == "table" then
		cache[crewId] = loaded
	end
	return loaded
end

local function addLedger(crew: Crew, who: string, what: string, amount: number)
	table.insert(crew.ledger, { t = os.time(), who = who, what = what, amount = amount })
	while #crew.ledger > CrewConfig.LedgerSize do
		table.remove(crew.ledger, 1)
	end
end

local function levelUp(crew: Crew)
	while crew.level < CrewConfig.MaxLevel and crew.xp >= CrewConfig.xpToNext(crew.level) do
		crew.xp -= CrewConfig.xpToNext(crew.level)
		crew.level += 1
	end
end

-- Atomic change to a crew record. fn edits the record and returns false to cancel.
function CrewService.mutate(crewId: string, fn: (Crew) -> boolean?): Crew?
	local result = Store.update(STORE, crewId, function(old)
		if type(old) ~= "table" then
			return nil
		end
		local crew = old :: Crew
		if fn(crew) == false then
			return nil
		end
		levelUp(crew)
		return crew
	end)
	if result then
		cache[crewId] = result
		-- Season rankings (section 6): level, Crew Ladder, total bounty, territory.
		local season = Store.season()
		task.spawn(function()
			Store.setScore(`CrewLevel_S{season}`, crewId, result.level * 1e6 + math.min(result.xp, 999999))
			Store.setScore(`CrewLadder_S{season}`, crewId, result.ladder)
			Store.setScore(`CrewBounty_S{season}`, crewId, result.bounty)
			Store.setScore(`CrewTerritory_S{season}`, crewId, #result.towers)
		end)
		changedEvent:Fire(crewId)
		Store.publish(TOPIC, { id = crewId })
		CrewService.broadcast(crewId)
	end
	return result
end

----------------------------------------------------------------------------
-- members and permissions

local function memberOf(crew: Crew, player: Player): Member?
	return crew.members[tostring(player.UserId)]
end

local function can(crew: Crew, player: Player, perm: string): boolean
	local m = memberOf(crew, player)
	if not m then
		return false
	end
	if m.rank == "Captain" then
		return true
	end
	local rank = crew.ranks[m.rank]
	return rank ~= nil and rank.perms[perm] == true
end

local function rankIndex(rank: string): number
	return table.find(CrewConfig.RankOrder, rank) or #CrewConfig.RankOrder
end

local function hasPerk(crew: Crew, perk: string): boolean
	for _, p in crew.perks do
		if p == perk then
			return true
		end
	end
	return false
end

function CrewService.crewOf(player: Player): Crew?
	local data = DataService.get(player)
	return if data then CrewService.get(data.crewId) else nil
end

function CrewService.hasPerk(player: Player, perk: string): boolean
	local crew = CrewService.crewOf(player)
	return crew ~= nil and hasPerk(crew, perk)
end

function CrewService.sameCrew(a: Player, b: Player): boolean
	local ca, cb = a:GetAttribute("CrewId"), b:GetAttribute("CrewId")
	return ca ~= nil and ca == cb
end

-- Tag over heads, attributes other systems read, and the crew's colours.
local function label(player: Player)
	local data = DataService.get(player)
	local crew = data and CrewService.get(data.crewId)
	-- Players who were kicked or whose crew disbanded while offline.
	if data and data.crewId and (not crew or not crew.members[tostring(player.UserId)]) then
		data.crewId = nil
		crew = nil
	end
	player:SetAttribute("CrewId", if crew then crew.id else nil)
	player:SetAttribute("CrewTag", if crew then crew.tag else nil)
	player:SetAttribute("CrewLevel", if crew then crew.level else 0)
	player:SetAttribute("CrewName", if crew then crew.name else nil)
	local perks = {}
	for _, perk in if crew then crew.perks else {} do
		table.insert(perks, perk)
	end
	player:SetAttribute("CrewPerks", table.concat(perks, ","))
	local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		local title = player:GetAttribute("Title")
		local name = player.DisplayName
		local stars = player:GetAttribute("LegacyStars")
		if type(stars) == "number" and stars > 0 then
			name = `{name} {string.rep("★", math.min(stars, 5))}` -- New Tide legacy stars
		end
		if crew then
			name = `[{crew.tag}] {name}`
		end
		if type(title) == "string" then
			name ..= `\n{title}`
		end
		humanoid.DisplayName = name
	end
end

local function sanitized(crew: Crew, viewer: Player): { [string]: any }
	local online = {}
	for _, p in Players:GetPlayers() do
		if crew.members[tostring(p.UserId)] then
			online[tostring(p.UserId)] = true
		end
	end
	local c = TableUtil.deepCopy(crew) :: any
	c.online = online
	c.myRank = (memberOf(crew, viewer) :: Member).rank
	c.slots = CrewConfig.memberSlots(crew.level)
	c.nextXp = CrewConfig.xpToNext(crew.level)
	return c
end

function CrewService.sendState(player: Player)
	local crew = CrewService.crewOf(player)
	local data = DataService.get(player)
	remote:FireClient(player, "State", {
		crew = if crew and memberOf(crew, player) then sanitized(crew, player) else nil,
		tithe = if data then data.tithe else 0,
		level = ProgressionService.level(player),
	})
	label(player)
end

function CrewService.broadcast(crewId: string)
	for _, p in Players:GetPlayers() do
		local data = DataService.get(p)
		if data and data.crewId == crewId then
			CrewService.sendState(p)
		end
	end
end

local function fail(player: Player, message: string)
	remote:FireClient(player, "Error", { message = message })
end

----------------------------------------------------------------------------
-- batched progress

local function queue(crewId: string): any
	local q = pending[crewId]
	if not q then
		q = { treasury = 0, xp = 0, bounty = 0, ledger = {}, contracts = {} }
		pending[crewId] = q
	end
	return q
end

function CrewService.addXp(crewId: string?, amount: number)
	if crewId then
		queue(crewId).xp += amount
	end
end

function CrewService.addTreasury(crewId: string?, amount: number, who: string, what: string)
	if crewId and amount ~= 0 then
		local q = queue(crewId)
		q.treasury += amount
		table.insert(q.ledger, { who = who, what = what, amount = amount })
	end
end

function CrewService.addBounty(crewId: string?, amount: number)
	if crewId then
		queue(crewId).bounty += amount
	end
end

-- Contract progress, by kind ("kill", "boss", "deliver", "fruit", "sail", "sink", "quest").
function CrewService.progress(player: Player, kind: string, amount: number, target: string?)
	local data = DataService.get(player)
	local crew = data and CrewService.get(data.crewId)
	if not crew then
		return
	end
	for _, template in CrewConfig.ContractTemplates do
		local entry = crew.contracts.list[template.id]
		if entry and not entry.done and template.kind == kind and (template.target == nil or template.target == target) then
			local c = queue(crew.id).contracts
			c[template.id] = c[template.id] or { amount = 0, who = {} }
			c[template.id].amount += amount
			c[template.id].who[tostring(player.UserId)] = true
		end
	end
end

-- Picks today's 3 daily and this week's 2 weekly contracts, the same on every server.
local function rollContracts(crew: Crew)
	local day, week = today(), thisWeek()
	local list = crew.contracts.list
	local dailies, weeklies = {}, {}
	for _, t in CrewConfig.ContractTemplates do
		table.insert(if t.weekly then weeklies else dailies, t)
	end
	if crew.contracts.day ~= day then
		for _, t in dailies do
			list[t.id] = nil
		end
		local rng = Random.new(tonumber(day) or 1)
		for _ = 1, 3 do
			if #dailies == 0 then
				break
			end
			local t = table.remove(dailies, rng:NextInteger(1, #dailies)) :: CrewConfig.ContractTemplate
			list[t.id] = { progress = 0, done = false, participants = {} }
		end
		crew.contracts.day = day
	end
	if crew.contracts.week ~= week then
		for _, t in weeklies do
			list[t.id] = nil
		end
		local rng = Random.new((tonumber(week) or 1) * 7)
		for _ = 1, 2 do
			if #weeklies == 0 then
				break
			end
			local t = table.remove(weeklies, rng:NextInteger(1, #weeklies)) :: CrewConfig.ContractTemplate
			list[t.id] = { progress = 0, done = false, participants = {} }
		end
		crew.contracts.week = week
		crew.weeklyIncome = 0
	end
end

local function flush()
	local batch = pending
	pending = {}
	for crewId, q in batch do
		CrewService.mutate(crewId, function(crew)
			crew.treasury += q.treasury
			crew.xp += q.xp
			crew.bounty += q.bounty
			for _, entry in q.ledger do
				addLedger(crew, entry.who, entry.what, entry.amount)
			end
			rollContracts(crew)
			for id, change in q.contracts do
				local entry = crew.contracts.list[id]
				if entry and not entry.done then
					entry.progress += change.amount
					for who in change.who do
						entry.participants[who] = true
					end
					for _, t in CrewConfig.ContractTemplates do
						if t.id == id and entry.progress >= t.count then
							local people = 0
							for _ in entry.participants do
								people += 1
							end
							if not t.weekly or people >= CrewConfig.WeeklyMinMembers then
								entry.done = true
								crew.xp += t.xp
								crew.treasury += t.gold
								crew.tokens += t.tokens
								addLedger(crew, "Contract", t.name, t.gold)
							end
						end
					end
				end
			end
			return true
		end)
	end
end

----------------------------------------------------------------------------
-- actions

local function filter(player: Player, text: string): string?
	local ok, result = pcall(function()
		return TextService:FilterStringAsync(text, player.UserId):GetNonChatStringForBroadcastAsync()
	end)
	if ok and type(result) == "string" and not string.find(result, "#") then
		return result
	end
	return nil
end

local handlers: { [string]: (Player, DataService.PlayerData, any) -> () } = {}

handlers.Create = function(player, data, p)
	if data.crewId then
		return fail(player, "Leave your crew first.")
	end
	if data.level < CrewConfig.MinLevelToFound then
		return fail(player, `Founding a crew needs level {CrewConfig.MinLevelToFound}.`)
	end
	if data.gold < CrewConfig.FoundingCost then
		return fail(player, `Founding a crew costs {CrewConfig.FoundingCost} gold.`)
	end
	local name, tag = p.name, p.tag
	if type(name) ~= "string" or #name < 3 or #name > 20 or type(tag) ~= "string" or #tag < 2 or #tag > 4 then
		return fail(player, "Names are 3–20 characters, tags 2–4.")
	end
	local cleanName, cleanTag = filter(player, name), filter(player, string.upper(tag))
	if not cleanName or not cleanTag then
		return fail(player, "That name isn't allowed.")
	end
	local id = HttpService:GenerateGUID(false)
	local claimed = Store.update(NAMES, string.lower(cleanName), function(old)
		if old ~= nil then
			return nil
		end
		return id
	end)
	if claimed ~= id then
		return fail(player, "That crew name is taken.")
	end
	if not ProgressionService.addGold(player, -CrewConfig.FoundingCost) then
		Store.remove(NAMES, string.lower(cleanName))
		return
	end
	local crew = fresh(id, cleanName, cleanTag, player)
	rollContracts(crew)
	Store.update(STORE, id, function()
		return crew
	end)
	cache[id] = crew
	data.crewId = id
	AnnounceService.toAll({ text = `A new crew sets sail: [{cleanTag}] {cleanName}`, seconds = 5 })
	CrewService.sendState(player)
end

handlers.Invite = function(player, data, p)
	local crew = CrewService.get(data.crewId)
	local target = type(p.userId) == "number" and Players:GetPlayerByUserId(p.userId)
	if not crew or not target or not can(crew, player, "invite") then
		return
	end
	local count = 0
	for _ in crew.members do
		count += 1
	end
	if count >= CrewConfig.memberSlots(crew.level) then
		return fail(player, "Your crew is full. Level it up for more slots.")
	end
	local tData = DataService.get(target)
	if not tData or tData.crewId then
		return fail(player, `{target.DisplayName} is already in a crew.`)
	end
	invites[target] = { crewId = crew.id, from = player.DisplayName, expires = os.clock() + 120 }
	remote:FireClient(target, "Invite", { from = player.DisplayName, crew = crew.name, tag = crew.tag })
	AnnounceService.toPlayer(player, { text = `Invite sent to {target.DisplayName}.`, seconds = 2 })
end

handlers.Accept = function(player, data)
	local invite = invites[player]
	invites[player] = nil
	if not invite or invite.expires < os.clock() or data.crewId then
		return
	end
	local joined = CrewService.mutate(invite.crewId, function(crew)
		local count = 0
		for _ in crew.members do
			count += 1
		end
		if count >= CrewConfig.memberSlots(crew.level) then
			return false
		end
		crew.members[tostring(player.UserId)] = { rank = "Recruit", name = player.Name, joined = os.time() }
		return true
	end)
	if joined then
		data.crewId = invite.crewId
		CrewService.sendState(player)
		AnnounceService.toPlayer(player, { text = `Welcome aboard [{joined.tag}] {joined.name}!`, color = Color3.fromRGB(150, 220, 255) })
	else
		fail(player, "The crew couldn't take you (it may be full).")
	end
end

handlers.Decline = function(player)
	invites[player] = nil
end

handlers.Leave = function(player, data)
	local crew = CrewService.get(data.crewId)
	if not crew then
		return
	end
	if crew.captain == player.UserId then
		return fail(player, "Hand over the captaincy or disband the crew first.")
	end
	CrewService.mutate(crew.id, function(c)
		c.members[tostring(player.UserId)] = nil
		return true
	end)
	data.crewId = nil
	CrewService.sendState(player)
end

handlers.Kick = function(player, data, p)
	local crew = CrewService.get(data.crewId)
	local key = tostring(p.userId)
	if not crew or not can(crew, player, "kick") or not crew.members[key] then
		return
	end
	local me = memberOf(crew, player) :: Member
	if rankIndex(crew.members[key].rank) <= rankIndex(me.rank) then
		return fail(player, "You can only remove lower ranks.")
	end
	CrewService.mutate(crew.id, function(c)
		c.members[key] = nil
		return true
	end)
	local target = Players:GetPlayerByUserId(tonumber(key) or 0)
	local tData = target and DataService.get(target)
	if target and tData then
		tData.crewId = nil
		CrewService.sendState(target)
	end
end

handlers.SetRank = function(player, data, p)
	local crew = CrewService.get(data.crewId)
	local key = tostring(p.userId)
	local rank = p.rank
	if not crew or not crew.members[key] or type(rank) ~= "string" or not crew.ranks[rank] or rank == "Captain" then
		return
	end
	local me = memberOf(crew, player) :: Member
	-- Captains and First Mates set ranks below their own.
	if not (me.rank == "Captain" or me.rank == "FirstMate") or rankIndex(rank) <= rankIndex(me.rank) or rankIndex(crew.members[key].rank) <= rankIndex(me.rank) then
		return fail(player, "You can't set that rank.")
	end
	CrewService.mutate(crew.id, function(c)
		c.members[key].rank = rank
		return true
	end)
end

handlers.TransferCaptain = function(player, data, p)
	local crew = CrewService.get(data.crewId)
	local key = tostring(p.userId)
	if not crew or crew.captain ~= player.UserId or not crew.members[key] then
		return
	end
	CrewService.mutate(crew.id, function(c)
		c.members[tostring(player.UserId)].rank = "FirstMate"
		c.members[key].rank = "Captain"
		c.captain = tonumber(key) :: number
		return true
	end)
end

handlers.Disband = function(player, data)
	local crew = CrewService.get(data.crewId)
	if not crew or crew.captain ~= player.UserId then
		return
	end
	Store.remove(STORE, crew.id)
	Store.remove(NAMES, string.lower(crew.name))
	cache[crew.id] = nil
	for _, p in Players:GetPlayers() do
		local d = DataService.get(p)
		if d and d.crewId == crew.id then
			d.crewId = nil
			CrewService.sendState(p)
		end
	end
	Store.publish(TOPIC, { id = crew.id, disbanded = true })
end

handlers.SetTithe = function(player, data, p)
	local percent = tonumber(p.percent)
	if percent and percent >= 0 and percent <= CrewConfig.MaxTithe then
		data.tithe = math.floor(percent)
		CrewService.sendState(player)
	end
end

handlers.RenameRank = function(player, data, p)
	local crew = CrewService.get(data.crewId)
	if not crew or crew.captain ~= player.UserId or type(p.rank) ~= "string" or not crew.ranks[p.rank] or type(p.name) ~= "string" or #p.name > 16 then
		return
	end
	local clean = filter(player, p.name)
	if clean then
		CrewService.mutate(crew.id, function(c)
			c.ranks[p.rank].name = clean
			return true
		end)
	end
end

handlers.TogglePerm = function(player, data, p)
	local crew = CrewService.get(data.crewId)
	if not crew or crew.captain ~= player.UserId or p.rank == "Captain" or not crew.ranks[p.rank] or not table.find(CrewConfig.Permissions, p.perm) then
		return
	end
	CrewService.mutate(crew.id, function(c)
		local perms = c.ranks[p.rank].perms
		perms[p.perm] = not perms[p.perm] or nil
		return true
	end)
end

handlers.SetBanner = function(player, data, p)
	local crew = CrewService.get(data.crewId)
	local b = p.banner
	if not crew or not can(crew, player, "banner") or type(b) ~= "table" then
		return
	end
	local function valid(v: any, max: number): number?
		local n = tonumber(v)
		return if n and n % 1 == 0 and n >= 1 and n <= max then n else nil
	end
	local banner = {
		shape = valid(b.shape, #CrewConfig.BannerShapes),
		pattern = valid(b.pattern, #CrewConfig.BannerPatterns),
		colorA = valid(b.colorA, #CrewConfig.BannerColors),
		colorB = valid(b.colorB, #CrewConfig.BannerColors),
		emblem = valid(b.emblem, CrewConfig.EmblemCount),
		small = valid(b.small, CrewConfig.EmblemCount),
	}
	for _, v in banner do
		if v == nil then
			return
		end
	end
	CrewService.mutate(crew.id, function(c)
		c.banner = banner :: any
		return true
	end)
end

handlers.ChoosePerk = function(player, data, p)
	local crew = CrewService.get(data.crewId)
	local slot = tonumber(p.slot)
	if not crew or crew.captain ~= player.UserId or not slot or not CrewConfig.PerkSlots[slot] or not CrewConfig.Perks[p.perk] then
		return
	end
	if crew.level < CrewConfig.PerkSlots[slot] then
		return fail(player, `That perk slot opens at crew level {CrewConfig.PerkSlots[slot]}.`)
	end
	CrewService.mutate(crew.id, function(c)
		for s, perk in c.perks do
			if perk == p.perk and s ~= tostring(slot) then
				return false
			end
		end
		c.perks[tostring(slot)] = p.perk
		return true
	end)
end

handlers.BuyRoom = function(player, data, p)
	local crew = CrewService.get(data.crewId)
	if not crew or not can(crew, player, "treasury") then
		return
	end
	for _, room in CrewConfig.HallRooms do
		if room.id == p.room then
			if crew.level < room.level then
				return fail(player, `The {room.name} needs crew level {room.level}.`)
			end
			CrewService.mutate(crew.id, function(c)
				if c.hall[room.id] or c.treasury < room.gold then
					return false
				end
				-- First Mates spend up to a daily cap.
				local me = c.members[tostring(player.UserId)]
				if me.rank ~= "Captain" then
					local w = c.withdrawals[tostring(player.UserId)]
					local spent = if w and w.day == today() then w.amount else 0
					if spent + room.gold > CrewConfig.FirstMateDailyCap then
						return false
					end
					c.withdrawals[tostring(player.UserId)] = { day = today(), amount = spent + room.gold }
				end
				c.treasury -= room.gold
				c.hall[room.id] = true
				addLedger(c, player.Name, `Hall: {room.name}`, -room.gold)
				return true
			end)
			return
		end
	end
end

local function stashLimit(crew: Crew): number
	return CrewConfig.BaseStash + (if hasPerk(crew, "stash_space") then 20 else 0)
end

handlers.StashDeposit = function(player, data, p)
	local crew = CrewService.get(data.crewId)
	local item, count = p.item, tonumber(p.count)
	if not crew or not crew.hall.stash or not can(crew, player, "stash") or type(item) ~= "string" or not count or count < 1 or (data.items[item] or 0) < count then
		return
	end
	local ok = CrewService.mutate(crew.id, function(c)
		local used = 0
		for _, n in c.stash do
			used += n
		end
		if used + count > stashLimit(c) then
			return false
		end
		c.stash[item] = (c.stash[item] or 0) + count
		addLedger(c, player.Name, `Stash +{count} {item}`, 0)
		return true
	end)
	if ok then
		data.items[item] -= count
	else
		fail(player, "The stash is full.")
	end
end

handlers.StashTake = function(player, data, p)
	local crew = CrewService.get(data.crewId)
	local item, count = p.item, tonumber(p.count)
	local member = crew and memberOf(crew, player)
	if not crew or not member or member.rank == "Recruit" or not can(crew, player, "stash") or type(item) ~= "string" or not count or count < 1 then
		return
	end
	local ok = CrewService.mutate(crew.id, function(c)
		if (c.stash[item] or 0) < count then
			return false
		end
		c.stash[item] -= count
		if c.stash[item] <= 0 then
			c.stash[item] = nil
		end
		addLedger(c, player.Name, `Stash -{count} {item}`, 0)
		return true
	end)
	if ok then
		data.items[item] = (data.items[item] or 0) + count
	end
end

-- Deliver resources toward an active delivery contract.
handlers.Deliver = function(player, data, p)
	local item, count = p.item, tonumber(p.count)
	if type(item) ~= "string" or not count or count < 1 or (data.items[item] or 0) < count then
		return
	end
	data.items[item] -= count
	CrewService.progress(player, "deliver", count, item)
	AnnounceService.toPlayer(player, { text = `Delivered {count} {(string.gsub(item, "_", " "))} for the crew.`, seconds = 2 })
end

handlers.TokenBuy = function(player, data, p)
	local crew = CrewService.get(data.crewId)
	if not crew or not can(crew, player, "treasury") then
		return
	end
	for _, item in CrewConfig.TokenShop do
		if item.id == p.id then
			CrewService.mutate(crew.id, function(c)
				if c.tokens < item.tokens or c.unlocks[item.id] then
					return false
				end
				c.tokens -= item.tokens
				c.unlocks[item.id] = true
				return true
			end)
		end
	end
end

handlers.Rankings = function(player)
	local season = Store.season()
	local boards = {}
	for _, board in { "CrewLevel", "CrewLadder", "CrewBounty", "CrewTerritory" } do
		local list = {}
		for i, entry in Store.top(`{board}_S{season}`, 10) do
			local crew = CrewService.get(entry.key)
			if crew then
				table.insert(list, { rank = i, name = `[{crew.tag}] {crew.name}`, value = entry.value })
			end
		end
		boards[board] = list
	end
	remote:FireClient(player, "Rankings", boards)
end

handlers.Refresh = function(player, data)
	if data.crewId then
		local loaded = Store.get(STORE, data.crewId)
		if type(loaded) == "table" then
			cache[data.crewId] = loaded
		end
	end
	CrewService.sendState(player)
end

----------------------------------------------------------------------------
-- teamwork bonuses

-- Shared Wake: crewmates on the same ship.
local function matesAboard(player: Player): number
	local ship = ShipService.aboard(player)
	if not ship then
		return 0
	end
	local n = 0
	for _, other in Players:GetPlayers() do
		if other ~= player and CrewService.sameCrew(player, other) and ShipService.aboard(other) == ship then
			n += 1
		end
	end
	return n
end

local function onDamaged(target: Humanoid, attacker: Humanoid?, _amount: number, source: string)
	if not attacker or source == "combo" or source == "burn" then
		return
	end
	local player = Players:GetPlayerFromCharacter(attacker.Parent)
	if not player or not player:GetAttribute("CrewId") then
		return
	end
	local now = os.clock()
	local element = CombatService.elementOf(player)
	local last = lastHits[target]
	lastHits[target] = { player = player, at = now, element = element }
	if not last or last.player == player or now - last.at > CrewConfig.ComboWindow or not CrewService.sameCrew(player, last.player) then
		return
	end
	-- Combo Resonance: a small burst, or a named combo for two different elements.
	local mult = if CrewService.hasPerk(player, "rally_plus") then 1.25 else 1
	CombatService.dealDamage(attacker, target, CrewConfig.ComboDamage * mult, "combo", nil, element)
	local pair = { element, last.element }
	table.sort(pair)
	local combo = CrewConfig.Combos[`{pair[1]}+{pair[2]}`]
	local root = target.RootPart
	if combo and root then
		CombatService.applyEffects(attacker, target, combo.effects :: any, root.Position)
		AnnounceService.toPlayers({ player, last.player }, { text = `Combo: {combo.name}!`, color = Color3.fromRGB(255, 200, 120), seconds = 1.5 })
	end
	lastHits[target] = nil
end

local function onRole(player: Player, role: string)
	local data = DataService.get(player)
	if not data then
		return
	end
	data.roles[role] = (data.roles[role] or 0) + 1
	for _, tier in CrewConfig.RoleTitles[role] or {} do
		if data.roles[role] == tier.at then
			data.titles[tier.title] = true
			AnnounceService.toPlayer(player, { text = `New title: {tier.title}`, color = Color3.fromRGB(255, 220, 110), seconds = 4 })
		end
	end
	if role ~= "Helmsman" or data.roles[role] % 20 == 0 then
		CrewService.addXp(data.crewId, 1)
	end
end

----------------------------------------------------------------------------

function CrewService.init()
	remote = Net.get("Crew")
end

function CrewService.start()
	remote.OnServerEvent:Connect(function(player, action, payload)
		if type(action) ~= "string" or not allow(player) then
			return
		end
		local handler = handlers[action]
		local data = DataService.get(player)
		if handler and data then
			handler(player, data, if type(payload) == "table" then payload else {})
		end
	end)

	DataService.Loaded:Connect(function(player: Player, data: DataService.PlayerData)
		if data.crewId then
			local crew = Store.get(STORE, data.crewId)
			if type(crew) == "table" then
				cache[data.crewId] = crew
			end
		end
		CrewService.sendState(player)
		player.CharacterAdded:Connect(function(character)
			task.wait(0.2)
			label(player)
			-- Flagship Berth: respawn on the captain's ship (unless your own ship has an infirmary).
			local crew = CrewService.crewOf(player)
			if crew and hasPerk(crew, "flagship_respawn") and crew.captain ~= player.UserId then
				local captain = Players:GetPlayerByUserId(crew.captain)
				local ship = captain and ShipService.shipOf(captain)
				if ship and ship.PrimaryPart and ship:GetAttribute("Sinking") ~= true then
					player:SetAttribute("ServerMovedAt", os.clock()) -- not a cheat (SecurityService)
					character:PivotTo(ship.PrimaryPart.CFrame * CFrame.new(0, 4, 0))
				end
			end
		end)
	end)
	Players.PlayerRemoving:Connect(function(player)
		invites[player] = nil
	end)

	-- Crew Boards in every town open the crew panel.
	local function board(part: Instance)
		if part:IsA("BasePart") and not part:FindFirstChildOfClass("ProximityPrompt") then
			local prompt = Instance.new("ProximityPrompt")
			prompt.ActionText = "Crew Board"
			prompt.ObjectText = "Contracts and crews"
			prompt.MaxActivationDistance = 10
			prompt.RequiresLineOfSight = false
			prompt.Parent = part
			prompt.Triggered:Connect(function(player)
				CrewService.sendState(player)
				remote:FireClient(player, "Open", {})
			end)
		end
	end
	for _, part in game:GetService("CollectionService"):GetTagged("CrewBoard") do
		board(part)
	end

	Store.subscribe(TOPIC, function(msg)
		if type(msg) ~= "table" or type(msg.id) ~= "string" or not cache[msg.id] then
			return
		end
		if msg.disbanded then
			cache[msg.id] = nil
		else
			local loaded = Store.get(STORE, msg.id)
			if type(loaded) == "table" then
				cache[msg.id] = loaded
			end
		end
		CrewService.broadcast(msg.id)
	end)

	-- Tithe: a share of every gold gain goes to the treasury.
	ProgressionService.addGoldHook(function(player: Player, amount: number): number
		local data = DataService.get(player)
		if not data or not data.crewId or data.tithe <= 0 then
			local crew = CrewService.crewOf(player)
			if crew and hasPerk(crew, "crew_gold") then
				return amount * 1.05
			end
			return amount
		end
		local crew = CrewService.get(data.crewId)
		local gain = if crew and hasPerk(crew, "crew_gold") then amount * 1.05 else amount
		local tithe = math.floor(gain * data.tithe / 100)
		if tithe > 0 then
			local bonus = if crew and hasPerk(crew, "tithe_bonus") then 1.1 else 1
			CrewService.addTreasury(data.crewId, math.floor(tithe * bonus), player.Name, "Tithe")
		end
		return gain - tithe
	end)

	-- XP: crew perk and Shared Wake (+10% per crewmate aboard, up to +20%).
	ProgressionService.addXpProvider(function(player: Player): number
		local bonus = 0
		if CrewService.hasPerk(player, "crew_xp") then
			bonus += 0.05
		end
		local mates = matesAboard(player)
		bonus += math.min(CrewConfig.SharedWakeMax, mates * CrewConfig.SharedWakePerMate.xp)
		return bonus
	end)

	-- Member activity feeds crew XP and contracts.
	EnemyService.Killed:Connect(function(enemyId: string, players: { Player })
		for _, player in players do
			local data = DataService.get(player)
			if data and data.crewId then
				CrewService.addXp(data.crewId, 2)
				CrewService.progress(player, "kill", 1)
				local def = Enemies.List[enemyId]
				if def and def.boss then
					CrewService.progress(player, "boss", 1)
					CrewService.mutate(data.crewId, function(c)
						if c.trophies[enemyId] then
							return false
						end
						c.trophies[enemyId] = true -- the crew hall's trophy room
						return true
					end)
				end
			end
		end
	end)
	QuestService.QuestDone:Connect(function(player: Player)
		local data = DataService.get(player)
		if data and data.crewId then
			CrewService.addXp(data.crewId, 20)
			CrewService.progress(player, "quest", 1)
		end
	end)
	FruitSpawnService.Claimed:Connect(function(player: Player)
		local data = DataService.get(player)
		if data and data.crewId then
			CrewService.addXp(data.crewId, 50)
			CrewService.progress(player, "fruit", 1)
		end
	end)
	ShipService.RoleAction:Connect(onRole)
	-- Crew banners fly on members' sails and flags.
	ShipService.Summoned:Connect(function(player: Player, model: Model)
		local crew = CrewService.crewOf(player)
		if not crew then
			return
		end
		local a = CrewConfig.BannerColors[crew.banner.colorA]
		local b = CrewConfig.BannerColors[crew.banner.colorB]
		for _, part in model:GetDescendants() do
			if part:IsA("BasePart") and part.Name == "Flag" then
				part.Color = a
			elseif part:IsA("BasePart") and part.Name == "Sail" then
				for _, face in { Enum.NormalId.Front, Enum.NormalId.Back } do
					local gui = Instance.new("SurfaceGui")
					gui.Face = face
					gui.CanvasSize = Vector2.new(200, 200)
					gui.Parent = part
					local label = Instance.new("TextLabel")
					label.BackgroundTransparency = 1
					label.Size = UDim2.fromScale(1, 1)
					label.TextScaled = true
					label.TextColor3 = b
					label.Text = CrewConfig.emblem(crew.banner.emblem)
					label.Parent = gui
				end
			end
		end
	end)
	ShipService.Sunk:Connect(function(_owner: Player, attacker: Player?)
		if attacker then
			CrewService.progress(attacker, "sink", 1)
		end
	end)
	CombatService.Damaged:Connect(onDamaged)

	-- Shared Wake ship speed, Formation perk and sailing distance for contracts.
	local lastPos: { [Player]: Vector3 } = {}
	task.spawn(function()
		while true do
			task.wait(2)
			for _, player in Players:GetPlayers() do
				local model = ShipService.shipOf(player)
				if model then
					local mates = matesAboard(player)
					local bonus = math.min(CrewConfig.SharedWakeMax, mates * CrewConfig.SharedWakePerMate.speed)
					if mates > 0 and CrewService.hasPerk(player, "formation") then
						bonus += 0.05
					end
					model:SetAttribute("WakeBonus", bonus)
					local pos = model:GetPivot().Position
					if lastPos[player] then
						CrewService.progress(player, "sail", math.floor((pos - lastPos[player]).Magnitude))
					end
					lastPos[player] = pos
				else
					lastPos[player] = nil
				end
			end
		end
	end)

	task.spawn(function()
		while true do
			task.wait(30)
			flush()
		end
	end)
	game:BindToClose(flush)
end

return CrewService
