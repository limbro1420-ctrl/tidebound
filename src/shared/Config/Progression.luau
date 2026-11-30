--!strict
-- Levels, XP, health and damage scaling. Damage and health scale together, so the
-- 12–20 s time-to-kill target (design doc, section 7) holds at every level.

local Progression = {}

Progression.MaxLevel = 250
Progression.BaseHealth = 100
Progression.HealthPerLevel = 12
Progression.BaseWalkSpeed = 16
Progression.FateShardEvery = 5 -- a Fate Shard every 5 levels (section 10)
Progression.MaxEnergy = 100
Progression.EnergyRegen = 9 -- per second
Progression.EnergyOnHit = 3 -- landed hits refill Energy faster (section 7)

function Progression.xpToNext(level: number): number
	return math.floor(100 * level ^ 1.45)
end

function Progression.maxHealth(level: number): number
	return Progression.BaseHealth + Progression.HealthPerLevel * (level - 1)
end

-- Multiplier on base ability damage. Base damages are written against 100 HP.
function Progression.damageScale(level: number): number
	return Progression.maxHealth(level) / Progression.BaseHealth
end

-- XP falls off when farming enemies far below your level.
function Progression.xpFactor(playerLevel: number, enemyLevel: number): number
	local gap = playerLevel - enemyLevel
	if gap <= 5 then
		return 1
	elseif gap >= 20 then
		return 0.1
	end
	return 1 - (gap - 5) / 15 * 0.9
end

-- Mastery (section 7): 1–400, 1 Resonance Point per 5 levels, capped at 300 until Awakened.
Progression.MaxMastery = 400
Progression.MasteryCapBeforeAwakening = 300
Progression.MasteryPerPoint = 5
Progression.MasteryXpPerHit = 4
Progression.MasteryXpPerKill = 30
Progression.AbilityUnlocks = { 1, 25, 50, 75, 100 } -- slot -> mastery level
Progression.UltimateUnlock = 200
Progression.UltimateCooldown = 120

function Progression.masteryXpToNext(level: number): number
	return 40 + level * 6
end

-- Sea Disciplines (blade, gun, fist, harpoon): 1–100.
Progression.MaxDiscipline = 100
Progression.DisciplineUnlocks = { 1, 10, 20, 35, 50 }
Progression.UnboundBonus = 0.15 -- no fruit eaten: +15% Discipline damage

function Progression.disciplineXpToNext(level: number): number
	return 30 + level * 5
end

-- Stun-lock rule (section 7, balance targets).
Progression.MaxStunWindow = 2.5 -- seconds of stun allowed...
Progression.StunWindowSeconds = 4 -- ...within this rolling window

return Progression
