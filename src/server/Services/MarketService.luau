--!strict
--[[
	The Grand Bazaar (design doc, section 10): in Port Saltmere, with branch boards on every
	island a crew has claimed (the Crew Boards there).

	  Listings   items for gold, 48 hours, a 2–5% listing fee that leaves the economy
	  Buy orders gold held in escrow; sellers fill them from their inventory
	  Auctions   Relic Fruits sell by sealed bid over 1 hour, so no one seller can corner prices
	  History    a 30-day price history for every item
	  Tax        sales on a claimed island pay 3% to the crew holding its tower

	Records live in the "Bazaar_v1" store and are changed with UpdateAsync, so a listing can only
	be bought once. A shared MemoryStore index lets every server browse them; payouts for
	offline sellers wait in "BazaarPayouts_v1" and are collected on the next login.
]]

local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local CollectionService = game:GetService("CollectionService")
local MemoryStoreService = game:GetService("MemoryStoreService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local EconomyConfig = require(Shared.Config.EconomyConfig)

local Store = require(script.Parent.Parent.Util.Store)
local DataService = require(script.Parent.DataService)
local ProgressionService = require(script.Parent.ProgressionService)
local AnnounceService = require(script.Parent.AnnounceService)
local CrewService = require(script.Parent.CrewService)
local TerritoryService = require(script.Parent.TerritoryService)
local FruitSpawnService = require(script.Parent.FruitSpawnService)

local STORE = "Bazaar_v1"
local PAYOUTS = "BazaarPayouts_v1"
local HISTORY = "PriceHistory_v1"
local BOARD_RANGE = 14

local MarketService = {}

local soldEvent = Instance.new("BindableEvent")
MarketService.Sold = soldEvent.Event -- (item, count, total)

local remote: RemoteEvent
local allow = Net.rateLimiter(3, 6)
local useMemory = true
local memIndex: { [string]: { [string]: { value: any, sort: number, expires: number } } } = {}

----------------------------------------------------------------------------
-- shared index (MemoryStore, or in-memory in Studio)

local function put(map: string, key: string, value: any, sort: number, ttl: number)
	if useMemory then
		local ok = pcall(function()
			MemoryStoreService:GetSortedMap(map):SetAsync(key, value, math.min(ttl, 3888000), sort)
		end)
		if ok then
			return
		end
	end
	memIndex[map] = memIndex[map] or {}
	memIndex[map][key] = { value = value, sort = sort, expires = os.time() + ttl }
end

local function remove(map: string, key: string)
	if useMemory then
		pcall(function()
			MemoryStoreService:GetSortedMap(map):RemoveAsync(key)
		end)
	end
	if memIndex[map] then
		memIndex[map][key] = nil
	end
end

local function range(map: string, count: number, descending: boolean?): { { key: string, value: any, sort: number } }
	local list = {}
	if useMemory then
		local ok, items = pcall(function()
			return MemoryStoreService:GetSortedMap(map):GetRangeAsync(if descending then Enum.SortDirection.Descending else Enum.SortDirection.Ascending, count)
		end)
		if ok and items then
			for _, item in items do
				table.insert(list, { key = item.key, value = item.value, sort = item.sortKey or 0 })
			end
			return list
		end
	end
	for key, entry in memIndex[map] or {} do
		if entry.expires > os.time() then
			table.insert(list, { key = key, value = entry.value, sort = entry.sort })
		end
	end
	table.sort(list, function(a, b)
		return if descending then a.sort > b.sort else a.sort < b.sort
	end)
	while #list > count do
		table.remove(list)
	end
	return list
end

----------------------------------------------------------------------------
-- payouts and history

local function payout(userId: number, gold: number, items: { [string]: number }?, fruits: { any }?, refund: boolean?)
	local player = Players:GetPlayerByUserId(userId)
	local data = player and DataService.get(player)
	if player and data then
		if gold > 0 then
			ProgressionService.addGold(player, gold, refund, true) -- from other players
		end
		for item, n in items or {} do
			data.items[item] = (data.items[item] or 0) + n
		end
		for _, f in fruits or {} do
			table.insert(data.fruit.stored, f) -- may exceed storage; they can sell or eat down
		end
		if fruits and #fruits > 0 then
			FruitSpawnService.refreshInventory(player)
		end
		return
	end
	Store.update(PAYOUTS, tostring(userId), function(old)
		local p = if type(old) == "table" then old else { gold = 0, items = {}, fruits = {} }
		p.gold += gold
		for item, n in items or {} do
			p.items[item] = (p.items[item] or 0) + n
		end
		for _, f in fruits or {} do
			table.insert(p.fruits, f)
		end
		return p
	end)
end

local function claim(player: Player)
	local got = nil
	Store.update(PAYOUTS, tostring(player.UserId), function(old)
		got = old
		return if type(old) == "table" then { gold = 0, items = {}, fruits = {} } else nil
	end)
	if type(got) == "table" and (got.gold > 0 or next(got.items) or #got.fruits > 0) then
		payout(player.UserId, got.gold, got.items, got.fruits)
		AnnounceService.toPlayer(player, { text = `Bazaar payouts collected: {got.gold} gold and your goods.`, color = Color3.fromRGB(255, 220, 110), seconds = 4 })
	end
end

local function recordSale(item: string, unitPrice: number)
	local day = os.date("!%Y%m%d") :: string
	Store.update(HISTORY, item, function(old)
		local h = if type(old) == "table" then old else {}
		local d = h[day] or { sum = 0, n = 0, min = unitPrice, max = unitPrice }
		d.sum += unitPrice
		d.n += 1
		d.min = math.min(d.min, unitPrice)
		d.max = math.max(d.max, unitPrice)
		h[day] = d
		-- Keep 30 days.
		local days = {}
		for k in h do
			table.insert(days, k)
		end
		table.sort(days)
		while #days > EconomyConfig.HistoryDays do
			h[table.remove(days, 1) :: string] = nil
		end
		return h
	end)
end

-- Seller's share after the island's tower tax.
local function settle(sellerId: number, island: string?, total: number): number
	local crewId, share = nil, 0
	if island then
		crewId, share = TerritoryService.taxFor(island)
	end
	local tax = math.floor(total * share)
	if crewId and tax > 0 then
		CrewService.addTreasury(crewId, tax, "Bazaar", `Tax on {island}`)
	end
	payout(sellerId, total - tax)
	return tax
end

----------------------------------------------------------------------------
-- access

local function boardIsland(player: Player): string?
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root then
		return nil
	end
	for _, board in CollectionService:GetTagged("CrewBoard") do
		if board:IsA("BasePart") and (board.Position - root.Position).Magnitude <= BOARD_RANGE then
			local island = board:FindFirstAncestorWhichIsA("Model")
			while island and island.Parent and island.Parent.Name ~= "Islands" do
				island = island.Parent:FindFirstAncestorWhichIsA("Model")
			end
			local name = island and island.Name
			if name and (name == "Port Saltmere" or select(1, TerritoryService.taxFor(name)) ~= nil) then
				return name
			end
		end
	end
	return nil
end

local function track(data: DataService.PlayerData, id: string, add: boolean)
	local i = table.find(data.marketIds, id)
	if add and not i then
		table.insert(data.marketIds, id)
	elseif not add and i then
		table.remove(data.marketIds, i)
	end
end

----------------------------------------------------------------------------
-- actions

local handlers: { [string]: (Player, DataService.PlayerData, any, string) -> () } = {}

handlers.Browse = function(player, _data, p)
	local item = p.item
	if type(item) ~= "string" then
		return
	end
	local sales = {}
	for _, entry in range(`BzSale_{item}`, 20) do
		table.insert(sales, entry.value)
	end
	local orders = {}
	for _, entry in range(`BzOrder_{item}`, 10, true) do
		table.insert(orders, entry.value)
	end
	local auctions = {}
	if item == "fruits" then
		for _, entry in range("BzAuction", 20) do
			table.insert(auctions, entry.value)
		end
	end
	local history = Store.get(HISTORY, item)
	remote:FireClient(player, "Browse", { item = item, sales = sales, orders = orders, auctions = auctions, history = history })
end

handlers.List = function(player, data, p, island)
	local item, count, price = p.item, tonumber(p.count), tonumber(p.price)
	if type(item) ~= "string" or not EconomyConfig.tradeable(item) or not count or not price or count < 1 or price < 1 or count % 1 ~= 0 or price % 1 ~= 0 then
		return
	end
	if (data.items[item] or 0) < count then
		return
	end
	local total = count * price
	local fee = EconomyConfig.listingFee(total)
	if not ProgressionService.addGold(player, -fee) then
		AnnounceService.toPlayer(player, { text = `The listing fee is {fee} gold.`, seconds = 3 })
		return
	end
	data.items[item] -= count
	local id = HttpService:GenerateGUID(false)
	local expires = os.time() + EconomyConfig.ListingHours * 3600
	local record = { id = id, kind = "sale", seller = player.UserId, sellerName = player.DisplayName, item = item, count = count, price = price, island = island, created = os.time(), expires = expires, state = "open" }
	Store.update(STORE, id, function()
		return record
	end)
	put(`BzSale_{item}`, id, { id = id, item = item, count = count, price = price, seller = player.DisplayName }, price, expires - os.time())
	put("BzExpiry", id, { id = id }, expires, expires - os.time() + 3600)
	track(data, id, true)
	AnnounceService.toPlayer(player, { text = `Listed {count} {(string.gsub(item, "_", " "))} at {price} each (fee {fee}).`, seconds = 3 })
end

handlers.Buy = function(player, data, p)
	local id = p.id
	if type(id) ~= "string" then
		return
	end
	local record = Store.get(STORE, id)
	if type(record) ~= "table" or record.kind ~= "sale" or record.state ~= "open" or record.seller == player.UserId then
		return
	end
	local total = record.count * record.price
	if data.gold < total then
		AnnounceService.toPlayer(player, { text = `You need {total} gold.`, seconds = 3 })
		return
	end
	-- Take the gold first; the record flip decides who gets it.
	ProgressionService.addGold(player, -total)
	local won = Store.update(STORE, id, function(old)
		if type(old) ~= "table" or old.state ~= "open" then
			return nil
		end
		old.state = "sold"
		old.buyer = player.UserId
		return old
	end)
	if not won then
		ProgressionService.addGold(player, total, true) -- someone was faster: refund
		AnnounceService.toPlayer(player, { text = "Already sold.", seconds = 2 })
		return
	end
	data.items[record.item] = (data.items[record.item] or 0) + record.count
	remove(`BzSale_{record.item}`, id)
	remove("BzExpiry", id)
	settle(record.seller, record.island, total)
	recordSale(record.item, record.price)
	soldEvent:Fire(record.item, record.count, total)
	AnnounceService.toPlayer(player, { text = `Bought {record.count} {(string.gsub(record.item, "_", " "))}.`, seconds = 3 })
end

handlers.Order = function(player, data, p)
	local item, count, price = p.item, tonumber(p.count), tonumber(p.price)
	if type(item) ~= "string" or not EconomyConfig.tradeable(item) or not count or not price or count < 1 or price < 1 or count % 1 ~= 0 or price % 1 ~= 0 then
		return
	end
	local escrow = count * price
	if not ProgressionService.addGold(player, -escrow) then
		AnnounceService.toPlayer(player, { text = `A buy order holds {escrow} gold in escrow.`, seconds = 3 })
		return
	end
	local id = HttpService:GenerateGUID(false)
	local expires = os.time() + EconomyConfig.ListingHours * 3600
	Store.update(STORE, id, function()
		return { id = id, kind = "order", buyer = player.UserId, buyerName = player.DisplayName, item = item, count = count, price = price, filled = 0, created = os.time(), expires = expires, state = "open" }
	end)
	put(`BzOrder_{item}`, id, { id = id, item = item, count = count, price = price, buyer = player.DisplayName }, price, expires - os.time())
	put("BzExpiry", id, { id = id }, expires, expires - os.time() + 3600)
	track(data, id, true)
end

handlers.Fill = function(player, data, p, island)
	local id, count = p.id, tonumber(p.count)
	if type(id) ~= "string" or not count or count < 1 or count % 1 ~= 0 then
		return
	end
	local record = Store.get(STORE, id)
	if type(record) ~= "table" or record.kind ~= "order" or record.state ~= "open" or record.buyer == player.UserId then
		return
	end
	count = math.min(count, record.count - record.filled)
	if count < 1 or (data.items[record.item] or 0) < count then
		return
	end
	local filled = 0
	local updated = Store.update(STORE, id, function(old)
		if type(old) ~= "table" or old.state ~= "open" then
			return nil
		end
		filled = math.min(count, old.count - old.filled)
		if filled < 1 then
			return nil
		end
		old.filled += filled
		if old.filled >= old.count then
			old.state = "filled"
		end
		return old
	end)
	if not updated or filled < 1 then
		return
	end
	data.items[record.item] -= filled
	settle(player.UserId, island, filled * record.price)
	payout(record.buyer, 0, { [record.item] = filled })
	recordSale(record.item, record.price)
	if updated.state == "filled" then
		remove(`BzOrder_{record.item}`, id)
		remove("BzExpiry", id)
	end
	soldEvent:Fire(record.item, filled, filled * record.price)
end

handlers.Auction = function(player, data, p, island)
	local index, minBid = tonumber(p.index), tonumber(p.minBid)
	local entry = index and data.fruit.stored[index]
	if not entry or not minBid or minBid < 1 or minBid % 1 ~= 0 then
		return
	end
	if entry.boundUntil and entry.boundUntil > os.time() then
		AnnounceService.toPlayer(player, { text = "That fruit is still bound to you.", seconds = 3 })
		return
	end
	local fee = EconomyConfig.listingFee(minBid)
	if not ProgressionService.addGold(player, -fee) then
		return
	end
	table.remove(data.fruit.stored, index :: number)
	FruitSpawnService.refreshInventory(player)
	local id = HttpService:GenerateGUID(false)
	local expires = os.time() + EconomyConfig.AuctionMinutes * 60
	Store.update(STORE, id, function()
		return { id = id, kind = "auction", seller = player.UserId, sellerName = player.DisplayName, fruit = { id = entry.id, rarity = entry.rarity, foundAt = entry.foundAt }, minBid = minBid, island = island, created = os.time(), expires = expires, state = "open", bids = {} }
	end)
	put("BzAuction", id, { id = id, fruit = entry.id, rarity = entry.rarity, minBid = minBid, ends = expires, seller = player.DisplayName }, expires, expires - os.time() + 600)
	put("BzExpiry", id, { id = id }, expires, expires - os.time() + 3600)
	track(data, id, true)
	AnnounceService.toAll({ text = `A {entry.rarity} Relic Fruit is up for sealed bids at the Grand Bazaar.`, seconds = 4 })
end

handlers.Bid = function(player, data, p)
	local id, amount = p.id, tonumber(p.amount)
	if type(id) ~= "string" or not amount or amount % 1 ~= 0 then
		return
	end
	local record = Store.get(STORE, id)
	if type(record) ~= "table" or record.kind ~= "auction" or record.state ~= "open" or record.seller == player.UserId or os.time() >= record.expires then
		return
	end
	local previous = record.bids[tostring(player.UserId)] or 0
	if amount < record.minBid or amount <= previous then
		return
	end
	-- Escrow only the difference from your previous sealed bid.
	if not ProgressionService.addGold(player, -(amount - previous)) then
		AnnounceService.toPlayer(player, { text = "Not enough gold for that bid.", seconds = 3 })
		return
	end
	local ok = Store.update(STORE, id, function(old)
		if type(old) ~= "table" or old.state ~= "open" or os.time() >= old.expires then
			return nil
		end
		old.bids[tostring(player.UserId)] = amount
		return old
	end)
	if not ok then
		ProgressionService.addGold(player, amount - previous, true)
		return
	end
	track(data, id, true)
	AnnounceService.toPlayer(player, { text = `Sealed bid placed: {amount} gold.`, seconds = 3 })
end

handlers.Cancel = function(player, data, p)
	local id = p.id
	if type(id) ~= "string" or not table.find(data.marketIds, id) then
		return
	end
	local before = nil
	Store.update(STORE, id, function(old)
		if type(old) ~= "table" or old.state ~= "open" or old.kind == "auction" then
			return nil
		end
		if (old.kind == "sale" and old.seller ~= player.UserId) or (old.kind == "order" and old.buyer ~= player.UserId) then
			return nil
		end
		before = table.clone(old)
		old.state = "cancelled"
		return old
	end)
	local r = before :: any
	if not r then
		return
	end
	if r.kind == "sale" then
		data.items[r.item] = (data.items[r.item] or 0) + r.count
		remove(`BzSale_{r.item}`, id)
	else
		ProgressionService.addGold(player, (r.count - r.filled) * r.price, true)
		remove(`BzOrder_{r.item}`, id)
	end
	remove("BzExpiry", id)
	track(data, id, false)
end

handlers.Mine = function(player, data)
	local list = {}
	for _, id in data.marketIds do
		local r = Store.get(STORE, id)
		if type(r) == "table" then
			table.insert(list, {
				id = id,
				kind = r.kind,
				item = r.item or (r.fruit and r.fruit.id),
				count = r.count,
				price = r.price or r.minBid,
				state = r.state,
				myBid = r.bids and r.bids[tostring(player.UserId)],
				ends = r.expires,
			})
		end
	end
	remote:FireClient(player, "Mine", { list = list })
end

handlers.Claim = function(player)
	claim(player)
end

----------------------------------------------------------------------------
-- expiry: listings return, orders refund, auctions resolve

local function resolve(id: string)
	local before = nil
	Store.update(STORE, id, function(old)
		if type(old) ~= "table" or old.state ~= "open" or os.time() < old.expires then
			return nil
		end
		before = table.clone(old)
		old.state = "closed"
		return old
	end)
	local r = before :: any
	remove("BzExpiry", id)
	if not r then
		return
	end
	if r.kind == "sale" then
		remove(`BzSale_{r.item}`, id)
		payout(r.seller, 0, { [r.item] = r.count })
	elseif r.kind == "order" then
		remove(`BzOrder_{r.item}`, id)
		payout(r.buyer, (r.count - r.filled) * r.price, nil, nil, true)
	elseif r.kind == "auction" then
		remove("BzAuction", id)
		local best, bestAmount = nil, 0
		for uid, amount in r.bids do
			if amount > bestAmount then
				best, bestAmount = uid, amount
			end
		end
		for uid, amount in r.bids do
			if uid ~= best then
				payout(tonumber(uid) :: number, amount, nil, nil, true) -- refund losing bids
			end
		end
		if best then
			payout(tonumber(best) :: number, 0, nil, { r.fruit })
			local fee = EconomyConfig.listingFee(bestAmount)
			settle(r.seller, r.island, bestAmount - fee)
			recordSale(`fruit_{r.fruit.id}`, bestAmount)
			soldEvent:Fire(`fruit_{r.fruit.id}`, 1, bestAmount)
		else
			payout(r.seller, 0, nil, { r.fruit }) -- no bids: the fruit comes back
		end
	end
end

function MarketService.init()
	remote = Net.get("Market")
end

function MarketService.start()
	useMemory = pcall(function()
		MemoryStoreService:GetSortedMap("BzProbe"):GetAsync("probe")
	end)

	remote.OnServerEvent:Connect(function(player, action, payload)
		if type(action) ~= "string" or not allow(player) then
			return
		end
		local data = DataService.get(player)
		local handler = handlers[action]
		if not data or not handler then
			return
		end
		if require(script.Parent.Parent.Util.FeatureFlags).get("market") == false then
			AnnounceService.toPlayer(player, { text = "The Grand Bazaar is closed for maintenance.", seconds = 3 })
			return
		end
		local island = boardIsland(player)
		if not island and action ~= "Claim" and action ~= "Mine" then
			AnnounceService.toPlayer(player, { text = "Trade at the Grand Bazaar (Port Saltmere) or a Crew Board on a claimed island.", seconds = 4 })
			return
		end
		handler(player, data, if type(payload) == "table" then payload else {}, island or "")
	end)

	-- The Bazaar stall in Port Saltmere: prompts on every Crew Board open the market where allowed.
	for _, board in CollectionService:GetTagged("CrewBoard") do
		if board:IsA("BasePart") then
			local prompt = Instance.new("ProximityPrompt")
			prompt.ActionText = "Grand Bazaar"
			prompt.ObjectText = "Market"
			prompt.KeyboardKeyCode = Enum.KeyCode.Q
			prompt.MaxActivationDistance = 10
			prompt.RequiresLineOfSight = false
			prompt.UIOffset = Vector2.new(0, 60)
			prompt.Parent = board
			prompt.Triggered:Connect(function(player)
				if boardIsland(player) then
					remote:FireClient(player, "Open", {})
				else
					AnnounceService.toPlayer(player, { text = "This island has no Bazaar branch: a crew must claim a tower here.", seconds = 4 })
				end
			end)
		end
	end

	DataService.Loaded:Connect(function(player: Player)
		task.spawn(claim, player)
	end)

	task.spawn(function()
		while true do
			task.wait(60)
			for _, entry in range("BzExpiry", 50) do
				if entry.sort <= os.time() then
					pcall(resolve, entry.key)
				end
			end
		end
	end)
end

return MarketService
