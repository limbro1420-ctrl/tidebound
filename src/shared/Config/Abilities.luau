--!strict
--[[
	Every Resonance (fruit power) and Sea Discipline, as data (design doc, sections 7 and 11).
	Designers tune numbers here without touching CombatService.

	Damage is written against a 100 HP target at level 1; Progression.damageScale scales it.
	Each fruit: 5 abilities (unlocked at mastery 1/25/50/75/100), 1 ultimate (mastery 200),
	1 passive, 1 burden. A Mythical's base DPS stays within 10% of a Rare's (section 7):
	rarity buys spectacle and utility, not raw numbers.

	Kinds:
	  Projectile  travels from the caster toward the aim point; hits the first target, may explode
	  Strike      melee cone in front of the caster
	  Nova        burst around the caster
	  Beam        instant line from the caster toward the aim point
	  Zone        lingering area at the aim point, ticks damage/effects
	  Dash        moves the caster forward, hitting what it passes
	  Buff        timed stat change on the caster (or allies in radius)
	  Heal        heals allies in radius (the caster too, unless the burden blocks it)
	  Transform   timed form with stat changes
	  Mirror      recasts the last ability that hit you (Echo Mirror)
	  Rewind      restores an ally's position and HP from 3 s ago (Chronotide)
	  Reveal      shows fruits, treasure and stealthed targets nearby (Wayfinder's Eye)
]]

export type Effects = {
	stun: number?, -- seconds (capped by the stun-lock rule)
	slow: number?, -- 0-1 move speed reduction
	slowTime: number?,
	knockback: number?, -- studs/s
	burn: number?, -- damage per second
	burnTime: number?,
	pull: number?, -- studs/s toward the caster
	blind: number?, -- seconds
}

export type Stats = {
	damage: number?, -- outgoing damage multiplier, e.g. 0.1 = +10%
	damageTaken: number?, -- incoming damage multiplier change, e.g. -0.15 = 15% less
	move: number?, -- walk speed change
	jump: number?,
	maxHealth: number?,
	energyRegen: number?,
	energyDrain: number?, -- energy per second
	cooldown: number?, -- cooldown change, e.g. -0.1 = 10% faster
	regen: number?, -- share of max HP per second
	shipSpeed: number?,
	compass: number?, -- studs
	noJump: boolean?,
	noCannons: boolean?,
	cannonTaken: number?, -- extra damage from cannon hits
}

export type Ability = {
	id: string,
	name: string,
	kind: string,
	element: string,
	unlock: number, -- mastery (or discipline) level
	damage: number?,
	cooldown: number,
	energy: number,
	range: number?,
	radius: number?,
	width: number?,
	speed: number?,
	duration: number?,
	tick: number?,
	heal: number?, -- share of max HP
	effects: Effects?,
	stats: Stats?, -- Buff / Transform
	allies: boolean?, -- Buff applies to allies in radius too
	fx: string?,
}

export type Resonance = {
	fruitId: string,
	element: string,
	abilities: { Ability },
	ultimate: Ability,
	passive: { name: string, text: string, stats: Stats?, onHit: Effects? },
	burden: { name: string, text: string, rule: string, value: number? },
}

local function A(id: string, name: string, kind: string, element: string, unlock: number, props: { [string]: any }): Ability
	local a = props :: any
	a.id = id
	a.name = name
	a.kind = kind
	a.element = element
	a.unlock = unlock
	a.fx = a.fx or `{element}_{kind}`
	return a :: Ability
end

local Abilities = {}

-- Elements and their colours (section 12, colour language).
Abilities.ElementColors = {
	fire = Color3.fromRGB(255, 140, 40),
	lightning = Color3.fromRGB(150, 235, 255),
	ice = Color3.fromRGB(170, 220, 255),
	earth = Color3.fromRGB(214, 150, 60),
	wind = Color3.fromRGB(140, 240, 190),
	shadow = Color3.fromRGB(110, 60, 160),
	beast = Color3.fromRGB(230, 200, 150),
	water = Color3.fromRGB(60, 170, 230),
	light = Color3.fromRGB(255, 220, 110),
	nature = Color3.fromRGB(120, 220, 110),
	arcane = Color3.fromRGB(240, 150, 210),
	physical = Color3.fromRGB(235, 235, 235),
} :: { [string]: Color3 }

local U = { 1, 25, 50, 75, 100 }
local ULT = 200

Abilities.Fruits = {
	emberheart = {
		fruitId = "emberheart",
		element = "fire",
		abilities = {
			A("ember_bolt", "Ember Bolt", "Projectile", "fire", U[1], { damage = 9, cooldown = 3, energy = 12, range = 120, speed = 140, width = 2, radius = 6, effects = { burn = 1.5, burnTime = 3 } }),
			A("flame_trail", "Flame Trail", "Dash", "fire", U[2], { damage = 8, cooldown = 8, energy = 18, range = 35, width = 6, effects = { burn = 2, burnTime = 3 } }),
			A("cinder_burst", "Cinder Burst", "Nova", "fire", U[3], { damage = 14, cooldown = 9, energy = 22, radius = 16, effects = { knockback = 40 } }),
			A("pyre_field", "Pyre Field", "Zone", "fire", U[4], { damage = 3, cooldown = 14, energy = 25, range = 80, radius = 18, duration = 5, tick = 0.5 }),
			A("flare_lance", "Flare Lance", "Beam", "fire", U[5], { damage = 18, cooldown = 12, energy = 28, range = 110, width = 3 }),
		},
		ultimate = A("sunfall", "Sunfall", "Zone", "fire", ULT, { damage = 40, cooldown = 120, energy = 50, range = 150, radius = 30, duration = 1.2, tick = 1.2, effects = { burn = 3, burnTime = 4, knockback = 60 }, fx = "fire_Meteor" }),
		passive = { name = "Kindled", text = "Your hits set targets alight.", onHit = { burn = 0.8, burnTime = 2 } },
		burden = { name = "Doused", text = "Takes 20% more damage from ice and water.", rule = "weakTo", value = 0.2 },
	},

	stormglass = {
		fruitId = "stormglass",
		element = "lightning",
		abilities = {
			A("chain_bolt", "Chain Bolt", "Beam", "lightning", U[1], { damage = 9, cooldown = 3.5, energy = 12, range = 90, width = 2.5 }),
			A("blink", "Blink", "Dash", "lightning", U[2], { damage = 6, cooldown = 6, energy = 15, range = 45, width = 5 }),
			A("static_field", "Static Field", "Nova", "lightning", U[3], { damage = 10, cooldown = 10, energy = 22, radius = 18, effects = { stun = 0.6 } }),
			A("storm_cloud", "Storm Cloud", "Zone", "lightning", U[4], { damage = 4, cooldown = 15, energy = 26, range = 90, radius = 16, duration = 5, tick = 0.5 }),
			A("arc_spear", "Arc Spear", "Projectile", "lightning", U[5], { damage = 17, cooldown = 11, energy = 26, range = 160, speed = 260, width = 2, effects = { stun = 0.4 } }),
		},
		ultimate = A("tempest_crown", "Tempest Crown", "Zone", "lightning", ULT, { damage = 9, cooldown = 120, energy = 50, range = 10, radius = 34, duration = 4, tick = 0.5, fx = "lightning_Tempest" }),
		passive = { name = "Static", text = "+10% move speed.", stats = { move = 0.1 } },
		burden = { name = "Grounded", text = "Slowed by 20% on sand and mud.", rule = "sandSlow", value = 0.2 },
	},

	rimefrost = {
		fruitId = "rimefrost",
		element = "ice",
		abilities = {
			A("frost_shard", "Frost Shard", "Projectile", "ice", U[1], { damage = 9, cooldown = 3, energy = 12, range = 120, speed = 150, width = 2, effects = { slow = 0.25, slowTime = 2 } }),
			A("ice_path", "Ice Path", "Dash", "ice", U[2], { damage = 5, cooldown = 8, energy = 16, range = 40, width = 6, effects = { slow = 0.3, slowTime = 2 } }),
			A("ice_wall", "Ice Wall", "Zone", "ice", U[3], { damage = 2, cooldown = 12, energy = 20, range = 40, radius = 10, duration = 4, tick = 0.5, effects = { slow = 0.6, slowTime = 0.6 } }),
			A("frost_nova", "Frost Nova", "Nova", "ice", U[4], { damage = 12, cooldown = 11, energy = 24, radius = 16, effects = { stun = 0.8 } }),
			A("glacier_lance", "Glacier Lance", "Beam", "ice", U[5], { damage = 17, cooldown = 12, energy = 27, range = 100, width = 3, effects = { slow = 0.4, slowTime = 2 } }),
		},
		ultimate = A("white_blizzard", "White Blizzard", "Zone", "ice", ULT, { damage = 7, cooldown = 120, energy = 50, range = 20, radius = 36, duration = 5, tick = 0.5, effects = { slow = 0.5, slowTime = 1 }, fx = "ice_Blizzard" }),
		passive = { name = "Frostbite", text = "Your hits slow by 10%.", onHit = { slow = 0.1, slowTime = 1.5 } },
		burden = { name = "Meltwater", text = "15% slower in hot zones.", rule = "hotSlow", value = 0.15 },
	},

	quakestone = {
		fruitId = "quakestone",
		element = "earth",
		abilities = {
			A("rock_toss", "Rock Toss", "Projectile", "earth", U[1], { damage = 11, cooldown = 4, energy = 14, range = 90, speed = 110, width = 3, radius = 8 }),
			A("shockwave", "Shockwave", "Strike", "earth", U[2], { damage = 12, cooldown = 7, energy = 18, range = 30, radius = 12, effects = { knockback = 50 } }),
			A("rock_armour", "Rock Armour", "Buff", "earth", U[3], { cooldown = 18, energy = 20, duration = 6, stats = { damageTaken = -0.35, noJump = true } }),
			A("fissure", "Fissure", "Beam", "earth", U[4], { damage = 15, cooldown = 12, energy = 25, range = 70, width = 6, effects = { stun = 0.7 } }),
			A("boulder_rush", "Boulder Rush", "Dash", "earth", U[5], { damage = 15, cooldown = 12, energy = 26, range = 40, width = 8, effects = { knockback = 60 } }),
		},
		ultimate = A("worldbreaker", "Worldbreaker", "Nova", "earth", ULT, { damage = 38, cooldown = 120, energy = 50, radius = 30, effects = { stun = 1.2, knockback = 70 }, fx = "earth_Worldbreaker" }),
		passive = { name = "Bedrock", text = "Take 8% less damage.", stats = { damageTaken = -0.08 } },
		burden = { name = "Heavy", text = "Can't jump while armoured.", rule = "armourNoJump" },
	},

	galeleaf = {
		fruitId = "galeleaf",
		element = "wind",
		abilities = {
			A("gust", "Gust", "Strike", "wind", U[1], { damage = 8, cooldown = 3, energy = 11, range = 26, radius = 10, effects = { knockback = 55 } }),
			A("updraft", "Updraft", "Buff", "wind", U[2], { cooldown = 10, energy = 14, duration = 4, stats = { jump = 0.8, move = 0.2 } }),
			A("razor_wind", "Razor Wind", "Projectile", "wind", U[3], { damage = 12, cooldown = 7, energy = 18, range = 130, speed = 190, width = 4 }),
			A("sail_wind", "Sail Wind", "Buff", "wind", U[4], { cooldown = 30, energy = 20, duration = 20, radius = 30, allies = true, stats = { shipSpeed = 0.25 } }),
			A("cyclone", "Cyclone", "Zone", "wind", U[5], { damage = 4, cooldown = 13, energy = 26, range = 80, radius = 14, duration = 4, tick = 0.5, effects = { pull = 18 } }),
		},
		ultimate = A("heavens_gale", "Heaven's Gale", "Zone", "wind", ULT, { damage = 8, cooldown = 120, energy = 50, range = 90, radius = 26, duration = 4, tick = 0.5, effects = { pull = 25, knockback = 20 }, fx = "wind_Tornado" }),
		passive = { name = "Tailwind", text = "+10% move speed and +10% ship speed at the helm.", stats = { move = 0.1, shipSpeed = 0.1 } },
		burden = { name = "Stifled", text = "15% less damage indoors.", rule = "enclosedWeak", value = 0.15 },
	},

	duskveil = {
		fruitId = "duskveil",
		element = "shadow",
		abilities = {
			A("shade_bolt", "Shade Bolt", "Projectile", "shadow", U[1], { damage = 9, cooldown = 3, energy = 12, range = 120, speed = 150, width = 2 }),
			A("shade_walk", "Shade Walk", "Dash", "shadow", U[2], { damage = 7, cooldown = 7, energy = 16, range = 45, width = 5 }),
			A("blinding_mist", "Blinding Mist", "Zone", "shadow", U[3], { damage = 2, cooldown = 13, energy = 22, range = 60, radius = 16, duration = 5, tick = 0.5, effects = { blind = 1 } }),
			A("night_grasp", "Night Grasp", "Beam", "shadow", U[4], { damage = 13, cooldown = 11, energy = 24, range = 70, width = 4, effects = { pull = 60 } }),
			A("umbral_burst", "Umbral Burst", "Nova", "shadow", U[5], { damage = 17, cooldown = 12, energy = 27, radius = 16, effects = { stun = 0.6 } }),
		},
		ultimate = A("eclipse_field", "Eclipse Field", "Zone", "shadow", ULT, { damage = 9, cooldown = 120, energy = 50, range = 10, radius = 32, duration = 5, tick = 0.5, effects = { blind = 1, slow = 0.3, slowTime = 1 }, fx = "shadow_Eclipse" }),
		passive = { name = "Umbral", text = "+10% damage at night.", stats = {} },
		burden = { name = "Sunshy", text = "15% less damage in bright daylight.", rule = "daylightWeak", value = 0.15 },
	},

	ironback_tortoise = {
		fruitId = "ironback_tortoise",
		element = "beast",
		abilities = {
			A("shell_bash", "Shell Bash", "Strike", "beast", U[1], { damage = 10, cooldown = 3.5, energy = 12, range = 12, radius = 9, effects = { knockback = 35 } }),
			A("shell_spin", "Shell Spin", "Dash", "beast", U[2], { damage = 10, cooldown = 9, energy = 18, range = 35, width = 8, effects = { knockback = 45 } }),
			A("shield_wall", "Shield Wall", "Buff", "beast", U[3], { cooldown = 18, energy = 22, duration = 6, radius = 16, allies = true, stats = { damageTaken = -0.3 } }),
			A("tremor_stomp", "Tremor Stomp", "Nova", "beast", U[4], { damage = 12, cooldown = 11, energy = 22, radius = 15, effects = { stun = 0.8 } }),
			A("ironback_form", "Ironback Form", "Transform", "beast", U[5], { cooldown = 30, energy = 30, duration = 12, stats = { damageTaken = -0.25, maxHealth = 0.3, damage = 0.1 } }),
		},
		ultimate = A("bastion_shell", "Bastion Shell", "Nova", "beast", ULT, { damage = 30, cooldown = 120, energy = 50, radius = 24, effects = { stun = 1, knockback = 60 }, fx = "beast_Shell" }),
		passive = { name = "Iron Hide", text = "Take 15% less damage.", stats = { damageTaken = -0.15 } },
		burden = { name = "Slow and Steady", text = "20% slower movement.", rule = "always", value = 0 },
	},

	moonfang_wolf = {
		fruitId = "moonfang_wolf",
		element = "beast",
		abilities = {
			A("fang_rend", "Fang Rend", "Strike", "beast", U[1], { damage = 10, cooldown = 3, energy = 11, range = 10, radius = 8 }),
			A("pounce", "Pounce", "Dash", "beast", U[2], { damage = 12, cooldown = 7, energy = 17, range = 40, width = 6, effects = { stun = 0.4 } }),
			A("pack_howl", "Pack Howl", "Buff", "beast", U[3], { cooldown = 20, energy = 20, duration = 8, radius = 30, allies = true, stats = { damage = 0.12, move = 0.1 } }),
			A("savage_flurry", "Savage Flurry", "Strike", "beast", U[4], { damage = 16, cooldown = 10, energy = 24, range = 12, radius = 10 }),
			A("moonfang_form", "Moonfang Form", "Transform", "beast", U[5], { cooldown = 30, energy = 30, duration = 12, stats = { move = 0.35, damage = 0.15 } }),
		},
		ultimate = A("lunar_hunt", "Lunar Hunt", "Dash", "beast", ULT, { damage = 36, cooldown = 120, energy = 50, range = 70, width = 10, effects = { stun = 1 }, fx = "beast_Hunt" }),
		passive = { name = "Hunter's Stride", text = "+10% move speed.", stats = { move = 0.1 } },
		burden = { name = "Moonbound", text = "+15% damage at night, -15% at noon.", rule = "moonbound", value = 0.15 },
	},

	thunder_roc = {
		fruitId = "thunder_roc",
		element = "lightning",
		abilities = {
			A("talon_strike", "Talon Strike", "Strike", "lightning", U[1], { damage = 10, cooldown = 3, energy = 11, range = 12, radius = 9 }),
			A("wing_gust", "Wing Gust", "Projectile", "lightning", U[2], { damage = 10, cooldown = 6, energy = 16, range = 110, speed = 170, width = 5, effects = { knockback = 40 } }),
			A("roc_form", "Roc Form", "Transform", "lightning", U[3], { cooldown = 25, energy = 28, duration = 14, stats = { move = 0.5, jump = 1.5, noCannons = true } }),
			A("thunderclap", "Thunderclap", "Nova", "lightning", U[4], { damage = 13, cooldown = 11, energy = 24, radius = 16, effects = { stun = 0.6 } }),
			A("dive_bomb", "Dive Bomb", "Dash", "lightning", U[5], { damage = 17, cooldown = 12, energy = 27, range = 50, width = 10, effects = { knockback = 60 } }),
		},
		ultimate = A("storm_wings", "Storm Wings", "Zone", "lightning", ULT, { damage = 10, cooldown = 120, energy = 50, range = 60, radius = 28, duration = 3, tick = 0.5, effects = { stun = 0.3 }, fx = "lightning_Wings" }),
		passive = { name = "Skyborn", text = "+25% jump height.", stats = { jump = 0.25 } },
		burden = { name = "Feathered", text = "Can't use cannons while transformed.", rule = "formNoCannons" },
	},

	coralback_kraken = {
		fruitId = "coralback_kraken",
		element = "water",
		abilities = {
			A("tentacle_lash", "Tentacle Lash", "Strike", "water", U[1], { damage = 10, cooldown = 3, energy = 12, range = 18, radius = 10 }),
			A("tentacle_grab", "Tentacle Grab", "Beam", "water", U[2], { damage = 8, cooldown = 9, energy = 18, range = 50, width = 4, effects = { pull = 70, stun = 0.4 } }),
			A("ink_cloud", "Ink Cloud", "Zone", "water", U[3], { damage = 2, cooldown = 13, energy = 20, range = 30, radius = 16, duration = 5, tick = 0.5, effects = { blind = 1 } }),
			A("kraken_form", "Kraken Form", "Transform", "water", U[4], { cooldown = 30, energy = 30, duration = 14, stats = { damageTaken = -0.15, maxHealth = 0.2, damage = 0.1 } }),
			A("undertow", "Undertow", "Zone", "water", U[5], { damage = 5, cooldown = 13, energy = 26, range = 80, radius = 16, duration = 3, tick = 0.5, effects = { pull = 30 } }),
		},
		ultimate = A("abyss_maw", "Abyss Maw", "Nova", "water", ULT, { damage = 36, cooldown = 120, energy = 50, radius = 28, effects = { pull = 50, stun = 1 }, fx = "water_Maw" }),
		passive = { name = "Tidal Blood", text = "+25% Energy regeneration.", stats = { energyRegen = 0.25 } },
		burden = { name = "Dries Out", text = "Transforming on land costs 50% more Energy.", rule = "landTransformCost", value = 0.5 },
	},

	abyssal_leviathan = {
		fruitId = "abyssal_leviathan",
		element = "water",
		abilities = {
			A("serpent_bite", "Serpent Bite", "Strike", "water", U[1], { damage = 11, cooldown = 3.5, energy = 12, range = 14, radius = 10 }),
			A("riptide", "Riptide", "Dash", "water", U[2], { damage = 11, cooldown = 8, energy = 18, range = 50, width = 8 }),
			A("tidal_wave", "Tidal Wave", "Beam", "water", U[3], { damage = 14, cooldown = 11, energy = 24, range = 90, width = 10, effects = { knockback = 50 } }),
			A("leviathan_form", "Leviathan Form", "Transform", "water", U[4], { cooldown = 45, energy = 35, duration = 15, stats = { damage = 0.15, damageTaken = -0.15, maxHealth = 0.3 } }),
			A("deep_coil", "Deep Coil", "Nova", "water", U[5], { damage = 16, cooldown = 13, energy = 27, radius = 18, effects = { stun = 0.8 } }),
		},
		ultimate = A("worldserpent", "World Serpent", "Dash", "water", ULT, { damage = 40, cooldown = 120, energy = 50, range = 120, width = 18, effects = { knockback = 80 }, fx = "water_Serpent" }),
		passive = { name = "Abyssal Scales", text = "Take 10% less damage.", stats = { damageTaken = -0.1 } },
		burden = { name = "Colossal Wake", text = "Transform and ultimate cooldowns are 50% longer, and you glow while transformed.", rule = "longCooldown", value = 0.5 },
	},

	starforged_colossus = {
		fruitId = "starforged_colossus",
		element = "light",
		abilities = {
			A("star_fist", "Star Fist", "Strike", "light", U[1], { damage = 11, cooldown = 3.5, energy = 12, range = 14, radius = 10 }),
			A("ground_slam", "Ground Slam", "Nova", "light", U[2], { damage = 12, cooldown = 9, energy = 20, radius = 18, effects = { stun = 0.6 } }),
			A("colossus_form", "Colossus Form", "Transform", "light", U[3], { cooldown = 35, energy = 32, duration = 14, stats = { maxHealth = 0.5, damage = 0.15, move = -0.1, cannonTaken = 0.3 } }),
			A("meteor_stomp", "Meteor Stomp", "Zone", "light", U[4], { damage = 16, cooldown = 13, energy = 25, range = 60, radius = 14, duration = 0.6, tick = 0.6, effects = { knockback = 60 } }),
			A("star_lance", "Star Lance", "Beam", "light", U[5], { damage = 17, cooldown = 12, energy = 27, range = 110, width = 4 }),
		},
		ultimate = A("cataclysm", "Cataclysm", "Nova", "light", ULT, { damage = 40, cooldown = 120, energy = 50, radius = 34, effects = { stun = 1.2, knockback = 80 }, fx = "light_Cataclysm" }),
		passive = { name = "Starforged", text = "+15% max health.", stats = { maxHealth = 0.15 } },
		burden = { name = "Big Target", text = "Cannon hits deal 30% more damage while transformed.", rule = "formCannonWeak" },
	},

	gilded_sun_king = {
		fruitId = "gilded_sun_king",
		element = "light",
		abilities = {
			A("solar_ray", "Solar Ray", "Beam", "light", U[1], { damage = 9, cooldown = 3.5, energy = 12, range = 100, width = 2.5 }),
			A("gilded_step", "Gilded Step", "Dash", "light", U[2], { damage = 6, cooldown = 7, energy = 15, range = 40, width = 5 }),
			A("light_crown", "Light Crown", "Buff", "light", U[3], { cooldown = 20, energy = 20, duration = 8, radius = 24, allies = true, stats = { damage = 0.12 } }),
			A("sun_king_form", "Sun-King Form", "Transform", "light", U[4], { cooldown = 30, energy = 25, duration = 12, stats = { damage = 0.2, energyDrain = 6 } }),
			A("solar_flare", "Solar Flare", "Nova", "light", U[5], { damage = 16, cooldown = 12, energy = 27, radius = 18, effects = { blind = 1.5 } }),
		},
		ultimate = A("noon_judgement", "Noon Judgement", "Beam", "light", ULT, { damage = 40, cooldown = 120, energy = 50, range = 160, width = 10, fx = "light_Judgement" }),
		passive = { name = "Radiant", text = "Landed hits refill extra Energy.", stats = { energyRegen = 0.1 } },
		burden = { name = "Burning Bright", text = "Sun-King Form drains Energy fast.", rule = "formEnergyDrain" },
	},

	skykeepers_echo = {
		fruitId = "skykeepers_echo",
		element = "light",
		abilities = {
			A("sky_lance", "Sky Lance", "Projectile", "light", U[1], { damage = 9, cooldown = 3, energy = 12, range = 140, speed = 200, width = 2 }),
			A("wings_of_light", "Wings of Light", "Dash", "light", U[2], { damage = 7, cooldown = 7, energy = 16, range = 50, width = 6 }),
			A("guardian_ward", "Guardian Ward", "Buff", "light", U[3], { cooldown = 20, energy = 22, duration = 6, radius = 24, allies = true, stats = { damageTaken = -0.25 } }),
			A("glyph_storm", "Glyph Storm", "Zone", "light", U[4], { damage = 4, cooldown = 14, energy = 26, range = 90, radius = 18, duration = 5, tick = 0.5 }),
			A("old_sky_beam", "Old Sky Beam", "Beam", "light", U[5], { damage = 17, cooldown = 12, energy = 27, range = 120, width = 4 }),
		},
		ultimate = A("guardian_descent", "Guardian Descent", "Transform", "light", ULT, { cooldown = 120, energy = 50, duration = 15, stats = { damage = 0.3, damageTaken = -0.3, move = 0.2 }, fx = "light_Guardian" }),
		passive = { name = "Old Sky Grace", text = "+5% damage, -5% damage taken.", stats = { damage = 0.05, damageTaken = -0.05 } },
		burden = { name = "Once Per Life", text = "The ultimate can be used once per life.", rule = "ultOncePerLife" },
	},

	bloomroot = {
		fruitId = "bloomroot",
		element = "nature",
		abilities = {
			A("thorn_dart", "Thorn Dart", "Projectile", "nature", U[1], { damage = 6, cooldown = 3, energy = 10, range = 110, speed = 150, width = 2 }),
			A("healing_vines", "Healing Vines", "Heal", "nature", U[2], { cooldown = 10, energy = 20, radius = 24, heal = 0.2 }),
			A("root_snare", "Root Snare", "Zone", "nature", U[3], { damage = 2, cooldown = 12, energy = 20, range = 60, radius = 10, duration = 3, tick = 0.5, effects = { slow = 0.7, slowTime = 0.6 } }),
			A("cleansing_bloom", "Cleansing Bloom", "Heal", "nature", U[4], { cooldown = 16, energy = 24, radius = 24, heal = 0.15 }),
			A("verdant_burst", "Verdant Burst", "Nova", "nature", U[5], { damage = 10, cooldown = 12, energy = 24, radius = 16, effects = { knockback = 40 } }),
		},
		ultimate = A("worldtree", "Worldtree", "Heal", "nature", ULT, { cooldown = 120, energy = 50, radius = 40, heal = 0.6, fx = "nature_Worldtree" }),
		passive = { name = "Photosynthesis", text = "Regenerate 1% health per second.", stats = { regen = 0.01 } },
		burden = { name = "Gentle", text = "Low damage.", rule = "always" },
	},

	echo_mirror = {
		fruitId = "echo_mirror",
		element = "arcane",
		abilities = {
			A("mirror_shard", "Mirror Shard", "Projectile", "arcane", U[1], { damage = 9, cooldown = 3, energy = 12, range = 120, speed = 160, width = 2 }),
			A("reflection", "Reflection", "Mirror", "arcane", U[2], { cooldown = 10, energy = 20 }),
			A("prism_guard", "Prism Guard", "Buff", "arcane", U[3], { cooldown = 18, energy = 20, duration = 5, stats = { damageTaken = -0.4 } }),
			A("glass_rain", "Glass Rain", "Zone", "arcane", U[4], { damage = 4, cooldown = 14, energy = 25, range = 80, radius = 16, duration = 4, tick = 0.5 }),
			A("shatter_step", "Shatter Step", "Dash", "arcane", U[5], { damage = 14, cooldown = 11, energy = 24, range = 40, width = 6 }),
		},
		ultimate = A("hall_of_mirrors", "Hall of Mirrors", "Nova", "arcane", ULT, { damage = 36, cooldown = 120, energy = 50, radius = 30, effects = { stun = 1 }, fx = "arcane_Mirrors" }),
		passive = { name = "Refraction", text = "Take 5% less damage.", stats = { damageTaken = -0.05 } },
		burden = { name = "Imperfect Copy", text = "Copied abilities hit at 70% strength.", rule = "mirrorStrength", value = 0.7 },
	},

	wayfinders_eye = {
		fruitId = "wayfinders_eye",
		element = "arcane",
		abilities = {
			A("seeker_bolt", "Seeker Bolt", "Projectile", "arcane", U[1], { damage = 8, cooldown = 3, energy = 12, range = 130, speed = 170, width = 3 }),
			A("true_sight", "True Sight", "Reveal", "arcane", U[2], { cooldown = 20, energy = 15, radius = 600, duration = 10 }),
			A("navigators_call", "Navigator's Call", "Buff", "arcane", U[3], { cooldown = 30, energy = 20, duration = 30, radius = 40, allies = true, stats = { shipSpeed = 0.2 } }),
			A("marked_prey", "Marked Prey", "Beam", "arcane", U[4], { damage = 10, cooldown = 10, energy = 20, range = 120, width = 3, effects = { slow = 0.2, slowTime = 4 } }),
			A("star_chart", "Star Chart", "Buff", "arcane", U[5], { cooldown = 25, energy = 20, duration = 12, stats = { move = 0.25, compass = 600 } }),
		},
		ultimate = A("all_seeing", "All-Seeing", "Reveal", "arcane", ULT, { cooldown = 120, energy = 40, radius = 3000, duration = 20, fx = "arcane_Eye" }),
		passive = { name = "Wayfinder", text = "+300 studs of Relic Compass range.", stats = { compass = 300 } },
		burden = { name = "Seer, Not Soldier", text = "Few combat moves.", rule = "always" },
	},

	chronotide = {
		fruitId = "chronotide",
		element = "arcane",
		abilities = {
			A("time_bolt", "Time Bolt", "Projectile", "arcane", U[1], { damage = 9, cooldown = 3, energy = 12, range = 120, speed = 150, width = 2, effects = { slow = 0.15, slowTime = 1.5 } }),
			A("rewind", "Rewind", "Rewind", "arcane", U[2], { cooldown = 18, energy = 25, radius = 40 }),
			A("stasis_field", "Stasis Field", "Zone", "arcane", U[3], { damage = 2, cooldown = 14, energy = 24, range = 70, radius = 16, duration = 4, tick = 0.5, effects = { slow = 0.5, slowTime = 0.6 } }),
			A("haste", "Haste", "Buff", "arcane", U[4], { cooldown = 20, energy = 20, duration = 8, radius = 24, allies = true, stats = { move = 0.2, cooldown = -0.15 } }),
			A("paradox", "Paradox", "Nova", "arcane", U[5], { damage = 15, cooldown = 12, energy = 26, radius = 16, effects = { stun = 0.7 } }),
		},
		ultimate = A("hourglass", "Hourglass", "Zone", "arcane", ULT, { damage = 6, cooldown = 120, energy = 50, range = 20, radius = 34, duration = 6, tick = 0.5, effects = { slow = 0.6, slowTime = 0.6 }, fx = "arcane_Hourglass" }),
		passive = { name = "Borrowed Time", text = "Cooldowns 10% faster.", stats = { cooldown = -0.1 } },
		burden = { name = "No Self-Mending", text = "Your heals and rewinds can't target you.", rule = "noSelfHeal" },
	},
} :: { [string]: Resonance }

-- Ironback's slow walk is a burden, but is applied as a stat so it shows in the HUD.
Abilities.Fruits.ironback_tortoise.passive.stats = { damageTaken = -0.15, move = -0.2 }
-- Bloomroot's low damage is a burden, not a balance mistake.
Abilities.Fruits.bloomroot.passive.stats = { regen = 0.01, damage = -0.25 }
-- Wayfinder's few combat moves cost it a little damage too.
Abilities.Fruits.wayfinders_eye.passive.stats = { compass = 300, damage = -0.1 }

-- Sea Disciplines (section 7). M1 is the basic attack; slots unlock at discipline 1/10/20/35/50.
local D = { 1, 10, 20, 35, 50 }

Abilities.Disciplines = {
	blade = {
		basic = A("blade_slash", "Slash", "Strike", "physical", 1, { damage = 5, cooldown = 0.45, energy = 0, range = 9, radius = 7 }),
		abilities = {
			A("riposte", "Riposte", "Strike", "physical", D[1], { damage = 10, cooldown = 4, energy = 10, range = 10, radius = 8 }),
			A("lunge", "Lunge", "Dash", "physical", D[2], { damage = 11, cooldown = 7, energy = 15, range = 30, width = 5 }),
			A("whirl", "Whirlwind", "Nova", "physical", D[3], { damage = 13, cooldown = 9, energy = 20, radius = 12 }),
			A("sever", "Sever", "Strike", "physical", D[4], { damage = 17, cooldown = 11, energy = 24, range = 12, radius = 9, effects = { slow = 0.3, slowTime = 2 } }),
			A("thousand_cuts", "Thousand Cuts", "Dash", "physical", D[5], { damage = 20, cooldown = 14, energy = 30, range = 40, width = 8, effects = { stun = 0.5 } }),
		},
	},
	gun = {
		basic = A("gun_shot", "Shot", "Projectile", "physical", 1, { damage = 4, cooldown = 0.55, energy = 0, range = 140, speed = 300, width = 1.5 }),
		abilities = {
			A("piercer", "Piercer", "Beam", "physical", D[1], { damage = 10, cooldown = 4, energy = 10, range = 150, width = 2 }),
			A("buckshot", "Buckshot", "Strike", "physical", D[2], { damage = 12, cooldown = 7, energy = 15, range = 25, radius = 12, effects = { knockback = 40 } }),
			A("smoke_bomb", "Smoke Bomb", "Zone", "physical", D[3], { damage = 1, cooldown = 12, energy = 18, range = 60, radius = 14, duration = 4, tick = 0.5, effects = { blind = 1 } }),
			A("explosive_round", "Explosive Round", "Projectile", "physical", D[4], { damage = 15, cooldown = 10, energy = 24, range = 140, speed = 160, width = 2, radius = 12 }),
			A("deadeye", "Deadeye", "Beam", "physical", D[5], { damage = 22, cooldown = 14, energy = 30, range = 220, width = 2 }),
		},
	},
	fist = {
		basic = A("fist_jab", "Jab", "Strike", "physical", 1, { damage = 4.5, cooldown = 0.35, energy = 0, range = 7, radius = 6 }),
		abilities = {
			A("haymaker", "Haymaker", "Strike", "physical", D[1], { damage = 11, cooldown = 4, energy = 10, range = 8, radius = 7, effects = { knockback = 50 } }),
			A("rush", "Rush", "Dash", "physical", D[2], { damage = 10, cooldown = 6, energy = 14, range = 28, width = 5 }),
			A("ground_pound", "Ground Pound", "Nova", "physical", D[3], { damage = 13, cooldown = 9, energy = 20, radius = 13, effects = { stun = 0.5 } }),
			A("iron_guard", "Iron Guard", "Buff", "physical", D[4], { cooldown = 16, energy = 18, duration = 5, stats = { damageTaken = -0.35 } }),
			A("tidebreaker", "Tidebreaker", "Strike", "physical", D[5], { damage = 22, cooldown = 14, energy = 30, range = 12, radius = 10, effects = { stun = 0.8, knockback = 70 } }),
		},
	},
	harpoon = {
		basic = A("harpoon_thrust", "Thrust", "Strike", "physical", 1, { damage = 5.5, cooldown = 0.6, energy = 0, range = 13, radius = 6 }),
		abilities = {
			A("harpoon_throw", "Harpoon Throw", "Projectile", "physical", D[1], { damage = 11, cooldown = 5, energy = 12, range = 110, speed = 180, width = 2 }),
			A("reel_in", "Reel In", "Beam", "physical", D[2], { damage = 8, cooldown = 8, energy = 15, range = 70, width = 3, effects = { pull = 70 } }),
			A("sweep", "Sweep", "Strike", "physical", D[3], { damage = 13, cooldown = 9, energy = 20, range = 16, radius = 14, effects = { knockback = 45 } }),
			A("anchor_line", "Anchor Line", "Zone", "physical", D[4], { damage = 3, cooldown = 12, energy = 20, range = 50, radius = 10, duration = 3, tick = 0.5, effects = { slow = 0.6, slowTime = 0.6 } }),
			A("leviathan_spear", "Leviathan Spear", "Projectile", "physical", D[5], { damage = 22, cooldown = 14, energy = 30, range = 160, speed = 220, width = 3, radius = 10, effects = { knockback = 60 } }),
		},
	},
} :: { [string]: { basic: Ability, abilities: { Ability }, pass: string? } }

-- Triple Blade (game pass): about the same damage per second as Blade, traded for wider arcs
-- and a ranged flying cut. A style, not a stat upgrade.
Abilities.Disciplines.triple_blade = {
	pass = "TripleBlade",
	basic = A("triple_slash", "Triple Slash", "Strike", "physical", 1, { damage = 5.5, cooldown = 0.5, energy = 0, range = 9, radius = 8 }),
	abilities = {
		A("three_fang_cut", "Three-Fang Cut", "Strike", "physical", D[1], { damage = 11, cooldown = 4.5, energy = 10, range = 10, radius = 9 }),
		A("tide_severance", "Tide Severance", "Dash", "physical", D[2], { damage = 12, cooldown = 7.5, energy = 15, range = 32, width = 6 }),
		A("cyclone_of_steel", "Cyclone of Steel", "Nova", "physical", D[3], { damage = 14, cooldown = 10, energy = 20, radius = 13 }),
		A("crossed_fangs", "Crossed Fangs", "Projectile", "physical", D[4], { damage = 16, cooldown = 11, energy = 24, range = 80, speed = 200, width = 4, effects = { slow = 0.3, slowTime = 1.5 } }),
		A("thousand_wave_storm", "Thousand-Wave Storm", "Nova", "physical", D[5], { damage = 21, cooldown = 15, energy = 30, radius = 16, effects = { stun = 0.6 } }),
	},
}

Abilities.DisciplineOrder = { "blade", "gun", "fist", "harpoon", "triple_blade" }

-- Display names for the HUD and menus.
Abilities.DisciplineNames = { blade = "Blade", gun = "Gun", fist = "Fist", harpoon = "Harpoon", triple_blade = "Triple Blade" } :: { [string]: string }

-- Mastery tree (section 7): 3 branches x 8 nodes x 5 ranks = 120 RP; a player earns 80.
-- Node n of a branch needs mastery 100 + (n - 1) * 25.
export type TreeNode = { id: string, name: string, maxRank: number, perRank: Stats }

Abilities.Tree = {
	Ravager = {
		{ id = "rav_power", name = "Power", maxRank = 5, perRank = { damage = 0.02 } },
		{ id = "rav_reach", name = "Reach", maxRank = 5, perRank = { damage = 0.01 } },
		{ id = "rav_ferocity", name = "Ferocity", maxRank = 5, perRank = { damage = 0.015 } },
		{ id = "rav_tempo", name = "Tempo", maxRank = 5, perRank = { cooldown = -0.01 } },
		{ id = "rav_hunger", name = "Hunger", maxRank = 5, perRank = { energyRegen = 0.03 } },
		{ id = "rav_finisher", name = "Finisher", maxRank = 5, perRank = { damage = 0.02 } },
		{ id = "rav_overload", name = "Overload", maxRank = 5, perRank = { damage = 0.015 } },
		{ id = "rav_apex", name = "Apex", maxRank = 5, perRank = { damage = 0.02 } },
	},
	Warden = {
		{ id = "war_bulwark", name = "Bulwark", maxRank = 5, perRank = { damageTaken = -0.015 } },
		{ id = "war_vigor", name = "Vigor", maxRank = 5, perRank = { maxHealth = 0.02 } },
		{ id = "war_mending", name = "Mending", maxRank = 5, perRank = { regen = 0.001 } },
		{ id = "war_resolve", name = "Resolve", maxRank = 5, perRank = { damageTaken = -0.01 } },
		{ id = "war_fortress", name = "Fortress", maxRank = 5, perRank = { maxHealth = 0.02 } },
		{ id = "war_patience", name = "Patience", maxRank = 5, perRank = { cooldown = -0.01 } },
		{ id = "war_aegis", name = "Aegis", maxRank = 5, perRank = { damageTaken = -0.015 } },
		{ id = "war_undying", name = "Undying", maxRank = 5, perRank = { maxHealth = 0.03 } },
	},
	Wanderer = {
		{ id = "wan_stride", name = "Stride", maxRank = 5, perRank = { move = 0.02 } },
		{ id = "wan_helm", name = "Helmsman", maxRank = 5, perRank = { shipSpeed = 0.02 } },
		{ id = "wan_seeker", name = "Seeker", maxRank = 5, perRank = { compass = 40 } },
		{ id = "wan_breath", name = "Second Wind", maxRank = 5, perRank = { energyRegen = 0.03 } },
		{ id = "wan_leap", name = "Leap", maxRank = 5, perRank = { jump = 0.04 } },
		{ id = "wan_trade", name = "Trade Winds", maxRank = 5, perRank = { shipSpeed = 0.02 } },
		{ id = "wan_drift", name = "Drift", maxRank = 5, perRank = { move = 0.02 } },
		{ id = "wan_horizon", name = "Horizon", maxRank = 5, perRank = { compass = 60 } },
	},
} :: { [string]: { TreeNode } }

Abilities.TreeBranches = { "Ravager", "Warden", "Wanderer" }

function Abilities.findNode(nodeId: string): (TreeNode?, string?, number?)
	for _, branch in Abilities.TreeBranches do
		for index, node in Abilities.Tree[branch] do
			if node.id == nodeId then
				return node, branch, index
			end
		end
	end
	return nil, nil, nil
end

return Abilities
