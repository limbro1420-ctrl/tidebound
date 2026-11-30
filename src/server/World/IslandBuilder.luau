--!strict
--[[
	Procedural island builder in the Tidebound house style (Shared/Config/IslandStyle).

	Works in edit mode from the Studio command bar, so islands can be generated,
	hand-polished, then saved as packages (design doc, section 13):

		local Builder = require(game.ServerScriptService.Server.World.IslandBuilder)
		local Islands = require(game.ServerScriptService.Server.World.Islands)
		Builder.build(Islands.Islands.KeshAmmar).Parent = workspace

	The same seed always gives the same island.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local IslandStyle = require(Shared.Config.IslandStyle)

export type Spec = {
	name: string,
	biome: string,
	seed: number,
	center: Vector3,
	radius: number, -- studs; 120-260 works well
	waterLevel: number?,
	dockAngle: number?, -- radians; which side faces the dock
	houses: number?,
	palms: number?,
	rockClusters: number?,
	mesa: boolean?,
	landmark: string?, -- key in Landmarks below
	props: number?,
	enemies: { string }?, -- enemy ids (Shared/Config/Enemies), one camp each
	boss: string?,
	campSize: number?,
	altitude: number?, -- sky islands float this high; an updraft below carries players up
	eclipseOnly: boolean?, -- Hollowmoon: only in the world during an eclipse (WeatherService)
	sea: string?, -- which sea (place) the island belongs to
	fruitZone: string?, -- every fruit node uses this zone (Vagrant Isles: "Secret")
	noSpawn: boolean?, -- no respawn point (temporary islands)
	decor: boolean?, -- false skips the decor layer (trees, stalls, camps...); on by default
}

type Ctx = {
	rng: Random,
	spec: Spec,
	palette: IslandStyle.Palette,
	biome: IslandStyle.Biome,
	model: Model,
	center: Vector3,
	radius: number,
	water: number,
	ground: number,
	dockAngle: number,
	occupied: { { pos: Vector3, r: number } },
	mesaTop: Vector3?,
	dockEnd: Vector3?,
}

local TAU = math.pi * 2

local IslandBuilder = {}

----------------------------------------------------------------------------
-- helpers

local function folder(parent: Instance, name: string): Folder
	local f = Instance.new("Folder")
	f.Name = name
	f.Parent = parent
	return f
end

local function shade(ctx: Ctx, color: Color3): Color3
	return color:Lerp(Color3.new(0, 0, 0), ctx.rng:NextNumber() * IslandStyle.ColorJitter)
end

local function pick(ctx: Ctx, colors: { Color3 }): Color3
	return shade(ctx, colors[ctx.rng:NextInteger(1, #colors)])
end

type PartOpts = {
	shape: Enum.PartType?,
	wedge: boolean?,
	collide: boolean?,
	shadow: boolean?,
	transparency: number?,
	decor: boolean?, -- no collision, touch or queries: pure decoration
}

local function block(parent: Instance, size: Vector3, cf: CFrame, color: Color3, opts: PartOpts?): BasePart
	local o: PartOpts = opts or {}
	local p: BasePart
	if o.wedge then
		p = Instance.new("WedgePart")
	else
		local part = Instance.new("Part")
		part.Shape = o.shape or Enum.PartType.Block
		p = part
	end
	p.Anchored = true
	p.Material = IslandStyle.Material
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Transparency = o.transparency or 0
	p.CastShadow = if o.shadow == nil then true else o.shadow
	if o.decor then
		p.CanCollide = false
		p.CanTouch = false
		p.CanQuery = false
	else
		p.CanCollide = if o.collide == nil then true else o.collide
		p.CanTouch = false
	end
	p.Parent = parent
	return p
end

local function rand(ctx: Ctx, a: number, b: number): number
	return a + ctx.rng:NextNumber() * (b - a)
end

-- Point on the island plane at polar (r, angle) from the centre.
local function polar(ctx: Ctx, r: number, angle: number, y: number): Vector3
	return Vector3.new(ctx.center.X + math.cos(angle) * r, y, ctx.center.Z + math.sin(angle) * r)
end

local function angleDiff(a: number, b: number): number
	local d = (a - b) % TAU
	return if d > math.pi then TAU - d else d
end

local function isFree(ctx: Ctx, pos: Vector3, r: number): boolean
	for _, o in ctx.occupied do
		local dx, dz = pos.X - o.pos.X, pos.Z - o.pos.Z
		if dx * dx + dz * dz < (r + o.r) * (r + o.r) then
			return false
		end
	end
	return true
end

local function occupy(ctx: Ctx, pos: Vector3, r: number)
	table.insert(ctx.occupied, { pos = pos, r = r })
end

-- Random point inside a disc, uniform by area.
local function inDisc(ctx: Ctx, origin: Vector3, rMin: number, rMax: number, y: number): Vector3
	local r = math.sqrt(rand(ctx, (rMin / rMax) ^ 2, 1)) * rMax
	local a = rand(ctx, 0, TAU)
	return Vector3.new(origin.X + math.cos(a) * r, y, origin.Z + math.sin(a) * r)
end

----------------------------------------------------------------------------
-- ground layers: overlapping blocks with random yaw give the faceted coastline

local function layer(ctx: Ctx, parent: Instance, opts: {
	top: number,
	height: number,
	ring: number, -- lobe distance from centre, x radius
	lobe: number, -- lobe size, x radius
	core: number, -- central block size, x radius
	count: number,
	colors: { Color3 },
	partOpts: PartOpts?,
})
	local R = ctx.radius
	local y = opts.top - opts.height / 2
	local core = opts.core * R
	block(
		parent,
		Vector3.new(core, opts.height, core),
		CFrame.new(ctx.center.X, y, ctx.center.Z) * CFrame.Angles(0, rand(ctx, 0, TAU), 0),
		pick(ctx, opts.colors),
		opts.partOpts
	)
	for i = 1, opts.count do
		local a = (i / opts.count) * TAU + rand(ctx, -0.15, 0.15)
		local s = opts.lobe * R * rand(ctx, 0.8, 1.2)
		local pos = polar(ctx, opts.ring * R * rand(ctx, 0.9, 1.1), a, y)
		block(
			parent,
			Vector3.new(s, opts.height, s * rand(ctx, 0.7, 1.1)),
			CFrame.new(pos) * CFrame.Angles(0, rand(ctx, 0, TAU), 0),
			pick(ctx, opts.colors),
			opts.partOpts
		)
	end
end

local function buildGround(ctx: Ctx)
	local g = folder(ctx.model, "Ground")
	local p = ctx.palette

	layer(ctx, g, {
		top = ctx.water - 1.8, -- just under the lowest wave trough; seen through the water
		height = 1,
		ring = 0.8,
		lobe = 0.75,
		core = 1.7,
		count = 14,
		colors = { p.shallows },
		partOpts = { decor = true, shadow = false },
	})
	layer(ctx, g, {
		top = ctx.water + IslandStyle.BeachHeight,
		height = 6,
		ring = 0.72,
		lobe = 0.55,
		core = 1.3,
		count = 16,
		colors = { p.beach },
	})
	-- Surf foam: a white fringe peeking out just around the beach (clients make it pulse).
	local before: { [Instance]: boolean } = {}
	for _, child in g:GetChildren() do
		before[child] = true
	end
	layer(ctx, g, {
		top = ctx.water + 0.3,
		height = 0.4,
		ring = 0.745,
		lobe = 0.585,
		core = 1.3,
		count = 16,
		colors = { Color3.fromRGB(245, 250, 255) },
		partOpts = { decor = true, transparency = 0.35, shadow = false },
	})
	for _, child in g:GetChildren() do
		if child:IsA("BasePart") and not before[child] then
			child.Name = "Foam"
			CollectionService:AddTag(child, "Foam")
		end
	end
	layer(ctx, g, {
		top = ctx.ground,
		height = 10,
		ring = 0.6,
		lobe = 0.5,
		core = 1.15,
		count = 14,
		colors = p.sand,
	})

	-- Grass patches
	for _ = 1, ctx.biome.grassPatches do
		local pos = inDisc(ctx, ctx.center, 0, ctx.radius * 0.75, ctx.ground + 0.2)
		local s = rand(ctx, 8, 26)
		block(
			g,
			Vector3.new(s, 0.4, s * rand(ctx, 0.5, 1)),
			CFrame.new(pos) * CFrame.Angles(0, rand(ctx, 0, TAU), 0),
			pick(ctx, p.grass),
			{ collide = false, shadow = false }
		)
		-- A few flowers on each patch.
		local petals = { Color3.fromRGB(255, 120, 140), Color3.fromRGB(255, 220, 90), Color3.fromRGB(240, 240, 255), Color3.fromRGB(170, 130, 255) }
		for _ = 1, ctx.rng:NextInteger(2, 6) do
			local at = pos + Vector3.new(rand(ctx, -s / 3, s / 3), 0.5, rand(ctx, -s / 3, s / 3))
			block(g, Vector3.new(0.25, 1, 0.25), CFrame.new(at), Color3.fromRGB(70, 140, 60), { decor = true, shadow = false })
			block(g, Vector3.new(0.8, 0.3, 0.8), CFrame.new(at + Vector3.new(0, 0.55, 0)) * CFrame.Angles(0, rand(ctx, 0, TAU), 0), petals[ctx.rng:NextInteger(1, #petals)], { decor = true, shadow = false })
		end
	end
end

----------------------------------------------------------------------------
-- rocks

local function rockCluster(ctx: Ctx, parent: Instance, pos: Vector3, scale: number, flatTop: boolean)
	local p = ctx.palette
	local n = ctx.rng:NextInteger(3, 6)
	local highest = 0
	for i = 1, n do
		local s = scale * rand(ctx, 0.55, 1)
		local size = Vector3.new(s * rand(ctx, 0.7, 1.2), s * rand(ctx, 0.5, 1.1), s * rand(ctx, 0.7, 1.2))
		local offset = if i == 1 then Vector3.zero else inDisc(ctx, Vector3.zero, 0, scale * 0.6, 0)
		local y = ctx.ground - size.Y * 0.2 + rand(ctx, 0, scale * 0.25)
		highest = math.max(highest, y + size.Y / 2)
		local tilt = if flatTop then 6 else 20
		block(
			parent,
			size,
			CFrame.new(pos + offset + Vector3.new(0, y - pos.Y, 0))
				* CFrame.Angles(math.rad(rand(ctx, -tilt, tilt)), rand(ctx, 0, TAU), math.rad(rand(ctx, -tilt, tilt))),
			pick(ctx, p.rock)
		)
	end
	if flatTop then
		-- The mesa's walkable cap.
		local s = scale * 1.1
		block(
			parent,
			Vector3.new(s, 2, s * 0.8),
			CFrame.new(pos.X, highest, pos.Z) * CFrame.Angles(0, rand(ctx, 0, TAU), 0),
			shade(ctx, p.rockTop)
		)
		ctx.mesaTop = Vector3.new(pos.X, highest + 1, pos.Z)
	end
end

local function buildRocks(ctx: Ctx)
	local f = folder(ctx.model, "Rocks")
	local count = ctx.spec.rockClusters or 9
	local placed, tries = 0, 0
	while placed < count and tries < count * 10 do
		tries += 1
		local a = rand(ctx, 0, TAU)
		if angleDiff(a, ctx.dockAngle) > math.rad(35) then
			local pos = polar(ctx, ctx.radius * rand(ctx, 0.68, 0.9), a, ctx.ground)
			local scale = rand(ctx, 12, 26)
			if isFree(ctx, pos, scale * 0.6) then
				rockCluster(ctx, f, pos, scale, false)
				occupy(ctx, pos, scale * 0.6)
				placed += 1
			end
		end
	end

	if ctx.spec.mesa ~= false then
		-- Off to one side of the back, so it frames the landmark instead of hiding it.
		local side = if ctx.rng:NextNumber() < 0.5 then 1 else -1
		local a = ctx.dockAngle + math.pi + side * rand(ctx, 0.8, 1.2)
		local pos = polar(ctx, ctx.radius * 0.66, a, ctx.ground)
		local scale = math.clamp(ctx.radius * 0.22, 30, 60)
		rockCluster(ctx, f, pos, scale, true)
		occupy(ctx, pos, scale * 0.8)
	end
end

----------------------------------------------------------------------------
-- palms

local function palm(ctx: Ctx, parent: Instance, pos: Vector3, outward: Vector3)
	local p = ctx.palette
	local model = Instance.new("Model")
	model.Name = "Palm"

	local cf = CFrame.lookAt(pos, pos + outward) * CFrame.Angles(0, rand(ctx, -0.6, 0.6), 0)
	local segments = ctx.rng:NextInteger(5, 7)
	local lean = math.rad(rand(ctx, 4, 9))
	for i = 1, segments do
		local len = rand(ctx, 3.4, 4.4)
		local thick = 1.9 - (i / segments) * 0.7
		block(
			model,
			Vector3.new(thick, len + 0.3, thick),
			cf * CFrame.new(0, len / 2, 0),
			shade(ctx, p.trunk[(i % #p.trunk) + 1]),
			{ collide = i <= 2 }
		)
		cf = cf * CFrame.new(0, len, 0) * CFrame.Angles(-lean, 0, 0)
	end

	local top = CFrame.new(cf.Position)
	block(
		model,
		Vector3.new(2.2, 2.2, 2.2),
		top * CFrame.Angles(math.rad(45), math.rad(45), 0),
		pick(ctx, p.leaf),
		{ decor = true }
	)
	local leaves = ctx.rng:NextInteger(6, 8)
	local spin = rand(ctx, 0, TAU)
	for i = 1, leaves do
		local base = top * CFrame.Angles(0, spin + (i / leaves) * TAU + rand(ctx, -0.2, 0.2), 0)
		local inner, outer = rand(ctx, 4.5, 5.5), rand(ctx, 5, 6.5)
		local color = pick(ctx, p.leaf)
		local rise = base * CFrame.Angles(math.rad(rand(ctx, 8, 16)), 0, 0)
		block(model, Vector3.new(2.6, 0.35, inner), rise * CFrame.new(0, 0, -inner / 2), color, { decor = true })
		local droop = rise * CFrame.new(0, 0, -inner) * CFrame.Angles(math.rad(rand(ctx, -45, -32)), 0, 0)
		block(model, Vector3.new(2.1, 0.3, outer), droop * CFrame.new(0, 0, -outer / 2), color, { decor = true })
	end

	model.Parent = parent
end

local function buildPalms(ctx: Ctx)
	local f = folder(ctx.model, "Palms")
	local count = ctx.spec.palms or 22
	local placed, tries = 0, 0
	while placed < count and tries < count * 12 do
		tries += 1
		local pos = inDisc(ctx, ctx.center, ctx.radius * 0.2, ctx.radius * 0.8, ctx.ground)
		if isFree(ctx, pos, 4) then
			local outward = Vector3.new(pos.X - ctx.center.X, 0, pos.Z - ctx.center.Z)
			if outward.Magnitude < 1 then
				outward = Vector3.xAxis
			end
			palm(ctx, f, pos, outward.Unit)
			occupy(ctx, pos, 4)
			placed += 1
		end
	end
end

----------------------------------------------------------------------------
-- buildings

local function house(ctx: Ctx, parent: Instance, pos: Vector3, facing: Vector3)
	local p = ctx.palette
	local model = Instance.new("Model")
	model.Name = "House"

	local w, d = rand(ctx, 12, 20), rand(ctx, 12, 18)
	local h = if ctx.rng:NextNumber() < 0.25 then rand(ctx, 15, 18) else rand(ctx, 8, 11)
	local base = CFrame.lookAt(pos, pos + facing) -- front face = -Z
	local body = base * CFrame.new(0, h / 2, 0)
	block(model, Vector3.new(w, h, d), body, pick(ctx, p.wall))

	if ctx.biome.houseStyle == "gable" then
		local roofH = rand(ctx, 4, 6)
		local half = d / 2 + 0.8
		local roofColor = pick(ctx, p.roof)
		-- A WedgePart's tall side is +Z; the front half slopes toward -Z as is.
		block(model, Vector3.new(w + 1.4, roofH, half), body * CFrame.new(0, h / 2 + roofH / 2, -half / 2), roofColor, { wedge = true })
		block(
			model,
			Vector3.new(w + 1.4, roofH, half),
			body * CFrame.new(0, h / 2 + roofH / 2, half / 2) * CFrame.Angles(0, math.pi, 0),
			roofColor,
			{ wedge = true }
		)
	else
		block(model, Vector3.new(w + 1.2, 1, d + 1.2), body * CFrame.new(0, h / 2 + 0.5, 0), pick(ctx, p.roof))
		if ctx.rng:NextNumber() < 0.35 then
			block(model, Vector3.new(2.6, 2.6, 2.6), body * CFrame.new(rand(ctx, -w / 4, w / 4), h / 2 + 2.3, rand(ctx, -d / 4, d / 4)), pick(ctx, p.plank))
		end
	end

	-- Door and windows on the front face.
	local front = -d / 2 - 0.15
	block(model, Vector3.new(4, 6.5, 0.4), body * CFrame.new(0, -h / 2 + 3.25, front), p.trim, { decor = true })
	local windows = if w > 15 then 2 else 1
	for i = 1, windows do
		local x = if windows == 1 then w * 0.3 else (if i == 1 then -w * 0.3 else w * 0.3)
		local window = block(model, Vector3.new(2.4, 2.4, 0.3), body * CFrame.new(x, h * 0.15, front), p.trim, { decor = true, shadow = false })
		window.Name = "Window"
		CollectionService:AddTag(window, "NightLight") -- glows warm at night (AmbientController)
	end
	-- Chimney with a curl of smoke on gabled houses.
	if ctx.biome.houseStyle == "gable" and ctx.rng:NextNumber() < 0.5 then
		local chimney = block(model, Vector3.new(1.8, 5, 1.8), body * CFrame.new(w * 0.3, h / 2 + 3, d * 0.15), pick(ctx, p.rock))
		local smoke = Instance.new("ParticleEmitter")
		smoke.Rate = 1.5
		smoke.Lifetime = NumberRange.new(3, 5)
		smoke.Speed = NumberRange.new(2, 4)
		smoke.SpreadAngle = Vector2.new(10, 10)
		smoke.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.8), NumberSequenceKeypoint.new(1, 3) })
		smoke.Transparency = NumberSequence.new(0.5, 1)
		smoke.Color = ColorSequence.new(Color3.fromRGB(220, 220, 220))
		smoke.EmissionDirection = Enum.NormalId.Top
		smoke.Parent = chimney
	end
	-- A short picket fence on some front yards.
	if ctx.rng:NextNumber() < 0.35 then
		for i = -2, 2 do
			block(model, Vector3.new(0.4, 2.2, 0.4), base * CFrame.new(i * 2.4, 1.1, -d / 2 - 6), p.post, { decor = true })
		end
		block(model, Vector3.new(10, 0.3, 0.3), base * CFrame.new(0, 1.6, -d / 2 - 6), p.post, { decor = true })
	end
	if ctx.rng:NextNumber() < 0.45 then
		block(
			model,
			Vector3.new(6, 0.3, 3),
			body * CFrame.new(0, -h / 2 + 7.4, front - 1.4) * CFrame.Angles(math.rad(15), 0, 0),
			pick(ctx, p.accent),
			{ decor = true }
		)
	end

	model.Parent = parent
end

local function buildTown(ctx: Ctx, townCenter: Vector3)
	local f = folder(ctx.model, "Town")
	local count = ctx.spec.houses or 14
	local townRadius = ctx.radius * 0.38
	local placed, tries = 0, 0
	while placed < count and tries < count * 15 do
		tries += 1
		local pos = inDisc(ctx, townCenter, 0, townRadius, ctx.ground)
		if isFree(ctx, pos, 12) then
			-- Houses roughly face the dock, with a little jitter.
			local toDock = Vector3.new(math.cos(ctx.dockAngle), 0, math.sin(ctx.dockAngle))
			local yaw = CFrame.Angles(0, rand(ctx, -0.35, 0.35), 0)
			house(ctx, f, pos, yaw:VectorToWorldSpace(toDock))
			occupy(ctx, pos, 12)
			placed += 1
		end
	end
end

----------------------------------------------------------------------------
-- dock and paths

local function pier(ctx: Ctx, parent: Instance, start: Vector3, dir: Vector3, length: number)
	local p = ctx.palette
	local deck = ctx.water + 3.5
	local frame = CFrame.lookAt(Vector3.new(start.X, deck, start.Z), Vector3.new(start.X, deck, start.Z) + dir)
	local width = 12

	local plankStep = 2
	for i = 0, math.floor(length / plankStep) do
		block(
			parent,
			Vector3.new(width, 0.6, plankStep - 0.3),
			frame * CFrame.new(0, 0, -i * plankStep),
			shade(ctx, p.plank[(i % #p.plank) + 1])
		)
	end

	local postStep = 8
	local lastL: Vector3?, lastR: Vector3? = nil, nil
	for i = 0, math.floor(length / postStep) do
		local z = -i * postStep
		for _, side in { -1, 1 } do
			local postCf = frame * CFrame.new(side * (width / 2 - 0.4), -1.5, z)
			block(parent, Vector3.new(1.2, 9, 1.2), postCf, p.post)
			local top = (postCf * CFrame.new(0, 2.6 + 1.5, 0)).Position
			local last = if side == -1 then lastL else lastR
			if last then
				local mid = (top + last) / 2
				block(
					parent,
					Vector3.new(0.25, 0.25, (top - last).Magnitude),
					CFrame.lookAt(mid, top),
					p.rope,
					{ decor = true, shadow = false }
				)
			end
			if side == -1 then
				lastL = top
			else
				lastR = top
			end
		end
	end
	return frame * CFrame.new(0, 0, -length)
end

local function buildDock(ctx: Ctx): Vector3
	local f = folder(ctx.model, "Dock")
	local dir = Vector3.new(math.cos(ctx.dockAngle), 0, math.sin(ctx.dockAngle))
	local start = polar(ctx, ctx.radius * 0.88, ctx.dockAngle, ctx.water)
	local mainLen = rand(ctx, 48, 66)
	local endCf = pier(ctx, f, start, dir, mainLen)
	ctx.dockEnd = endCf.Position

	-- Summon point: a lantern post at the pier's end. Ships appear in open water past it.
	local post = block(f, Vector3.new(1.2, 6, 1.2), endCf * CFrame.new(4.5, 3, -0.5), ctx.palette.post)
	post.Name = "ShipDock"
	local lamp = block(f, Vector3.new(1.6, 1.6, 1.6), endCf * CFrame.new(4.5, 6.8, -0.5), Color3.fromRGB(255, 214, 120), { decor = true, shadow = false })
	lamp.Material = Enum.Material.Neon
	local spawnPos = endCf * CFrame.new(0, 0, -26)
	post:SetAttribute("SpawnCFrame", CFrame.lookAt(
		Vector3.new(spawnPos.X, ctx.water, spawnPos.Z),
		Vector3.new(spawnPos.X, ctx.water, spawnPos.Z) + dir
	))
	if not ctx.spec.altitude then
		CollectionService:AddTag(post, "ShipDock")
	end

	-- The island's name on a signpost where the pier meets the beach.
	do
		local at = polar(ctx, ctx.radius * 0.82, ctx.dockAngle + 0.12, ctx.ground)
		local cf = CFrame.lookAt(at, at + dir)
		for _, x in { -3.5, 3.5 } do
			block(f, Vector3.new(0.6, 7, 0.6), cf * CFrame.new(x, 3.5, 0), ctx.palette.post)
		end
		local board = block(f, Vector3.new(8.5, 2.6, 0.4), cf * CFrame.new(0, 6, 0), pick(ctx, ctx.palette.plank))
		board.Name = "IslandSign"
		for _, face in { Enum.NormalId.Front, Enum.NormalId.Back } do
			local gui = Instance.new("SurfaceGui")
			gui.Face = face
			gui.CanvasSize = Vector2.new(340, 104)
			gui.Parent = board
			local label = Instance.new("TextLabel")
			label.BackgroundTransparency = 1
			label.Size = UDim2.fromScale(0.94, 0.9)
			label.Position = UDim2.fromScale(0.03, 0.05)
			label.TextScaled = true
			label.Font = Enum.Font.Fantasy
			label.TextColor3 = Color3.fromRGB(250, 235, 200)
			label.Text = ctx.spec.name
			label.Parent = gui
		end
	end

	-- The Shipwright's yard on the shore beside the pier, with a preview berth over the water.
	if not ctx.spec.altitude then
		local yard = polar(ctx, ctx.radius * 0.76, ctx.dockAngle + 0.22, ctx.ground)
		local facing = (start - yard) * Vector3.new(1, 0, 1)
		local yardCf = CFrame.lookAt(yard, yard + (if facing.Magnitude > 0.1 then facing.Unit else dir))
		block(f, Vector3.new(14, 7, 10), yardCf * CFrame.new(0, 3.5, 0), pick(ctx, ctx.palette.plank))
		block(f, Vector3.new(15, 1, 11), yardCf * CFrame.new(0, 7.5, 0), pick(ctx, ctx.palette.roof))
		local sign = block(f, Vector3.new(6, 2.5, 0.4), yardCf * CFrame.new(0, 5.5, -5.3), pick(ctx, ctx.palette.accent), { decor = true })
		sign.Name = "ShipwrightSign"
		local counter = block(f, Vector3.new(6, 3, 2), yardCf * CFrame.new(0, 1.5, -7), ctx.palette.post)
		counter.Name = "Shipwright"
		local berth = polar(ctx, ctx.radius * 1.12, ctx.dockAngle + 0.3, ctx.water + 6)
		counter:SetAttribute("PreviewCFrame", CFrame.lookAt(berth, berth + dir))
		counter:SetAttribute("Island", ctx.spec.name)
		CollectionService:AddTag(counter, "Shipwright")
		occupy(ctx, yard, 10)
	end

	-- The L-shaped arm.
	local turn = if ctx.rng:NextNumber() < 0.5 then 1 else -1
	local armDir = (CFrame.Angles(0, turn * math.pi / 2, 0)):VectorToWorldSpace(dir)
	local armStart = endCf.Position - armDir * 6
	pier(ctx, f, Vector3.new(armStart.X, ctx.water, armStart.Z), armDir, rand(ctx, 26, 36))

	-- Cargo at the end of the main pier.
	for _ = 1, ctx.rng:NextInteger(3, 5) do
		local spot = endCf * CFrame.new(rand(ctx, -4, 4), 1.6, rand(ctx, 0, 5))
		if ctx.rng:NextNumber() < 0.5 then
			block(f, Vector3.new(2.6, 2.6, 2.6), spot * CFrame.Angles(0, rand(ctx, 0, TAU), 0), pick(ctx, ctx.palette.plank))
		else
			block(f, Vector3.new(3, 2.4, 2.4), spot * CFrame.Angles(0, 0, math.pi / 2), ctx.palette.post, { shape = Enum.PartType.Cylinder })
		end
	end
	return start
end

local function buildPath(ctx: Ctx, from: Vector3, to: Vector3)
	local f = folder(ctx.model, "Paths")
	local a = Vector3.new(from.X, ctx.ground + 0.1, from.Z)
	local b = Vector3.new(to.X, ctx.ground + 0.1, to.Z)
	local dist = (b - a).Magnitude
	local steps = math.max(1, math.floor(dist / 12))
	for i = 0, steps do
		local pos = a:Lerp(b, i / steps) + Vector3.new(rand(ctx, -2, 2), 0, rand(ctx, -2, 2))
		block(
			f,
			Vector3.new(rand(ctx, 9, 13), 0.3, 14),
			CFrame.lookAt(pos, Vector3.new(b.X, pos.Y, b.Z)) * CFrame.Angles(0, rand(ctx, -0.2, 0.2), 0),
			shade(ctx, ctx.palette.path),
			{ collide = false, shadow = false }
		)
		-- Lantern posts every other step, alternating sides; they light up at night.
		if i % 2 == 1 then
			local side = if i % 4 == 1 then 7 else -7
			local cf = CFrame.lookAt(pos, Vector3.new(b.X, pos.Y, b.Z)) * CFrame.new(side, 0, 0)
			block(f, Vector3.new(0.6, 6, 0.6), cf * CFrame.new(0, 3, 0), ctx.palette.post)
			local lamp = block(f, Vector3.new(1.2, 1.4, 1.2), cf * CFrame.new(0, 6.4, 0), Color3.fromRGB(120, 100, 70), { decor = true, shadow = false })
			lamp.Name = "Lamp"
			local light = Instance.new("PointLight")
			light.Color = Color3.fromRGB(255, 200, 120)
			light.Range = 16
			light.Brightness = 1.5
			light.Enabled = false
			light.Parent = lamp
			CollectionService:AddTag(lamp, "NightLight")
		end
	end
end

----------------------------------------------------------------------------
-- props

local Props: { [string]: (Ctx, Instance, Vector3) -> () } = {
	cactus = function(ctx, parent, pos)
		local green = pick(ctx, ctx.palette.grass)
		local h = rand(ctx, 4, 7)
		block(parent, Vector3.new(1.4, h, 1.4), CFrame.new(pos + Vector3.new(0, h / 2, 0)), green)
		for _, side in { -1, 1 } do
			if ctx.rng:NextNumber() < 0.7 then
				local y = rand(ctx, h * 0.35, h * 0.6)
				block(parent, Vector3.new(1.8, 0.9, 0.9), CFrame.new(pos + Vector3.new(side * 1.2, y, 0)), green, { decor = true })
				block(parent, Vector3.new(0.9, 2.2, 0.9), CFrame.new(pos + Vector3.new(side * 1.9, y + 1.1, 0)), green, { decor = true })
			end
		end
	end,
	bush = function(ctx, parent, pos)
		for _ = 1, ctx.rng:NextInteger(2, 4) do
			local s = rand(ctx, 2.5, 4.5)
			block(
				parent,
				Vector3.new(s, s * 0.8, s),
				CFrame.new(pos + Vector3.new(rand(ctx, -2, 2), s * 0.3, rand(ctx, -2, 2))) * CFrame.Angles(0, rand(ctx, 0, TAU), 0),
				pick(ctx, ctx.palette.leaf),
				{ decor = true }
			)
		end
	end,
	crate = function(ctx, parent, pos)
		block(parent, Vector3.new(2.6, 2.6, 2.6), CFrame.new(pos + Vector3.new(0, 1.3, 0)) * CFrame.Angles(0, rand(ctx, 0, TAU), 0), pick(ctx, ctx.palette.plank))
	end,
	barrel = function(ctx, parent, pos)
		block(parent, Vector3.new(3, 2.4, 2.4), CFrame.new(pos + Vector3.new(0, 1.5, 0)) * CFrame.Angles(0, 0, math.pi / 2), ctx.palette.post, { shape = Enum.PartType.Cylinder })
	end,
	jar = function(ctx, parent, pos)
		local c = pick(ctx, ctx.palette.rock)
		block(parent, Vector3.new(1.8, 2.4, 1.8), CFrame.new(pos + Vector3.new(0, 1.2, 0)) * CFrame.Angles(0, math.rad(45), 0), c)
		block(parent, Vector3.new(1, 0.6, 1), CFrame.new(pos + Vector3.new(0, 2.7, 0)) * CFrame.Angles(0, math.rad(45), 0), c, { decor = true })
	end,
}

local function buildProps(ctx: Ctx)
	local f = folder(ctx.model, "Props")
	local kinds = ctx.biome.props
	for _ = 1, ctx.spec.props or 24 do
		local pos = inDisc(ctx, ctx.center, ctx.radius * 0.1, ctx.radius * 0.82, ctx.ground)
		if isFree(ctx, pos, 2) then
			Props[kinds[ctx.rng:NextInteger(1, #kinds)]](ctx, f, pos)
			occupy(ctx, pos, 2)
		end
	end
end

----------------------------------------------------------------------------
-- landmarks: one signature silhouette per island (its own, never borrowed)

local Landmarks: { [string]: (Ctx, Instance, Vector3, Vector3) -> () } = {
	-- Kesh-Ammar: the Sun Court's palace. An octagonal drum, a stepped dome and a gold spire.
	sun_palace = function(ctx, parent, pos, facing)
		local p = ctx.palette
		local gold = Color3.fromRGB(236, 186, 64)
		local wall = p.wall[1]
		local base = CFrame.lookAt(pos, pos + facing)
		block(parent, Vector3.new(44, 3, 44), base * CFrame.new(0, 1.5, 0), shade(ctx, p.rockTop))
		for i = 0, 1 do
			block(parent, Vector3.new(30, 22, 30), base * CFrame.new(0, 14, 0) * CFrame.Angles(0, i * math.pi / 4, 0), wall)
		end
		for i, s in { 26, 20, 13 } do
			for j = 0, 1 do
				block(parent, Vector3.new(s, 4, s), base * CFrame.new(0, 25 + i * 3.5, 0) * CFrame.Angles(0, j * math.pi / 4 + math.pi / 8, 0), shade(ctx, p.roof[1]))
			end
		end
		block(parent, Vector3.new(2, 12, 2), base * CFrame.new(0, 42, 0), gold)
		block(parent, Vector3.new(4, 4, 4), base * CFrame.new(0, 37, 0) * CFrame.Angles(math.rad(45), 0, math.rad(45)), gold)
		-- Gate and banners facing the town.
		block(parent, Vector3.new(8, 12, 0.6), base * CFrame.new(0, 9, -15.4), p.trim, { decor = true })
		for _, x in { -11, 11 } do
			block(parent, Vector3.new(4, 10, 0.3), base * CFrame.new(x, 15, -15.5), gold, { decor = true })
		end
		-- Four corner towers.
		for _, c in { { -18, -18 }, { 18, -18 }, { -18, 18 }, { 18, 18 } } do
			block(parent, Vector3.new(6, 28, 6), base * CFrame.new(c[1], 14, c[2]), wall)
			block(parent, Vector3.new(7.5, 1.5, 7.5), base * CFrame.new(c[1], 28.75, c[2]), gold)
		end
	end,

	-- Driftwood Cove: a timber watch-lighthouse on stilts.
	watch_light = function(ctx, parent, pos, _facing)
		local p = ctx.palette
		for _, c in { { -4, -4 }, { 4, -4 }, { -4, 4 }, { 4, 4 } } do
			block(parent, Vector3.new(1.4, 26, 1.4), CFrame.new(pos + Vector3.new(c[1], 13, c[2])), p.post)
		end
		block(parent, Vector3.new(12, 1, 12), CFrame.new(pos + Vector3.new(0, 26.5, 0)), pick(ctx, p.plank))
		block(parent, Vector3.new(7, 7, 7), CFrame.new(pos + Vector3.new(0, 30.5, 0)), pick(ctx, p.wall))
		block(parent, Vector3.new(4, 3, 4), CFrame.new(pos + Vector3.new(0, 35.5, 0)), Color3.fromRGB(255, 220, 120), { decor = true, shadow = false }).Material =
			Enum.Material.Neon
		block(parent, Vector3.new(9, 1, 9), CFrame.new(pos + Vector3.new(0, 37.5, 0)), pick(ctx, p.roof))

		-- The fortune-teller's shrine, where Destiny presets are switched (design doc, 4.1).
		local shrinePos = pos + Vector3.new(14, 0, 0)
		block(parent, Vector3.new(6, 1, 6), CFrame.new(shrinePos + Vector3.new(0, 0.5, 0)), pick(ctx, p.rock))
		local stone = block(parent, Vector3.new(2.5, 6, 1.2), CFrame.new(shrinePos + Vector3.new(0, 4, 0)), Color3.fromRGB(90, 200, 230))
		stone.Material = Enum.Material.Neon
		stone.Name = "DestinyShrine"
		CollectionService:AddTag(stone, "DestinyShrine")
	end,
}

-- Shared pieces for the other landmarks.
local function column(ctx: Ctx, parent: Instance, base: CFrame, height: number, thick: number, color: Color3, broken: boolean?)
	local h = if broken then height * ctx.rng:NextNumber(0.35, 0.8) else height
	block(parent, Vector3.new(thick + 1, 1, thick + 1), base * CFrame.new(0, 0.5, 0), color:Lerp(Color3.new(0, 0, 0), 0.1))
	block(parent, Vector3.new(thick, h, thick), base * CFrame.new(0, h / 2 + 1, 0), color)
	if not broken then
		block(parent, Vector3.new(thick + 1.2, 1, thick + 1.2), base * CFrame.new(0, h + 1.5, 0), color:Lerp(Color3.new(0, 0, 0), 0.1))
	end
end

local function cone(ctx: Ctx, parent: Instance, base: CFrame, radius: number, height: number, steps: number, colors: { Color3 })
	for i = 0, steps - 1 do
		local t = i / steps
		local s = radius * 2 * (1 - t * 0.85)
		for j = 0, 1 do
			block(parent, Vector3.new(s, height / steps + 1, s), base * CFrame.new(0, t * height + height / steps / 2, 0) * CFrame.Angles(0, j * math.pi / 4 + i * 0.2, 0), pick(ctx, colors))
		end
	end
end

local function neon(part: BasePart): BasePart
	part.Material = Enum.Material.Neon
	return part
end

Landmarks.keep = function(ctx, parent, pos, facing)
	local p = ctx.palette
	local base = CFrame.lookAt(pos, pos + facing)
	local wall = p.wall[1]
	block(parent, Vector3.new(40, 14, 40), base * CFrame.new(0, 7, 0), wall)
	for _, c in { { -20, -20 }, { 20, -20 }, { -20, 20 }, { 20, 20 } } do
		block(parent, Vector3.new(9, 22, 9), base * CFrame.new(c[1], 11, c[2]), wall:Lerp(Color3.new(0, 0, 0), 0.08))
		block(parent, Vector3.new(10, 1.5, 10), base * CFrame.new(c[1], 22.75, c[2]), pick(ctx, p.roof))
	end
	block(parent, Vector3.new(14, 34, 14), base * CFrame.new(0, 17, 0), wall)
	block(parent, Vector3.new(16, 2, 16), base * CFrame.new(0, 35, 0), pick(ctx, p.roof))
	block(parent, Vector3.new(3, 3, 3), base * CFrame.new(0, 30, -7.2), Color3.fromRGB(200, 170, 80)) -- the bell
	block(parent, Vector3.new(0.3, 6, 8), base * CFrame.new(0, 41, 0), pick(ctx, p.accent), { decor = true }) -- banner
	block(parent, Vector3.new(8, 10, 0.6), base * CFrame.new(0, 5, -20.4), p.trim, { decor = true })
end

Landmarks.haven_tavern = function(ctx, parent, pos, facing)
	local p = ctx.palette
	local base = CFrame.lookAt(pos, pos + facing)
	block(parent, Vector3.new(34, 14, 24), base * CFrame.new(0, 7, 0), pick(ctx, p.wall))
	block(parent, Vector3.new(30, 10, 20), base * CFrame.new(0, 19, 0), pick(ctx, p.wall))
	block(parent, Vector3.new(36, 6, 13.2), base * CFrame.new(0, 27, -6.4), pick(ctx, p.roof), { wedge = true })
	block(parent, Vector3.new(36, 6, 13.2), base * CFrame.new(0, 27, 6.4) * CFrame.Angles(0, math.pi, 0), pick(ctx, p.roof), { wedge = true })
	block(parent, Vector3.new(36, 0.6, 6), base * CFrame.new(0, 14.3, -15), pick(ctx, p.plank)) -- balcony
	for _, x in { -15, -5, 5, 15 } do
		block(parent, Vector3.new(0.8, 14, 0.8), base * CFrame.new(x, 7, -17.5), p.post)
	end
	block(parent, Vector3.new(6, 9, 0.6), base * CFrame.new(0, 4.5, -12.3), p.trim, { decor = true })
	block(parent, Vector3.new(10, 3, 0.4), base * CFrame.new(0, 11, -12.4), pick(ctx, p.accent), { decor = true }) -- sign
	for _, x in { -12, 12 } do
		block(parent, Vector3.new(0.6, 18, 0.6), base * CFrame.new(x, 33, 0), p.post)
		block(parent, Vector3.new(0.2, 4, 6), base * CFrame.new(x, 39, 3), pick(ctx, p.accent), { decor = true })
	end
end

Landmarks.jungle_shrine = function(ctx, parent, pos, facing)
	local p = ctx.palette
	local base = CFrame.lookAt(pos, pos + facing)
	for i, s in { 34, 26, 18 } do
		block(parent, Vector3.new(s, 6, s), base * CFrame.new(0, (i - 1) * 6 + 3, 0), pick(ctx, p.rock))
	end
	block(parent, Vector3.new(10, 8, 10), base * CFrame.new(0, 22, 0), pick(ctx, p.rock))
	block(parent, Vector3.new(4, 5, 0.6), base * CFrame.new(0, 20.5, -5.2), p.trim, { decor = true })
	-- The waterfall down the back face.
	neon(block(parent, Vector3.new(6, 24, 0.6), base * CFrame.new(0, 12, 17.4), Color3.fromRGB(150, 220, 255), { decor = true, transparency = 0.3 }))
	block(parent, Vector3.new(14, 0.6, 8), base * CFrame.new(0, 0.4, 22), Color3.fromRGB(110, 200, 230), { decor = true })
end

Landmarks.coral_spire = function(ctx, parent, pos, _facing)
	local p = ctx.palette
	for i = 0, 5 do
		local s = 14 - i * 2
		block(parent, Vector3.new(s, 7, s), CFrame.new(pos + Vector3.new(0, i * 6.5 + 3.5, 0)) * CFrame.Angles(math.rad(8), i * 0.5, math.rad(-6)), pick(ctx, p.rock))
	end
	for i = 1, 6 do
		local a = i * math.pi / 3
		local lamp = Vector3.new(math.cos(a) * 9, 6 + i * 4, math.sin(a) * 9)
		neon(block(parent, Vector3.new(1.4, 1.4, 1.4), CFrame.new(pos + lamp), Color3.fromRGB(255, 214, 120), { decor = true, shadow = false }))
	end
	neon(block(parent, Vector3.new(4, 4, 4), CFrame.new(pos + Vector3.new(0, 42, 0)), Color3.fromRGB(120, 240, 230), { decor = true, shadow = false }))
end

Landmarks.seven_wells = function(ctx, parent, pos, _facing)
	local p = ctx.palette
	block(parent, Vector3.new(30, 0.6, 30), CFrame.new(pos + Vector3.new(0, 0.2, 0)) * CFrame.Angles(0, math.rad(45), 0), Color3.fromRGB(90, 200, 220), { collide = false })
	for i = 1, 7 do
		local a = i * math.pi * 2 / 7
		local at = pos + Vector3.new(math.cos(a) * 22, 0, math.sin(a) * 22)
		block(parent, Vector3.new(6, 3, 6), CFrame.new(at + Vector3.new(0, 1.5, 0)) * CFrame.Angles(0, a, 0), pick(ctx, p.rock))
		block(parent, Vector3.new(4, 0.4, 4), CFrame.new(at + Vector3.new(0, 3.1, 0)) * CFrame.Angles(0, a, 0), Color3.fromRGB(70, 170, 210), { decor = true })
		block(parent, Vector3.new(0.5, 7, 0.5), CFrame.new(at + Vector3.new(2.5, 5, 0)), p.post)
		block(parent, Vector3.new(6, 0.5, 0.5), CFrame.new(at + Vector3.new(0, 8.5, 0)) * CFrame.Angles(0, a, 0), p.post)
	end
end

Landmarks.volcano = function(ctx, parent, pos, _facing)
	cone(ctx, parent, CFrame.new(pos), 40, 70, 7, ctx.palette.rock)
	neon(block(parent, Vector3.new(12, 2, 12), CFrame.new(pos + Vector3.new(0, 70, 0)), Color3.fromRGB(255, 110, 40), { decor = true }))
	for i = 1, 3 do
		local a = i * 2.1
		neon(block(parent, Vector3.new(2, 40, 1), CFrame.new(pos + Vector3.new(math.cos(a) * 18, 40, math.sin(a) * 18)) * CFrame.Angles(math.rad(25) * math.cos(a), a, math.rad(25) * math.sin(a)), Color3.fromRGB(255, 90, 30), { decor = true }))
	end
end

Landmarks.foundry = function(ctx, parent, pos, facing)
	local p = ctx.palette
	local base = CFrame.lookAt(pos, pos + facing)
	block(parent, Vector3.new(44, 16, 26), base * CFrame.new(0, 8, 0), pick(ctx, p.wall))
	block(parent, Vector3.new(46, 1.5, 28), base * CFrame.new(0, 16.75, 0), pick(ctx, p.roof))
	for i, x in { -14, 0, 14 } do
		local h = 30 + i * 4
		block(parent, Vector3.new(5, h, 5), base * CFrame.new(x, 17 + h / 2, 6), pick(ctx, p.wall))
		block(parent, Vector3.new(6, 1.5, 6), base * CFrame.new(x, 17 + h, 6), pick(ctx, p.accent))
	end
	-- A big brass gear on the front.
	block(parent, Vector3.new(1, 12, 12), base * CFrame.new(0, 9, -13.6) * CFrame.Angles(0, math.pi / 2, 0), Color3.fromRGB(200, 160, 60), { shape = Enum.PartType.Cylinder, decor = true })
end

Landmarks.beached_wreck = function(ctx, parent, pos, facing)
	local p = ctx.palette
	local base = CFrame.lookAt(pos, pos + facing) * CFrame.Angles(0, 0, math.rad(22))
	block(parent, Vector3.new(18, 10, 60), base * CFrame.new(0, 5, 0), pick(ctx, p.wall))
	block(parent, Vector3.new(18, 10, 10), base * CFrame.new(0, 5, -35), pick(ctx, p.wall), { wedge = true })
	block(parent, Vector3.new(19, 1, 61), base * CFrame.new(0, 10.5, 0), pick(ctx, p.plank))
	block(parent, Vector3.new(1.5, 40, 1.5), base * CFrame.new(0, 30, -6) * CFrame.Angles(math.rad(-10), 0, 0), p.post)
	block(parent, Vector3.new(14, 10, 0.3), base * CFrame.new(-3, 38, -7) * CFrame.Angles(0, 0, math.rad(12)), Color3.fromRGB(200, 190, 170), { decor = true, transparency = 0.2 })
	neon(block(parent, Vector3.new(1.5, 1.5, 1.5), base * CFrame.new(5, 12, 22), Color3.fromRGB(150, 230, 200), { decor = true, shadow = false }))
end

Landmarks.cloud_temple = function(ctx, parent, pos, facing)
	local p = ctx.palette
	local base = CFrame.lookAt(pos, pos + facing)
	block(parent, Vector3.new(40, 2, 30), base * CFrame.new(0, 1, 0), pick(ctx, p.rock))
	for _, x in { -16, -8, 0, 8, 16 } do
		for _, z in { -12, 12 } do
			column(ctx, parent, base * CFrame.new(x, 2, z), 18, 2.5, pick(ctx, p.wall))
		end
	end
	block(parent, Vector3.new(42, 2, 32), base * CFrame.new(0, 23, 0), pick(ctx, p.wall))
	block(parent, Vector3.new(42, 7, 16.4), base * CFrame.new(0, 27.5, -8.2), pick(ctx, p.roof), { wedge = true })
	block(parent, Vector3.new(42, 7, 16.4), base * CFrame.new(0, 27.5, 8.2) * CFrame.Angles(0, math.pi, 0), pick(ctx, p.roof), { wedge = true })
end

Landmarks.glyph_ruins = function(ctx, parent, pos, _facing)
	local p = ctx.palette
	for i = 1, 10 do
		local a = i * math.pi / 5
		column(ctx, parent, CFrame.new(pos + Vector3.new(math.cos(a) * 20, 0, math.sin(a) * 20)), 16, 3, pick(ctx, p.wall), ctx.rng:NextNumber() < 0.5)
	end
	block(parent, Vector3.new(10, 14, 2), CFrame.new(pos + Vector3.new(0, 7, 0)), pick(ctx, p.rock))
	for i = 1, 5 do
		neon(block(parent, Vector3.new(1.2, 0.3, 1.2), CFrame.new(pos + Vector3.new(-3 + i * 1.2, 4 + i * 1.6, -1.1)) * CFrame.Angles(0, 0, math.rad(45)), Color3.fromRGB(240, 210, 130), { decor = true, shadow = false }))
	end
end

Landmarks.ice_spire = function(ctx, parent, pos, _facing)
	for i = 1, 7 do
		local a = i * 0.9
		local h = ctx.rng:NextNumber(20, 55)
		local at = pos + Vector3.new(math.cos(a) * (i % 3) * 6, h / 2, math.sin(a) * (i % 3) * 6)
		local shard = block(parent, Vector3.new(6, h, 6), CFrame.new(at) * CFrame.Angles(math.rad(ctx.rng:NextNumber(-12, 12)), a, math.rad(ctx.rng:NextNumber(-12, 12))), pick(ctx, ctx.palette.rock))
		shard.Material = Enum.Material.Glass
		shard.Transparency = 0.2
	end
end

Landmarks.throne = function(ctx, parent, pos, facing)
	local p = ctx.palette
	local base = CFrame.lookAt(pos, pos + facing)
	block(parent, Vector3.new(36, 3, 36), base * CFrame.new(0, 1.5, 0), pick(ctx, p.rock))
	block(parent, Vector3.new(18, 8, 14), base * CFrame.new(0, 7, 4), pick(ctx, p.wall))
	block(parent, Vector3.new(18, 26, 4), base * CFrame.new(0, 16, 11), pick(ctx, p.wall))
	for _, x in { -10, 10 } do
		block(parent, Vector3.new(3, 8, 14), base * CFrame.new(x, 13, 4), pick(ctx, p.wall))
	end
	neon(block(parent, Vector3.new(6, 6, 1), base * CFrame.new(0, 27, 10.6), Color3.fromRGB(90, 230, 220), { decor = true, shadow = false }))
	for i = 1, 6 do
		local a = i * math.pi / 3
		column(ctx, parent, base * CFrame.new(math.cos(a) * 24, 0, math.sin(a) * 24), 20, 3, pick(ctx, p.wall), true)
	end
end

Landmarks.moon_arch = function(ctx, parent, pos, facing)
	local p = ctx.palette
	local base = CFrame.lookAt(pos, pos + facing)
	for _, x in { -14, 14 } do
		block(parent, Vector3.new(5, 30, 5), base * CFrame.new(x, 15, 0), pick(ctx, p.wall))
	end
	block(parent, Vector3.new(34, 5, 5), base * CFrame.new(0, 32.5, 0), pick(ctx, p.wall))
	neon(block(parent, Vector3.new(1, 18, 18), base * CFrame.new(0, 16, 0) * CFrame.Angles(0, math.pi / 2, 0), Color3.fromRGB(200, 180, 255), { shape = Enum.PartType.Cylinder, decor = true, transparency = 0.4 }))
end

Landmarks.storm_eye = function(ctx, parent, pos, _facing)
	cone(ctx, parent, CFrame.new(pos), 16, 40, 5, ctx.palette.rock)
	neon(block(parent, Vector3.new(400, 6, 6), CFrame.new(pos + Vector3.new(0, 240, 0)) * CFrame.Angles(0, 0, math.pi / 2), Color3.fromRGB(150, 230, 255), { shape = Enum.PartType.Cylinder, decor = true, transparency = 0.5, shadow = false }))
	for i = 1, 8 do
		local a = i * math.pi / 4
		neon(block(parent, Vector3.new(3, 3, 3), CFrame.new(pos + Vector3.new(math.cos(a) * 26, 50 + (i % 3) * 10, math.sin(a) * 26)), Color3.fromRGB(255, 220, 120), { decor = true, shadow = false }))
	end
end

----------------------------------------------------------------------------
-- fruit spawn nodes (design doc, section 4.2): invisible tagged parts

local function fruitNode(ctx: Ctx, parent: Instance, zone: string, pos: Vector3)
	local node = block(parent, Vector3.new(2, 2, 2), CFrame.new(pos + Vector3.new(0, 1.5, 0)), Color3.new(1, 1, 1), {
		decor = true,
		transparency = 1,
		shadow = false,
	})
	zone = ctx.spec.fruitZone or zone
	node.Name = `FruitNode_{zone}`
	node:SetAttribute("Weight", 1)
	node:SetAttribute("Island", ctx.spec.name)
	CollectionService:AddTag(node, `FruitNode_{zone}`)
end

local function findSpot(ctx: Ctx, origin: Vector3, rMin: number, rMax: number): Vector3?
	for _ = 1, 30 do
		local pos = inDisc(ctx, origin, rMin, rMax, ctx.ground)
		if isFree(ctx, pos, 3) then
			return pos
		end
	end
	return nil
end

local function buildFruitNodes(ctx: Ctx, townCenter: Vector3, landmarkPos: Vector3?, dockEnd: Vector3)
	local f = folder(ctx.model, "FruitNodes")
	for _ = 1, 3 do
		local pos = findSpot(ctx, townCenter, 0, ctx.radius * 0.38)
		if pos then
			fruitNode(ctx, f, "Village", pos)
		end
	end
	for _ = 1, 3 do
		local pos = findSpot(ctx, ctx.center, ctx.radius * 0.45, ctx.radius * 0.8)
		if pos then
			fruitNode(ctx, f, "Forest", pos)
		end
	end
	if ctx.mesaTop then
		fruitNode(ctx, f, "Peak", ctx.mesaTop)
	end
	if landmarkPos then
		fruitNode(ctx, f, "Temple", landmarkPos + Vector3.new(0, 3, 0))
	end
	-- The far end of the pier stands in for a wreck until wrecks are built.
	fruitNode(ctx, f, "Wreck", Vector3.new(dockEnd.X, ctx.water + 2.5, dockEnd.Z))
end

----------------------------------------------------------------------------
-- gameplay markers: enemy camps, the boss arena, a Relic Shrine and the respawn point

local function marker(parent: Instance, name: string, pos: Vector3, tag: string): BasePart
	local p = block(parent, Vector3.new(2, 1, 2), CFrame.new(pos + Vector3.new(0, 0.5, 0)), Color3.new(1, 1, 1), {
		decor = true,
		transparency = 1,
		shadow = false,
	})
	p.Name = name
	CollectionService:AddTag(p, tag)
	return p
end

local function buildGameplay(ctx: Ctx, townCenter: Vector3)
	local f = folder(ctx.model, "Gameplay")
	local spec = ctx.spec

	-- Respawn point in town (RespawnService points players here once they've visited).
	local spawnPos = findSpot(ctx, townCenter, 0, ctx.radius * 0.2) or townCenter
	local spawn = Instance.new("SpawnLocation")
	if spec.noSpawn then
		spawn.Enabled = false
	end
	spawn.Name = "Spawn"
	spawn.Anchored = true
	spawn.Neutral = true
	spawn.Enabled = true
	spawn.Duration = 0
	spawn.Size = Vector3.new(6, 1, 6)
	spawn.Material = IslandStyle.Material
	spawn.Color = ctx.palette.path
	spawn.CFrame = CFrame.new(spawnPos + Vector3.new(0, 0.5, 0))
	spawn.Parent = f
	occupy(ctx, spawnPos, 5)

	-- A Relic Shrine for mastery respecs: a small glowing crystal on a plinth.
	local shrinePos = findSpot(ctx, townCenter, ctx.radius * 0.15, ctx.radius * 0.35)
	if shrinePos then
		block(f, Vector3.new(5, 1, 5), CFrame.new(shrinePos + Vector3.new(0, 0.5, 0)), pick(ctx, ctx.palette.rock))
		local crystal = block(f, Vector3.new(1.6, 4, 1.6), CFrame.new(shrinePos + Vector3.new(0, 3, 0)) * CFrame.Angles(0, math.rad(45), 0), Color3.fromRGB(240, 210, 130))
		crystal.Material = Enum.Material.Neon
		crystal.Name = "RelicShrine"
		CollectionService:AddTag(crystal, "RelicShrine")
		occupy(ctx, shrinePos, 4)
	end

	-- Enemy camps around the island's outer ring, away from the town.
	for _, enemyId in spec.enemies or {} do
		for _ = 1, 2 do
			local pos = findSpot(ctx, ctx.center, ctx.radius * 0.5, ctx.radius * 0.8)
			if pos then
				local camp = marker(f, "EnemySpawn", pos, "EnemySpawn")
				camp:SetAttribute("EnemyId", enemyId)
				camp:SetAttribute("Count", spec.campSize or 3)
				occupy(ctx, pos, 8)
			end
		end
	end

	local info = spec :: any

	-- Quest givers stand around town; index 1 is the island's key NPC, by the landmark.
	for i = 1, info.npcs or 6 do
		local pos = if i == 1 then findSpot(ctx, townCenter:Lerp(polar(ctx, ctx.radius * 0.42, ctx.dockAngle + math.pi, ctx.ground), 0.6), 0, 12)
			else findSpot(ctx, townCenter, 6, ctx.radius * 0.4)
		if pos then
			local npc = marker(f, "NpcSpot", pos, "NpcSpot")
			npc:SetAttribute("Index", i)
			npc:SetAttribute("Island", spec.name)
			occupy(ctx, pos, 3)
		end
	end

	-- Two hidden spots, tucked against the rocks at the rim.
	for i, name in info.hidden or {} do
		local pos = findSpot(ctx, ctx.center, ctx.radius * 0.7, ctx.radius * 0.9)
		if pos then
			local spot = marker(f, "HiddenSpot", pos, "HiddenSpot")
			spot.Size = Vector3.new(10, 8, 10)
			spot:SetAttribute("SpotName", name)
			spot:SetAttribute("Island", spec.name)
			spot:SetAttribute("Index", i)
		end
	end

	-- Common gathering nodes on every island: ore, herbs, timber and palm fibre.
	if not spec.noSpawn then
		local commons = {
			{ material = "ore", item = "iron_ore", name = "Iron ore", size = Vector3.new(3, 2.4, 3), color = Color3.fromRGB(110, 100, 96) },
			{ material = "herb", item = "sea_herb", name = "Sea herb", size = Vector3.new(2.4, 1.6, 2.4), color = Color3.fromRGB(90, 190, 120) },
			{ material = "timber", item = "timber", name = "Timber", size = Vector3.new(5, 1.4, 1.4), color = Color3.fromRGB(120, 86, 58) },
			{ material = "fibre", item = "palm_fibre", name = "Palm fibre", size = Vector3.new(2, 2, 2), color = Color3.fromRGB(190, 170, 110) },
		}
		for _, common in commons do
			for _ = 1, 3 do
				local pos = findSpot(ctx, ctx.center, ctx.radius * 0.25, ctx.radius * 0.85)
				if pos then
					local node = block(f, common.size, CFrame.new(pos + Vector3.new(0, common.size.Y / 2, 0)) * CFrame.Angles(0, ctx.rng:NextNumber(0, TAU), 0), common.color)
					node.Name = "GatherNode"
					node:SetAttribute("Resource", common.item)
					node:SetAttribute("ResourceName", common.name)
					node:SetAttribute("Material", common.material)
					CollectionService:AddTag(node, "GatherNode")
					occupy(ctx, pos, 3)
				end
			end
		end
	end

	-- Gathering nodes for the island's unique resource: glowing crystal clusters.
	if info.resource then
		for _ = 1, 5 do
			local pos = findSpot(ctx, ctx.center, ctx.radius * 0.3, ctx.radius * 0.85)
			if pos then
				local node = block(f, Vector3.new(2.2, 3.4, 2.2), CFrame.new(pos + Vector3.new(0, 1.7, 0)) * CFrame.Angles(0, ctx.rng:NextNumber(0, TAU), math.rad(10)), pick(ctx, ctx.palette.accent))
				node.Material = Enum.Material.Glass
				node.Name = "GatherNode"
				node:SetAttribute("Resource", info.resource.id)
				node:SetAttribute("ResourceName", info.resource.name)
				CollectionService:AddTag(node, "GatherNode")
				occupy(ctx, pos, 3)
			end
		end
	end

	-- Crew Board in town: contracts, deliveries and war declarations.
	local boardPos = findSpot(ctx, townCenter, 4, ctx.radius * 0.25)
	if boardPos and not spec.noSpawn then
		local board = block(f, Vector3.new(6, 5, 0.6), CFrame.new(boardPos + Vector3.new(0, 3.5, 0)), pick(ctx, ctx.palette.plank))
		block(f, Vector3.new(0.6, 6, 0.6), CFrame.new(boardPos + Vector3.new(-2.6, 3, 0)), ctx.palette.post)
		block(f, Vector3.new(0.6, 6, 0.6), CFrame.new(boardPos + Vector3.new(2.6, 3, 0)), ctx.palette.post)
		board.Name = "CrewBoard"
		CollectionService:AddTag(board, "CrewBoard")
		occupy(ctx, boardPos, 4)
	end

	-- Beacon Towers (section 6): crews claim them by holding the zone around them.
	for n = 1, info.towers or 0 do
		local pos = findSpot(ctx, ctx.center, ctx.radius * 0.5, ctx.radius * 0.75)
		if pos then
			local tower = Instance.new("Model")
			tower.Name = "BeaconTower"
			local stone = pick(ctx, ctx.palette.rock)
			block(tower, Vector3.new(10, 2, 10), CFrame.new(pos + Vector3.new(0, 1, 0)), stone)
			block(tower, Vector3.new(5, 22, 5), CFrame.new(pos + Vector3.new(0, 13, 0)), stone)
			block(tower, Vector3.new(8, 1.5, 8), CFrame.new(pos + Vector3.new(0, 24.5, 0)), pick(ctx, ctx.palette.roof))
			local beacon = block(tower, Vector3.new(2.5, 2.5, 2.5), CFrame.new(pos + Vector3.new(0, 27, 0)), Color3.fromRGB(240, 240, 240))
			beacon.Material = Enum.Material.Neon
			beacon.Name = "Beacon"
			local flag = block(tower, Vector3.new(0.2, 3, 5), CFrame.new(pos + Vector3.new(0, 31, 2.5)), Color3.fromRGB(200, 200, 200), { decor = true })
			flag.Name = "Flag"
			block(tower, Vector3.new(0.4, 8, 0.4), CFrame.new(pos + Vector3.new(0, 29, 0)), ctx.palette.post)
			local zone = block(tower, Vector3.new(0.4, 50, 50), CFrame.new(pos + Vector3.new(0, 0.3, 0)) * CFrame.Angles(0, 0, math.pi / 2), Color3.fromRGB(240, 240, 240), {
				shape = Enum.PartType.Cylinder,
				decor = true,
				transparency = 0.85,
				shadow = false,
			})
			zone.Name = "Zone"
			tower:SetAttribute("TowerId", `{spec.name}:{n}`)
			tower:SetAttribute("Island", spec.name)
			tower.PrimaryPart = beacon
			tower.Parent = f
			CollectionService:AddTag(tower, "BeaconTower")
			occupy(ctx, pos, 12)
		end
	end

	-- The boss waits at the foot of the mesa, or on the far side from the dock.
	if spec.boss then
		local arena = if ctx.mesaTop
			then Vector3.new(ctx.mesaTop.X, ctx.ground, ctx.mesaTop.Z):Lerp(ctx.center, 0.35)
			else polar(ctx, ctx.radius * 0.6, ctx.dockAngle + math.pi, ctx.ground)
		local camp = marker(f, "BossSpawn", arena, "EnemySpawn")
		camp:SetAttribute("EnemyId", spec.boss)
		camp:SetAttribute("Count", 1)
	end
end

----------------------------------------------------------------------------
-- decor: the lived-in layer (trees, shore life, market stalls, camps, biome features).
-- All of it is decoration: no collisions, touches or queries, and small bits cast no shadow,
-- so it costs little and never gets in the way of combat, paths or gameplay markers.

local DECOR: PartOpts = { decor = true }
local TINY: PartOpts = { decor = true, shadow = false }

-- Height of the island's surface at (x, z) from the ground layers, or nil over open water.
local function surfaceY(ctx: Ctx, x: number, z: number): number?
	local ground = ctx.model:FindFirstChild("Ground")
	if not ground then
		return nil
	end
	local best: number? = nil
	for _, part in ground:GetChildren() do
		if part:IsA("BasePart") and part.Name ~= "Foam" then
			local local_ = part.CFrame:PointToObjectSpace(Vector3.new(x, part.Position.Y, z))
			if math.abs(local_.X) <= part.Size.X / 2 and math.abs(local_.Z) <= part.Size.Z / 2 then
				local top = part.Position.Y + part.Size.Y / 2
				if not best or top > best then
					best = top
				end
			end
		end
	end
	if best and best < ctx.water then
		return nil -- the shallows ring, under water
	end
	return best
end

-- A free spot on the plateau (or on the beach when beach is true).
local function decorSpot(ctx: Ctx, origin: Vector3, rMin: number, rMax: number, r: number, beach: boolean?): Vector3?
	for _ = 1, 24 do
		local pos = inDisc(ctx, origin, rMin, rMax, ctx.ground)
		local y = surfaceY(ctx, pos.X, pos.Z)
		if y and isFree(ctx, pos, r) then
			local onBeach = y < ctx.ground - 1
			if (beach == true) == onBeach then
				return Vector3.new(pos.X, y, pos.Z)
			end
		end
	end
	return nil
end

local function broadleaf(ctx: Ctx, parent: Instance, pos: Vector3)
	local p = ctx.palette
	local model = Instance.new("Model")
	model.Name = "Tree"
	local h = rand(ctx, 9, 14)
	local lean = CFrame.Angles(math.rad(rand(ctx, -6, 6)), rand(ctx, 0, TAU), math.rad(rand(ctx, -6, 6)))
	local base = CFrame.new(pos) * lean
	block(model, Vector3.new(1.8, h, 1.8), base * CFrame.new(0, h / 2, 0), pick(ctx, p.trunk), { collide = true })
	block(model, Vector3.new(2.6, 1.2, 2.6), base * CFrame.new(0, 0.4, 0) * CFrame.Angles(0, math.rad(45), 0), pick(ctx, p.trunk), DECOR) -- root flare
	-- One branch, then a canopy of tumbled blocks in two leaf tones.
	block(model, Vector3.new(0.9, 4, 0.9), base * CFrame.new(0, h * 0.6, 0) * CFrame.Angles(0, 0, math.rad(50)) * CFrame.new(0, 2, 0), pick(ctx, p.trunk), DECOR)
	local top = base * CFrame.new(0, h, 0)
	for i = 1, ctx.rng:NextInteger(5, 7) do
		local s = rand(ctx, 4.5, 7.5)
		local off = if i == 1 then Vector3.new(0, 1.5, 0) else Vector3.new(rand(ctx, -3.5, 3.5), rand(ctx, -1, 2.5), rand(ctx, -3.5, 3.5))
		block(model, Vector3.new(s, s * 0.8, s), top * CFrame.new(off) * CFrame.Angles(rand(ctx, -0.4, 0.4), rand(ctx, 0, TAU), rand(ctx, -0.4, 0.4)), pick(ctx, p.leaf), DECOR)
	end
	model.Parent = parent
end

local function pine(ctx: Ctx, parent: Instance, pos: Vector3, snowy: boolean)
	local model = Instance.new("Model")
	model.Name = "Pine"
	local h = rand(ctx, 12, 18)
	local greens = { Color3.fromRGB(46, 104, 72), Color3.fromRGB(38, 92, 64), Color3.fromRGB(56, 116, 80) }
	local base = CFrame.new(pos + Vector3.new(0, h * 0.25, 0)) * CFrame.Angles(0, rand(ctx, 0, TAU), 0)
	cone(ctx, model, base, rand(ctx, 3.5, 4.5), h * 0.8, 4, greens)
	for _, d in model:GetChildren() do
		if d:IsA("BasePart") then -- the boughs are decoration; only the trunk is solid
			d.CanCollide = false
			d.CanQuery = false
		end
	end
	block(model, Vector3.new(1.4, h * 0.35, 1.4), CFrame.new(pos + Vector3.new(0, h * 0.17, 0)), pick(ctx, ctx.palette.trunk), { collide = true })
	if snowy then
		for i = 0, 3 do
			local t = i / 4
			local s = rand(ctx, 3.5, 4.5) * 2 * (1 - t * 0.85) * 0.7
			block(model, Vector3.new(s, 0.5, s), base * CFrame.new(0, t * h * 0.8 + h * 0.2, 0) * CFrame.Angles(0, i * 0.5, 0), Color3.fromRGB(248, 250, 255), TINY)
		end
	end
	model.Parent = parent
end

local function deadTree(ctx: Ctx, parent: Instance, pos: Vector3)
	local model = Instance.new("Model")
	model.Name = "DeadTree"
	local bark = Color3.fromRGB(92, 80, 72):Lerp(Color3.new(0, 0, 0), rand(ctx, 0, 0.3))
	local h = rand(ctx, 7, 12)
	local base = CFrame.new(pos) * CFrame.Angles(math.rad(rand(ctx, -8, 8)), rand(ctx, 0, TAU), math.rad(rand(ctx, -8, 8)))
	block(model, Vector3.new(1.3, h, 1.3), base * CFrame.new(0, h / 2, 0), bark, { collide = true })
	for i = 1, ctx.rng:NextInteger(3, 5) do
		local y = h * rand(ctx, 0.45, 0.95)
		local len = rand(ctx, 2.5, 5)
		local side = if i % 2 == 0 then 1 else -1
		block(model, Vector3.new(0.5, len, 0.5), base * CFrame.new(0, y, 0) * CFrame.Angles(rand(ctx, -0.5, 0.5), i * 1.7, side * math.rad(rand(ctx, 35, 65))) * CFrame.new(0, len / 2, 0), bark, TINY)
	end
	model.Parent = parent
end

local function campfire(ctx: Ctx, parent: Instance, pos: Vector3)
	local model = Instance.new("Model")
	model.Name = "Campfire"
	for i = 0, 6 do
		local a = i / 7 * TAU
		block(model, Vector3.new(1.1, 0.7, 1.1), CFrame.new(pos + Vector3.new(math.cos(a) * 2, 0.3, math.sin(a) * 2)) * CFrame.Angles(0, a, 0), pick(ctx, ctx.palette.rock), TINY)
	end
	for i = 0, 2 do
		block(model, Vector3.new(0.6, 0.6, 3), CFrame.new(pos + Vector3.new(0, 0.5, 0)) * CFrame.Angles(0, i * TAU / 3, math.rad(12)), Color3.fromRGB(90, 60, 40), TINY)
	end
	local coals = block(model, Vector3.new(1.4, 0.3, 1.4), CFrame.new(pos + Vector3.new(0, 0.35, 0)), Color3.fromRGB(255, 120, 40), TINY)
	coals.Material = Enum.Material.Neon
	coals.Name = "Coals"
	local fire = Instance.new("ParticleEmitter")
	fire.Texture = "rbxasset://textures/particles/fire_main.dds"
	fire.Rate = 18
	fire.Lifetime = NumberRange.new(0.6, 1.1)
	fire.Speed = NumberRange.new(3, 5)
	fire.SpreadAngle = Vector2.new(12, 12)
	fire.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.6), NumberSequenceKeypoint.new(1, 0.2) })
	fire.Color = ColorSequence.new(Color3.fromRGB(255, 200, 90), Color3.fromRGB(255, 80, 30))
	fire.LightEmission = 1
	fire.Transparency = NumberSequence.new(0.1, 1)
	fire.EmissionDirection = Enum.NormalId.Top
	fire.Parent = coals
	local smoke = Instance.new("ParticleEmitter")
	smoke.Texture = "rbxasset://textures/particles/smoke_main.dds"
	smoke.Rate = 2
	smoke.Lifetime = NumberRange.new(3, 5)
	smoke.Speed = NumberRange.new(3, 5)
	smoke.Size = NumberSequence.new(1, 4)
	smoke.Color = ColorSequence.new(Color3.fromRGB(120, 120, 120))
	smoke.Transparency = NumberSequence.new(0.6, 1)
	smoke.EmissionDirection = Enum.NormalId.Top
	smoke.Parent = coals
	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(255, 160, 80)
	light.Range = 18
	light.Brightness = 1.6
	light.Shadows = false
	light.Parent = coals
	CollectionService:AddTag(coals, "Campfire") -- clients make the light flicker
	model.Parent = parent
end

local function tent(ctx: Ctx, parent: Instance, pos: Vector3, facing: Vector3)
	local model = Instance.new("Model")
	model.Name = "Tent"
	local cloth = pick(ctx, ctx.palette.accent):Lerp(Color3.fromRGB(90, 80, 70), 0.45)
	local base = CFrame.lookAt(pos, pos + facing)
	local w, d, h = 6, 7, 4.5
	-- Two wedges back to back make an A-frame.
	block(model, Vector3.new(d, h, w / 2), base * CFrame.new(0, h / 2, -w / 4) * CFrame.Angles(0, math.pi / 2, 0), cloth, { wedge = true, decor = true })
	block(model, Vector3.new(d, h, w / 2), base * CFrame.new(0, h / 2, w / 4) * CFrame.Angles(0, -math.pi / 2, 0), cloth:Lerp(Color3.new(0, 0, 0), 0.1), { wedge = true, decor = true })
	block(model, Vector3.new(0.3, h + 0.6, 0.3), base * CFrame.new(-d / 2, h / 2, 0), ctx.palette.post, TINY)
	block(model, Vector3.new(0.3, h + 0.6, 0.3), base * CFrame.new(d / 2, h / 2, 0), ctx.palette.post, TINY)
	block(model, Vector3.new(0.1, h * 0.8, 1.6), base * CFrame.new(-d / 2 - 0.05, h * 0.4, 0), Color3.fromRGB(40, 32, 30), TINY) -- dark doorway
	model.Parent = parent
end

local function weaponRack(ctx: Ctx, parent: Instance, pos: Vector3, facing: Vector3)
	local base = CFrame.lookAt(pos, pos + facing)
	for _, x in { -1.6, 1.6 } do
		block(parent, Vector3.new(0.4, 3.2, 0.4), base * CFrame.new(x, 1.6, 0), ctx.palette.post, TINY)
	end
	block(parent, Vector3.new(3.8, 0.3, 0.3), base * CFrame.new(0, 2.8, 0), ctx.palette.post, TINY)
	for i = -1, 1 do
		local blade = block(parent, Vector3.new(0.15, 2.6, 0.4), base * CFrame.new(i * 0.9, 1.6, -0.25) * CFrame.Angles(math.rad(-12), 0, 0), Color3.fromRGB(200, 205, 215), TINY)
		blade.Material = Enum.Material.Metal
	end
end

local function stall(ctx: Ctx, parent: Instance, pos: Vector3, facing: Vector3)
	local model = Instance.new("Model")
	model.Name = "MarketStall"
	local p = ctx.palette
	local base = CFrame.lookAt(pos, pos + facing)
	block(model, Vector3.new(7, 2.6, 2.6), base * CFrame.new(0, 1.3, -1.2), pick(ctx, p.plank), { collide = true })
	for _, c in { { -3.3, -2.4 }, { 3.3, -2.4 }, { -3.3, 2.2 }, { 3.3, 2.2 } } do
		block(model, Vector3.new(0.45, 6.5, 0.45), base * CFrame.new(c[1], 3.25, c[2]), p.post, TINY)
	end
	-- A striped awning: alternate the island's accent with white.
	local accent = pick(ctx, p.accent)
	for i = 0, 4 do
		local color = if i % 2 == 0 then accent else Color3.fromRGB(245, 240, 228)
		block(model, Vector3.new(1.5, 0.25, 5.8), base * CFrame.new(-3 + i * 1.5, 6.6, 0) * CFrame.Angles(math.rad(-12), 0, 0), color, DECOR)
	end
	-- Goods on the counter.
	local goods = { Color3.fromRGB(230, 80, 60), Color3.fromRGB(250, 190, 60), Color3.fromRGB(120, 190, 80), Color3.fromRGB(240, 150, 60), Color3.fromRGB(150, 90, 160) }
	for i = 1, 6 do
		block(model, Vector3.new(0.7, 0.7, 0.7), base * CFrame.new(-2.8 + i * 0.85, 2.95, -1.2 + rand(ctx, -0.6, 0.6)) * CFrame.Angles(rand(ctx, 0, 1), rand(ctx, 0, TAU), 0), goods[ctx.rng:NextInteger(1, #goods)], TINY)
	end
	block(model, Vector3.new(2.2, 1.6, 2.2), base * CFrame.new(4.6, 0.8, -0.5) * CFrame.Angles(0, 0.3, 0), pick(ctx, p.plank), DECOR) -- crate beside
	model.Parent = parent
end

local function bench(ctx: Ctx, parent: Instance, pos: Vector3, facing: Vector3)
	local base = CFrame.lookAt(pos, pos + facing)
	block(parent, Vector3.new(5, 0.4, 1.4), base * CFrame.new(0, 1.5, 0), pick(ctx, ctx.palette.plank), DECOR)
	block(parent, Vector3.new(5, 1.2, 0.3), base * CFrame.new(0, 2.4, 0.6), pick(ctx, ctx.palette.plank), DECOR)
	for _, x in { -2, 2 } do
		block(parent, Vector3.new(0.4, 1.4, 1.2), base * CFrame.new(x, 0.7, 0), ctx.palette.post, TINY)
	end
end

local function well(ctx: Ctx, parent: Instance, pos: Vector3)
	local model = Instance.new("Model")
	model.Name = "Well"
	local stone = ctx.palette.rock
	for i = 0, 7 do
		local a = i / 8 * TAU
		block(model, Vector3.new(2.2, 2.6, 1), CFrame.new(pos + Vector3.new(math.cos(a) * 2.6, 1.3, math.sin(a) * 2.6)) * CFrame.Angles(0, -a + math.pi / 2, 0), pick(ctx, stone), { collide = true })
	end
	local water = block(model, Vector3.new(4.4, 0.2, 4.4), CFrame.new(pos + Vector3.new(0, 1.8, 0)), ctx.palette.shallows, TINY)
	water.Material = Enum.Material.Glass
	water.Transparency = 0.2
	for _, x in { -2.8, 2.8 } do
		block(model, Vector3.new(0.5, 6, 0.5), CFrame.new(pos + Vector3.new(x, 3, 0)), ctx.palette.post, TINY)
	end
	block(model, Vector3.new(7, 0.4, 3.2), CFrame.new(pos + Vector3.new(0, 6.2, -0.8)) * CFrame.Angles(math.rad(-25), 0, 0), pick(ctx, ctx.palette.roof), DECOR)
	block(model, Vector3.new(7, 0.4, 3.2), CFrame.new(pos + Vector3.new(0, 6.2, 0.8)) * CFrame.Angles(math.rad(25), 0, 0), pick(ctx, ctx.palette.roof), DECOR)
	block(model, Vector3.new(5.4, 0.4, 0.4), CFrame.new(pos + Vector3.new(0, 4.4, 0)), ctx.palette.post, TINY) -- winch
	block(model, Vector3.new(0.9, 0.9, 0.9), CFrame.new(pos + Vector3.new(0.4, 3.2, 0)), Color3.fromRGB(110, 80, 56), TINY) -- bucket
	model.Parent = parent
end

local function laundry(ctx: Ctx, parent: Instance, pos: Vector3, facing: Vector3)
	local base = CFrame.lookAt(pos, pos + facing)
	local span = rand(ctx, 9, 12)
	for _, x in { -span / 2, span / 2 } do
		block(parent, Vector3.new(0.4, 6, 0.4), base * CFrame.new(x, 3, 0), ctx.palette.post, TINY)
	end
	block(parent, Vector3.new(span, 0.1, 0.1), base * CFrame.new(0, 5.6, 0), ctx.palette.rope, TINY)
	local cloths = { Color3.fromRGB(245, 240, 228), Color3.fromRGB(200, 90, 80), Color3.fromRGB(90, 130, 190), Color3.fromRGB(240, 200, 90) }
	local x = -span / 2 + 1.4
	while x < span / 2 - 1.2 do
		local w = rand(ctx, 1.2, 2.2)
		block(parent, Vector3.new(w, rand(ctx, 1.6, 2.6), 0.08), base * CFrame.new(x + w / 2, 4.4, 0), cloths[ctx.rng:NextInteger(1, #cloths)], TINY)
		x += w + rand(ctx, 0.4, 1)
	end
end

local function planter(ctx: Ctx, parent: Instance, pos: Vector3)
	block(parent, Vector3.new(3, 1.2, 1.4), CFrame.new(pos + Vector3.new(0, 0.6, 0)) * CFrame.Angles(0, rand(ctx, 0, TAU), 0), pick(ctx, ctx.palette.plank), DECOR)
	local petals = { Color3.fromRGB(255, 120, 140), Color3.fromRGB(255, 220, 90), Color3.fromRGB(240, 240, 255), Color3.fromRGB(170, 130, 255) }
	for _ = 1, 4 do
		block(parent, Vector3.new(0.7, 0.6, 0.7), CFrame.new(pos + Vector3.new(rand(ctx, -1, 1), 1.5, rand(ctx, -0.4, 0.4))) * CFrame.Angles(0, rand(ctx, 0, TAU), 0), petals[ctx.rng:NextInteger(1, #petals)], TINY)
	end
end

local function rowboat(ctx: Ctx, parent: Instance, cf: CFrame)
	local model = Instance.new("Model")
	model.Name = "Rowboat"
	local wood = pick(ctx, ctx.palette.plank)
	local hull = wood:Lerp(Color3.new(0, 0, 0), 0.15)
	block(model, Vector3.new(3.2, 0.4, 7), cf * CFrame.new(0, 0, 0), hull, DECOR)
	for _, x in { -1.6, 1.6 } do
		block(model, Vector3.new(0.3, 1.2, 7), cf * CFrame.new(x, 0.6, 0), wood, DECOR)
	end
	block(model, Vector3.new(3.2, 1.2, 0.3), cf * CFrame.new(0, 0.6, 3.4), wood, DECOR)
	block(model, Vector3.new(3.2, 1.2, 2.2), cf * CFrame.new(0, 0.6, -4.5) * CFrame.Angles(0, math.pi, 0), wood, { wedge = true, decor = true }) -- bow
	block(model, Vector3.new(3, 0.25, 0.9), cf * CFrame.new(0, 0.9, 0.5), pick(ctx, ctx.palette.plank), TINY) -- thwart
	block(model, Vector3.new(0.2, 0.2, 6), cf * CFrame.new(1.2, 1.1, 0) * CFrame.Angles(0, 0.15, 0), Color3.fromRGB(150, 110, 70), TINY) -- oar
	model.Parent = parent
end

local function shoreBits(ctx: Ctx, parent: Instance)
	-- Driftwood, shells, tide pools and pebbles on the wet-sand step.
	for _ = 1, 4 do
		local pos = decorSpot(ctx, ctx.center, ctx.radius * 0.7, ctx.radius * 1.05, 2, true)
		if pos then
			block(parent, Vector3.new(rand(ctx, 4, 7), 0.9, 0.9), CFrame.new(pos + Vector3.new(0, 0.35, 0)) * CFrame.Angles(0, rand(ctx, 0, TAU), 0), Color3.fromRGB(190, 170, 140), { shape = Enum.PartType.Cylinder, decor = true })
		end
	end
	local shells = { Color3.fromRGB(255, 220, 210), Color3.fromRGB(250, 200, 160), Color3.fromRGB(240, 240, 235), Color3.fromRGB(255, 170, 150) }
	for _ = 1, 10 do
		local pos = decorSpot(ctx, ctx.center, ctx.radius * 0.7, ctx.radius * 1.05, 0.5, true)
		if pos then
			block(parent, Vector3.new(0.6, 0.3, 0.6), CFrame.new(pos + Vector3.new(0, 0.1, 0)) * CFrame.Angles(0, rand(ctx, 0, TAU), 0), shells[ctx.rng:NextInteger(1, #shells)], { wedge = true, decor = true, shadow = false })
		end
	end
	for _ = 1, 3 do
		local pos = decorSpot(ctx, ctx.center, ctx.radius * 0.7, ctx.radius * 1.05, 3, true)
		if pos then
			local pool = block(parent, Vector3.new(0.12, rand(ctx, 3, 5), rand(ctx, 3, 5)), CFrame.new(pos + Vector3.new(0, 0.02, 0)) * CFrame.Angles(0, 0, math.pi / 2), ctx.palette.shallows, { shape = Enum.PartType.Cylinder, decor = true, shadow = false })
			pool.Material = Enum.Material.Glass
			pool.Transparency = 0.25
			for i = 0, 4 do
				local a = i / 5 * TAU
				block(parent, Vector3.new(0.8, 0.5, 0.8), CFrame.new(pos + Vector3.new(math.cos(a) * 2.2, 0.15, math.sin(a) * 2.2)) * CFrame.Angles(0, a, 0), pick(ctx, ctx.palette.rock), TINY)
			end
			occupy(ctx, pos, 3)
		end
	end
end

local function grassTufts(ctx: Ctx, parent: Instance, count: number)
	for _ = 1, count do
		local pos = decorSpot(ctx, ctx.center, 0, ctx.radius * 0.8, 0.5)
		if pos then
			local green = pick(ctx, ctx.palette.grass)
			for i = 0, 2 do
				block(parent, Vector3.new(0.15, rand(ctx, 1, 1.8), 0.7), CFrame.new(pos + Vector3.new(0, 0.6, 0)) * CFrame.Angles(0, i * 2.1 + rand(ctx, 0, 1), math.rad(rand(ctx, -20, 20))), green, { wedge = true, decor = true, shadow = false })
			end
		end
	end
end

-- Biome features: the details that make each kind of island read differently up close.
local Features: { [string]: (Ctx, Instance, Vector3) -> () } = {
	iceCrystal = function(ctx, parent, pos)
		for i = 1, ctx.rng:NextInteger(3, 5) do
			local h = rand(ctx, 2, 6)
			local c = block(parent, Vector3.new(rand(ctx, 0.8, 1.6), h, rand(ctx, 0.8, 1.6)), CFrame.new(pos + Vector3.new(rand(ctx, -1.5, 1.5), h / 2 - 0.3, rand(ctx, -1.5, 1.5))) * CFrame.Angles(rand(ctx, -0.4, 0.4), rand(ctx, 0, TAU), rand(ctx, -0.4, 0.4)), Color3.fromRGB(170, 220, 255), DECOR)
			c.Material = Enum.Material.Glass
			c.Transparency = if i % 2 == 0 then 0.35 else 0.15
		end
	end,
	snowDrift = function(ctx, parent, pos)
		for _ = 1, 3 do
			local s = rand(ctx, 3, 6)
			block(parent, Vector3.new(s, s * 0.3, s * 0.7), CFrame.new(pos + Vector3.new(rand(ctx, -2, 2), s * 0.1, rand(ctx, -2, 2))) * CFrame.Angles(0, rand(ctx, 0, TAU), 0), Color3.fromRGB(246, 249, 255), TINY)
		end
	end,
	lavaCrack = function(ctx, parent, pos)
		local a = rand(ctx, 0, TAU)
		for i = 0, ctx.rng:NextInteger(3, 5) do
			local seg = block(parent, Vector3.new(0.5, 0.12, rand(ctx, 2, 4)), CFrame.new(pos + Vector3.new(math.cos(a) * i * 2.5, 0.05, math.sin(a) * i * 2.5)) * CFrame.Angles(0, -a + rand(ctx, -0.6, 0.6), 0), Color3.fromRGB(255, 110, 30), TINY)
			seg.Material = Enum.Material.Neon
		end
	end,
	vent = function(ctx, parent, pos)
		for i = 0, 5 do
			local ang = i / 6 * TAU
			block(parent, Vector3.new(1.4, 1.2, 1.4), CFrame.new(pos + Vector3.new(math.cos(ang) * 1.6, 0.5, math.sin(ang) * 1.6)) * CFrame.Angles(0, ang, 0.2), Color3.fromRGB(60, 52, 50), TINY)
		end
		local core = block(parent, Vector3.new(1.6, 0.3, 1.6), CFrame.new(pos + Vector3.new(0, 0.6, 0)), Color3.fromRGB(255, 120, 40), TINY)
		core.Material = Enum.Material.Neon
		local smoke = Instance.new("ParticleEmitter")
		smoke.Texture = "rbxasset://textures/particles/smoke_main.dds"
		smoke.Rate = 3
		smoke.Lifetime = NumberRange.new(4, 6)
		smoke.Speed = NumberRange.new(3, 6)
		smoke.Size = NumberSequence.new(1.5, 6)
		smoke.Color = ColorSequence.new(Color3.fromRGB(90, 86, 84))
		smoke.Transparency = NumberSequence.new(0.5, 1)
		smoke.EmissionDirection = Enum.NormalId.Top
		smoke.Parent = core
	end,
	fern = function(ctx, parent, pos)
		local green = pick(ctx, ctx.palette.leaf)
		for i = 0, 5 do
			block(parent, Vector3.new(0.6, 0.2, rand(ctx, 2.5, 3.5)), CFrame.new(pos + Vector3.new(0, 0.6, 0)) * CFrame.Angles(0, i / 6 * TAU, 0) * CFrame.Angles(math.rad(25), 0, 0) * CFrame.new(0, 0, -1.4), green, TINY)
		end
	end,
	flowerBush = function(ctx, parent, pos)
		local s = rand(ctx, 2.5, 3.5)
		block(parent, Vector3.new(s, s * 0.75, s), CFrame.new(pos + Vector3.new(0, s * 0.3, 0)) * CFrame.Angles(0, rand(ctx, 0, TAU), 0), pick(ctx, ctx.palette.leaf), DECOR)
		local petal = ({ Color3.fromRGB(255, 120, 150), Color3.fromRGB(255, 230, 110), Color3.fromRGB(255, 255, 255), Color3.fromRGB(255, 150, 80) })[ctx.rng:NextInteger(1, 4)]
		for _ = 1, 5 do
			block(parent, Vector3.new(0.55, 0.55, 0.55), CFrame.new(pos + Vector3.new(rand(ctx, -s / 2, s / 2), s * 0.6, rand(ctx, -s / 2, s / 2))) * CFrame.Angles(0, rand(ctx, 0, TAU), math.rad(45)), petal, TINY)
		end
	end,
	mushroom = function(ctx, parent, pos)
		local glow = ctx.spec.biome == "eclipse" or ctx.spec.biome == "fog"
		for _ = 1, ctx.rng:NextInteger(2, 4) do
			local h = rand(ctx, 0.8, 2.2)
			local at = pos + Vector3.new(rand(ctx, -1.5, 1.5), 0, rand(ctx, -1.5, 1.5))
			block(parent, Vector3.new(0.4, h, 0.4), CFrame.new(at + Vector3.new(0, h / 2, 0)), Color3.fromRGB(236, 230, 214), TINY)
			local cap = block(parent, Vector3.new(h * 0.9, 0.4, h * 0.9), CFrame.new(at + Vector3.new(0, h, 0)) * CFrame.Angles(0, rand(ctx, 0, TAU), 0), if glow then Color3.fromRGB(170, 120, 255) else Color3.fromRGB(210, 70, 60), TINY)
			if glow then
				cap.Material = Enum.Material.Neon
			end
		end
	end,
	coral = function(ctx, parent, pos)
		local colors = { Color3.fromRGB(255, 120, 130), Color3.fromRGB(255, 170, 90), Color3.fromRGB(190, 120, 230), Color3.fromRGB(110, 210, 200) }
		local c = colors[ctx.rng:NextInteger(1, #colors)]
		for _ = 1, ctx.rng:NextInteger(3, 5) do
			local h = rand(ctx, 1.2, 2.8)
			block(parent, Vector3.new(0.5, h, 0.5), CFrame.new(pos + Vector3.new(rand(ctx, -1, 1), h / 2, rand(ctx, -1, 1))) * CFrame.Angles(rand(ctx, -0.5, 0.5), 0, rand(ctx, -0.5, 0.5)), c, TINY)
		end
	end,
	ruin = function(ctx, parent, pos)
		local stone = pick(ctx, ctx.palette.wall)
		column(ctx, parent, CFrame.new(pos) * CFrame.Angles(0, rand(ctx, 0, TAU), 0), rand(ctx, 6, 10), 2, stone, true)
		-- Its fallen top, half buried.
		block(parent, Vector3.new(2, 2, rand(ctx, 4, 6)), CFrame.new(pos + Vector3.new(rand(ctx, 3, 5), 0.6, rand(ctx, -2, 2))) * CFrame.Angles(0.1, rand(ctx, 0, TAU), 0.15), stone, DECOR)
	end,
	debris = function(ctx, parent, pos)
		local wood = Color3.fromRGB(96, 74, 58)
		for _ = 1, ctx.rng:NextInteger(3, 5) do
			block(parent, Vector3.new(rand(ctx, 0.8, 1.4), 0.4, rand(ctx, 4, 8)), CFrame.new(pos + Vector3.new(rand(ctx, -3, 3), 0.5, rand(ctx, -3, 3))) * CFrame.Angles(rand(ctx, -0.3, 0.3), rand(ctx, 0, TAU), rand(ctx, -0.6, 0.6)), wood, DECOR)
		end
		block(parent, Vector3.new(1.2, rand(ctx, 4, 7), 1.2), CFrame.new(pos + Vector3.new(0, 2, 0)) * CFrame.Angles(rand(ctx, -0.5, 0.5), 0, rand(ctx, -0.5, 0.5)), wood, DECOR) -- a mast stump
	end,
	dryShrub = function(ctx, parent, pos)
		local dry = Color3.fromRGB(160, 130, 80)
		for i = 0, 4 do
			block(parent, Vector3.new(0.2, rand(ctx, 1.2, 2.2), 0.2), CFrame.new(pos + Vector3.new(0, 0.6, 0)) * CFrame.Angles(math.rad(rand(ctx, 20, 45)), i * 1.3, 0), dry, TINY)
		end
	end,
	pipe = function(ctx, parent, pos)
		local metal = Color3.fromRGB(120, 110, 104)
		local a = rand(ctx, 0, TAU)
		local p1 = block(parent, Vector3.new(rand(ctx, 6, 10), 1.2, 1.2), CFrame.new(pos + Vector3.new(0, 0.7, 0)) * CFrame.Angles(0, a, 0), metal, { shape = Enum.PartType.Cylinder, decor = true })
		p1.Material = Enum.Material.CorrodedMetal
		local valve = block(parent, Vector3.new(0.3, 1.4, 1.4), CFrame.new(pos + Vector3.new(0, 1.6, 0)) * CFrame.Angles(0, a, math.pi / 2), Color3.fromRGB(170, 60, 50), { shape = Enum.PartType.Cylinder, decor = true, shadow = false })
		valve.Material = Enum.Material.Metal
	end,
}

local BIOME_DECOR: { [string]: { trees: string?, treeCount: number, features: { string }, featureCount: number } } = {
	tropical = { trees = "broadleaf", treeCount = 6, features = { "fern", "flowerBush" }, featureCount = 8 },
	jungle = { trees = "broadleaf", treeCount = 14, features = { "fern", "fern", "flowerBush", "mushroom" }, featureCount = 14 },
	haven = { trees = "broadleaf", treeCount = 5, features = { "flowerBush" }, featureCount = 6 },
	reef = { trees = "broadleaf", treeCount = 3, features = { "coral", "coral", "fern" }, featureCount = 10 },
	fortress = { trees = "broadleaf", treeCount = 3, features = { "flowerBush" }, featureCount = 4 },
	sky = { trees = "broadleaf", treeCount = 6, features = { "flowerBush", "fern" }, featureCount = 10 },
	desert = { features = { "dryShrub", "ruin" }, treeCount = 0, featureCount = 6 },
	ruins = { trees = "broadleaf", treeCount = 3, features = { "ruin", "ruin", "fern" }, featureCount = 10 },
	industrial = { features = { "pipe", "pipe", "dryShrub" }, treeCount = 0, featureCount = 8 },
	volcanic = { trees = "dead", treeCount = 5, features = { "lavaCrack", "lavaCrack", "vent" }, featureCount = 10 },
	frozen = { trees = "pineSnow", treeCount = 12, features = { "iceCrystal", "snowDrift" }, featureCount = 12 },
	fog = { trees = "pine", treeCount = 8, features = { "mushroom", "fern" }, featureCount = 10 },
	wreck = { trees = "dead", treeCount = 4, features = { "debris", "debris" }, featureCount = 8 },
	sunken = { trees = "dead", treeCount = 3, features = { "coral", "ruin" }, featureCount = 10 },
	eclipse = { trees = "dead", treeCount = 5, features = { "mushroom", "ruin" }, featureCount = 10 },
	storm = { trees = "dead", treeCount = 4, features = { "debris", "dryShrub" }, featureCount = 6 },
}

local function buildDecor(ctx: Ctx, townCenter: Vector3, dockStart: Vector3)
	local f = folder(ctx.model, "Decor")
	local style = BIOME_DECOR[ctx.spec.biome] or BIOME_DECOR.tropical

	-- Trees.
	for _ = 1, style.treeCount do
		local pos = decorSpot(ctx, ctx.center, ctx.radius * 0.25, ctx.radius * 0.8, 4)
		if pos then
			if style.trees == "broadleaf" then
				broadleaf(ctx, f, pos)
			elseif style.trees == "pine" or style.trees == "pineSnow" then
				pine(ctx, f, pos, style.trees == "pineSnow")
			elseif style.trees == "dead" then
				deadTree(ctx, f, pos)
			end
			occupy(ctx, pos, 4)
		end
	end

	-- Biome features.
	for _ = 1, style.featureCount do
		local pos = decorSpot(ctx, ctx.center, ctx.radius * 0.15, ctx.radius * 0.85, 3)
		if pos then
			Features[style.features[ctx.rng:NextInteger(1, #style.features)]](ctx, f, pos)
			occupy(ctx, pos, 3)
		end
	end

	-- The shore and the grass.
	shoreBits(ctx, f)
	if ctx.biome.grassPatches > 0 then
		grassTufts(ctx, f, math.min(30, ctx.biome.grassPatches * 2))
	end

	-- Town life, only on lived-in islands.
	if not ctx.spec.noSpawn and (ctx.spec.houses or 14) > 0 then
		local toDock = (dockStart - townCenter) * Vector3.new(1, 0, 1)
		local facing = if toDock.Magnitude > 1 then toDock.Unit else Vector3.xAxis
		local townR = ctx.radius * 0.4
		local function place(r: number, fn: (Vector3) -> ())
			local pos = decorSpot(ctx, townCenter, 6, townR, r)
			if pos then
				fn(pos)
				occupy(ctx, pos, r)
			end
		end
		for _ = 1, ctx.rng:NextInteger(2, 3) do
			place(5, function(pos)
				stall(ctx, f, pos, facing)
			end)
		end
		place(4, function(pos)
			well(ctx, f, pos)
		end)
		for _ = 1, 3 do
			place(3, function(pos)
				bench(ctx, f, pos, (townCenter - pos) * Vector3.new(1, 0, 1) + Vector3.new(0.01, 0, 0))
			end)
		end
		place(6, function(pos)
			laundry(ctx, f, pos, Vector3.new(ctx.rng:NextNumber(-1, 1), 0, ctx.rng:NextNumber(-1, 1)) + Vector3.new(0.01, 0, 0))
		end)
		for _ = 1, 3 do
			place(2, function(pos)
				planter(ctx, f, pos)
			end)
		end
	end

	-- Moored rowboats beside the pier.
	if not ctx.spec.altitude and ctx.dockEnd then
		local dir = Vector3.new(math.cos(ctx.dockAngle), 0, math.sin(ctx.dockAngle))
		local side = dir:Cross(Vector3.yAxis)
		for i = 1, ctx.rng:NextInteger(1, 2) do
			local along = dockStart + dir * (14 + i * 12)
			local s = if i % 2 == 0 then 1 else -1
			local at = Vector3.new(along.X, ctx.water + 0.4, along.Z) + side * s * 10
			rowboat(ctx, f, CFrame.lookAt(at, at + dir) * CFrame.Angles(0, rand(ctx, -0.3, 0.3), 0))
		end
	end

	-- Enemy camps: a fire, a tent or two and a weapon rack around each spawn.
	local gameplay = ctx.model:FindFirstChild("Gameplay")
	if gameplay then
		for _, spawn in gameplay:GetChildren() do
			if spawn:IsA("BasePart") and spawn.Name == "EnemySpawn" then
				local at = Vector3.new(spawn.Position.X, ctx.ground, spawn.Position.Z)
				local y = surfaceY(ctx, at.X + 3, at.Z + 3)
				if y then
					campfire(ctx, f, Vector3.new(at.X + 3, y, at.Z + 3))
				end
				for k = 1, ctx.rng:NextInteger(1, 2) do
					local a = rand(ctx, 0, TAU)
					local pos = at + Vector3.new(math.cos(a) * 10, 0, math.sin(a) * 10)
					local ty = surfaceY(ctx, pos.X, pos.Z)
					if ty and isFree(ctx, pos, 4) then
						local p2 = Vector3.new(pos.X, ty, pos.Z)
						if k == 1 then
							tent(ctx, f, p2, (at - p2) * Vector3.new(1, 0, 1))
						else
							weaponRack(ctx, f, p2, (at - p2) * Vector3.new(1, 0, 1))
						end
						occupy(ctx, pos, 4)
					end
				end
			end
		end
	end
end

----------------------------------------------------------------------------
-- surfaces: real material textures on the low-poly shapes (IslandStyle.Textured)

local function material(name: string, fallback: Enum.Material): Enum.Material
	local ok, value = pcall(function()
		return (Enum.Material :: any)[name]
	end)
	return if ok and value then value else fallback
end

local function colorDist(a: Color3, b: Color3): number
	return math.abs(a.R - b.R) + math.abs(a.G - b.G) + math.abs(a.B - b.B)
end

local function applyMaterials(ctx: Ctx)
	if not IslandStyle.Textured then
		return
	end
	local p = ctx.palette
	local biome = ctx.spec.biome
	local sandMat = if biome == "frozen" then Enum.Material.Snow elseif biome == "volcanic" then Enum.Material.Basalt else Enum.Material.Sand
	local rockMat = if biome == "desert" or biome == "ruins" then Enum.Material.Sandstone
		elseif biome == "volcanic" then Enum.Material.Basalt
		elseif biome == "frozen" then Enum.Material.Slate
		else Enum.Material.Rock
	local pathMat = if biome == "fortress" or biome == "haven" or biome == "industrial" or biome == "ruins" then Enum.Material.Cobblestone
		elseif biome == "desert" then Enum.Material.Sand
		else Enum.Material.Ground
	local roofMat = if ctx.biome.houseStyle == "gable" then material("ClayRoofTiles", Enum.Material.Slate) else material("Plaster", Enum.Material.Concrete)
	local wallMat = if biome == "fortress" or biome == "ruins" or biome == "sunken" then Enum.Material.Brick else material("Plaster", Enum.Material.Concrete)

	-- Palette entry -> material. Parts were coloured from the palette (darkened by at most
	-- ColorJitter), so the nearest entry says what a part is.
	local table_: { { color: Color3, mat: Enum.Material } } = {}
	local function add(colors: { Color3 } | Color3, mat: Enum.Material)
		if typeof(colors) == "Color3" then
			table.insert(table_, { color = colors, mat = mat })
		else
			for _, c in colors do
				table.insert(table_, { color = c, mat = mat })
			end
		end
	end
	add(p.beach, sandMat)
	add(p.sand, sandMat)
	add(p.path, pathMat)
	add(p.grass, if biome == "frozen" then Enum.Material.Snow else Enum.Material.Grass)
	add(p.rock, rockMat)
	add(p.rockTop, rockMat)
	add(p.trunk, Enum.Material.Wood)
	add(p.plank, Enum.Material.WoodPlanks)
	add(p.post, Enum.Material.Wood)
	add(p.wall, wallMat)
	add(p.roof, roofMat)

	local limit = IslandStyle.ColorJitter * 3 + 0.04
	for _, part in ctx.model:GetDescendants() do
		if part:IsA("BasePart") and part.Material == IslandStyle.Material and part.Transparency == 0 and #CollectionService:GetTags(part) == 0 then
			local best, bestDist = nil, limit
			for _, entry in table_ do
				local d = colorDist(part.Color, entry.color)
				if d < bestDist then
					best, bestDist = entry.mat, d
				end
			end
			if best then
				part.Material = best
			end
		end
	end
end

----------------------------------------------------------------------------

function IslandBuilder.build(spec: Spec): Model
	local biome = IslandStyle.Biomes[spec.biome]
	assert(biome, `Unknown biome "{spec.biome}"`)

	local model = Instance.new("Model")
	model.Name = spec.name
	model:SetAttribute("IslandSeed", spec.seed)
	model:SetAttribute("Biome", spec.biome)
	model:SetAttribute("Radius", spec.radius * 1.15)
	model:SetAttribute("Sea", spec.sea or "")
	model:SetAttribute("EclipseOnly", spec.eclipseOnly == true)

	local water = (spec.waterLevel or 0) + (spec.altitude or 0)
	local rng = Random.new(spec.seed)
	local ctx: Ctx = {
		rng = rng,
		spec = spec,
		palette = biome.palette,
		biome = biome,
		model = model,
		center = spec.center,
		radius = spec.radius,
		water = water,
		ground = water + IslandStyle.GroundHeight,
		dockAngle = spec.dockAngle or rng:NextNumber() * TAU,
		occupied = {},
		mesaTop = nil,
		dockEnd = nil,
	}

	buildGround(ctx)
	local dockStart = buildDock(ctx)
	local townCenter = polar(ctx, ctx.radius * 0.08, ctx.dockAngle + math.pi, ctx.ground)

	-- Reserve the landmark and the dock road before scattering anything else.
	local landmarkPos = polar(ctx, ctx.radius * 0.42, ctx.dockAngle + math.pi, ctx.ground)
	if spec.landmark then
		occupy(ctx, landmarkPos, 28)
	end
	local roadSteps = 6
	for i = 0, roadSteps do
		occupy(ctx, dockStart:Lerp(townCenter, i / roadSteps), 7)
	end

	buildPath(ctx, dockStart, townCenter)
	if spec.landmark then
		local lm = folder(model, "Landmark")
		local builder = Landmarks[spec.landmark]
		assert(builder, `Unknown landmark "{spec.landmark}"`)
		builder(ctx, lm, landmarkPos, (townCenter - landmarkPos) * Vector3.new(1, 0, 1))
	end
	buildRocks(ctx)
	buildTown(ctx, townCenter)
	buildPalms(ctx)
	buildProps(ctx)
	buildFruitNodes(ctx, townCenter, if spec.landmark then landmarkPos else nil, ctx.dockEnd or dockStart)
	buildGameplay(ctx, townCenter)
	if spec.decor ~= false then
		buildDecor(ctx, townCenter, dockStart)
	end
	applyMaterials(ctx)

	-- Sky islands: a rising column of wind from the sea up to the dock.
	if spec.altitude then
		local base = polar(ctx, ctx.radius * 1.25, ctx.dockAngle, spec.waterLevel or 0)
		local column = block(model, Vector3.new(spec.altitude + 20, 18, 18), CFrame.new(base + Vector3.new(0, (spec.altitude + 20) / 2, 0)) * CFrame.Angles(0, 0, math.pi / 2), Color3.fromRGB(200, 240, 255), {
			shape = Enum.PartType.Cylinder,
			decor = true,
			transparency = 0.85,
			shadow = false,
		})
		column.Name = "Updraft"
		column:SetAttribute("Top", ctx.water + 25)
		CollectionService:AddTag(column, "Updraft")
	end

	-- Islands stream in whole (design doc, section 11). Faraway imposters (LevelOfDetail =
	-- StreamingMesh) can only be set in Studio's Properties panel, not from a script.
	model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	model.WorldPivot = CFrame.new(ctx.center.X, ctx.ground, ctx.center.Z)
	return model
end

return IslandBuilder
