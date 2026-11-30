--!strict
-- Endgame (design doc, section 9) and long-term retention (section 14).

local EndgameConfig = {}

----------------------------------------------------------------------------
-- Renown: levels 1–100 after the level cap, reset each season. Never combat stats.

EndgameConfig.RenownMax = 100
function EndgameConfig.renownXp(level: number): number
	return 20000 + level * 1500
end
-- Small account-wide perks per Renown level, plus a cosmetic every 10 levels.
EndgameConfig.RenownPerks = { fishingLuck = 0.002, compass = 4 } -- per level

----------------------------------------------------------------------------
-- Relic Gear: 5 slots, sets with bonuses at 2, 4 and 5 pieces. Raids give the top sets.

EndgameConfig.GearSlots = { "coat", "hat", "boots", "charm", "weapon" }
export type GearSet = { name: string, tier: number, piece: { [string]: number }, bonus: { [number]: { [string]: number } }, source: string }
EndgameConfig.GearSets = {
	tidecaller = { name = "Tidecaller", tier = 1, piece = { damage = 0.01, maxHealth = 0.01 }, bonus = { [2] = { damage = 0.03 }, [4] = { maxHealth = 0.05 }, [5] = { energyRegen = 0.1 } }, source = "Blacksmith" },
	stormwrought = { name = "Stormwrought", tier = 2, piece = { damage = 0.02, move = 0.01 }, bonus = { [2] = { move = 0.04 }, [4] = { damage = 0.05 }, [5] = { cooldown = -0.05 } }, source = "Blacksmith" },
	skyforged = { name = "Skyforged", tier = 3, piece = { damage = 0.03, maxHealth = 0.02 }, bonus = { [2] = { damage = 0.04 }, [4] = { cooldown = -0.06 }, [5] = { damage = 0.06, energyRegen = 0.15 } }, source = "Eye of the Fracture raid" },
	drowned_crown = { name = "Drowned Crown", tier = 3, piece = { maxHealth = 0.04, damageTaken = -0.01 }, bonus = { [2] = { damageTaken = -0.04 }, [4] = { maxHealth = 0.08 }, [5] = { regen = 0.004, damageTaken = -0.04 } }, source = "Sunken Throne raid" },
	moonbound = { name = "Moonbound", tier = 3, piece = { damage = 0.02, move = 0.02 }, bonus = { [2] = { move = 0.05 }, [4] = { damage = 0.05 }, [5] = { cooldown = -0.08, jump = 0.2 } }, source = "Hollowmoon Crypt raid" },
} :: { [string]: GearSet }

-- Gear item ids are "gear_<set>_<slot>".
function EndgameConfig.parseGear(item: string): (string?, string?)
	local set, slot = string.match(item, "^gear_(.+)_(%a+)$")
	if set and slot and EndgameConfig.GearSets[set] and table.find(EndgameConfig.GearSlots, slot) then
		return set, slot
	end
	return nil, nil
end

----------------------------------------------------------------------------
-- Awakening (section 7): mastery 300 unlocks a solo trial against the fruit's echo.

EndgameConfig.AwakeningMastery = 300
EndgameConfig.AwakeningSeconds = 300
EndgameConfig.AwakenedUltDamage = 1.3 -- the second ultimate hits 30% harder
EndgameConfig.AwakenedPassive = 1.5 -- the passive's stats grow by half
EndgameConfig.SecondUltimateMastery = 350

----------------------------------------------------------------------------
-- The Relic Codex: titles at 25 / 50 / 75 / 100% (section 14).

EndgameConfig.CodexTitles = { [25] = "Collector", [50] = "Archivist", [75] = "Loremaster", [100] = "Keeper of the Codex" }
EndgameConfig.RareFish = { "glimmerfin", "stormeel", "moon_carp", "abyss_lantern", "sun_scale", "frost_cod", "ghost_ray", "relic_pike" }
EndgameConfig.RareFishChance = 0.03

----------------------------------------------------------------------------
-- World bosses: each every 2–4 hours on a rotation, at sea, shared damage, loot by contribution.

