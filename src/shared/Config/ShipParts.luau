--!strict
--[[
	Everything a Shipwright can put on a ship (design doc, section 5). Parts snap to fixed slots,
	so builds always look right and stay exploit-safe: a build is saved as part ids per slot
	index, never as free positions.

	Costs are gold plus island resources, which is what links trade routes between the seas.
]]

export type Cost = { gold: number, items: { [string]: number }? }

export type ShipBuild = {
	hull: string,
	material: string,
	sail: { style: string, colorA: number, colorB: number },
	figurehead: string,
	cannons: { [string]: string }, -- slot index (as a string) -> cannon id
	cabins: { [string]: string },
	decor: { [string]: string },
	ranks: { [string]: number }, -- Speed, Turn, HullHP, Cargo, Firepower: 1-10
	legendary: string?,
	name: string,
}

local ShipParts = {}

ShipParts.Materials = {
	driftoak = { name = "Driftoak", hp = 1, speed = 1, color = Color3.fromRGB(132, 92, 64), cost = { gold = 0 } },
	ironwood = { name = "Ironwood", hp = 1.25, speed = 0.95, color = Color3.fromRGB(96, 70, 52), cost = { gold = 2500, items = { tempered_iron = 10 } } },
	ghostwood = { name = "Ghostwood", hp = 0.9, speed = 1.1, color = Color3.fromRGB(150, 200, 190), cost = { gold = 9000, items = { ghostwood = 15 } } },
	bastion = { name = "Bastion steel plating", hp = 1.5, speed = 0.85, color = Color3.fromRGB(120, 124, 136), cost = { gold = 22000, items = { bastion_steel = 20 } } },
	skyglass = { name = "Skyglass", hp = 1.15, speed = 1.15, color = Color3.fromRGB(170, 230, 245), cost = { gold = 60000, items = { skyglass_feathers = 25, stormheart_core = 1 } }, legendary = true },
} :: { [string]: any }
ShipParts.MaterialOrder = { "driftoak", "ironwood", "ghostwood", "bastion", "skyglass" }

-- Sail styles: square is fastest downwind, lateen sails closer to the wind, wing-sails do both a little.
ShipParts.Sails = {
	square = { name = "Square", downwind = 0.08, upwind = 0, turn = 0, cost = { gold = 0 } },
	lateen = { name = "Lateen", downwind = 0, upwind = 0.15, turn = 0.05, cost = { gold = 1500, items = { mirage_silk = 4 } } },
	wing = { name = "Wing-sails", downwind = 0.05, upwind = 0.08, turn = 0.03, cost = { gold = 12000, items = { skyglass_feathers = 8 } } },
} :: { [string]: any }
ShipParts.SailOrder = { "square", "lateen", "wing" }

-- Sail fabric colours, picked by index (two-tone).
ShipParts.Colors = {
	Color3.fromRGB(242, 234, 214),
	Color3.fromRGB(64, 132, 200),
	Color3.fromRGB(204, 74, 52),
	Color3.fromRGB(40, 40, 46),
	Color3.fromRGB(236, 186, 64),
	Color3.fromRGB(90, 170, 110),
	Color3.fromRGB(150, 90, 200),
	Color3.fromRGB(150, 230, 210),
}

ShipParts.Figureheads = {
	plain = { name = "Plain prow", cost = { gold = 0 } },
	gull = { name = "Gull", cost = { gold = 800 } },
	mermaid = { name = "Sea-maiden", cost = { gold = 2500, items = { lantern_coral = 4 } } },
	kraken = { name = "Kraken", cost = { gold = 6000, items = { echo_pearls = 4 } } },
	roc = { name = "Roc", cost = { gold = 9000, items = { skyglass_feathers = 6 } } },
} :: { [string]: any }

ShipParts.Cannons = {
	light_culverin = { name = "Light Culverin", damage = 10, reload = 2.2, range = 170, speed = 220, cost = { gold = 600 } },
	heavy_carronade = { name = "Heavy Carronade", damage = 24, reload = 4.5, range = 90, speed = 170, cost = { gold = 1800, items = { tempered_iron = 3 } } },
	chain_shot = { name = "Chain Shot", damage = 6, reload = 4, range = 130, speed = 190, slowSails = 0.3, slowTime = 6, cost = { gold = 2500, items = { brass_gears = 3 } } },
	harpoon_launcher = { name = "Harpoon Launcher", damage = 5, reload = 8, range = 120, speed = 200, grapple = true, cost = { gold = 4000, items = { brass_gears = 5 } } },
	mortar = { name = "Mortar", damage = 20, reload = 6, range = 240, speed = 120, arc = true, splash = 14, cost = { gold = 6000, items = { cinder_ore = 6 } } },
	relic_cannon = { name = "Relic Cannon", damage = 14, reload = 3.5, range = 160, speed = 210, relic = true, cost = { gold = 15000, items = { glyph_tablets = 6 } } },
} :: { [string]: any }
ShipParts.CannonOrder = { "light_culverin", "heavy_carronade", "chain_shot", "harpoon_launcher", "mortar", "relic_cannon" }

