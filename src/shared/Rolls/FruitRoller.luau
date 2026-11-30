--!strict
-- Pure Relic Fruit roll logic (design doc, section 4.2). Node bookkeeping lives in
-- FruitSpawnService; this module only answers "which rarity, which fruit, which zones".

local Config = script.Parent.Parent.Config
local Rarity = require(Config.Rarity)
local FruitConfig = require(Config.FruitConfig)
local WeightedRandom = require(script.Parent.Parent.Util.WeightedRandom)

local FruitRoller = {}

local RARE = Rarity.indexOf(Rarity.Fruit, "Rare")
local BOOSTED = { Legendary = true, Mythical = true }

function FruitRoller.isRarePlus(rarity: string): boolean
	return Rarity.indexOf(Rarity.Fruit, rarity) >= RARE
end

function FruitRoller.allowed(rarity: string, zone: string, eclipse: boolean): boolean
	if rarity == "Mythical" and eclipse then
		return true
	end
	local zones = FruitConfig.AllowedZones[rarity]
	return zones == nil or zones[zone] == true
end

-- Can this zone produce Rare or better right now?
function FruitRoller.zoneAllowsRarePlus(zone: string, eclipse: boolean): boolean
	for index = RARE, #Rarity.Fruit do
		if FruitRoller.allowed(Rarity.Fruit[index].name, zone, eclipse) then
			return true
		end
	end
	return false
end

-- Rolls a rarity for a zone. `boosted` = night, storm or eclipse. `minRare` = pity is due.
function FruitRoller.rollRarity(rng: Random, zone: string, boosted: boolean, eclipse: boolean, minRare: boolean): string
	local entries: { WeightedRandom.Entry<string> } = {}
	for index, tier in Rarity.Fruit do
		if (not minRare or index >= RARE) and FruitRoller.allowed(tier.name, zone, eclipse) then
			local weight = tier.weight
			if boosted and BOOSTED[tier.name] then
				weight *= FruitConfig.BadWeatherMultiplier
			end
			table.insert(entries, { value = tier.name, weight = weight })
		end
	end
	if #entries == 0 then
		-- Pity asked for Rare+ in a zone that can't hold it: fall back to a normal roll.
		return FruitRoller.rollRarity(rng, zone, boosted, eclipse, false)
	end
	return WeightedRandom.pick(rng, entries)
end

-- Picks a fruit of that rarity. An empty pool steps UP a tier first, then down.
function FruitRoller.pickFruit(rng: Random, rarity: string): string
	local start = Rarity.indexOf(Rarity.Fruit, rarity)
	for index = start, #Rarity.Fruit do
		local pool = FruitConfig.Pools[Rarity.Fruit[index].name]
		if pool and #pool > 0 then
			return WeightedRandom.choice(rng, pool)
		end
	end
	for index = start - 1, 1, -1 do
		local pool = FruitConfig.Pools[Rarity.Fruit[index].name]
		if pool and #pool > 0 then
			return WeightedRandom.choice(rng, pool)
		end
	end
	error("FruitRoller.pickFruit: every fruit pool is empty")
end

return FruitRoller
