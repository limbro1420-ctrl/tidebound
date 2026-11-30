--!strict
-- Enemies and island bosses (design doc, section 3). Every island gets two regular
-- enemy types and its boss, within its sea's level band.
-- Boss abilities reuse the Ability shape (Abilities.luau), so they hit and look like fruit powers.

local Abilities = require(script.Parent.Abilities)

type Ability = Abilities.Ability

export type Enemy = {
	id: string,
	name: string,
	level: number,
	health: number, -- multiplier on the player max health at that level
	color: Color3,
	scale: number,
	speed: number,
	aggro: number,
	basic: Ability,
	abilities: { Ability }?, -- bosses
	boss: boolean?,
	respawn: number, -- seconds
	drops: { { item: string, chance: number } }?,
}

local function ability(id: string, kind: string, element: string, props: { [string]: any }): Ability
	local a = props :: any
	a.id = id
	a.name = id
	a.kind = kind
	a.element = element
	a.unlock = 1
	a.energy = 0
	a.fx = a.fx or `{element}_{kind}`
	return a :: Ability
end

local function melee(damage: number, element: string?): Ability
	return ability("npc_melee", "Strike", element or "physical", { damage = damage, cooldown = 1.6, range = 8, radius = 6 })
end

local Enemies = {}

local list: { [string]: Enemy } = {}

local function mob(id: string, name: string, level: number, color: Color3, opts: { [string]: any }?)
	local o = opts or {}
	list[id] = {
		id = id,
		name = name,
		level = level,
		health = o.health or 0.7,
		color = color,
		scale = o.scale or 1,
		speed = o.speed or 14,
		aggro = o.aggro or 35,
		basic = o.basic or melee(o.damage or 6, o.element),
		respawn = 20,
		drops = o.drops,
	}
end

local function boss(id: string, name: string, level: number, color: Color3, element: string, scale: number, drops: { { item: string, chance: number } })
	list[id] = {
		id = id,
		name = name,
		level = level,
		health = 8,
		color = color,
		scale = scale,
		speed = 15,
		aggro = 70,
		basic = melee(9, element),
		abilities = {
			ability(`{id}_nova`, "Nova", element, { damage = 14, cooldown = 9, radius = 18, effects = { knockback = 50 } }),
			ability(`{id}_beam`, "Beam", element, { damage = 12, cooldown = 7, range = 80, width = 4 }),
			ability(`{id}_zone`, "Zone", element, { damage = 4, cooldown = 14, range = 60, radius = 14, duration = 3, tick = 0.5 }),
		},
		boss = true,
		respawn = 300,
		drops = drops,
	}
end

local rgb = Color3.fromRGB

-- Verdant Reach (1–40)
mob("cove_crab", "Cove Crab", 2, rgb(214, 96, 70), { health = 0.5, damage = 5, speed = 12 })
mob("driftwood_bandit", "Driftwood Bandit", 5, rgb(150, 110, 80))
boss("brinejaw", "Brinejaw", 8, rgb(196, 70, 50), "water", 3, { { item = "driftoak_planks", chance = 1 } })
mob("vinekin_scout", "Vinekin Scout", 10, rgb(90, 150, 70))
mob("jungle_ape", "Jungle Ape", 14, rgb(90, 80, 70), { health = 0.9, scale = 1.3 })
boss("thornback_silverback", "Thornback Silverback", 16, rgb(120, 120, 120), "nature", 3.2, { { item = "glowcap_moss", chance = 1 } })
mob("saltmere_thug", "Saltmere Thug", 18, rgb(120, 90, 130))
mob("pit_brawler", "Pit Brawler", 22, rgb(170, 110, 80), { health = 0.9 })
boss("pitfighter_grell", "Pitfighter Grell", 24, rgb(170, 70, 60), "physical", 2.8, { { item = "rum_amber", chance = 1 } })
mob("reef_lurker", "Reef Lurker", 26, rgb(70, 160, 170), { element = "water" })
mob("coral_golem", "Coral Golem", 30, rgb(230, 130, 140), { health = 1.1, scale = 1.4, speed = 11 })
boss("reefwarden_eel", "Reefwarden Eel", 32, rgb(40, 170, 160), "lightning", 3, { { item = "lantern_coral", chance = 1 } })
mob("garrison_soldier", "Garrison Soldier", 34, rgb(80, 110, 170))
mob("tide_sentry", "Tide Sentry", 38, rgb(200, 200, 210), { health = 1, element = "water" })
boss("warden_commander_holt", "Warden-Commander Holt", 40, rgb(60, 90, 160), "water", 2.6, { { item = "tempered_iron", chance = 1 } })

