--!strict
-- Hull classes and sailing rules (design doc, section 5).
-- Speeds are placeholders to tune in play-tests; the doc sets the relationships, not the numbers.

export type Hull = {
	name: string,
	unlockLevel: number,
	crew: { min: number, max: number },
	slots: { cannon: number, cabin: number, deco: number },
	length: number, -- studs
	width: number,
	speed: number, -- studs/s at full sail, crosswind
	accel: number, -- studs/s²
	turnRate: number, -- radians/s at full speed
	floatHeight: number, -- deck height above the water surface
	hp: number,
}

local ShipConfig = {}

ShipConfig.Hulls = {
	Skiff = {
		name = "Skiff",
		unlockLevel = 1,
		crew = { min = 1, max = 2 },
		slots = { cannon = 2, cabin = 0, deco = 2 },
		length = 22,
		width = 8,
		speed = 52,
		accel = 14,
		turnRate = math.rad(55),
		floatHeight = 1.6,
		hp = 800,
	},
	Sloop = {
		name = "Sloop",
		unlockLevel = 25,
		crew = { min = 2, max = 4 },
		slots = { cannon = 4, cabin = 1, deco = 4 },
		length = 34,
		width = 11,
		speed = 46,
		accel = 10,
		turnRate = math.rad(38),
		floatHeight = 2.2,
		hp = 1800,
	},
	Brigantine = {
		name = "Brigantine",
		unlockLevel = 70,
		crew = { min = 4, max = 6 },
		slots = { cannon = 8, cabin = 2, deco = 6 },
		length = 46,
		width = 14,
		speed = 44,
		accel = 8,
		turnRate = math.rad(28),
		floatHeight = 2.8,
		hp = 3600,
	},
	Galleon = {
		name = "Galleon",
		unlockLevel = 120,
		crew = { min = 6, max = 10 },
		slots = { cannon = 14, cabin = 4, deco = 10 },
		length = 62,
		width = 18,
		speed = 40,
		accel = 6,
		turnRate = math.rad(20),
		floatHeight = 3.4,
		hp = 7000,
	},
	Dreadnought = {
		name = "Dreadnought",
		unlockLevel = 180,
		crew = { min = 8, max = 12 },
		slots = { cannon = 20, cabin = 5, deco = 14 },
		length = 78,
		width = 22,
		speed = 36,
		accel = 5,
		turnRate = math.rad(15),
		floatHeight = 4,
		hp = 12000,
	},
} :: { [string]: Hull }

ShipConfig.HullOrder = { "Skiff", "Sloop", "Brigantine", "Galleon", "Dreadnought" }

-- Wind (section 5, "Stats and upgrades").
ShipConfig.TailwindBonus = 0.20 -- running with the wind
ShipConfig.HeadwindPenalty = 0.40 -- sailing straight into it
ShipConfig.RowingFactor = 0.35 -- rowing ignores the wind but is slow
ShipConfig.ReverseFactor = 0.3
ShipConfig.MinTurnFactor = 0.3 -- share of the turn rate available when stopped

-- Wind direction is a workspace attribute the server drifts slowly ("WindAngle", radians:
-- the direction the wind blows TOWARD, 0 = north/-Z).
ShipConfig.WindShiftSeconds = 20
ShipConfig.WindShiftMax = math.rad(12)

-- Anti-cheat: server takes the helm back if a ship moves faster than this times its top speed.
ShipConfig.SpeedTolerance = 1.7 -- leaves room for ship-speed buffs and mastery perks

ShipConfig.DockTag = "ShipDock"

return ShipConfig
