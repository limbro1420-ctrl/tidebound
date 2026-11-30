--!strict
-- Pure Destiny Roll logic (design doc, section 4.1). No Roblox services here,
-- so it can be simulated from the command bar (see Server/Dev/RollSimulation).

local Config = script.Parent.Parent.Config
local Rarity = require(Config.Rarity)
local DestinyPools = require(Config.DestinyPools)
local WeightedRandom = require(script.Parent.Parent.Util.WeightedRandom)

export type Pity = { sinceLegendary: number, sinceMythical: number }
export type SlotResult = { rarity: string, ids: { string } }
export type Destiny = { [string]: SlotResult }

local DestinyRoller = {}

local LEGENDARY = Rarity.indexOf(Rarity.Destiny, "Legendary")
local MYTHICAL = Rarity.indexOf(Rarity.Destiny, "Mythical")

function DestinyRoller.newPity(): Pity
	return { sinceLegendary = 0, sinceMythical = 0 }
end

-- Rolls one rarity, applying pity, and updates the counters in place.
function DestinyRoller.rollRarity(rng: Random, pity: Pity): string
	local minIndex = 1
	if pity.sinceMythical + 1 >= DestinyPools.MythicalPity then
		minIndex = MYTHICAL
	elseif pity.sinceLegendary + 1 >= DestinyPools.LegendaryPity then
		minIndex = LEGENDARY
	end

	local entries: { WeightedRandom.Entry<number> } = {}
	for index, tier in Rarity.Destiny do
		if index >= minIndex then
			table.insert(entries, { value = index, weight = tier.weight })
		end
	end
	local index = WeightedRandom.pick(rng, entries)

	pity.sinceMythical = if index >= MYTHICAL then 0 else pity.sinceMythical + 1
	pity.sinceLegendary = if index >= LEGENDARY then 0 else pity.sinceLegendary + 1
	return Rarity.Destiny[index].name
end

-- Collects up to `count` distinct options, starting at `rarity` and stepping down
-- through lower tiers when a pool is empty or too small.
-- Returns the options and the highest tier actually used.
local function draw(rng: Random, slot: string, rarity: string, count: number): ({ string }, string)
	local pools = DestinyPools.Slots[slot]
	assert(pools, `Unknown destiny slot "{slot}"`)

	local ids: { string } = {}
	local used: string? = nil
	for index = Rarity.indexOf(Rarity.Destiny, rarity), 1, -1 do
		local tierName = Rarity.Destiny[index].name
		local pool = pools[tierName]
		if pool and #pool > 0 then
			used = used or tierName
			local shuffled = table.clone(pool)
			WeightedRandom.shuffle(rng, shuffled)
			for _, option in shuffled do
				if #ids >= count then
					break
				end
				table.insert(ids, option.id)
			end
		end
		if #ids >= count then
			break
		end
	end
	assert(used, `Destiny slot "{slot}" has no options at or below {rarity}`)
	return ids, used :: string
end

function DestinyRoller.rollSlot(rng: Random, slot: string, pity: Pity): SlotResult
	local rarity = DestinyRoller.rollRarity(rng, pity)
	local ids, used = draw(rng, slot, rarity, DestinyPools.DrawCount[slot] or 1)
	return { rarity = used, ids = ids }
end

function DestinyRoller.rollAll(rng: Random, pity: Pity): Destiny
	local destiny: Destiny = {}
	for _, slot in DestinyPools.SlotOrder do
		destiny[slot] = DestinyRoller.rollSlot(rng, slot, pity)
	end
	return destiny
end

-- Looks up display info for a rolled option id.
function DestinyRoller.describe(slot: string, id: string): DestinyPools.Option?
	for _, pool in DestinyPools.Slots[slot] or {} do
		for _, option in pool do
			if option.id == id then
				return option
			end
		end
	end
	return nil
end

return DestinyRoller
