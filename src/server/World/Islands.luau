--!strict
-- Island specs. Every island uses the shared house style (Shared/Config/IslandStyle);
-- a spec only picks the biome palette, size, layout counts and signature landmark.
-- To add an island: copy a spec, change name/seed/center/biome, and give it its own landmark.

local IslandBuilder = require(script.Parent.IslandBuilder)

local Islands: { [string]: IslandBuilder.Spec } = {
	DriftwoodCove = {
		name = "Driftwood Cove",
		biome = "tropical",
		seed = 1001,
		center = Vector3.new(0, 0, 0),
		radius = 150,
		dockAngle = math.rad(90),
		houses = 10,
		palms = 20,
		rockClusters = 7,
		landmark = "watch_light",
	},

	KeshAmmar = {
		name = "Kesh-Ammar",
		biome = "desert",
		seed = 2001,
		center = Vector3.new(700, 0, 0), -- its own place in production; offset here for previews
		radius = 210,
		dockAngle = math.rad(90),
		houses = 18,
		palms = 26,
		rockClusters = 10,
		landmark = "sun_palace",
	},
}

return Islands
