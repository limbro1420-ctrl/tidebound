--!strict
--[[
	Economy screens:
	  I   inventory, professions and crafting (and trade requests to players nearby)
	  U   the shop: Doubloons, cosmetics, equip slots, emotes and the Tide Pass
	  The Grand Bazaar opens from a Crew Board (Q) in Port Saltmere or on a claimed island.
	  Trades open in a two-sided window when both players agree.
	Everything is decided by the server; these panels only ask.
]]

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local EconomyConfig = require(Shared.Config.EconomyConfig)
local Ui = require(script.Parent.Parent.Ui)

local EconomyController = {}

local player = Players.LocalPlayer :: Player
local professionRemote: RemoteEvent
local tradeRemote: RemoteEvent
local marketRemote: RemoteEvent
local shopRemote: RemoteEvent

local prof: { [string]: any } = {}
local shop: { [string]: any } = {}
local stored: { any } = {}
local trade: { [string]: any }? = nil
local bazaar: { [string]: any } = { item = "driftoak_planks" }

local GOLD = Color3.fromRGB(236, 200, 120)

local function pretty(id: string): string
	return (string.gsub(id, "_", " "))
end

local function text(panel: Frame, s: string, x: number, y: number, w: number, color: Color3?): TextLabel
	local l = Ui.label(panel, s, UDim2.fromScale(w, 0.045), UDim2.fromScale(x, y), color)
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.Font = Enum.Font.Gotham
	return l
end

local function btn(panel: Frame, s: string, x: number, y: number, w: number, fn: () -> ()): TextButton
	return Ui.button(panel, s, UDim2.fromScale(w, 0.045), UDim2.fromScale(x, y), fn)
end

local function box(panel: Frame, placeholder: string, x: number, y: number, w: number): TextBox
	local b = Instance.new("TextBox")
	b.PlaceholderText = placeholder
	b.Text = ""
	b.Size = UDim2.fromScale(w, 0.045)
	b.Position = UDim2.fromScale(x, y)
	b.Parent = panel
	return b
end

local function sortedItems(): { { id: string, n: number } }
	local list = {}
	for id, n in prof.items or {} do
		if n > 0 then
			table.insert(list, { id = id, n = n })
		end
	end
	table.sort(list, function(a, b)
		return a.id < b.id
	end)
	return list
end

----------------------------------------------------------------------------
-- inventory and professions (I)

local function renderInventory()
	local panel = Ui.panel("Inventory", UDim2.fromScale(0.76, 0.76))
	text(panel, `Inventory  ·  {prof.gold or 0} gold`, 0.02, 0.02, 0.4, GOLD)
	local y = 0.08
	for i, entry in sortedItems() do
		if i > 28 then
			break
		end
		local col = (i - 1) % 2
		local row = math.floor((i - 1) / 2)
		local yy = y + row * 0.05
		text(panel, `{pretty(entry.id)} x{entry.n}`, 0.02 + col * 0.24, yy, 0.17)
		if EconomyConfig.Consumables[entry.id] then
			btn(panel, "Use", 0.19 + col * 0.24, yy, 0.05, function()
				professionRemote:FireServer("Use", { item = entry.id })
			end)
		end
	end

	-- Professions.
	local x = 0.52
	text(panel, "Professions (pick 2):", x, 0.02, 0.3, GOLD)
	y = 0.07
	for _, id in EconomyConfig.ProfessionOrder do
		local p = EconomyConfig.Professions[id]
		local known = table.find(prof.chosen or {}, id) ~= nil
		local level = prof.levels and prof.levels[id] and prof.levels[id].level or 1
		text(panel, `{if known then "★ " else ""}{p.name} {level}  ·  {p.text}`, x, y, 0.36)
		if not known then
			btn(panel, "Learn", x + 0.38, y, 0.07, function()
				professionRemote:FireServer("Choose", { profession = id })
			end)
		end
		y += 0.05
	end
	btn(panel, if (prof.respecIn or 0) > 0 then `Respec in {math.ceil(prof.respecIn / 3600)}h` else "Respec professions", x, y, 0.2, function()
		professionRemote:FireServer("Respec")
	end)
	y += 0.07
	text(panel, "Recipes:", x, y, 0.2, GOLD)
	for _, r in EconomyConfig.Recipes do
		if table.find(prof.chosen or {}, r.profession) and y < 0.86 then
			y += 0.045
			local inputs = {}
			for item, n in r.inputs do
				table.insert(inputs, `{n} {pretty(item)}`)
			end
			text(panel, `{r.name} (lv {r.level}): {table.concat(inputs, ", ")}, {r.gold}g`, x, y, 0.38)
			btn(panel, "Craft", x + 0.39, y, 0.06, function()
				professionRemote:FireServer("Craft", { recipe = r.id })
			end)
		end
	end

	-- Trade with someone nearby.
	text(panel, "Trade with:", 0.02, 0.86, 0.1, GOLD)
	local tx = 0.12
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
	for _, other in Players:GetPlayers() do
		local oRoot = other.Character and other.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if other ~= player and root and oRoot and (oRoot.Position - root.Position).Magnitude < 40 and tx < 0.8 then
			btn(panel, other.DisplayName, tx, 0.86, 0.12, function()
				tradeRemote:FireServer("Request", { userId = other.UserId })
			end)
			tx += 0.13
		end
	end
	btn(panel, "Close", 0.02, 0.93, 0.12, function()
		Ui.close(panel)
	end)