EndgameConfig.WorldBosses = {
	{ id = "wb_abyssal_leviathan", name = "The Abyssal Leviathan", element = "water", scale = 6, drops = { { item = "leviathan_spine_keel", chance = 0.04 } } },
	{ id = "wb_glacier_titan_prime", name = "Glacier Titan Prime", element = "ice", scale = 5.5, drops = { { item = "everfrost_ram", chance = 0.04 } } },
	{ id = "wb_storm_hydra", name = "The Storm Hydra", element = "lightning", scale = 5.5, drops = { { item = "stormheart_core", chance = 0.03 } } },
}
EndgameConfig.WorldBossInterval = { min = 2 * 3600, max = 4 * 3600 }
EndgameConfig.WorldBossFruitChance = 0.05

----------------------------------------------------------------------------
-- Legendary raids: 6–10 players, weekly lockout, 3–4 phase bosses with mechanics.

export type Phase = { name: string, element: string, mechanic: string, health: number }
EndgameConfig.Raids = {
	sky_engine = {
		name = "Eye of the Fracture: the Fallen Sky-Engine",
		island = "Eye of the Fracture",
		gear = "skyforged",
		phases = {
			{ name = "Storm Gate Warden", element = "lightning", mechanic = "adds", health = 30 },
			{ name = "Engine Heart", element = "light", mechanic = "pylons", health = 35 },
			{ name = "The Collapsing Span", element = "lightning", mechanic = "bridge", health = 35 },
			{ name = "The Fallen Sky-Engine", element = "light", mechanic = "enrage", health = 50 },
		},
	},
	oruun = {
		name = "Sunken Throne: King Oruun Unbound",
		island = "Sunken Throne of Oruun",
		gear = "drowned_crown",
		phases = {
			{ name = "Tide Priests", element = "water", mechanic = "adds", health = 30 },
			{ name = "The Pearl Seals", element = "water", mechanic = "pylons", health = 35 },
			{ name = "King Oruun Unbound", element = "water", mechanic = "enrage", health = 55 },
		},
	},
	hollowmoon = {
		name = "Hollowmoon Crypt",
		island = "Hollowmoon",
		gear = "moonbound",
		phases = {
			{ name = "Crypt Wardens", element = "shadow", mechanic = "adds", health = 30 },
			{ name = "The Moonbridge", element = "shadow", mechanic = "bridge", health = 35 },
			{ name = "The Masked Prior", element = "shadow", mechanic = "pylons", health = 40 },
			{ name = "The Eclipse Warden Ascendant", element = "shadow", mechanic = "enrage", health = 55 },
		},
	},
} :: { [string]: { name: string, island: string, gear: string, phases: { Phase } } }
EndgameConfig.RaidMinLevel = 200
EndgameConfig.RaidSize = { min = 1, max = 10 } -- 6–10 intended; Studio lets you solo-test
EndgameConfig.RaidLevel = 250

----------------------------------------------------------------------------
-- Ocean events: random, about every 30 minutes.

EndgameConfig.OceanEvents = { "ghost_fleet", "whirlpool", "convoy", "meteor_rain", "krakens_wake" }
EndgameConfig.OceanEventInterval = { min = 25 * 60, max = 35 * 60 }

-- Crew invasions: twice a week (Tuesday and Friday, 19:00 UTC), 3 waves.
EndgameConfig.InvasionDays = { 3, 6 } -- os.date("!*t").wday: Sunday = 1
EndgameConfig.InvasionHour = 19
EndgameConfig.InvasionMinCrew = 8
EndgameConfig.Armadas = { "Ashen Armada", "Hollow Fleet" }

-- Special dungeons.
EndgameConfig.DepthsFloors = 50
EndgameConfig.DepthsDailyAttempts = 3
EndgameConfig.DepthsModifiers = {
	{ id = "haste", name = "Hasted foes", text = "Enemies move 30% faster." },
	{ id = "burning", name = "Burning floor", text = "The floor burns: keep moving." },
	{ id = "fragile", name = "Fragile", text = "You take 20% more damage." },
	{ id = "swarm", name = "Swarm", text = "Twice the enemies, half their health." },
	{ id = "no_heal", name = "No mending", text = "Healing is halved." },
}
EndgameConfig.LabyrinthSize = 5

