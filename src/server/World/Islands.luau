--!strict
--[[
	The 18 fixed islands of the four seas (design doc, section 3). Every island uses the
	shared house style (Shared/Config/IslandStyle); a spec picks the biome, size, landmark,
	enemies, boss, local faction, key NPC, two hidden spots and the unique resource.

	Each sea is its own place in production. The place's workspace attribute "Sea" picks
	which sea it builds (default VerdantReach, so a blank Studio place gets the first sea).
	To add an island: add a spec with a new seed and its own landmark, and list it in its sea.
]]

local IslandBuilder = require(script.Parent.IslandBuilder)

export type IslandInfo = IslandBuilder.Spec & {
	faction: string,
	keyNpc: string,
	hidden: { string },
	resource: { id: string, name: string },
	towers: number, -- Beacon Towers (section 6); starter sea islands can't be claimed
	npcs: number, -- quest givers
}

-- Open sea between neighbouring shorelines, in studs.
local SHORE_GAP = 520

local function island(spec: { [string]: any }): IslandInfo
	spec.center = Vector3.zero -- set by the layout below
	return spec :: any
end

local Islands: { [string]: IslandInfo } = {
	-- Verdant Reach (1–40)
	DriftwoodCove = island({
		name = "Driftwood Cove", biome = "tropical", seed = 1001, radius = 150, dockAngle = math.rad(90),
		houses = 10, palms = 20, rockClusters = 7, landmark = "watch_light",
		enemies = { "cove_crab", "driftwood_bandit" }, boss = "brinejaw",
		faction = "Cove Elders", keyNpc = "Old Marrow",
		hidden = { "Smugglers' Tunnel", "Tidepool Cache" },
		resource = { id = "driftoak_planks", name = "Driftoak planks" }, towers = 0, npcs = 6,
	}),
	MossjawIsle = island({
		name = "Mossjaw Isle", biome = "jungle", seed = 1002, radius = 170, dockAngle = math.rad(200),
		houses = 7, palms = 34, rockClusters = 9, landmark = "jungle_shrine",
		enemies = { "vinekin_scout", "jungle_ape" }, boss = "thornback_silverback",
		faction = "Vinekin", keyNpc = "Chieftain Ulu",
		hidden = { "Waterfall Shrine", "Hollow Banyan" },
		resource = { id = "glowcap_moss", name = "Glowcap moss" }, towers = 0, npcs = 7,
	}),
	PortSaltmere = island({
		name = "Port Saltmere", biome = "haven", seed = 1003, radius = 220, dockAngle = math.rad(30),
		houses = 22, palms = 14, rockClusters = 8, landmark = "haven_tavern",
		enemies = { "saltmere_thug", "pit_brawler" }, boss = "pitfighter_grell",
		faction = "Saltmere Syndicate", keyNpc = "Madame Corva",
		hidden = { "Black-Market Cellar", "Rumrunners' Loft" },
		resource = { id = "rum_amber", name = "Rum-amber" }, towers = 0, npcs = 12,
	}),
	Lanternreef = island({
		name = "Lanternreef", biome = "reef", seed = 1004, radius = 160, dockAngle = math.rad(310),
		houses = 12, palms = 16, rockClusters = 10, landmark = "coral_spire",
		enemies = { "reef_lurker", "coral_golem" }, boss = "reefwarden_eel",
		faction = "Reef Guild", keyNpc = "Tallow the Lampwright",
		hidden = { "Drowned Lighthouse", "Glowing Grotto" },
		resource = { id = "lantern_coral", name = "Lantern coral" }, towers = 0, npcs = 8,
	}),
	BellhollowKeep = island({
		name = "Bellhollow Keep", biome = "fortress", seed = 1005, radius = 170, dockAngle = math.rad(140),
		houses = 9, palms = 10, rockClusters = 9, landmark = "keep",
		enemies = { "garrison_soldier", "tide_sentry" }, boss = "warden_commander_holt",
		faction = "Bellhollow Garrison", keyNpc = "Captain Ines Varr",
		hidden = { "Sealed Brig Vault", "Old Bell Loft" },
		resource = { id = "tempered_iron", name = "Tempered iron" }, towers = 0, npcs = 7,
	}),

	-- Sunscar Sea (40–100)
	KeshAmmar = island({
		name = "Kesh-Ammar", biome = "desert", seed = 2001, radius = 210, dockAngle = math.rad(90),
		houses = 18, palms = 26, rockClusters = 10, landmark = "sun_palace",
		enemies = { "sand_raider", "sun_court_guard" }, boss = "sandglass_sultan",
		faction = "Sun Court", keyNpc = "Vizier Nadrah",
		hidden = { "Tomb Beneath the Palace", "Sunken Bazaar" },
		resource = { id = "sunglass", name = "Sunglass" }, towers = 2, npcs = 10,
	}),
	OasisOfSevenWells = island({
		name = "Oasis of Seven Wells", biome = "desert", seed = 2002, radius = 160, dockAngle = math.rad(250),
		houses = 8, palms = 30, rockClusters = 8, landmark = "seven_wells",
		enemies = { "caravan_bandit", "dune_scorpion" }, boss = "dune_wyrm",
		faction = "Caravan Kin", keyNpc = "Wellkeeper Soma",
		hidden = { "The Dry Eighth Well", "Buried Caravan" },
		resource = { id = "mirage_silk", name = "Mirage silk" }, towers = 2, npcs = 7,
	}),
	Cinderspire = island({
		name = "Cinderspire", biome = "volcanic", seed = 2003, radius = 180, dockAngle = math.rad(10),
		houses = 7, palms = 4, rockClusters = 14, landmark = "volcano",
		enemies = { "forgeborn_smith", "lava_imp" }, boss = "magmaw",
		faction = "Forgeborn", keyNpc = "Smith-Mother Brann",
		hidden = { "Caldera Forge", "Obsidian Vent" },
		resource = { id = "cinder_ore", name = "Cinder ore" }, towers = 2, npcs = 7,
	}),
	Ironhaven = island({
		name = "Ironhaven", biome = "industrial", seed = 2004, radius = 200, dockAngle = math.rad(170),
		houses = 16, palms = 4, rockClusters = 6, landmark = "foundry",
		enemies = { "cog_drone", "union_enforcer" }, boss = "steamjack_juggernaut",
		faction = "Cogwright Union", keyNpc = "Foreman Dex",
		hidden = { "Abandoned Rail Tunnel", "Gearworks Attic" },
		resource = { id = "brass_gears", name = "Brass gears" }, towers = 2, npcs = 9,
	}),
	WreckersGraveyard = island({
		name = "Wrecker's Graveyard", biome = "wreck", seed = 2005, radius = 170, dockAngle = math.rad(280),
		houses = 6, palms = 6, rockClusters = 11, landmark = "beached_wreck",
		enemies = { "wrecker", "drowned_sailor" }, boss = "captain_hollowbones",
		faction = "Wreckers", keyNpc = "Gull-Eye Pell",
		hidden = { "Flagship Hull Interior", "Gull Roost" },
		resource = { id = "ghostwood", name = "Ghostwood" }, towers = 2, npcs = 6,
	}),

	-- Galewind Expanse (100–170)
	HighmereIsles = island({
		name = "Highmere Isles", biome = "sky", seed = 3001, radius = 150, dockAngle = math.rad(60), altitude = 140,
		houses = 8, palms = 12, rockClusters = 6, landmark = "cloud_temple",
		enemies = { "sky_pilgrim", "harpy" }, boss = "gale_roc",
		faction = "Windwrights", keyNpc = "Sky-Abbot Feren",
		hidden = { "Cloud Temple Above the Clouds", "Feather Nest" },
		resource = { id = "skyglass_feathers", name = "Skyglass feathers" }, towers = 2, npcs = 7,
	}),
	Frostvane = island({
		name = "Frostvane", biome = "frozen", seed = 3002, radius = 190, dockAngle = math.rad(220),
		houses = 10, palms = 8, rockClusters = 12, landmark = "ice_spire",
		enemies = { "rime_raider", "frost_wolf" }, boss = "glacier_titan",
		faction = "Rime Clans", keyNpc = "Jarla Ostvik",
		hidden = { "Frozen Ship in the Ice Wall", "Aurora Cave" },
		resource = { id = "everfrost_shards", name = "Everfrost shards" }, towers = 2, npcs = 8,
	}),
	WhisperingAtoll = island({
		name = "Whispering Atoll", biome = "fog", seed = 3003, radius = 150, dockAngle = math.rad(120),
		houses = 5, palms = 12, rockClusters = 9, landmark = "watch_light",
		enemies = { "fog_wisp", "lost_keeper" }, boss = "fog_mother",
		faction = "the Lighthouse Voice", keyNpc = "The Lighthouse Voice",
		hidden = { "The Shifting Path", "Keeper's Logbook" },
		resource = { id = "echo_pearls", name = "Echo pearls" }, towers = 2, npcs = 6,
	}),
	BastionTiderock = island({
		name = "Bastion Tiderock", biome = "fortress", seed = 3004, radius = 210, dockAngle = math.rad(300),
		houses = 14, palms = 6, rockClusters = 12, landmark = "keep",
		enemies = { "tidewarden_marine", "bastion_cannoneer" }, boss = "admiral_kael",
		faction = "Tidewarden High Fleet", keyNpc = "Admiral Seraphine Kael",
		hidden = { "Relic Vault", "Signal Battery" },
		resource = { id = "bastion_steel", name = "Bastion steel" }, towers = 2, npcs = 10,
	}),
	Thornveil = island({
		name = "Thornveil", biome = "ruins", seed = 3005, radius = 180, dockAngle = math.rad(20),
		houses = 6, palms = 18, rockClusters = 10, landmark = "glyph_ruins",
		enemies = { "glyph_construct", "ruin_stalker" }, boss = "ruin_sentinel",
		faction = "Drift Scholars", keyNpc = "Archivist Moln",
		hidden = { "Glyph Library", "Collapsed Observatory" },
		resource = { id = "glyph_tablets", name = "Old Sky glyph tablets" }, towers = 2, npcs = 7,
	}),

	-- The Fracture (170–250)
	SunkenThrone = island({
		name = "Sunken Throne of Oruun", biome = "sunken", seed = 4001, radius = 200, dockAngle = math.rad(150),
		houses = 8, palms = 6, rockClusters = 12, landmark = "throne",
		enemies = { "deepfolk_warrior", "abyss_angler" }, boss = "king_oruun",
		faction = "Deepfolk", keyNpc = "Oracle Thessa",
		hidden = { "Throne-Room Air Pocket", "Pearl Garden" },
		resource = { id = "abyssal_pearl", name = "Abyssal pearl" }, towers = 4, npcs = 8,
	}),
	Hollowmoon = island({
		name = "Hollowmoon", biome = "eclipse", seed = 4002, radius = 160, dockAngle = math.rad(240), eclipseOnly = true,
		houses = 5, palms = 4, rockClusters = 10, landmark = "moon_arch",
		enemies = { "covenant_acolyte", "moon_shade" }, boss = "eclipse_warden",
		faction = "Hollow Covenant", keyNpc = "The Masked Prior",
		hidden = { "Covenant Crypt", "Moonwell" },
		resource = { id = "moonsteel", name = "Moonsteel" }, towers = 4, npcs = 6,
	}),
	EyeOfTheFracture = island({
		name = "Eye of the Fracture", biome = "storm", seed = 4003, radius = 190, dockAngle = math.rad(330),
		houses = 2, palms = 0, rockClusters = 16, landmark = "storm_eye",
		enemies = { "storm_remnant", "sky_engine_drone" }, boss = "last_storm_guardian",
		faction = "the Last Skykeeper", keyNpc = "The Last Skykeeper",
		hidden = { "Inside the Storm Eye", "Engine Scar" },
		resource = { id = "stormheart_core", name = "Stormheart core" }, towers = 4, npcs = 6,
	}),
}