end

----------------------------------------------------------------------------
-- trade window

local draft = { gold = 0, items = {} :: { [string]: number }, fruits = {} :: { number } }

local function sendDraft()
	tradeRemote:FireServer("Offer", draft)
end

local function renderTrade()
	local t = trade
	if not t then
		local open = Ui.root():FindFirstChild("Trade")
		if open then
			Ui.close(open)
		end
		return
	end
	local panel = Ui.panel("Trade", UDim2.fromScale(0.7, 0.66))
	local function side(label: string, s: any, x: number)
		text(panel, `{label}: {s.name}  ·  confirmed {s.confirms}/2`, x, 0.03, 0.45, GOLD)
		local y = 0.09
		text(panel, `Gold: {s.gold}`, x, y, 0.4)
		for item, n in s.items do
			y += 0.05
			text(panel, `{pretty(item)} x{n}`, x, y, 0.4)
		end
		for _, f in s.fruits do
			y += 0.05
			text(panel, `Fruit: {pretty(f.id)} ({f.rarity})`, x, y, 0.4, Color3.fromRGB(255, 200, 150))
		end
	end
	side("You", t.mine, 0.03)
	side("Them", t.theirs, 0.52)

	-- Edit your offer.
	local goldBox = box(panel, "Gold to offer", 0.03, 0.62, 0.15)
	btn(panel, "Set gold", 0.19, 0.62, 0.1, function()
		draft.gold = math.max(0, math.floor(tonumber(goldBox.Text) or 0))
		sendDraft()
	end)
	local x = 0.03
	for i, entry in sortedItems() do
		if i > 6 then
			break
		end
		btn(panel, `+{pretty(entry.id)}`, x, 0.69, 0.15, function()
			draft.items[entry.id] = math.min(entry.n, (draft.items[entry.id] or 0) + 1)
			sendDraft()
		end)
		x += 0.155
	end
	x = 0.03
	for index, f in stored do
		btn(panel, `+{pretty(f.id)}`, x, 0.76, 0.15, function()
			if not table.find(draft.fruits, index) then
				table.insert(draft.fruits, index)
			end
			sendDraft()
		end)
		x += 0.155
	end
	local wait = t.lockedFor or 0
	btn(panel, if wait > 0 then `Wait {math.ceil(wait)}s` else "Confirm", 0.3, 0.88, 0.18, function()
		tradeRemote:FireServer("Confirm")
	end)
	btn(panel, "Clear my offer", 0.5, 0.88, 0.18, function()
		draft = { gold = 0, items = {}, fruits = {} }
		sendDraft()
	end)
	btn(panel, "Cancel", 0.7, 0.88, 0.15, function()
		tradeRemote:FireServer("Cancel")
	end)
end

----------------------------------------------------------------------------
-- Grand Bazaar

