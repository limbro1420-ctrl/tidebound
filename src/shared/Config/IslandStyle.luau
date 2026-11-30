--!strict
--[[
	Tidebound island art style: THE reference for every island, current and future.

	Look: bright, low-poly, flat-shaded "toy diorama" islands.
	  * Faceting comes from overlapping blocks with random yaw, never from smooth
	    meshes or terrain. Parts are built in SmoothPlastic; with Textured on, a last
	    pass gives sand, grass, rock, wood, plaster and roof tiles their real Roblox
	    material (same shapes, same palette), for detail up close.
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
IslandStyle.Textured = true -- false: the original all-SmoothPlastic look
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

-- The other biomes reuse a base palette and swap only what makes them read differently,
-- so every island stays recognisably part of the same style.
local function derive(baseName: string, houseStyle: "flat" | "gable", grass: number, props: { string }, overrides: { [string]: any }): Biome
	local base = IslandStyle.Biomes[baseName].palette :: any
	local palette = table.clone(base)
	for key, value in overrides do
		palette[key] = value
	end
	return { palette = palette :: Palette, houseStyle = houseStyle, grassPatches = grass, props = props }
end

local B = IslandStyle.Biomes

B.jungle = derive("tropical", "gable", 26, { "bush", "bush", "crate" }, {
	sand = { rgb(206, 196, 140), rgb(190, 180, 126) },
	grass = { rgb(62, 150, 62), rgb(48, 132, 54), rgb(80, 168, 70) },
	rockTop = rgb(70, 150, 66),
	leaf = { rgb(36, 128, 52), rgb(52, 150, 60) },
	wall = { rgb(140, 104, 70) },
	roof = { rgb(150, 130, 70) },
})
B.haven = derive("tropical", "gable", 10, { "crate", "barrel", "barrel" }, {
	wall = { rgb(150, 112, 80), rgb(120, 90, 70), rgb(176, 150, 120) },
	roof = { rgb(110, 60, 60), rgb(70, 60, 70) },
	accent = { rgb(150, 40, 50), rgb(30, 30, 40), rgb(220, 180, 80) },
})
B.reef = derive("tropical", "flat", 8, { "bush", "jar" }, {
	shallows = rgb(90, 230, 220),
	rock = { rgb(236, 140, 150), rgb(250, 170, 130), rgb(200, 120, 170) },
	rockTop = rgb(250, 200, 170),
	wall = { rgb(240, 230, 214), rgb(214, 236, 236) },
	roof = { rgb(70, 160, 170) },
	accent = { rgb(255, 200, 90), rgb(90, 200, 220) },
})
B.fortress = derive("tropical", "flat", 6, { "crate", "barrel" }, {
	rock = { rgb(140, 142, 150), rgb(120, 122, 130), rgb(100, 102, 110) },
	rockTop = rgb(150, 152, 160),
	wall = { rgb(170, 172, 180), rgb(150, 152, 160) },
	roof = { rgb(60, 80, 130) },
	accent = { rgb(50, 80, 160), rgb(230, 230, 240) },
	path = rgb(150, 150, 150),
})
B.volcanic = derive("desert", "flat", 0, { "crate", "jar" }, {
	shallows = rgb(110, 170, 190),
	beach = rgb(80, 74, 72),
	sand = { rgb(70, 64, 62), rgb(84, 76, 72) },
	path = rgb(110, 90, 80),
	rock = { rgb(60, 54, 54), rgb(46, 42, 42), rgb(90, 60, 50) },
	rockTop = rgb(255, 110, 40),
	leaf = { rgb(70, 110, 60) },
	wall = { rgb(110, 90, 80), rgb(96, 80, 72) },
	roof = { rgb(60, 50, 46) },
	accent = { rgb(255, 120, 40), rgb(200, 60, 40) },
})
B.industrial = derive("desert", "flat", 0, { "crate", "barrel", "barrel" }, {
	sand = { rgb(160, 150, 136), rgb(146, 136, 124) },
	path = rgb(110, 104, 98),
	rock = { rgb(130, 120, 110), rgb(110, 100, 92) },
	rockTop = rgb(150, 140, 128),
	wall = { rgb(170, 110, 80), rgb(150, 96, 70), rgb(120, 116, 112) },
	roof = { rgb(80, 80, 84) },
	accent = { rgb(200, 160, 60), rgb(90, 90, 96) },
})
B.wreck = derive("tropical", "gable", 2, { "crate", "barrel" }, {
	shallows = rgb(90, 170, 170),
	sand = { rgb(190, 184, 160), rgb(170, 166, 146) },
	rock = { rgb(90, 96, 92), rgb(74, 80, 78) },
	rockTop = rgb(120, 130, 110),
	leaf = { rgb(80, 110, 70) },
	wall = { rgb(96, 80, 66), rgb(80, 68, 58) },
	roof = { rgb(60, 56, 54) },
	accent = { rgb(150, 230, 200), rgb(40, 40, 40) },
})
B.sky = derive("tropical", "gable", 18, { "bush", "jar" }, {
	shallows = rgb(230, 240, 255), -- cloud banks instead of shallows
	beach = rgb(240, 244, 250),
	sand = { rgb(196, 220, 150), rgb(180, 210, 140) },
	rock = { rgb(210, 214, 224), rgb(190, 196, 210) },
	rockTop = rgb(150, 210, 120),
	wall = { rgb(244, 244, 250), rgb(230, 234, 244) },
	roof = { rgb(90, 150, 210), rgb(240, 200, 100) },
	accent = { rgb(140, 220, 200), rgb(240, 200, 100) },
})
B.frozen = derive("tropical", "gable", 0, { "crate", "jar" }, {
	shallows = rgb(170, 220, 240),
	beach = rgb(230, 240, 248),
	sand = { rgb(244, 248, 252), rgb(230, 238, 246) },
	path = rgb(200, 210, 220),
	rock = { rgb(170, 200, 230), rgb(140, 180, 220), rgb(200, 220, 240) },
	rockTop = rgb(250, 252, 255),
	trunk = { rgb(90, 70, 56) },
	leaf = { rgb(40, 90, 70), rgb(50, 110, 80) },
	wall = { rgb(120, 90, 70), rgb(100, 80, 64) },
	roof = { rgb(240, 246, 252) },
})
B.fog = derive("tropical", "gable", 6, { "bush", "jar" }, {
	shallows = rgb(140, 170, 180),
	sand = { rgb(180, 180, 170), rgb(166, 166, 158) },
	grass = { rgb(100, 130, 100), rgb(90, 116, 92) },
	rock = { rgb(120, 124, 130), rgb(100, 104, 110) },
	rockTop = rgb(110, 130, 110),
	leaf = { rgb(70, 100, 80) },
	wall = { rgb(150, 150, 156) },
	roof = { rgb(90, 90, 100) },
})
B.ruins = derive("desert", "flat", 10, { "jar", "bush" }, {
	sand = { rgb(210, 200, 170), rgb(196, 186, 156) },
	grass = { rgb(110, 160, 90), rgb(96, 146, 80) },
	rock = { rgb(200, 186, 150), rgb(180, 166, 130) },
	rockTop = rgb(120, 170, 100),
	wall = { rgb(214, 200, 164), rgb(200, 186, 150) },
	roof = { rgb(190, 176, 140) },
	accent = { rgb(240, 210, 130), rgb(90, 160, 170) },
})
B.sunken = derive("tropical", "flat", 0, { "jar", "crate" }, {
	shallows = rgb(40, 110, 140),
	beach = rgb(90, 130, 130),
	sand = { rgb(110, 150, 150), rgb(96, 136, 140) },
	rock = { rgb(60, 110, 120), rgb(50, 90, 104) },
	rockTop = rgb(90, 160, 150),
	leaf = { rgb(40, 140, 120) },
	wall = { rgb(150, 190, 190), rgb(130, 170, 176) },
	roof = { rgb(60, 140, 150) },
	accent = { rgb(90, 230, 220), rgb(240, 220, 150) },
})
B.eclipse = derive("tropical", "flat", 4, { "jar" }, {
	shallows = rgb(70, 60, 120),
	beach = rgb(120, 110, 150),
	sand = { rgb(110, 100, 140), rgb(96, 86, 126) },
	grass = { rgb(80, 70, 120) },
	rock = { rgb(70, 60, 100), rgb(56, 48, 84) },
	rockTop = rgb(170, 150, 230),
	leaf = { rgb(90, 70, 140) },
	wall = { rgb(60, 50, 80) },
	roof = { rgb(200, 190, 230) },
	accent = { rgb(200, 180, 255), rgb(30, 20, 40) },
})
B.storm = derive("desert", "flat", 0, { "jar" }, {
	shallows = rgb(60, 80, 110),
	beach = rgb(100, 104, 116),
	sand = { rgb(90, 94, 106), rgb(76, 80, 92) },
	rock = { rgb(70, 74, 90), rgb(56, 60, 76) },
	rockTop = rgb(150, 230, 255),
	wall = { rgb(200, 200, 210) },
	roof = { rgb(255, 220, 120) },
	accent = { rgb(150, 230, 255), rgb(255, 220, 120) },
})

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
	-- Glow on neon (lanterns, crystals, effects), sun rays and drifting clouds.
	local bloom = Lighting:FindFirstChild("IslandBloom") :: BloomEffect?
	if not bloom then
		local created = Instance.new("BloomEffect")
		created.Name = "IslandBloom"
		created.Parent = Lighting
		bloom = created
	end
	local b = bloom :: BloomEffect
	b.Intensity = 0.6
	b.Size = 28
	b.Threshold = 1.6
	if not Lighting:FindFirstChild("IslandSunRays") then
		local rays = Instance.new("SunRaysEffect")
		rays.Name = "IslandSunRays"
		rays.Intensity = 0.06
		rays.Spread = 0.6
		rays.Parent = Lighting
	end
	local terrain = workspace:FindFirstChildOfClass("Terrain")
	if terrain and not terrain:FindFirstChildOfClass("Clouds") then
		local clouds = Instance.new("Clouds")
		clouds.Cover = 0.55
		clouds.Density = 0.6
		clouds.Color = rgb(255, 255, 255)
		clouds.Parent = terrain
	end

	local cc = grade :: ColorCorrectionEffect
	cc.Saturation = 0.15
	cc.Contrast = 0.06
	cc.Brightness = 0.02
end

return IslandStyle
