--!strict
-- Rarity tiers and odds, taken straight from the design doc (section 4).
-- Tiers are ordered lowest to highest; code compares them by index.

export type Tier = {
	name: string,
	weight: number, -- percent chance; weights do not need to sum to 100
	color: Color3,
}

local Rarity = {}

-- 4.1 Destiny Roll: one roll per slot.
Rarity.Destiny = {
	{ name = "Common", weight = 60, color = Color3.fromRGB(150, 120, 90) }, -- weathered wood
	{ name = "Rare", weight = 25, color = Color3.fromRGB(200, 160, 70) }, -- polished brass
	{ name = "Epic", weight = 10, color = Color3.fromRGB(150, 90, 220) }, -- violet crystal
	{ name = "Legendary", weight = 4.5, color = Color3.fromRGB(255, 200, 60) }, -- gold with sea-glass
	{ name = "Mythical", weight = 0.5, color = Color3.fromRGB(90, 220, 255) }, -- living storm
} :: { Tier }

-- 4.2 Relic Fruit spawns. Note: the spawn table has no Epic tier.
Rarity.Fruit = {
	{ name = "Common", weight = 50, color = Color3.fromRGB(200, 200, 200) },
	{ name = "Uncommon", weight = 27, color = Color3.fromRGB(110, 210, 110) },
	{ name = "Rare", weight = 15, color = Color3.fromRGB(80, 150, 255) },
	{ name = "Legendary", weight = 7, color = Color3.fromRGB(255, 200, 60) },
	{ name = "Mythical", weight = 1, color = Color3.fromRGB(255, 80, 200) },
} :: { Tier }

function Rarity.indexOf(tiers: { Tier }, name: string): number
	for i, tier in tiers do
		if tier.name == name then
			return i
		end
	end
	error(`Unknown rarity "{name}"`)
end

function Rarity.get(tiers: { Tier }, name: string): Tier
	return tiers[Rarity.indexOf(tiers, name)]
end

return Rarity