local Seas = {
	VerdantReach = { name = "Verdant Reach", levels = { 1, 40 }, islands = { "DriftwoodCove", "MossjawIsle", "PortSaltmere", "Lanternreef", "BellhollowKeep" } },
	SunscarSea = { name = "Sunscar Sea", levels = { 40, 100 }, islands = { "KeshAmmar", "OasisOfSevenWells", "Cinderspire", "Ironhaven", "WreckersGraveyard" } },
	GalewindExpanse = { name = "Galewind Expanse", levels = { 100, 170 }, islands = { "HighmereIsles", "Frostvane", "WhisperingAtoll", "BastionTiderock", "Thornveil" } },
	TheFracture = { name = "The Fracture", levels = { 170, 250 }, islands = { "SunkenThrone", "Hollowmoon", "EyeOfTheFracture" } },
}

-- Lay each sea out on two staggered rows, SHORE_GAP apart.
for seaKey, sea in Seas do
	local x = 0
	for i, key in sea.islands do
		local spec = Islands[key]
		if i > 1 then
			x += spec.radius
		end
		local z = if i % 2 == 0 then 260 else -260
		spec.center = Vector3.new(x, 0, z)
		spec.sea = seaKey
		x += spec.radius + SHORE_GAP * 0.75
	end
end

local Module = {
	Islands = Islands,
	Seas = Seas,
	SeaOrder = { "VerdantReach", "SunscarSea", "GalewindExpanse", "TheFracture" },
}

function Module.currentSea(): string
	local Places = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared").Config.Places)
	local role = Places.role()
	return if Seas[role] then role else "VerdantReach"
end

-- The islands this place builds.
function Module.forCurrentSea(): { IslandInfo }
	local list = {}
	for _, key in Seas[Module.currentSea()].islands do
		table.insert(list, Islands[key])
	end
	return list
end

function Module.byName(name: string): IslandInfo?
	for _, spec in Islands do
		if spec.name == name then
			return spec
		end
	end
	return nil
end

return Module
