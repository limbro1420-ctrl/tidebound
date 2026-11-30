--!strict
--[[
	Endless low-poly ocean, client-only.

	Near the camera: a grid of tiles snapped to world space. Each tile is moved
	and tilted to the shared wave function, which gives the faceted look of the
	island style. The waves fade flat towards the grid edge.
	Beyond it: flat sea planes that follow the camera out to the horizon, where
	the Atmosphere haze hides the edge. Nothing here is replicated, so the
	ocean never ends, however far a player sails.
]]

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Waves = require(ReplicatedStorage:WaitForChild("Shared").Ocean.Waves)
local Fx = require(script.Parent.Parent.Fx)

local OceanController = {}

-- Fewer wave tiles on low-end devices (design doc, section 12).
local GRID = if Fx.tier() == "Low" then 14 else 22 -- tiles per side
local TILE = 22 -- studs per tile
local FAR_PLANE = 2048 -- the largest size a Part can have
local FAR_RINGS = 2 -- 5x5 planes: about 5,000 studs of sea in every direction
local FAR_DEPTH = 2.2 -- below the island shallows, so they show through the near water

local NEAR_COLOR = Color3.fromRGB(38, 146, 214)
local FAR_COLOR = Color3.fromRGB(34, 132, 200)
local NEAR_TRANSPARENCY = 0.2

local function makePart(name: string, size: Vector3, color: Color3, transparency: number, parent: Instance): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = false
	p.CastShadow = false
	p.Material = Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Size = size
	p.Color = color
	p.Transparency = transparency
	p.Parent = parent
	return p
end

function OceanController.start()
	-- The edit-mode preview sea is replaced by this one.
	local preview = workspace:FindFirstChild("PreviewSea")
	if preview then
		preview:Destroy()
	end

	local folder = Instance.new("Folder")
	folder.Name = "Ocean"
	folder.Parent = workspace

	local tiles: { BasePart } = {}
	local cframes: { CFrame } = {}
	for i = 1, GRID * GRID do
		-- Slight overlap hides seams between tilted tiles.
		tiles[i] = makePart("Tile", Vector3.new(TILE + 0.8, 0.4, TILE + 0.8), NEAR_COLOR, NEAR_TRANSPARENCY, folder)
		cframes[i] = CFrame.identity
	end

	local far: { BasePart } = {}
	local farOffsets: { Vector3 } = {}
	for gx = -FAR_RINGS, FAR_RINGS do
		for gz = -FAR_RINGS, FAR_RINGS do
			table.insert(far, makePart("Far", Vector3.new(FAR_PLANE, 1, FAR_PLANE), FAR_COLOR, 0, folder))
			table.insert(farOffsets, Vector3.new(gx * FAR_PLANE, Waves.SeaLevel - FAR_DEPTH - 0.5, gz * FAR_PLANE))
		end
	end
	local farCframes: { CFrame } = table.create(#far, CFrame.identity)

	local half = GRID * TILE / 2
	local fadeStart = half * 0.55

	RunService.RenderStepped:Connect(function()
		local camera = workspace.CurrentCamera
		if not camera then
			return
		end
		local camPos = camera.CFrame.Position
		local t = Waves.now()

		-- Snap the grid to world space so the tiles never appear to slide.
		local ox = math.floor(camPos.X / TILE) * TILE
		local oz = math.floor(camPos.Z / TILE) * TILE

		local n = 0
		for ix = 0, GRID - 1 do
			local x = ox + (ix - GRID / 2 + 0.5) * TILE
			for iz = 0, GRID - 1 do
				local z = oz + (iz - GRID / 2 + 0.5) * TILE
				n += 1

				local dist = math.max(math.abs(x - camPos.X), math.abs(z - camPos.Z))
				local fade = 1 - math.clamp((dist - fadeStart) / (half - fadeStart), 0, 1)

				local h, dx, dz = Waves.sample(x, z, t)
				h = Waves.SeaLevel + (h - Waves.SeaLevel) * fade
				dx *= fade
				dz *= fade

				local right = Vector3.new(1, dx, 0).Unit
				local up = Vector3.new(-dx, 1, -dz).Unit
				cframes[n] = CFrame.fromMatrix(Vector3.new(x, h - 0.2, z), right, up)
			end
		end
		workspace:BulkMoveTo(tiles, cframes, Enum.BulkMoveMode.FireCFrameChanged)

		local flat = Vector3.new(camPos.X, 0, camPos.Z)
		for i, offset in farOffsets do
			farCframes[i] = CFrame.new(flat + offset)
		end
		workspace:BulkMoveTo(far, farCframes, Enum.BulkMoveMode.FireCFrameChanged)
	end)
end

return OceanController
