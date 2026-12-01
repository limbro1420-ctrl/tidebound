--!strict
-- Economy, professions and monetization (design doc, section 10).

local EconomyConfig = {}

----------------------------------------------------------------------------
-- trading and the Grand Bazaar

EconomyConfig.TradeMinLevel = 30
EconomyConfig.TradeMinAccountDays = 7
EconomyConfig.TradeLockSeconds = 5 -- after any change, both must wait before confirming
EconomyConfig.ReviewGold = 250000 -- trades worth more than this go to the review queue

EconomyConfig.ListingHours = 48
EconomyConfig.AuctionMinutes = 60
function EconomyConfig.listingFee(price: number): number
	-- 2% for small listings up to 5% for big ones: gold leaving the economy.
	local rate = if price < 10000 then 0.02 elseif price < 100000 then 0.03 elseif price < 1000000 then 0.04 else 0.05
	return math.max(1, math.floor(price * rate))
end
EconomyConfig.HistoryDays = 30

----------------------------------------------------------------------------
-- professions: choose 2 of 6, respec once a week, 50 levels each

EconomyConfig.Professions = {
	shipwright = { name = "Shipwright", gathers = { "timber", "ore" }, text = "Ship parts; legendary components at 50" },
	blacksmith = { name = "Blacksmith", gathers = { "ore" }, text = "Weapons and Relic Gear" },
	alchemist = { name = "Alchemist", gathers = { "herb" }, text = "Potions, Purge Tonics, elemental ammo" },
	cook = { name = "Cook", gathers = { "fish", "herb" }, text = "Meals that buff you for 30–60 minutes" },
	cartographer = { name = "Cartographer", gathers = { "lore" }, text = "Treasure maps, Vagrant Isle charts" },
	tailor = { name = "Tailor", gathers = { "fibre" }, text = "Coats, sail cloth, banner fabric (cosmetic)" },
} :: { [string]: { name: string, gathers: { string }, text: string } }
EconomyConfig.ProfessionOrder = { "shipwright", "blacksmith", "alchemist", "cook", "cartographer", "tailor" }
EconomyConfig.MaxProfessions = 2
EconomyConfig.ProfessionMax = 50
EconomyConfig.RespecDays = 7
function EconomyConfig.professionXp(level: number): number
	return 40 + level * 12
end
-- Profession perks: +1 extra yield at 10 and 30, and a crafting discount at 25.
EconomyConfig.YieldBonusLevels = { 10, 30 }

-- Common gathering materials (every island has some), besides each island's unique resource.
EconomyConfig.Materials = {
	timber = { item = "timber", name = "Timber" },
	ore = { item = "iron_ore", name = "Iron ore" },
	herb = { item = "sea_herb", name = "Sea herb" },
	fish = { item = "fish", name = "Fish" },
	fibre = { item = "palm_fibre", name = "Palm fibre" },
	lore = { item = "lore_page", name = "Lore page" },
} :: { [string]: { item: string, name: string } }

export type Recipe = {
	id: string,
	name: string,
	profession: string,
	level: number,
	inputs: { [string]: number },
	gold: number,
	output: string,
	count: number,
	text: string?,
}

local function r(id: string, name: string, profession: string, level: number, inputs: { [string]: number }, gold: number, output: string?, count: number?, text: string?): Recipe
	return { id = id, name = name, profession = profession, level = level, inputs = inputs, gold = gold, output = output or id, count = count or 1, text = text }
end

