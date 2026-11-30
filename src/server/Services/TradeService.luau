--!strict
--[[
	Direct trades (design doc, section 10).
	  * Both players need level 30+ and an account at least 7 days old.
	  * Both see a two-sided window. Any change resets both confirmations and locks confirming
	    for 5 seconds. Each player must confirm twice.
	  * The trade runs as one server-side transaction on both players' session-locked profiles,
	    with a trade ID kept so it can never apply twice. Every trade is logged; big or
	    lopsided trades go to the review queue.
	  * Recently picked-up rare fruits are bound for 24 hours and can't be offered.
	    Bought cosmetics and trophies can't be traded at all.
]]

local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local EconomyConfig = require(Shared.Config.EconomyConfig)

local Store = require(script.Parent.Parent.Util.Store)
local DataService = require(script.Parent.DataService)
local ProgressionService = require(script.Parent.ProgressionService)
local AnnounceService = require(script.Parent.AnnounceService)
local FruitSpawnService = require(script.Parent.FruitSpawnService)

type Offer = { gold: number, items: { [string]: number }, fruits: { number } }
type Session = {
	id: string,
	a: Player,
	b: Player,
	offers: { [Player]: Offer },
	confirms: { [Player]: number },
	lockedUntil: number,
	done: boolean,
}

local TradeService = {}

local remote: RemoteEvent
local allow = Net.rateLimiter(4, 8)
local requests: { [Player]: { from: Player, expires: number } } = {}
local sessions: { [Player]: Session } = {}

local function eligible(player: Player): (boolean, string?)
	if ProgressionService.level(player) < EconomyConfig.TradeMinLevel then
		return false, `Trading needs level {EconomyConfig.TradeMinLevel}.`
	end
	if player.AccountAge < EconomyConfig.TradeMinAccountDays then
		return false, `Trading needs an account at least {EconomyConfig.TradeMinAccountDays} days old.`
	end
	return true, nil
end

local function emptyOffer(): Offer
	return { gold = 0, items = {}, fruits = {} }
end

local function other(s: Session, p: Player): Player
	return if s.a == p then s.b else s.a
end

local function view(s: Session, p: Player): { [string]: any }
	local function pack(owner: Player): { [string]: any }
		local data = DataService.get(owner)
		local fruits = {}
		for _, index in s.offers[owner].fruits do
			local entry = data and data.fruit.stored[index]
			if entry then
				table.insert(fruits, { index = index, id = entry.id, rarity = entry.rarity })
			end
		end
		return { name = owner.DisplayName, gold = s.offers[owner].gold, items = s.offers[owner].items, fruits = fruits, confirms = s.confirms[owner] }
	end
	return { id = s.id, mine = pack(p), theirs = pack(other(s, p)), lockedFor = math.max(0, s.lockedUntil - os.clock()) }
end

local function push(s: Session)
	remote:FireClient(s.a, "Session", view(s, s.a))
	remote:FireClient(s.b, "Session", view(s, s.b))
end

local function close(s: Session, reason: string?)
	s.done = true
	for _, p in { s.a, s.b } do
		if sessions[p] == s then
			sessions[p] = nil
		end
		if p.Parent == Players then
			remote:FireClient(p, "Closed", { reason = reason })
		end
	end
end

-- Checks the offer against what the player really holds right now.
local function valid(player: Player, offer: Offer): boolean
	local data = DataService.get(player)
	if not data or offer.gold < 0 or offer.gold % 1 ~= 0 or data.gold < offer.gold then
		return false
	end
	for item, n in offer.items do
		if not EconomyConfig.tradeable(item) or type(n) ~= "number" or n < 1 or n % 1 ~= 0 or (data.items[item] or 0) < n then
			return false
		end
	end
	local seen: { [number]: boolean } = {}
	for _, index in offer.fruits do
		local entry = data.fruit.stored[index]
		if not entry or seen[index] or (entry.boundUntil and entry.boundUntil > os.time()) then
			return false
		end
		seen[index] = true
	end
	return true
end

