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