EconomyConfig.Recipes = {
	-- Shipwright
	r("driftoak_planks", "Driftoak planks (x3)", "shipwright", 1, { timber = 4 }, 10, nil, 3, "Repairs ships (H aboard)"),
	r("tempered_iron", "Tempered iron", "shipwright", 8, { iron_ore = 4 }, 40),
	r("brass_gears", "Brass gears", "shipwright", 20, { iron_ore = 3, tempered_iron = 1 }, 120),
	r("bastion_steel", "Bastion steel", "shipwright", 35, { tempered_iron = 4, cinder_ore = 2 }, 600),
	r("everfrost_ram", "Everfrost Ram (legendary)", "shipwright", 50, { everfrost_shards = 30, bastion_steel = 10, trophy_glacier_titan = 1 }, 50000),
	r("leviathan_spine_keel", "Leviathan Spine Keel (legendary)", "shipwright", 50, { abyssal_pearl = 25, bastion_steel = 12 }, 60000),
	r("sun_kings_figurehead", "Sun-King's Figurehead (legendary)", "shipwright", 50, { sunglass = 40, trophy_sandglass_sultan = 1, moonsteel = 6 }, 55000),
	-- Blacksmith (Relic Gear pieces; stats live in GearConfig)
	r("gear_tidecaller_weapon", "Tidecaller Blade", "blacksmith", 5, { iron_ore = 6, tempered_iron = 2 }, 200),
	r("gear_tidecaller_coat", "Tidecaller Coat", "blacksmith", 10, { iron_ore = 4, palm_fibre = 8 }, 300),
	r("gear_stormwrought_weapon", "Stormwrought Cutlass", "blacksmith", 30, { bastion_steel = 3, skyglass_feathers = 4 }, 4000),
	r("gear_stormwrought_charm", "Stormwrought Charm", "blacksmith", 35, { echo_pearls = 4, glyph_tablets = 2 }, 5000),
	-- Alchemist
	r("health_tonic", "Health Tonic (x2)", "alchemist", 1, { sea_herb = 3 }, 15, nil, 2, "Heals 40% when used"),
	r("purge_tonic", "Purge Tonic", "alchemist", 25, { sea_herb = 10, glowcap_moss = 6, relic_shard = 3 }, 3000, nil, 1, "Turns your eaten fruit back into a stored fruit"),
	r("elemental_ammo", "Elemental ammo (x10)", "alchemist", 15, { cinder_ore = 2, sea_herb = 4 }, 300, nil, 10, "Relic Cannon shots hit 20% harder"),
	-- Cook
	r("meal_fish_stew", "Fisherman's stew", "cook", 1, { fish = 3, sea_herb = 1 }, 10, nil, 1, "+5% XP for 30 min"),
	r("meal_spiced_roast", "Spiced roast", "cook", 15, { fish = 4, mirage_silk = 1 }, 100, nil, 1, "+5% damage for 45 min"),
	r("meal_sailors_feast", "Sailor's feast", "cook", 30, { fish = 6, rum_amber = 2 }, 500, nil, 1, "+8% ship speed and 0.5% regen for 60 min"),
	-- Cartographer
	r("treasure_map", "Treasure map", "cartographer", 1, { lore_page = 3 }, 50, nil, 1, "Marks a buried chest on an island in this sea"),
	r("vagrant_chart", "Vagrant Isle chart", "cartographer", 20, { lore_page = 8, echo_pearls = 1 }, 1500, nil, 1, "Points to the current Vagrant Isle"),
	-- Tailor (cosmetic crafting)
	r("coat_deckhand", "Deckhand's coat (outfit)", "tailor", 1, { palm_fibre = 10 }, 50),
	r("sail_cloth_crimson", "Crimson sail cloth (cosmetic)", "tailor", 10, { palm_fibre = 15, mirage_silk = 2 }, 400),
	r("banner_fabric", "Banner fabric (crew cosmetic)", "tailor", 20, { palm_fibre = 20, mirage_silk = 4 }, 1200),
} :: { Recipe }

-- Usable items.
EconomyConfig.Consumables = {
	health_tonic = { kind = "heal", amount = 0.4 },
	purge_tonic = { kind = "purge" },
	meal_fish_stew = { kind = "meal", minutes = 30, stats = { xp = 0.05 } },
	meal_spiced_roast = { kind = "meal", minutes = 45, stats = { damage = 0.05 } },
	meal_sailors_feast = { kind = "meal", minutes = 60, stats = { shipSpeed = 0.08, regen = 0.005 } },
	treasure_map = { kind = "map" },
	vagrant_chart = { kind = "chart" },
} :: { [string]: any }

-- Things that can never be traded or sold.
EconomyConfig.Untradeable = { relic_shard = false } :: { [string]: boolean }
function EconomyConfig.tradeable(item: string): boolean
	return string.sub(item, 1, 7) ~= "trophy_" and EconomyConfig.Untradeable[item] ~= true
end

-- Economy watch (section 10): adjust drops and fees if gold grows over 5% a week.
EconomyConfig.WeeklyGrowthAlert = 0.05

----------------------------------------------------------------------------
-- monetization. Doubloons, the shop and the Tide Pass are cosmetic only; paid items are never
-- random, and fruits, Fate Shards and rerolls are never sold. The game passes below are the
-- exception the owner chose: convenience boosts and the Triple Blade style.