local function execute(s: Session)
	if s.done then
		return
	end
	s.done = true -- the trade ID can only run once
	local aData, bData = DataService.get(s.a), DataService.get(s.b)
	if not aData or not bData or not valid(s.a, s.offers[s.a]) or not valid(s.b, s.offers[s.b]) then
		close(s, "Something changed; the trade was cancelled.")
		return
	end
	local aFruitCount = #aData.fruit.stored - #s.offers[s.a].fruits + #s.offers[s.b].fruits
	local bFruitCount = #bData.fruit.stored - #s.offers[s.b].fruits + #s.offers[s.a].fruits
	if aFruitCount > aData.storageSlots or bFruitCount > bData.storageSlots then
		close(s, "Not enough fruit storage for that trade.")
		return
	end

	-- Take everything out of both sides first, then hand it over: one transaction.
	local function takeOut(data: DataService.PlayerData, offer: Offer): { any }
		data.gold -= offer.gold
		for item, n in offer.items do
			data.items[item] -= n
		end
		local fruits = {}
		table.sort(offer.fruits, function(x, y)
			return x > y -- remove from the end so indexes stay valid
		end)
		for _, index in offer.fruits do
			table.insert(fruits, table.remove(data.fruit.stored, index))
		end
		return fruits
	end
	local function putIn(data: DataService.PlayerData, offer: Offer, fruits: { any })
		data.gold += offer.gold
		for item, n in offer.items do
			data.items[item] = (data.items[item] or 0) + n
		end
		for _, f in fruits do
			table.insert(data.fruit.stored, f)
		end
	end
	local aFruits = takeOut(aData, s.offers[s.a])
	local bFruits = takeOut(bData, s.offers[s.b])
	putIn(aData, s.offers[s.b], bFruits)
	putIn(bData, s.offers[s.a], aFruits)

	-- Gold changed directly: refresh the HUD values.
	ProgressionService.addGold(s.a, 0)
	ProgressionService.addGold(s.b, 0)
	FruitSpawnService.refreshInventory(s.a)
	FruitSpawnService.refreshInventory(s.b)

	local log = {
		id = s.id,
		t = os.time(),
		a = s.a.UserId,
		b = s.b.UserId,
		aGave = s.offers[s.a],
		bGave = s.offers[s.b],
		aFruits = #aFruits,
		bFruits = #bFruits,
	}
	task.spawn(function()
		Store.update("TradeLog_v1", s.id, function()
			return log
		end)
		local value = s.offers[s.a].gold + s.offers[s.b].gold
		local function gives(o: Offer): boolean
			return o.gold > 0 or next(o.items) ~= nil or #o.fruits > 0
		end
		local lopsided = gives(s.offers[s.a]) ~= gives(s.offers[s.b])
		if value >= EconomyConfig.ReviewGold or (lopsided and (#aFruits + #bFruits) > 0) then
			Store.update("ReviewQueue_v1", `trade:{s.id}`, function()
				return { kind = "trade", log = log }
			end)
		end
	end)
	AnnounceService.toPlayers({ s.a, s.b }, { text = "Trade complete.", color = Color3.fromRGB(150, 230, 150), seconds = 3 })
	close(s, nil)
end

local handlers: { [string]: (Player, any) -> () } = {}

handlers.Request = function(player, p)
	if require(script.Parent.Parent.Util.FeatureFlags).get("trading") == false then
		AnnounceService.toPlayer(player, { text = "Trading is paused for maintenance.", seconds = 3 })
		return
	end
	local target = type(p.userId) == "number" and Players:GetPlayerByUserId(p.userId)
	if not target or target == player or sessions[player] or sessions[target] then
		return
	end
	for _, who in { player, target } do
		local ok, why = eligible(who)
		if not ok then
			AnnounceService.toPlayer(player, { text = if who == player then why :: string else `{target.DisplayName} can't trade yet.`, seconds = 3 })
			return
		end
	end
	requests[target] = { from = player, expires = os.clock() + 30 }
	remote:FireClient(target, "Request", { from = player.DisplayName })
end

handlers.Accept = function(player)
	local req = requests[player]
	requests[player] = nil
	if not req or req.expires < os.clock() or req.from.Parent ~= Players or sessions[player] or sessions[req.from] then
		return
	end
	local s: Session = {
		id = HttpService:GenerateGUID(false),
		a = req.from,
		b = player,
		offers = { [req.from] = emptyOffer(), [player] = emptyOffer() },
		confirms = { [req.from] = 0, [player] = 0 },
		lockedUntil = os.clock() + EconomyConfig.TradeLockSeconds,
		done = false,
	}
	sessions[player], sessions[req.from] = s, s
	push(s)
end

handlers.Offer = function(player, p)
	local s = sessions[player]
	if not s or s.done then
		return
	end
	local offer: Offer = emptyOffer()
	offer.gold = math.floor(tonumber(p.gold) or 0)
	if type(p.items) == "table" then
		for item, n in p.items do
			if type(item) == "string" and type(n) == "number" and n > 0 then
				offer.items[item] = math.floor(n)
			end
		end
	end
	if type(p.fruits) == "table" then
		for _, index in p.fruits do
			if type(index) == "number" then
				table.insert(offer.fruits, math.floor(index))
			end
		end
	end
	if not valid(player, offer) then
		AnnounceService.toPlayer(player, { text = "You can't offer that (bound fruit, trophy, or not enough).", seconds = 3 })
		return
	end
	s.offers[player] = offer
	s.confirms[s.a], s.confirms[s.b] = 0, 0
	s.lockedUntil = os.clock() + EconomyConfig.TradeLockSeconds
	push(s)
end

handlers.Confirm = function(player)
	local s = sessions[player]
	if not s or s.done or os.clock() < s.lockedUntil then
		return
	end
	s.confirms[player] = math.min(2, s.confirms[player] + 1)
	if s.confirms[s.a] >= 2 and s.confirms[s.b] >= 2 then
		execute(s)
	else
		push(s)
	end
end

handlers.Cancel = function(player)
	local s = sessions[player]
	if s then
		close(s, `{player.DisplayName} cancelled.`)
	end
	requests[player] = nil
end

function TradeService.init()
	remote = Net.get("Trade")
end

function TradeService.start()
	remote.OnServerEvent:Connect(function(player, action, payload)
		if type(action) == "string" and allow(player) and handlers[action] then
			handlers[action](player, if type(payload) == "table" then payload else {})
		end
	end)
	Players.PlayerRemoving:Connect(function(player)
		local s = sessions[player]
		if s then
			close(s, "The other player left.")
		end
		requests[player] = nil
	end)
end

return TradeService
