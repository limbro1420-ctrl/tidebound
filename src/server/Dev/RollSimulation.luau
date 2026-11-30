--!strict
--[[
	Checks the roll odds against the design doc. Command bar:
		require(game.ServerScriptService.Server.Dev.RollSimulation)(100000)
]]

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local DestinyRoller = require(Shared.Rolls.DestinyRoller)
local FruitRoller = require(Shared.Rolls.FruitRoller)
local Rarity = require(Shared.Config.Rarity)

local function report(title: string, tiers: { Rarity.Tier }, counts: { [string]: number }, n: number)
	print(`--- {title} ({n} rolls) ---`)
	local total = 0
	for _, tier in tiers do
		total += tier.weight
	end
	for _, tier in tiers do
		local got = (counts[tier.name] or 0) / n * 100
		print(string.format("%-10s expected %6.2f%%   got %6.2f%%", tier.name, tier.weight / total * 100, got))
	end
end

return function(n: number?)
	local rolls = n or 100000
	local rng = Random.new(42)

	-- Destiny slot rarities, with pity on (so Legendary+ comes out a little above 5%).
	local pity = DestinyRoller.newPity()
	local counts: { [string]: number } = {}
	local longestDry = 0
	local dry = 0
	for _ = 1, rolls do
		local r = DestinyRoller.rollRarity(rng, pity)
		counts[r] = (counts[r] or 0) + 1
		dry = if r == "Legendary" or r == "Mythical" then 0 else dry + 1
		longestDry = math.max(longestDry, dry)
	end
	report("Destiny slot rarity (pity on)", Rarity.Destiny, counts, rolls)
	print(`Longest run without Legendary+: {longestDry} (must be under 40)`)

	-- Fruit rarity in a Temple zone, which allows every tier. Clear weather.
	local fruitCounts: { [string]: number } = {}
	for _ = 1, rolls do
		local r = FruitRoller.rollRarity(rng, "Temple", false, false, false)
		fruitCounts[r] = (fruitCounts[r] or 0) + 1
	end
	report("Fruit rarity in a Temple zone (no pity, clear)", Rarity.Fruit, fruitCounts, rolls)
end