-- Developer product IDs (fill in after creating them on the Creator Dashboard).
EconomyConfig.DoubloonPacks = {
	{ productId = 0, doubloons = 100, robux = 99 },
	{ productId = 0, doubloons = 550, robux = 499 },
	{ productId = 0, doubloons = 1200, robux = 999 },
}
EconomyConfig.TidePassProductId = 0 -- developer product: premium track for the current season (499 Robux)
EconomyConfig.SupporterGamePassId = 0 -- 199 Robux

-- Game passes. Create each one on the Creator Dashboard (Monetization > Passes), set its price
-- there to the Robux shown here, then paste its ID in. A pass with id 0 shows in the shop as
-- "coming soon" and can't be bought, so nothing breaks before they exist.
export type GamePass = { key: string, id: number, robux: number, name: string, text: string, icon: string }
EconomyConfig.GamePasses = {
	{ key = "DoubleGold", id = 0, robux = 400, name = "2x Gold", icon = "💰", text = "Double the gold you earn from enemies, quests, bounties and jobs." },
	{ key = "TripleBlade", id = 0, robux = 700, name = "Triple Blade", icon = "⚔", text = "Unlocks the Triple Blade style: two swords in hand, a third at your shoulder." },
	{ key = "DoubleMastery", id = 0, robux = 450, name = "2x Mastery", icon = "📈", text = "Double fruit mastery and Sea Discipline XP." },
	{ key = "FruitStorage", id = 0, robux = 250, name = "+3 Fruit Storage", icon = "🧺", text = "Three more slots to keep Relic Fruits in." },
	{ key = "FastSailing", id = 0, robux = 300, name = "Fast Sailing", icon = "⛵", text = "Your ships sail 20% faster." },
} :: { GamePass }
EconomyConfig.FruitStorageBonus = 3
EconomyConfig.FastSailingBonus = 0.2
function EconomyConfig.gamePass(key: string): GamePass?
	for _, pass in EconomyConfig.GamePasses do
		if pass.key == key then
			return pass
		end
	end
	return nil
end

export type Cosmetic = { id: string, name: string, slot: string, price: number, color: Color3? }
local function c(id: string, name: string, slot: string, price: number, color: Color3?): Cosmetic
	return { id = id, name = name, slot = slot, price = price, color = color }
end
-- Prices in Doubloons (1 Doubloon is about 1 Robux).
EconomyConfig.Shop = {
	c("skin_ghostwood", "Ghostwood hull, spectral sails", "shipSkin", 900, Color3.fromRGB(150, 220, 200)),
	c("skin_coral_palace", "Coral Palace", "shipSkin", 1200, Color3.fromRGB(240, 150, 170)),
	c("tint_abyss_violet", "VFX tint: Abyss Violet", "vfxTint", 600, Color3.fromRGB(130, 60, 220)),
	c("tint_solar_gold", "VFX tint: Solar Gold", "vfxTint", 600, Color3.fromRGB(255, 200, 60)),
	c("aura_lanterns", "Aura: drifting lanterns", "aura", 450, Color3.fromRGB(255, 210, 120)),
	c("aura_frost", "Aura: frost motes", "aura", 400, Color3.fromRGB(190, 230, 255)),
	c("frame_gold", "Animated gold Ledger frame", "frame", 300, Color3.fromRGB(255, 210, 80)),
	c("title_stormchaser", "Title: Stormchaser", "title", 150),
	c("emote_shanty", "Emote: sea shanty dance", "emote", 200),
	c("emote_telescope", "Emote: telescope look", "emote", 120),
	c("outfit_captain", "Captain's coat", "outfit", 400, Color3.fromRGB(120, 40, 50)),
	c("outfit_pilgrim", "Sky-pilgrim robes", "outfit", 350, Color3.fromRGB(230, 230, 245)),
} :: { Cosmetic }
EconomyConfig.SupporterRewards = { "emblem_supporter", "nameplate_supporter", "title_thank_you" }

-- Tide Pass: 50 tiers. Free track: a cosmetic every 2 tiers. Premium: every tier. Cosmetic only.
EconomyConfig.PassTiers = 50
EconomyConfig.PassXpPerTier = 1000
EconomyConfig.PassXp = { kill = 5, boss = 120, quest = 60, fruit = 100, match = 80, daily = 150 }
function EconomyConfig.passReward(tier: number, premium: boolean): string?
	if premium then
		return `pass_premium_t{tier}`
	end
	return if tier % 2 == 0 then `pass_free_t{tier}` else nil
end

return EconomyConfig
