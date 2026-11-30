--!strict
-- PvP rules (design doc, section 8).

local PvPConfig = {}

-- Open-world flags by faction (the Destiny Faction slot): always flagged, or a toggle.
PvPConfig.AlwaysFlagged = { freebooters = true, ashen_dawn = true, ledger_hunters = true } :: { [string]: boolean }
PvPConfig.Commendation = { tidewardens = true } :: { [string]: boolean } -- earn Commendation, not Bounty
PvPConfig.ToggleDelay = 60
PvPConfig.HarbourShare = 0.45 -- the inner part of every island (its town) is a safe harbour

PvPConfig.BountyPerKill = 100
PvPConfig.BountySteal = 0.10 -- +10% of the victim's bounty
PvPConfig.LedgerThreshold = 5000 -- above this, your card goes on the Ledger Hunter boards
PvPConfig.LedgerHunterReward = 0.5 -- Ledger Hunters earn this share of a listed player's bounty as gold
PvPConfig.GoldLossShare = 0.10 -- losing a fight costs a share of carried gold, never items

-- Crucible modes.
export type Mode = { id: string, name: string, teamSize: number, teams: number, ranked: boolean, minPlayers: number, notes: string }
PvPConfig.Modes = {
	duel = { id = "duel", name = "Duel Pit", teamSize = 1, teams = 2, ranked = true, minPlayers = 2, notes = "1v1, best of 3 rounds" },
	duel_casual = { id = "duel_casual", name = "Duel Pit (casual)", teamSize = 1, teams = 2, ranked = false, minPlayers = 2, notes = "1v1, best of 3" },
	clash3 = { id = "clash3", name = "Crew Clash 3v3", teamSize = 3, teams = 2, ranked = true, minPlayers = 6, notes = "Same-crew teams, counts toward the Crew Ladder" },
	clash5 = { id = "clash5", name = "Crew Clash 5v5", teamSize = 5, teams = 2, ranked = true, minPlayers = 10, notes = "Same-crew teams" },
	faction = { id = "faction", name = "Faction War", teamSize = 20, teams = 2, ranked = false, minPlayers = 4, notes = "20v20 capture points, every 2 hours" },
	maelstrom = { id = "maelstrom", name = "Free-for-All Maelstrom", teamSize = 1, teams = 16, ranked = false, minPlayers = 4, notes = "Shrinking storm ring, relic power-ups" },
	naval = { id = "naval", name = "Naval Skirmish", teamSize = 4, teams = 2, ranked = false, minPlayers = 2, notes = "4v4 ships at equal stats" },
	tournament = { id = "tournament", name = "Tournament", teamSize = 1, teams = 16, ranked = false, minPlayers = 4, notes = "Weekly cups, single elimination" },
} :: { [string]: Mode }
PvPConfig.ModeOrder = { "duel", "duel_casual", "clash3", "clash5", "faction", "maelstrom", "naval", "tournament" }
PvPConfig.FactionWarEveryHours = 2

-- Ranked tiers by Glicko rating. Leviathan is the top 500 above Tempest.
PvPConfig.Tiers = {
	{ name = "Driftwood", min = 0 },
	{ name = "Bronzehull", min = 1200 },
	{ name = "Ironclad", min = 1400 },
	{ name = "Silversail", min = 1600 },
	{ name = "Goldwake", min = 1800 },
	{ name = "Tempest", min = 2000 },
	{ name = "Leviathan", min = 2200 },
}
PvPConfig.LeviathanTop = 500
PvPConfig.Placements = 10
PvPConfig.DecayDays = 14
PvPConfig.DecayPerDay = 15
PvPConfig.DodgeMinutes = 15
PvPConfig.WidenAfter = 30 -- seconds before the matchmaker widens the rating range
PvPConfig.WinRateReview = 0.54

function PvPConfig.tierIndex(rating: number): number
	local index = 1
	for i, tier in PvPConfig.Tiers do
		if rating >= tier.min then
			index = i
		end
	end
	return index
end

function PvPConfig.tierName(rating: number): string
	return PvPConfig.Tiers[PvPConfig.tierIndex(rating)].name
end

-- Season rewards: cosmetic or status only.
PvPConfig.MarksPerMatch = { win = 30, loss = 10 }
PvPConfig.MarkShop = {
	{ id = "skin_crucible_blade", name = "Crucible weapon skin", marks = 400 },
	{ id = "pose_victory_salute", name = "Victory pose: Salute", marks = 250 },
	{ id = "pose_anchor_drop", name = "Victory pose: Anchor Drop", marks = 300 },
	{ id = "title_pit_regular", name = "Title: Pit Regular", marks = 150 },
}

return PvPConfig
