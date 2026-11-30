--!strict
-- Island specs. Every island uses the shared house style (Shared/Config/IslandStyle);
-- a spec only picks the biome palette, size, layout counts and signature landmark.
-- To add an island: add a spec with a new seed and its own landmark, and list it in Order.

local IslandBuilder = require(script.Parent.IslandBuilder)

-- Open sea between neighbouring shorelines, in studs (was about 340).
-- About 45 s of sailing at Skiff speed. Islands past streaming range show as imposters.
local SHORE_GAP = 520

local Islands: { [string]: IslandBuilder.Spec } = {
	DriftwoodCove = {
		name = "Driftwood Cove",
		biome = "tropical",
		seed = 1001,
		center = Vector3.zero, -- set by the layout below
		radius = 150,
		dockAngle = math.rad(90),
		houses = 10,
		palms = 20,
		rockClusters = 7,
		landmark = "watch_light",
		enemies = { "cove_crab", "driftwood_bandit" },
		boss = "brinejaw",
	},

	KeshAmmar = {
		name = "Kesh-Ammar",
		biome = "desert",
		seed = 2001,
		center = Vector3.zero,
		radius = 210,
		dockAngle = math.rad(90),
		houses = 18,
		palms = 26,
		rockClusters = 10,
		landmark = "sun_palace",
		enemies = { "sand_raider", "sun_court_guard" },
		boss = "sandglass_sultan",
	},
}

-- Left-to-right order for the preview layout. In production each sea is its own place
-- with its own row; this keeps the spacing rule in one spot.
local Order = { "DriftwoodCove", "KeshAmmar" }

local x = 0
for i, key in Order do
	local spec = Islands[key]
	if i > 1 then
		x += spec.radius
	end
	spec.center = Vector3.new(x, 0, 0)
	x += spec.radius + SHORE_GAP
end

return Islands
