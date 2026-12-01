--!strict
--[[
	Monetization: cosmetic only (design doc, section 10). No fruits, stats, XP boosts, Fate Shards,
	rerolls or loot rolls are ever sold, and paid items are never random. Bought cosmetics can't
	be traded, which keeps real-money value out of the gold economy.

	  Doubloons     developer products (ProcessReceipt is idempotent: receipt IDs are saved)
	  Shop          ship skins, VFX tints, auras, Ledger frames, titles, emotes, outfits
	  Tide Pass     50 tiers per season; free track every 2 tiers, premium track every tier
	  Supporter     game pass: an emblem, a nameplate and a thank-you title
	  Game passes   2x Gold, Triple Blade, 2x Mastery, +3 Fruit Storage, Fast Sailing
	                (EconomyConfig.GamePasses). Owning one sets the player attribute
	                Pass_<key>; the systems that care read that attribute.
	Private servers are set up in the game's settings on the Creator Dashboard.
]]

local Players = game:GetService("Players")
local MarketplaceService = game:GetService("MarketplaceService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local EconomyConfig = require(Shared.Config.EconomyConfig)
local Enemies = require(Shared.Config.Enemies)

local Store = require(script.Parent.Parent.Util.Store)
local DataService = require(script.Parent.DataService)
local ProgressionService = require(script.Parent.ProgressionService)
local AnnounceService = require(script.Parent.AnnounceService)
local EnemyService = require(script.Parent.EnemyService)
local QuestService = require(script.Parent.QuestService)
local FruitSpawnService = require(script.Parent.FruitSpawnService)
local ShipService = require(script.Parent.ShipService)

local MonetizationService = {}

local remote: RemoteEvent
local allow = Net.rateLimiter(3, 6)

local catalog: { [string]: EconomyConfig.Cosmetic } = {}
for _, item in EconomyConfig.Shop do
	catalog[item.id] = item
end

----------------------------------------------------------------------------
-- Tide Pass

local function passSeason(data: DataService.PlayerData)
	local season = Store.season()
	if data.tidePass.season ~= season then
		data.tidePass = { season = season, xp = 0, premium = false, claimed = {} }
	end
end

function MonetizationService.addPassXp(player: Player, amount: number)
	local data = DataService.get(player)
	if not data then
		return
	end
	passSeason(data)
	local before = math.floor(data.tidePass.xp / EconomyConfig.PassXpPerTier)
	data.tidePass.xp = math.min(data.tidePass.xp + amount, EconomyConfig.PassTiers * EconomyConfig.PassXpPerTier)
	local after = math.floor(data.tidePass.xp / EconomyConfig.PassXpPerTier)
	if after > before then
		AnnounceService.toPlayer(player, { text = `Tide Pass tier {after}!`, color = Color3.fromRGB(120, 220, 255), seconds = 3 })
	end
end

----------------------------------------------------------------------------
-- applying cosmetics

local function owns(data: DataService.PlayerData, id: string): boolean
	return data.cosmetics[id] == true
end

local function applyCharacter(player: Player)
	local data = DataService.get(player)
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not data or not character or not root then
		return
	end
	local old = root:FindFirstChild("CosmeticAura")
	if old then
		old:Destroy()
	end
	local aura = data.equipped.aura and catalog[data.equipped.aura]
	if aura then
		-- Cosmetic auras are capped lower than combat effects so fights stay readable.
		local attachment = Instance.new("Attachment")
		attachment.Name = "CosmeticAura"
		attachment.Parent = root
		local emitter = Instance.new("ParticleEmitter")
		emitter.Rate = 4
		emitter.Lifetime = NumberRange.new(2, 3)
		emitter.Speed = NumberRange.new(1, 2)
		emitter.SpreadAngle = Vector2.new(180, 180)
		emitter.Size = NumberSequence.new(0.35)
		emitter.LightEmission = 0.6
		emitter.Color = ColorSequence.new(aura.color or Color3.new(1, 1, 1))
		emitter.Parent = attachment
	end
	local outfit = data.equipped.outfit and catalog[data.equipped.outfit]
	if outfit and outfit.color then
		local colors = character:FindFirstChildOfClass("BodyColors") or Instance.new("BodyColors")
		colors.TorsoColor3 = outfit.color
		colors.LeftArmColor3 = outfit.color
		colors.RightArmColor3 = outfit.color
		colors.Parent = character
	end
	local tint = data.equipped.vfxTint and catalog[data.equipped.vfxTint]
	player:SetAttribute("VfxTint", if tint then tint.color else nil)
	player:SetAttribute("LedgerFrame", data.equipped.frame)
end

local function applyShip(player: Player, model: Model)
	local data = DataService.get(player)
	local skin = data and data.equipped.shipSkin and catalog[data.equipped.shipSkin]
	if not skin or not skin.color or model:GetAttribute("Loaner") then
		return
	end
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			if part.Name == "Plank" or part.Name == "Hull" or part.Name == "Rail" or part.Name == "Transom" then
				part.Color = skin.color
			elseif part.Name == "Sail" then
				part.Color = skin.color:Lerp(Color3.new(1, 1, 1), 0.6)
				part.Transparency = if skin.id == "skin_ghostwood" then 0.35 else part.Transparency
			end
		end
	end
end

----------------------------------------------------------------------------
-- game passes

-- Turns a pass on for this player. One-time bonuses (fruit storage) are applied once per save.
local function grantPass(player: Player, data: DataService.PlayerData, key: string)
	player:SetAttribute(`Pass_{key}`, true)
	if not data.gamePasses[key] then
		data.gamePasses[key] = true
		if key == "FruitStorage" then
			data.storageSlots += EconomyConfig.FruitStorageBonus
		end
	end
end

local function checkPasses(player: Player, data: DataService.PlayerData)
	for _, pass in EconomyConfig.GamePasses do
		-- Owned before: switch it on right away; the check below confirms it.
		if data.gamePasses[pass.key] then
			player:SetAttribute(`Pass_{pass.key}`, true)
		end
		if pass.id ~= 0 then
			local ok, has = pcall(MarketplaceService.UserOwnsGamePassAsync, MarketplaceService, player.UserId, pass.id)
			if ok and has then
				grantPass(player, data, pass.key)
			end
		end
	end
end

local function passList(player: Player): { any }
	local list = {}
	for _, pass in EconomyConfig.GamePasses do
		table.insert(list, {
			key = pass.key,
			name = pass.name,
			text = pass.text,
			icon = pass.icon,
			robux = pass.robux,
			owned = player:GetAttribute(`Pass_{pass.key}`) == true,
			ready = pass.id ~= 0,
		})
	end
	return list
end

local function sendState(player: Player)
	local data = DataService.get(player)
	if not data then
		return
	end
	passSeason(data)
	remote:FireClient(player, "State", {
		doubloons = data.doubloons,
		owned = data.cosmetics,
		equipped = data.equipped,
		pass = data.tidePass,
		packs = EconomyConfig.DoubloonPacks,
		gamePasses = passList(player),
	})
	player:SetAttribute("Doubloons", data.doubloons)
end

----------------------------------------------------------------------------
-- purchases

local function grantProduct(player: Player, data: DataService.PlayerData, productId: number): boolean
	for _, pack in EconomyConfig.DoubloonPacks do
		if pack.productId ~= 0 and pack.productId == productId then
			data.doubloons += pack.doubloons
			return true
		end
	end
	if EconomyConfig.TidePassProductId ~= 0 and productId == EconomyConfig.TidePassProductId then
		passSeason(data)
		data.tidePass.premium = true
		return true
	end
	return false
end

local function processReceipt(receipt: any): Enum.ProductPurchaseDecision
	local player = Players:GetPlayerByUserId(receipt.PlayerId)
	local data = player and DataService.get(player)
	if not player or not data then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	local id = tostring(receipt.PurchaseId)
	if table.find(data.purchases, id) then
		return Enum.ProductPurchaseDecision.PurchaseGranted -- already granted
	end
	if not grantProduct(player, data, receipt.ProductId) then
		warn(`[MonetizationService] unknown product {receipt.ProductId}`)
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	table.insert(data.purchases, id)
	while #data.purchases > 50 do
		table.remove(data.purchases, 1)
	end
	DataService.save(player)
	sendState(player)
	AnnounceService.toPlayer(player, { text = "Thank you for your purchase!", color = Color3.fromRGB(255, 220, 110), seconds = 4 })
	return Enum.ProductPurchaseDecision.PurchaseGranted
end

local function checkSupporter(player: Player, data: DataService.PlayerData)
	if EconomyConfig.SupporterGamePassId == 0 then
		return
	end
	local ok, has = pcall(MarketplaceService.UserOwnsGamePassAsync, MarketplaceService, player.UserId, EconomyConfig.SupporterGamePassId)
	if ok and has then
		for _, id in EconomyConfig.SupporterRewards do
			data.cosmetics[id] = true
		end
		data.titles["Thank You, Sailor"] = true
	end
end

----------------------------------------------------------------------------

local handlers: { [string]: (Player, DataService.PlayerData, any) -> () } = {}

handlers.State = function(player)
	sendState(player)
end

handlers.Buy = function(player, data, p)
	local item = catalog[p.id]
	if not item or owns(data, item.id) then
		return
	end
	if data.doubloons < item.price then
		AnnounceService.toPlayer(player, { text = "Not enough Doubloons.", seconds = 2 })
		return
	end
	data.doubloons -= item.price
	data.cosmetics[item.id] = true
	if item.slot == "title" then
		local title = string.gsub(item.name, "^Title: ", "")
		data.titles[title] = true
	end
	DataService.save(player)
	sendState(player)
end

handlers.Equip = function(player, data, p)
	local slot, id = p.slot, p.id
	if type(slot) ~= "string" then
		return
	end
	if id == false or id == nil then
		data.equipped[slot] = nil
	elseif type(id) == "string" and owns(data, id) and (not catalog[id] or catalog[id].slot == slot) then
		data.equipped[slot] = id
	else
		return
	end
	applyCharacter(player)
	sendState(player)
end

handlers.ClaimTier = function(player, data, p)
	local tier, premium = tonumber(p.tier), p.premium == true
	passSeason(data)
	if not tier or tier < 1 or tier > EconomyConfig.PassTiers or tier % 1 ~= 0 then
		return
	end
	if math.floor(data.tidePass.xp / EconomyConfig.PassXpPerTier) < tier or (premium and not data.tidePass.premium) then
		return
	end
	local reward = EconomyConfig.passReward(tier, premium)
	local key = `{tier}:{premium}`
	if not reward or data.tidePass.claimed[key] then
		return
	end
	data.tidePass.claimed[key] = true
	data.cosmetics[`{reward}_s{data.tidePass.season}`] = true
	sendState(player)
end

handlers.BuyDoubloons = function(player, _data, p)
	local pack = EconomyConfig.DoubloonPacks[tonumber(p.index) or 0]
	if pack and pack.productId ~= 0 then
		MarketplaceService:PromptProductPurchase(player, pack.productId)
	else
		AnnounceService.toPlayer(player, { text = "Doubloon packs aren't set up yet (product IDs in EconomyConfig).", seconds = 4 })
	end
end

handlers.BuyPass = function(player)
	if EconomyConfig.TidePassProductId ~= 0 then
		MarketplaceService:PromptProductPurchase(player, EconomyConfig.TidePassProductId)
	else
		AnnounceService.toPlayer(player, { text = "The Tide Pass product isn't set up yet.", seconds = 4 })
	end
end

handlers.BuyGamePass = function(player, _data, p)
	local pass = type(p.key) == "string" and EconomyConfig.gamePass(p.key)
	if not pass then
		return
	end
	if player:GetAttribute(`Pass_{pass.key}`) == true then
		AnnounceService.toPlayer(player, { text = `You already own {pass.name}.`, seconds = 3 })
	elseif pass.id == 0 then
		AnnounceService.toPlayer(player, { text = `{pass.name} is coming soon.`, seconds = 3 })
	else
		MarketplaceService:PromptGamePassPurchase(player, pass.id)
	end
end

handlers.Emote = function(player, data, p)
	local item = catalog[p.id]
	if not item or item.slot ~= "emote" or not owns(data, item.id) then
		return
	end
	remote:FireAllClients("Emote", { userId = player.UserId, id = item.id, name = item.name })
end

function MonetizationService.init()
	remote = Net.get("Shop")
end

function MonetizationService.start()
	MarketplaceService.ProcessReceipt = processReceipt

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

	-- Passes bought in-game work at once, without rejoining.
	MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(player, passId, purchased)
		local data = DataService.get(player)
		if not purchased or not data then
			return
		end
		for _, pass in EconomyConfig.GamePasses do
			if pass.id ~= 0 and pass.id == passId then
				grantPass(player, data, pass.key)
				DataService.save(player)
				AnnounceService.toPlayer(player, { text = `{pass.name} unlocked. Thank you!`, color = Color3.fromRGB(255, 220, 110), seconds = 5 })
				sendState(player)
			end
		end
	end)
	ProgressionService.addGoldMultiplier(function(player)
		return if player:GetAttribute("Pass_DoubleGold") == true then 2 else 1
	end)

	DataService.Loaded:Connect(function(player: Player, data: DataService.PlayerData)
		checkSupporter(player, data)
		checkPasses(player, data)
		sendState(player)
		player.CharacterAdded:Connect(function()
			task.wait(0.5)
			applyCharacter(player)
		end)
		if player.Character then
			applyCharacter(player)
		end
	end)
	ShipService.Summoned:Connect(applyShip)

	-- Tide Pass XP from play.
	EnemyService.Killed:Connect(function(enemyId: string, players: { Player })
		local def = Enemies.List[enemyId]
		local xp = if def and def.boss then EconomyConfig.PassXp.boss else EconomyConfig.PassXp.kill
		for _, p in players do
			MonetizationService.addPassXp(p, xp)
		end
	end)
	QuestService.QuestDone:Connect(function(player: Player)
		MonetizationService.addPassXp(player, EconomyConfig.PassXp.quest)
	end)
	FruitSpawnService.Claimed:Connect(function(player: Player)
		MonetizationService.addPassXp(player, EconomyConfig.PassXp.fruit)
	end)
end

return MonetizationService
