--!strict
-- Crews (design doc, section 6): ranks, permissions, levels, perks, banners and contracts.

local CrewConfig = {}

CrewConfig.MinLevelToFound = 15
CrewConfig.FoundingCost = 5000
CrewConfig.MaxLevel = 50
CrewConfig.MaxTithe = 10 -- percent
CrewConfig.MaxTowers = 4
CrewConfig.LedgerSize = 200 -- entries kept in the crew record (oldest roll off)

function CrewConfig.memberSlots(level: number): number
	return math.min(30, 10 + math.floor((level - 1) * 20 / 49 + 0.5))
end

function CrewConfig.xpToNext(level: number): number
	return math.floor(1000 * level ^ 1.6)
end

-- Ranks, highest first. Captains can rename ranks and toggle permissions (not their own).
CrewConfig.RankOrder = { "Captain", "FirstMate", "Officer", "Deckhand", "Recruit" }
CrewConfig.DefaultRanks = {
	Captain = { name = "Captain", perms = { invite = true, kick = true, war = true, treasury = true, missions = true, fleet = true, stash = true, banner = true } },
	FirstMate = { name = "First Mate", perms = { invite = true, kick = true, war = true, treasury = true, missions = true, fleet = true, stash = true } },
	Officer = { name = "Officer", perms = { invite = true, missions = true, fleet = true, stash = true } },
	Deckhand = { name = "Deckhand", perms = { stash = true } },
	Recruit = { name = "Recruit", perms = {} },
} :: { [string]: { name: string, perms: { [string]: boolean } } }
CrewConfig.Permissions = { "invite", "kick", "war", "treasury", "missions", "fleet", "stash", "banner" }
CrewConfig.RecruitTrialDays = 7
CrewConfig.FirstMateDailyCap = 20000 -- gold per day a First Mate may withdraw

-- Choose 3 of 12 (unlocked at crew levels 10, 25 and 40).
CrewConfig.PerkSlots = { 10, 25, 40 }
CrewConfig.Perks = {
	formation = { name = "Formation Sailing", text = "+5% ship speed with a crewmate aboard." },
	flagship_respawn = { name = "Flagship Berth", text = "Respawn on the captain's ship." },
	crew_xp = { name = "Shared Lessons", text = "+5% XP for every member." },
	crew_gold = { name = "Fat Purses", text = "+5% gold for every member." },
	tithe_bonus = { name = "Full Coffers", text = "+10% on every tithe to the treasury." },
	mastery_boost = { name = "Resonant Crew", text = "+5% fruit mastery XP." },
	repair_speed = { name = "Ship's Carpenters", text = "Repairs mend 50% more." },
	cannon_drill = { name = "Cannon Drill", text = "Cannons reload 5% faster." },
	rally_plus = { name = "Rallying Cry", text = "Combo Resonance bursts hit 25% harder." },
	stash_space = { name = "Deep Stash", text = "+20 crew stash slots." },
	tower_guard = { name = "Tower Guard", text = "+10% damage near your crew's towers." },
	bounty_hunters = { name = "Ledger Hunters", text = "+10% Bounty from flagged kills." },
} :: { [string]: { name: string, text: string } }

-- Teamwork bonuses (section 6).
CrewConfig.SharedWakePerMate = { xp = 0.10, speed = 0.05 }
CrewConfig.SharedWakeMax = 0.20
CrewConfig.ComboWindow = 1.5
CrewConfig.ComboDamage = 6 -- base burst damage
-- Two different elements make a named combo with an extra effect.
CrewConfig.Combos = {
	["fire+wind"] = { name = "Firestorm", effects = { burn = 3, burnTime = 3 } },
	["ice+water"] = { name = "Flash Freeze", effects = { stun = 0.8 } },
	["lightning+water"] = { name = "Conductor", effects = { stun = 0.6 } },
	["earth+fire"] = { name = "Magma Burst", effects = { burn = 2, burnTime = 3, knockback = 40 } },
	["shadow+light"] = { name = "Eclipse Flare", effects = { blind = 1.2 } },
	["ice+wind"] = { name = "Blizzard Gust", effects = { slow = 0.5, slowTime = 3 } },
	["earth+water"] = { name = "Mudslide", effects = { slow = 0.4, slowTime = 3, knockback = 30 } },
	["lightning+wind"] = { name = "Thunderhead", effects = { stun = 0.5, knockback = 30 } },
} :: { [string]: { name: string, effects: { [string]: number } } }

-- Battle Stations role titles.
CrewConfig.RoleTitles = {
	Helmsman = { { at = 600, title = "Helmsman" }, { at = 6000, title = "Sea-Wise Helmsman" } },
	["Master Gunner"] = { { at = 100, title = "Master Gunner" }, { at = 1500, title = "Thunder of the Fleet" } },
	Carpenter = { { at = 50, title = "Carpenter" }, { at = 600, title = "Shipwright's Hand" } },
} :: { [string]: { { at: number, title: string } } }