-- Seasons rotate their themed event every 10 weeks.
EndgameConfig.SeasonThemes = {
	{ id = "lanterns", name = "Festival of Lanterns", color = Color3.fromRGB(255, 200, 110), boss = "Lantern-Eater", fruit = "Lanternbloom" },
	{ id = "frostmoon", name = "Frostmoon Tide", color = Color3.fromRGB(180, 220, 255), boss = "The Frostmoon Wyrm", fruit = "Frostmoon Shard" },
	{ id = "ember", name = "Embertide Carnival", color = Color3.fromRGB(255, 130, 70), boss = "The Cinder Jester", fruit = "Jesterflame" },
	{ id = "deepsong", name = "Deepsong Regatta", color = Color3.fromRGB(80, 200, 220), boss = "The Choir Leviathan", fruit = "Songpearl" },
}

----------------------------------------------------------------------------
-- Retention (section 14)

-- Daily Bounty Board: 3 small tasks a day, unfinished ones wait up to 3 days.
EndgameConfig.DailyTasks = {
	{ kind = "kill", text = "Defeat %d enemies", min = 15, max = 30 },
	{ kind = "gather", text = "Gather %d resources", min = 8, max = 15 },
	{ kind = "fish", text = "Catch %d fish", min = 5, max = 10 },
	{ kind = "sail", text = "Sail %d studs", min = 4000, max = 8000 },
	{ kind = "quest", text = "Complete %d quests", min = 2, max = 4 },
	{ kind = "craft", text = "Craft %d items", min = 2, max = 4 },
}
EndgameConfig.DailyReward = { gold = 500, shards = 1 }
EndgameConfig.DailyKeepDays = 3

-- Tide Calendar: 28 days; missed days pause it, never reset it.
function EndgameConfig.calendarReward(day: number): { gold: number, shards: number, cosmetic: string? }
	return {
		gold = 200 + day * 25,
		shards = if day % 7 == 0 then 1 else 0,
		cosmetic = if day == 28 then "calendar_sail_tidewheel" else nil,
	}
end

-- Ship logbook milestones unlock ship cosmetics.
EndgameConfig.Logbook = {
	{ stat = "studs", at = 50000, reward = "log_wake_silver", name = "50,000 studs sailed" },
	{ stat = "studs", at = 500000, reward = "log_wake_gold", name = "500,000 studs sailed" },
	{ stat = "sunk", at = 10, reward = "log_flag_cutthroat", name = "10 ships sunk" },
	{ stat = "sunk", at = 100, reward = "log_flag_terror", name = "100 ships sunk" },
	{ stat = "storms", at = 5, reward = "log_sail_stormcloth", name = "5 storms survived" },
	{ stat = "storms", at = 50, reward = "log_figure_thunder", name = "50 storms survived" },
}

-- Mentors: level 150+ helping a new player to level 50.
EndgameConfig.MentorLevel = 150
EndgameConfig.MenteeMaxLevel = 49
EndgameConfig.MenteeGoal = 50
EndgameConfig.MentorTokens = 10
EndgameConfig.MentorShop = {
	{ id = "mentor_badge", name = "Mentor's badge (title frame)", tokens = 10 },
	{ id = "mentor_lantern_aura", name = "Guiding lantern aura", tokens = 25 },
	{ id = "mentor_sail", name = "Lighthouse sail pattern", tokens = 40 },
}

-- Comeback Tide: away 21+ days -> catch-up quests and 2x XP for 3 days.
EndgameConfig.ComebackDays = 21
EndgameConfig.ComebackBoostDays = 3

-- New Tide (Destiny Legacy): at level 250, start over with a new roll.
EndgameConfig.LegacyLevel = 250

return EndgameConfig