ShipParts.Cabins = {
	galley = { name = "Galley", text = "Cooked meals last 50% longer aboard.", cost = { gold = 2000, items = { rum_amber = 4 } } },
	infirmary = { name = "Infirmary", text = "Respawn on board.", cost = { gold = 3500, items = { glowcap_moss = 6 } } },
	armoury = { name = "Armoury", text = "Cannons reload 15% faster.", cost = { gold = 3000, items = { tempered_iron = 6 } } },
	navigator = { name = "Navigator's Room", text = "+200 studs of compass range aboard.", cost = { gold = 2500, items = { echo_pearls = 2 } } },
	cargo_hold = { name = "Cargo Hold", text = "+50% cargo capacity.", cost = { gold = 2000, items = { driftoak_planks = 10 } } },
	captains_quarters = { name = "Captain's Quarters", text = "Crew aboard deal 5% more damage.", cost = { gold = 5000, items = { sunglass = 4 } } },
} :: { [string]: any }
ShipParts.CabinOrder = { "galley", "infirmary", "armoury", "navigator", "cargo_hold", "captains_quarters" }

ShipParts.Decor = {
	lanterns = { name = "Lanterns", cost = { gold = 300 } },
	rigging_lights = { name = "Rigging lights", cost = { gold = 600 } },
	flag = { name = "Flag", cost = { gold = 200 } },
	trophy = { name = "Boss trophy", cost = { gold = 1000 }, needsTrophy = true },
	wake_trail = { name = "Wake trail", cost = { gold = 1500 } },
	deck_props = { name = "Deck props", cost = { gold = 250 } },
} :: { [string]: any }
ShipParts.DecorOrder = { "lanterns", "rigging_lights", "flag", "trophy", "wake_trail", "deck_props" }

-- The five ship stats (section 5): each upgrades to rank 10 with gold plus island resources.
ShipParts.Stats = {
	Speed = { name = "Speed", perRank = 0.04, items = { "driftoak_planks", "mirage_silk", "skyglass_feathers" } },
	Turn = { name = "Turn", perRank = 0.05, items = { "driftoak_planks", "brass_gears", "echo_pearls" } },
	HullHP = { name = "Hull HP", perRank = 0.1, items = { "tempered_iron", "ghostwood", "bastion_steel" } },
	Cargo = { name = "Cargo", perRank = 0.15, items = { "rum_amber", "brass_gears", "glyph_tablets" } },
	Firepower = { name = "Firepower", perRank = 0.06, items = { "tempered_iron", "cinder_ore", "moonsteel" } },
} :: { [string]: any }
ShipParts.StatOrder = { "Speed", "Turn", "HullHP", "Cargo", "Firepower" }
ShipParts.MaxRank = 10

function ShipParts.rankCost(stat: string, toRank: number): Cost
	local tier = if toRank <= 4 then 1 elseif toRank <= 7 then 2 else 3
	local item = ShipParts.Stats[stat].items[tier]
	return { gold = math.floor(400 * toRank ^ 1.8), items = { [item] = 2 + toRank } }
end

-- Legendary components: one per ship (section 5).
ShipParts.Legendary = {
	stormheart_core = { name = "Stormheart Core", text = "Ships that ram you take 5% of their HP as damage." },
	leviathan_spine_keel = { name = "Leviathan Spine Keel", text = "+15% turn rate and a short dive (Ship ability).", turn = 0.15, active = "dive", cooldown = 30 },
	wingsails_of_highmere = { name = "Wingsails of Highmere", text = "Glide over waves and jump reefs (Ship ability).", active = "glide", cooldown = 20 },
	hollowbones_lantern = { name = "Hollowbones Lantern", text = "Ghost fire on deck reveals stealthed ships nearby." },
	sun_kings_figurehead = { name = "Sun-King's Figurehead", text = "A solar beam (Ship ability), every 90 seconds.", active = "beam", cooldown = 90 },
	everfrost_ram = { name = "Everfrost Ram", text = "Ramming freezes the target's rudder for 3 seconds." },
} :: { [string]: any }

-- Ship slots: 3 to start, more with level (never Robux).
function ShipParts.slotCount(level: number): number
	return 3 + (if level >= 60 then 1 else 0) + (if level >= 150 then 1 else 0)
end

ShipParts.BaseCargo = { Skiff = 20, Sloop = 40, Brigantine = 80, Galleon = 160, Dreadnought = 200 } :: { [string]: number }
ShipParts.SinkRepairSeconds = 120
ShipParts.SpillShare = 0.3
ShipParts.Sections = { "Bow", "Stern", "Port", "Starboard", "Mast" }

function ShipParts.defaultBuild(hull: string?): ShipBuild
	return {
		hull = hull or "Skiff",
		material = "driftoak",
		sail = { style = "square", colorA = 1, colorB = 2 },
		figurehead = "plain",
		cannons = { ["1"] = "light_culverin", ["2"] = "light_culverin" },
		cabins = {},
		decor = {},
		ranks = { Speed = 1, Turn = 1, HullHP = 1, Cargo = 1, Firepower = 1 },
		legendary = nil,
		name = "Skiff",
	}
end

return ShipParts
