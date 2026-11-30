--!strict
-- Glicko-2 rating (design doc, section 8: a hidden Glicko-2 rating behind the visible tiers).
-- Ratings are kept on the familiar 1500 scale; one call updates a player after one match.

export type Rating = { r: number, rd: number, vol: number, games: number }

local Glicko2 = {}

local SCALE = 173.7178
local TAU = 0.5
local EPS = 0.000001

function Glicko2.new(): Rating
	return { r = 1500, rd = 350, vol = 0.06, games = 0 }
end

local function g(phi: number): number
	return 1 / math.sqrt(1 + 3 * phi * phi / (math.pi * math.pi))
end

local function E(mu: number, muJ: number, phiJ: number): number
	return 1 / (1 + math.exp(-g(phiJ) * (mu - muJ)))
end

-- score: 1 win, 0.5 draw, 0 loss. Returns a new rating.
function Glicko2.update(player: Rating, opponent: Rating, score: number): Rating
	local mu = (player.r - 1500) / SCALE
	local phi = player.rd / SCALE
	local muJ = (opponent.r - 1500) / SCALE
	local phiJ = opponent.rd / SCALE

	local gJ = g(phiJ)
	local e = E(mu, muJ, phiJ)
	local v = 1 / (gJ * gJ * e * (1 - e))
	local delta = v * gJ * (score - e)

	-- New volatility (Illinois algorithm).
	local a = math.log(player.vol * player.vol)
	local function f(x: number): number
		local ex = math.exp(x)
		local num = ex * (delta * delta - phi * phi - v - ex)
		local den = 2 * (phi * phi + v + ex) ^ 2
		return num / den - (x - a) / (TAU * TAU)
	end
	local A = a
	local B: number
	if delta * delta > phi * phi + v then
		B = math.log(delta * delta - phi * phi - v)
	else
		local k = 1
		while f(a - k * TAU) < 0 do
			k += 1
		end
		B = a - k * TAU
	end
	local fA, fB = f(A), f(B)
	local guard = 0
	while math.abs(B - A) > EPS and guard < 100 do
		guard += 1
		local C = A + (A - B) * fA / (fB - fA)
		local fC = f(C)
		if fC * fB <= 0 then
			A, fA = B, fB
		else
			fA /= 2
		end
		B, fB = C, fC
	end
	local vol = math.exp(A / 2)

	local phiStar = math.sqrt(phi * phi + vol * vol)
	local newPhi = 1 / math.sqrt(1 / (phiStar * phiStar) + 1 / v)
	local newMu = mu + newPhi * newPhi * gJ * (score - e)

	return {
		r = newMu * SCALE + 1500,
		rd = math.clamp(newPhi * SCALE, 30, 350),
		vol = vol,
		games = player.games + 1,
	}
end

return Glicko2
