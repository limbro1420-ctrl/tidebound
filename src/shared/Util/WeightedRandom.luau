--!strict
-- Weighted picks driven by an explicit Random object, so every roll can be
-- seeded and replayed when debugging (design doc, section 11).

export type Entry<T> = { value: T, weight: number }

local WeightedRandom = {}

function WeightedRandom.pick<T>(rng: Random, entries: { Entry<T> }): T
	local total = 0
	for _, entry in entries do
		if entry.weight > 0 then
			total += entry.weight
		end
	end
	assert(total > 0, "WeightedRandom.pick: no entry has a positive weight")

	local roll = rng:NextNumber() * total
	local last: T? = nil
	for _, entry in entries do
		if entry.weight > 0 then
			roll -= entry.weight
			last = entry.value
			if roll < 0 then
				return entry.value
			end
		end
	end
	-- Only reached through floating-point rounding: return the last valid entry.
	return last :: T
end

-- Uniform pick from a list.
function WeightedRandom.choice<T>(rng: Random, list: { T }): T
	assert(#list > 0, "WeightedRandom.choice: empty list")
	return list[rng:NextInteger(1, #list)]
end

-- Fisher-Yates shuffle, in place.
function WeightedRandom.shuffle<T>(rng: Random, list: { T }): { T }
	for i = #list, 2, -1 do
		local j = rng:NextInteger(1, i)
		list[i], list[j] = list[j], list[i]
	end
	return list
end

return WeightedRandom