local function renderBazaar()
	local panel = Ui.panel("Bazaar", UDim2.fromScale(0.78, 0.78))
	local item = bazaar.item
	text(panel, `Grand Bazaar  ·  {pretty(item)}`, 0.02, 0.02, 0.5, GOLD)

	-- Item picker: anything in your inventory, plus Relic Fruits.
	local y = 0.08
	btn(panel, "Relic Fruits (auctions)", 0.02, y, 0.2, function()
		bazaar.item = "fruits"
		marketRemote:FireServer("Browse", { item = "fruits" })
	end)
	for i, entry in sortedItems() do
		if i > 13 then
			break
		end
		btn(panel, pretty(entry.id), 0.02, y + i * 0.05, 0.2, function()
			bazaar.item = entry.id
			marketRemote:FireServer("Browse", { item = entry.id })
		end)
	end

	local x = 0.25
	y = 0.08
	if item == "fruits" then
		text(panel, "Sealed-bid auctions (1 hour; highest bid wins, others refunded):", x, y, 0.5, GOLD)
		for _, a in bazaar.auctions or {} do
			y += 0.05
			text(panel, `{pretty(a.fruit)} ({a.rarity}) · min {a.minBid} · ends in {math.max(0, math.floor((a.ends - os.time()) / 60))}m`, x, y, 0.38)
			local bid = box(panel, "bid", x + 0.39, y, 0.07)
			btn(panel, "Bid", x + 0.47, y, 0.05, function()
				marketRemote:FireServer("Bid", { id = a.id, amount = tonumber(bid.Text) })
			end)
		end
		y += 0.08
		text(panel, "Auction one of your stored fruits:", x, y, 0.4, GOLD)
		for index, f in stored do
			y += 0.05
			text(panel, `{pretty(f.id)} ({f.rarity})`, x, y, 0.2)
			local minBid = box(panel, "min bid", x + 0.22, y, 0.08)
			btn(panel, "Auction", x + 0.31, y, 0.08, function()
				marketRemote:FireServer("Auction", { index = index, minBid = tonumber(minBid.Text) })
			end)
		end
	else
		text(panel, "For sale (cheapest first):", x, y, 0.3, GOLD)
		for _, s in bazaar.sales or {} do
			y += 0.045
			text(panel, `{s.count} @ {s.price}  ·  {s.seller}`, x, y, 0.22)
			btn(panel, "Buy", x + 0.23, y, 0.05, function()
				marketRemote:FireServer("Buy", { id = s.id })
			end)
		end
		local ox, oy = x + 0.3, 0.08
		text(panel, "Buy orders (highest first):", ox, oy, 0.25, GOLD)
		for _, o in bazaar.orders or {} do
			oy += 0.045
			text(panel, `{o.count} @ {o.price}  ·  {o.buyer}`, ox, oy, 0.17)
			btn(panel, "Fill 1", ox + 0.18, oy, 0.06, function()
				marketRemote:FireServer("Fill", { id = o.id, count = 1 })
			end)
		end
		-- 30-day price history.
		local days = {}
		for day, d in bazaar.history or {} do
			table.insert(days, { day = day, avg = math.floor(d.sum / math.max(1, d.n)), min = d.min, max = d.max })
		end
		table.sort(days, function(a, b)
			return a.day > b.day
		end)
		local hy = 0.6
		text(panel, "Price history (daily average, low–high):", x, hy, 0.4, GOLD)
		for i, d in days do
			if i > 5 then
				break
			end
			text(panel, `{d.day}: {d.avg} ({d.min}–{d.max})`, x, hy + i * 0.04, 0.3)
		end
		-- Sell / order forms.
		local fy = 0.86
		local count = box(panel, "count", x, fy, 0.07)
		local price = box(panel, "price each", x + 0.08, fy, 0.1)
		btn(panel, "List for sale", x + 0.19, fy, 0.12, function()
			marketRemote:FireServer("List", { item = item, count = tonumber(count.Text), price = tonumber(price.Text) })
		end)
		btn(panel, "Place buy order", x + 0.32, fy, 0.14, function()
			marketRemote:FireServer("Order", { item = item, count = tonumber(count.Text), price = tonumber(price.Text) })
		end)
	end

	btn(panel, "My listings", 0.02, 0.86, 0.1, function()
		marketRemote:FireServer("Mine")
	end)
	btn(panel, "Collect payouts", 0.13, 0.86, 0.1, function()
		marketRemote:FireServer("Claim")
	end)
	btn(panel, "Close", 0.02, 0.92, 0.1, function()
		Ui.close(panel)
	end)

	if bazaar.mine then
		local mx, my = 0.78, 0.08
		text(panel, "Yours:", mx, my, 0.2, GOLD)
		for _, m in bazaar.mine do
			my += 0.045
			local what = `{m.kind}: {pretty(tostring(m.item))} {m.state}{if m.myBid then ` (bid {m.myBid})` else ""}`
			text(panel, what, mx, my, 0.15)
			if m.state == "open" and m.kind ~= "auction" then
				btn(panel, "X", mx + 0.16, my, 0.03, function()
					marketRemote:FireServer("Cancel", { id = m.id })
				end)
			end
		end
	end
