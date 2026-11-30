--!strict
-- The one wave function shared by client visuals and server buoyancy (design doc, section 11),
-- so a ship's height matches on every screen. Time comes from the server clock.
-- Sum of directional sine waves: the vertical part of a Gerstner wave, which is all buoyancy needs.

export type Wave = { dir: Vector2, length: number, amplitude: number, speed: number }

local Waves = {}

Waves.SeaLevel = 0

Waves.List = {
	{ dir = Vector2.new(1, 0.3).Unit, length = 140, amplitude = 0.6, speed = 10 },
	{ dir = Vector2.new(-0.4, 1).Unit, length = 80, amplitude = 0.35, speed = 8 },
	{ dir = Vector2.new(0.7, -0.7).Unit, length = 46, amplitude = 0.2, speed = 6 },
} :: { Wave }

-- Highest possible crest above (and trough below) sea level.
Waves.MaxAmplitude = 0
for _, wave in Waves.List do
	Waves.MaxAmplitude += wave.amplitude
end

function Waves.now(): number
	return workspace:GetServerTimeNow()
end

-- Returns the surface height and its slope along X and Z.
function Waves.sample(x: number, z: number, t: number): (number, number, number)
	local h, dx, dz = Waves.SeaLevel, 0, 0
	for _, wave in Waves.List do
		local k = 2 * math.pi / wave.length
		local phase = k * (wave.dir.X * x + wave.dir.Y * z - wave.speed * t)
		h += wave.amplitude * math.sin(phase)
		local slope = wave.amplitude * k * math.cos(phase)
		dx += slope * wave.dir.X
		dz += slope * wave.dir.Y
	end
	return h, dx, dz
end

function Waves.height(x: number, z: number, t: number?): number
	local h = Waves.sample(x, z, t or Waves.now())
	return h
end

return Waves