-- Sunscar Sea (40–100)
mob("sand_raider", "Sand Raider", 42, rgb(200, 160, 100))
mob("sun_court_guard", "Sun Court Guard", 48, rgb(230, 190, 80), { health = 1 })
boss("sandglass_sultan", "The Sandglass Sultan", 52, rgb(236, 190, 90), "earth", 3.4, { { item = "sunglass", chance = 1 } })
mob("caravan_bandit", "Caravan Bandit", 54, rgb(170, 120, 90))
mob("dune_scorpion", "Dune Scorpion", 60, rgb(160, 100, 50), { health = 0.9, scale = 1.2 })
boss("dune_wyrm", "Dune Wyrm", 64, rgb(190, 140, 80), "earth", 3.6, { { item = "mirage_silk", chance = 1 } })
mob("forgeborn_smith", "Forgeborn Smith", 66, rgb(120, 70, 50), { element = "fire" })
mob("lava_imp", "Lava Imp", 72, rgb(255, 110, 40), { element = "fire", health = 0.6, speed = 17 })
boss("magmaw", "Magmaw", 76, rgb(255, 90, 30), "fire", 3.6, { { item = "cinder_ore", chance = 1 } })
mob("cog_drone", "Cog Drone", 78, rgb(180, 150, 90), { element = "lightning" })
mob("union_enforcer", "Union Enforcer", 84, rgb(110, 100, 90), { health = 1.1 })
boss("steamjack_juggernaut", "Steamjack Juggernaut", 88, rgb(150, 120, 70), "fire", 3.8, { { item = "brass_gears", chance = 1 } })
mob("wrecker", "Wrecker", 90, rgb(100, 90, 80))
mob("drowned_sailor", "Drowned Sailor", 96, rgb(110, 160, 150), { element = "shadow" })
boss("captain_hollowbones", "Captain Hollowbones", 100, rgb(160, 230, 200), "shadow", 3, { { item = "ghostwood", chance = 1 }, { item = "hollowbones_lantern", chance = 0.05 } })

-- Galewind Expanse (100–170)
mob("sky_pilgrim", "Sky Pilgrim", 104, rgb(230, 230, 250), { element = "wind" })
mob("harpy", "Harpy", 110, rgb(170, 140, 200), { element = "wind", speed = 18 })
boss("gale_roc", "Gale Roc", 114, rgb(140, 220, 200), "wind", 3.6, { { item = "skyglass_feathers", chance = 1 }, { item = "wingsails_of_highmere", chance = 0.05 } })
mob("rime_raider", "Rime Raider", 118, rgb(170, 210, 240), { element = "ice" })
mob("frost_wolf", "Frost Wolf", 124, rgb(220, 235, 245), { element = "ice", speed = 18 })
boss("glacier_titan", "Glacier Titan", 128, rgb(160, 210, 245), "ice", 4, { { item = "everfrost_shards", chance = 1 }, { item = "everfrost_ram", chance = 0.05 } })
mob("fog_wisp", "Fog Wisp", 132, rgb(200, 200, 210), { element = "shadow", health = 0.6 })
mob("lost_keeper", "Lost Keeper", 138, rgb(140, 140, 160), { element = "shadow" })
boss("fog_mother", "The Fog Mother", 142, rgb(180, 180, 200), "shadow", 3.4, { { item = "echo_pearls", chance = 1 } })
mob("tidewarden_marine", "High Fleet Marine", 146, rgb(70, 100, 180), { element = "water" })
mob("bastion_cannoneer", "Bastion Cannoneer", 152, rgb(90, 90, 110), { health = 1.1 })
boss("admiral_kael", "Admiral Seraphine Kael", 156, rgb(220, 220, 240), "lightning", 2.4, { { item = "bastion_steel", chance = 1 } })
mob("glyph_construct", "Glyph Construct", 160, rgb(230, 200, 140), { element = "arcane", health = 1.2 })
mob("ruin_stalker", "Ruin Stalker", 165, rgb(160, 130, 90))
boss("ruin_sentinel", "Ruin Sentinel", 170, rgb(230, 200, 120), "arcane", 4, { { item = "glyph_tablets", chance = 1 } })

-- The Fracture (170–250)
mob("deepfolk_warrior", "Deepfolk Warrior", 178, rgb(60, 120, 140), { element = "water" })
mob("abyss_angler", "Abyss Angler", 190, rgb(40, 60, 90), { element = "water", health = 0.9 })
boss("king_oruun", "King Oruun the Drowned", 200, rgb(60, 140, 160), "water", 4, { { item = "abyssal_pearl", chance = 1 } })
mob("covenant_acolyte", "Covenant Acolyte", 206, rgb(90, 50, 120), { element = "shadow" })
mob("moon_shade", "Moon Shade", 215, rgb(150, 120, 200), { element = "shadow", speed = 18 })
boss("eclipse_warden", "The Eclipse Warden", 225, rgb(110, 60, 160), "shadow", 4, { { item = "moonsteel", chance = 1 } })
mob("storm_remnant", "Storm Remnant", 232, rgb(150, 235, 255), { element = "lightning" })
mob("sky_engine_drone", "Sky-Engine Drone", 242, rgb(230, 220, 150), { element = "light", health = 1.1 })
boss("last_storm_guardian", "Last Storm Guardian", 250, rgb(255, 230, 140), "lightning", 4.2, { { item = "stormheart_core", chance = 1 } })

Enemies.List = list

-- XP and gold for a kill at a given enemy level.
function Enemies.xp(level: number, isBoss: boolean?): number
	local base = 20 + 15 * level ^ 1.25
	return math.floor(if isBoss then base * 12 else base)
end

function Enemies.gold(level: number, isBoss: boolean?): number
	local base = 5 + level * 2
	return math.floor(if isBoss then base * 15 else base)
end

-- Chance that a boss also drops a random Relic Fruit (section 4.2: world-boss drops).
Enemies.BossFruitChance = 0.02

return Enemies
