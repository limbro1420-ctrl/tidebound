--!strict
--[[
	Tidebound island art style: THE reference for every island, current and future.

	Look: bright, low-poly, flat-shaded "toy diorama" islands.
	  * SmoothPlastic only, no textures. Faceting comes from overlapping blocks
	    with random yaw, never from smooth meshes or terrain.
	  * Layers, bottom to top: turquoise shallows ring -> pale wet-sand beach step
	    -> main sand plateau -> raised rock terraces and mesas at the rim.
	  * Rocks: chunky clusters of 3-6 tilted blocks in 2-3 close tones of one hue.
	  * Palms: segmented, leaning, two-tone ringed trunks; 6-8 drooping two-part leaves.
	  * Buildings: simple boxes with small dark doors and windows, a slight roof
	    overhang, one accent colour per island (awnings, flags).
	  * Docks: L-shaped plank piers with alternating plank tones, posts and rope rails.
	  * Sky: bright midday, soft shadows, light haze, slightly boosted saturation.
	  * Colour: saturated but soft; small per-part brightness jitter so flat
	    faces read as hand-placed.
	Each biome changes only the palette and a few props. Silhouettes and
	construction rules stay the same, so all four seas look like one game.
	Stay distinct: no copied layouts or landmarks from other games (design doc, section 1).
]]

export type Palette = {
	shallows: Color3,
	beach: Color3,
	sand: { Color3 },
	path: Color3,
	grass: { Color3 },
	rock: { Color3 },
	rockTop: Color3,
	trunk: { Color3 },
	leaf: { Color3 },
	wall: { Color3 },
	roof: { Color3 },
	trim: Color3, -- doors, windows
	accent: { Color3 }, -- awnings, flags, cloth
	plank: { Color3 },
	post: Color3,
	rope: Color3,
}

export type Biome = {
	palette: Palette,
	houseStyle: "flat" | "gable",
	grassPatches: number,
	props: { string }, -- prop kinds scattered on the sand
}

local rgb = Color3.fromRGB

local IslandStyle = {}

IslandStyle.Material = Enum.Material.SmoothPlastic
IslandStyle.GroundHeight = 5 -- sand plateau top, above water level
IslandStyle.BeachHeight = 1.2 -- wet-sand step top, above water level
IslandStyle.ColorJitter = 0.06 -- max darkening per part (0-1)

IslandStyle.Biomes = {
	-- Sunscar Sea: Kesh-Ammar, Oasis of Seven Wells
	desert = {
		palette = {
			shallows = rgb(120, 220, 232),
			beach = rgb(232, 214, 168),
			sand = { rgb(238, 216, 160), rgb(230, 206, 150) },
			path = rgb(214, 188, 134),
			grass = { rgb(96, 172, 82), rgb(84, 156, 72) },
			rock = { rgb(214, 190, 142), rgb(196, 170, 124), rgb(174, 148, 106) },
			rockTop = rgb(226, 204, 156),
			trunk = { rgb(124, 92, 62), rgb(104, 76, 52) },
			leaf = { rgb(48, 142, 64), rgb(66, 166, 76) },
			wall = { rgb(240, 234, 220), rgb(228, 220, 200), rgb(236, 226, 204) },
			roof = { rgb(212, 202, 182) },
			trim = rgb(78, 60, 48),
			accent = { rgb(204, 74, 52), rgb(232, 170, 56), rgb(60, 120, 190) },
			plank = { rgb(128, 88, 62), rgb(106, 72, 52) },
			post = rgb(78, 56, 42),
			rope = rgb(196, 170, 120),
		},
		houseStyle = "flat",
		grassPatches = 6,
		props = { "cactus", "crate", "jar" },
	},

	-- Verdant Reach: Driftwood Cove, Lanternreef
	tropical = {
		palette = {
			shallows = rgb(110, 224, 226),
			beach = rgb(244, 230, 186),
			sand = { rgb(246, 232, 180), rgb(238, 222, 168) },
			path = rgb(204, 178, 128),
			grass = { rgb(92, 182, 84), rgb(76, 164, 70), rgb(108, 194, 92) },
			rock = { rgb(156, 156, 150), rgb(136, 138, 134), rgb(118, 120, 118) },
			rockTop = rgb(110, 176, 86),
			trunk = { rgb(130, 96, 66), rgb(110, 80, 56) },
			leaf = { rgb(52, 150, 66), rgb(72, 174, 80) },
			wall = { rgb(164, 118, 78), rgb(150, 106, 70) },
			roof = { rgb(176, 84, 62), rgb(160, 72, 56) },
			trim = rgb(70, 52, 40),
			accent = { rgb(64, 132, 200), rgb(236, 196, 70) },
			plank = { rgb(132, 92, 64), rgb(110, 76, 54) },
			post = rgb(80, 58, 44),
			rope = rgb(200, 176, 128),
		},
		houseStyle = "gable",
		grassPatches = 14,
		props = { "bush", "crate", "barrel" },
	},
} :: { [string]: Biome }

-- Bright midday look. Call once per place (or paste the values into Lighting).
function IslandStyle.applyLighting()
	local Lighting = game:GetService("Lighting")
	Lighting.ClockTime = 13.5
	Lighting.Brightness = 3
	Lighting.Ambient = rgb(120, 120, 130)
	Lighting.OutdoorAmbient = rgb(150, 150, 160)
	Lighting.EnvironmentDiffuseScale = 0.6
	Lighting.EnvironmentSpecularScale = 0.3
	Lighting.GlobalShadows = true
	Lighting.ShadowSoftness = 0.4

	local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere") or Instance.new("Atmosphere")
	atmosphere.Density = 0.28
	atmosphere.Offset = 0.1
	atmosphere.Color = rgb(200, 225, 245)
	atmosphere.Decay = rgb(140, 175, 210)
	atmosphere.Glare = 0.2
	atmosphere.Haze = 1.2
	atmosphere.Parent = Lighting

	local grade = Lighting:FindFirstChild("IslandGrade") :: ColorCorrectionEffect?
	if not grade then
		local created = Instance.new("ColorCorrectionEffect")
		created.Name = "IslandGrade"
		created.Parent = Lighting
		grade = created
	end
	local cc = grade :: ColorCorrectionEffect
	cc.Saturation = 0.15
	cc.Contrast = 0.06
	cc.Brightness = 0.02
end

return IslandStyle
