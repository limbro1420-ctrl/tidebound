--!strict
-- Relic Fruit roster and spawn rules (design doc, sections 4.2 and 7).

export type Fruit = { id: string, name: string, family: string }

local FruitConfig = {}

FruitConfig.Fruits = {
	emberheart = { id = "emberheart", name = "Emberheart", family = "Elemental" },
	stormglass = { id = "stormglass", name = "Stormglass", family = "Elemental" },
	rimefrost = { id = "rimefrost", name = "Rimefrost", family = "Elemental" },
	quakestone = { id = "quakestone", name = "Quakestone", family = "Elemental" },
	galeleaf = { id = "galeleaf", name = "Galeleaf", family = "Elemental" },
	duskveil = { id = "duskveil", name = "Duskveil", family = "Elemental" },
	ironback_tortoise = { id = "ironback_tortoise", name = "Ironback Tortoise", family = "Beast" },
	moonfang_wolf = { id = "moonfang_wolf", name = "Moonfang Wolf", family = "Beast" },
	thunder_roc = { id = "thunder_roc", name = "Thunder-Roc", family = "Beast" },
	coralback_kraken = { id = "coralback_kraken", name = "Coralback Kraken", family = "Beast" },
	abyssal_leviathan = { id = "abyssal_leviathan", name = "Abyssal Leviathan", family = "Beast" },
	starforged_colossus = { id = "starforged_colossus", name = "Starforged Colossus", family = "Transformation" },
	gilded_sun_king = { id = "gilded_sun_king", name = "Gilded Sun-King", family = "Transformation" },
	skykeepers_echo = { id = "skykeepers_echo", name = "Skykeeper's Echo", family = "Transformation" },
	bloomroot = { id = "bloomroot", name = "Bloomroot", family = "Support" },
	echo_mirror = { id = "echo_mirror", name = "Echo Mirror", family = "Support" },
	wayfinders_eye = { id = "wayfinders_eye", name = "Wayfinder's Eye", family = "Support" },
	chronotide = { id = "chronotide", name = "Chronotide", family = "Support" },
} :: { [string]: Fruit }

-- Spawn pools by spawn rarity. A fruit appears in every tier of its rarity range.
-- The roster's "Epic" fruits sit in the Rare pool, because the spawn table has no Epic tier.
-- The roster has no Common fruits yet, so the Common pool is empty and falls back UP to Uncommon.
FruitConfig.Pools = {
	Common = {},
	Uncommon = { "emberheart", "galeleaf", "bloomroot" },
	Rare = {
		"emberheart",
		"stormglass",
		"rimefrost",
		"quakestone",
		"galeleaf",
		"ironback_tortoise",
		"moonfang_wolf",
		"echo_mirror",
		-- roster Epic:
		"thunder_roc",
		"coralback_kraken",
		"wayfinders_eye",
	},
	Legendary = {
		"emberheart",
		"stormglass",
		"rimefrost",
		"quakestone",
		"duskveil",
		"starforged_colossus",
		"gilded_sun_king",
		"chronotide",
	},
	Mythical = { "abyssal_leviathan", "skykeepers_echo" },
} :: { [string]: { string } }

FruitConfig.Zones = { "Forest", "Peak", "Cave", "Wreck", "Ruin", "Village", "Temple", "Secret" }
FruitConfig.NodeTagPrefix = "FruitNode_" -- CollectionService tag, e.g. FruitNode_Cave

-- Which zones each rarity may appear in. nil = any zone.
FruitConfig.AllowedZones = {
	Common = nil,
	Uncommon = nil,
	Rare = { Cave = true, Ruin = true, Wreck = true, Temple = true, Peak = true },
	Legendary = { Temple = true, Ruin = true, Secret = true, Peak = true },
	Mythical = { Secret = true, Temple = true }, -- or anywhere during an eclipse
} :: { [string]: { [string]: boolean } }

FruitConfig.ActiveNodeFraction = 0.5 -- share of each zone's nodes the server seed turns on
FruitConfig.NodeRestCycles = 3
FruitConfig.CycleSeconds = { min = 40 * 60, max = 70 * 60 }
FruitConfig.StudioCycleSeconds = { min = 30, max = 60 } -- fast cycles when testing in Studio
FruitConfig.FruitLifetime = 20 * 60
FruitConfig.ShardLifetime = 5 * 60
FruitConfig.PityCycles = 10 -- after this many cycles without Rare+, the next is at least Rare
FruitConfig.BadWeatherMultiplier = 1.5 -- night, storm, eclipse: Legendary and Mythical weights
FruitConfig.ClaimChannelSeconds = 3
FruitConfig.ClaimMaxDistance = 14
FruitConfig.CommonShimmerRadius = 150
FruitConfig.CompassBaseRange = 300
FruitConfig.CompassMaxRange = 1200
FruitConfig.BaseStorageSlots = 3
FruitConfig.BindSeconds = 24 * 60 * 60 -- Legendary and Mythical are bound to the finder
FruitConfig.BoundRarities = { Legendary = true, Mythical = true } :: { [string]: boolean }
FruitConfig.MythicalTopic = "Tidebound_MythicalSpawn"

return FruitConfig