end

----------------------------------------------------------------------------
-- shop and Tide Pass (U)

local function renderShop()
	local panel = Ui.panel("Shop", UDim2.fromScale(0.72, 0.76))
	text(panel, `Shop  ·  {shop.doubloons or 0} Doubloons  ·  cosmetics only, never random`, 0.02, 0.02, 0.6, GOLD)
	for i, pack in shop.packs or {} do
		btn(panel, `{pack.doubloons} Doubloons ({pack.robux} R$)`, 0.02 + (i - 1) * 0.2, 0.08, 0.19, function()
			shopRemote:FireServer("BuyDoubloons", { index = i })
		end)
	end
	local y = 0.15
	for _, item in EconomyConfig.Shop do
		local owned = shop.owned and shop.owned[item.id]
		local equipped = shop.equipped and shop.equipped[item.slot] == item.id
		text(panel, `{item.name}  ·  {item.slot}{if owned then "" else `  ·  {item.price} D`}`, 0.02, y, 0.38, if equipped then GOLD else nil)
		if not owned then
			btn(panel, "Buy", 0.41, y, 0.06, function()
				shopRemote:FireServer("Buy", { id = item.id })
			end)
		elseif item.slot == "emote" then
			btn(panel, "Play", 0.41, y, 0.06, function()
				shopRemote:FireServer("Emote", { id = item.id })
			end)
		elseif item.slot ~= "title" then
			btn(panel, if equipped then "Unequip" else "Equip", 0.41, y, 0.06, function()
				shopRemote:FireServer("Equip", { slot = item.slot, id = if equipped then false else item.id })
			end)
		end
		y += 0.05
	end

	-- Tide Pass.
	local pass = shop.pass or {}
	local tier = math.floor((pass.xp or 0) / EconomyConfig.PassXpPerTier)
	text(panel, `Tide Pass  ·  tier {tier}/{EconomyConfig.PassTiers}  ·  {if pass.premium then "Premium" else "Free track"}`, 0.52, 0.15, 0.45, GOLD)
	if not pass.premium then
		btn(panel, "Unlock premium (499 R$)", 0.52, 0.2, 0.2, function()
			shopRemote:FireServer("BuyPass")
		end)
	end
	local py = 0.26
	local shown = 0
	for t = 1, math.min(tier, EconomyConfig.PassTiers) do
		for _, premium in { false, true } do
			local reward = EconomyConfig.passReward(t, premium)
			local key = `{t}:{premium}`
			if reward and not (pass.claimed and pass.claimed[key]) and (not premium or pass.premium) and shown < 12 then
				shown += 1
				btn(panel, `Claim tier {t} {if premium then "premium" else "free"}`, 0.52, py, 0.22, function()
					shopRemote:FireServer("ClaimTier", { tier = t, premium = premium })
				end)
				py += 0.05
			end
		end
	end
	btn(panel, "Close", 0.02, 0.92, 0.12, function()
		Ui.close(panel)
	end)
end

----------------------------------------------------------------------------

local function waypoint(position: Vector3, label: string)
	local anchor = Instance.new("Part")
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.Transparency = 1
	anchor.Size = Vector3.one
	anchor.Position = position
	anchor.Parent = workspace
	local gui = Instance.new("BillboardGui")
	gui.AlwaysOnTop = true
	gui.Size = UDim2.fromOffset(160, 40)
	gui.Parent = anchor
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Size = UDim2.fromScale(1, 1)
	l.TextScaled = true
	l.Font = Enum.Font.GothamBold
	l.TextColor3 = GOLD
	l.Text = `◆ {label}`
	l.Parent = gui
	task.delay(600, function()
		anchor:Destroy()
	end)
end

local function bubble(userId: number, textValue: string)
	local p = Players:GetPlayerByUserId(userId)
	local head = p and p.Character and p.Character:FindFirstChild("Head")
	if not head then
		return
	end
	local gui = Instance.new("BillboardGui")
	gui.Size = UDim2.fromOffset(200, 40)
	gui.StudsOffset = Vector3.new(0, 3, 0)
	gui.Parent = head
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 0.3
	l.Size = UDim2.fromScale(1, 1)
	l.TextScaled = true
	l.Text = textValue
	l.Parent = gui
	task.delay(3, function()
		gui:Destroy()
	end)