-- Banner editor: 3 shapes, 6 patterns, 12 colours and 120 original emblems.
CrewConfig.BannerShapes = { "Pennant", "Jolly", "Standard" }
CrewConfig.BannerPatterns = { "Plain", "Stripes", "Quartered", "Chevron", "Border", "Bend" }
CrewConfig.BannerColors = {
	Color3.fromRGB(242, 234, 214), Color3.fromRGB(40, 40, 46), Color3.fromRGB(204, 74, 52), Color3.fromRGB(64, 132, 200),
	Color3.fromRGB(236, 186, 64), Color3.fromRGB(90, 170, 110), Color3.fromRGB(150, 90, 200), Color3.fromRGB(150, 230, 210),
	Color3.fromRGB(240, 140, 60), Color3.fromRGB(120, 70, 50), Color3.fromRGB(230, 120, 170), Color3.fromRGB(130, 140, 150),
}
-- 24 base glyphs x 5 variants (plain, ringed, doubled, crowned, starred) = 120 emblems.
CrewConfig.EmblemGlyphs = {
	"⚓", "✦", "☀", "☾", "❄", "✧", "♆", "⚔", "✪", "❖", "☘", "♜",
	"⛵", "✺", "❂", "☄", "♢", "✹", "⚑", "♛", "✠", "❁", "☯", "⚚",
}
CrewConfig.EmblemVariants = { "", "◯", "⫽", "♔", "✶" }

function CrewConfig.emblem(index: number): string
	local glyph = CrewConfig.EmblemGlyphs[((index - 1) % #CrewConfig.EmblemGlyphs) + 1]
	local variant = CrewConfig.EmblemVariants[math.floor((index - 1) / #CrewConfig.EmblemGlyphs) + 1] or ""
	return glyph .. variant
end
CrewConfig.EmblemCount = 120

export type Banner = { shape: number, pattern: number, colorA: number, colorB: number, emblem: number, small: number }

function CrewConfig.defaultBanner(): Banner
	return { shape = 1, pattern = 1, colorA = 4, colorB = 1, emblem = 1, small = 2 }
end

-- Crew contracts (section 6): 3 daily and 2 weekly; weekly ones need 4+ members taking part.
export type ContractTemplate = { id: string, name: string, kind: string, target: string?, count: number, weekly: boolean, xp: number, gold: number, tokens: number }
CrewConfig.ContractTemplates = {
	{ id = "hunt", name = "Clear the Waters", kind = "kill", count = 60, weekly = false, xp = 800, gold = 3000, tokens = 0 },
	{ id = "bosses", name = "Head Hunters", kind = "boss", count = 3, weekly = false, xp = 1000, gold = 4000, tokens = 0 },
	{ id = "haul", name = "Supply Run", kind = "deliver", count = 40, weekly = false, xp = 700, gold = 2500, tokens = 0 },
	{ id = "fruits", name = "Relic Hunters", kind = "fruit", count = 2, weekly = false, xp = 900, gold = 3500, tokens = 0 },
	{ id = "sail", name = "Long Haul", kind = "sail", count = 20000, weekly = false, xp = 600, gold = 2000, tokens = 0 },
	{ id = "nest", name = "Clear a Sea-Monster Nest", kind = "boss", count = 10, weekly = true, xp = 6000, gold = 20000, tokens = 30 },
	{ id = "cinder", name = "Deliver 500 Cinder Ore", kind = "deliver", target = "cinder_ore", count = 500, weekly = true, xp = 7000, gold = 25000, tokens = 35 },
	{ id = "sink", name = "Raiders of the Lanes", kind = "sink", count = 15, weekly = true, xp = 6500, gold = 22000, tokens = 30 },
	{ id = "quests", name = "Island Favours", kind = "quest", count = 60, weekly = true, xp = 5000, gold = 18000, tokens = 25 },
} :: { ContractTemplate }
CrewConfig.WeeklyMinMembers = 4

-- Banner Token shop (crew cosmetics).
CrewConfig.TokenShop = {
	{ id = "border_gold", name = "Gold banner border", tokens = 40 },
	{ id = "sail_trim", name = "Crew-colour sail trim", tokens = 25 },
	{ id = "hall_lanterns", name = "Crew hall lanterns", tokens = 15 },
	{ id = "title_seaborn", name = "Crew title: Seaborn", tokens = 60 },
}

-- Crew hall upgrades, bought from the treasury.
CrewConfig.HallRooms = {
	{ id = "trophy_room", name = "Trophy room", level = 5, gold = 20000 },
	{ id = "banner_wall", name = "Banner wall", level = 10, gold = 40000 },
	{ id = "stash", name = "Crew stash", level = 3, gold = 15000 },
	{ id = "war_table", name = "War-planning table", level = 15, gold = 60000 },
}
CrewConfig.BaseStash = 40

-- Wars (section 6).
CrewConfig.WarCostPerLevel = 2000
CrewConfig.WarPrepHours = 24
CrewConfig.SiegeMinutes = 45
CrewConfig.TributeShare = 0.1 -- of the defender's treasury, to decline
CrewConfig.IncomeShare = 0.25 -- of the loser's weekly territory income
CrewConfig.LadderStart = 1000

-- Territory: each claimed tower pays this per hour (times the sea's tier) to the treasury.
CrewConfig.TowerIncome = 250
CrewConfig.TowerTax = 0.03
CrewConfig.TowerDiscount = 0.10
CrewConfig.CaptureSeconds = 60
CrewConfig.CaptureRadius = 25

return CrewConfig
