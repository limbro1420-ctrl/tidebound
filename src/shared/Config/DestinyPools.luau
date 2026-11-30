--!strict
-- What each Destiny slot can roll, by rarity (design doc, section 4.1).
-- An empty or missing rarity falls back to the nearest LOWER rarity that has entries.
-- Entries marked "placeholder" have no rarity set in the design doc yet.

export type Option = { id: string, name: string, description: string }
export type SlotPools = { [string]: { Option } }

local DestinyPools = {}

DestinyPools.SlotOrder = { "StartingIsland", "Faction", "Lineage", "Traits", "Talent" }

DestinyPools.Slots = {
	StartingIsland = {
		Common = {
			{ id = "driftwood_cove", name = "Driftwood Cove", description = "A quiet fishing beach." },
			{ id = "mossjaw_isle", name = "Mossjaw Isle", description = "Jungle cliffs and rope bridges." },
		},
		Rare = {
			{ id = "lanternreef", name = "Lanternreef", description = "A glowing reef town." },
		},
		Epic = {
			{ id = "port_saltmere", name = "Port Saltmere", description = "Start with a ship already docked." },
		},
		Legendary = {
			{ id = "vagrant_hermitage", name = "Vagrant Hermitage", description = "A hidden Vagrant Isle hermitage." },
		},
		Mythical = {
			{
				id = "highmere_sky_shrine",
				name = "Crashed Sky-Shrine",
				description = "A crashed sky-shrine on Highmere. Tutorial cloud until level 40.",
			},
		},
	},

	Faction = {
		Common = {
			{ id = "freebooters", name = "Freebooters", description = "" },
			{ id = "tidewardens", name = "Tidewardens", description = "" },
		},
		Rare = {
			{ id = "gilded_compact", name = "Gilded Compact", description = "" },
			{ id = "ledger_hunters", name = "Ledger Hunters", description = "" },
		},
		Epic = { { id = "ashen_dawn", name = "Ashen Dawn", description = "" } },
		Legendary = { { id = "drift_scholars", name = "Drift Scholars", description = "" } },
		Mythical = { { id = "hollow_covenant", name = "Hollow Covenant", description = "" } },
	},

	Lineage = {
		Common = { { id = "fisherfolk", name = "Fisherfolk", description = "+10% fishing loot" } },
		Rare = { { id = "shipwright_family", name = "Shipwright Family", description = "Ship parts cost 10% less" } },
		Epic = {
			{ id = "fallen_noble_house", name = "Fallen Noble House", description = "Family-estate quest on Kesh-Ammar" },
		},
		Legendary = {
			{
				id = "storm_captain_bloodline",
				name = "Bloodline of a Storm Captain",
				description = "Starts with a unique ship figurehead",
			},
		},
		Mythical = {
			{ id = "heir_old_sky", name = "Heir of the Old Sky", description = "Can read Old Sky glyphs from level 1" },
		},
	},

	-- Two cards are drawn for this slot. Rarities are placeholders.
	Traits = {
		Common = {
			{ id = "iron_lungs", name = "Iron Lungs", description = "Longer underwater dives" },
			{ id = "sea_legs", name = "Sea Legs", description = "No stagger in storms" },
		},
		Rare = {
			{ id = "lucky_star", name = "Lucky Star", description = "+3% fruit detection range" },
		},
		Epic = {
			{ id = "stormborn", name = "Stormborn", description = "Lightning does 15% less damage to you" },
		},
	},

	-- The talent is picked uniformly; the rolled rarity sets the XP bonus (see TalentXpBonus).
	Talent = {
		Common = {
			{ id = "swordsmanship", name = "Swordsmanship", description = "" },
			{ id = "gunnery", name = "Gunnery", description = "" },
			{ id = "brawling", name = "Brawling", description = "" },
			{ id = "navigation", name = "Navigation", description = "" },
			{ id = "shipwrighting", name = "Shipwrighting", description = "" },
			{ id = "cooking", name = "Cooking", description = "" },
			{ id = "cartography", name = "Cartography", description = "" },
		},
	},
} :: { [string]: SlotPools }

-- How many options each slot draws (distinct).
DestinyPools.DrawCount = { Traits = 2 } :: { [string]: number }

-- The doc gives a 25–50% XP range for talents; this spreads it across rarities.
DestinyPools.TalentXpBonus = {
	Common = 0.25,
	Rare = 0.30,
	Epic = 0.35,
	Legendary = 0.42,
	Mythical = 0.50,
} :: { [string]: number }

-- Rerolls and pity (section 4.1).
DestinyPools.FullRerollCost = 3
DestinyPools.SlotRerollCost = 1
DestinyPools.LegendaryPity = 40 -- a Legendary or better within this many slot-rolls
DestinyPools.MythicalPity = 400 -- a Mythical within this many slot-rolls
DestinyPools.MaxPresets = 3
DestinyPools.PresetShrineTag = "DestinyShrine" -- the Driftwood Cove shrine part
DestinyPools.PresetShrineRadius = 25

return DestinyPools