end

local function toggle(name: string, render: () -> (), onOpen: (() -> ())?)
	local open = Ui.root():FindFirstChild(name)
	if open then
		Ui.close(open)
	else
		if onOpen then
			onOpen()
		end
		render()
	end
end

function EconomyController.start()
	professionRemote = Net.get("Profession")
	tradeRemote = Net.get("Trade")
	marketRemote = Net.get("Market")
	shopRemote = Net.get("Shop")

	professionRemote.OnClientEvent:Connect(function(action, payload)
		if type(payload) ~= "table" then
			return
		end
		if action == "State" then
			prof = payload
			if Ui.root():FindFirstChild("Inventory") then
				renderInventory()
			end
		elseif action == "Waypoint" and typeof(payload.position) == "Vector3" then
			waypoint(payload.position, tostring(payload.label))
		end
	end)
	-- Stored fruits come from the fruit inventory messages.
	Net.get("Fruit").OnClientEvent:Connect(function(action, payload)
		if action == "Inventory" and type(payload) == "table" then
			stored = payload.stored or {}
		end
	end)

	tradeRemote.OnClientEvent:Connect(function(action, payload)
		if type(payload) ~= "table" then
			return
		end
		if action == "Request" then
			local panel = Ui.panel("TradeRequest", UDim2.fromScale(0.3, 0.18))
			panel.Position = UDim2.fromScale(0.5, 0.3)
			Ui.label(panel, `{payload.from} wants to trade`, UDim2.fromScale(0.9, 0.35), UDim2.fromScale(0.05, 0.08), GOLD)
			Ui.button(panel, "Open trade", UDim2.fromScale(0.4, 0.3), UDim2.fromScale(0.06, 0.58), function()
				tradeRemote:FireServer("Accept")
				Ui.close(panel)
			end)
			Ui.button(panel, "Decline", UDim2.fromScale(0.4, 0.3), UDim2.fromScale(0.54, 0.58), function()
				Ui.close(panel)
			end)
		elseif action == "Session" then
			trade = payload
			professionRemote:FireServer("State")
			renderTrade()
		elseif action == "Closed" then
			trade = nil
			draft = { gold = 0, items = {}, fruits = {} }
			renderTrade()
			if payload.reason then
				Ui.banner(tostring(payload.reason), Color3.fromRGB(255, 180, 140), 3)
			end
		end
	end)

	marketRemote.OnClientEvent:Connect(function(action, payload)
		if type(payload) ~= "table" then
			return
		end
		if action == "Open" then
			professionRemote:FireServer("State")
			marketRemote:FireServer("Browse", { item = bazaar.item })
			renderBazaar()
		elseif action == "Browse" then
			bazaar.item = payload.item
			bazaar.sales = payload.sales
			bazaar.orders = payload.orders
			bazaar.auctions = payload.auctions
			bazaar.history = payload.history
			if Ui.root():FindFirstChild("Bazaar") then
				renderBazaar()
			end
		elseif action == "Mine" then
			bazaar.mine = payload.list
			if Ui.root():FindFirstChild("Bazaar") then
				renderBazaar()
			end
		end
	end)

	shopRemote.OnClientEvent:Connect(function(action, payload)
		if type(payload) ~= "table" then
			return
		end
		if action == "State" then
			shop = payload
			if Ui.root():FindFirstChild("Shop") then
				renderShop()
			end
		elseif action == "Emote" then
			bubble(payload.userId, `* {payload.name} *`)
		end
	end)

	Ui.button(Ui.root(), "Shop", UDim2.fromOffset(110, 36), UDim2.new(0, 602, 1, -56), function()
		toggle("Shop", renderShop, function()
			shopRemote:FireServer("State")
		end)
	end)
	UserInputService.InputBegan:Connect(function(input, processed)
		if processed then
			return
		end
		if input.KeyCode == Enum.KeyCode.I then
			toggle("Inventory", renderInventory, function()
				professionRemote:FireServer("State")
			end)
		elseif input.KeyCode == Enum.KeyCode.U then
			toggle("Shop", renderShop, function()
				shopRemote:FireServer("State")
			end)
		end
	end)
end

return EconomyController
