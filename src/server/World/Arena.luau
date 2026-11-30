--!strict
-- Floating stone arenas in the island style, for raids, dungeons and Awakening trials.
-- Built high above the sea, so they never collide with the islands.

local Arena = {}

export type Built = { model: Model, center: Vector3, radius: number, segments: { BasePart } }

local STONE = { Color3.fromRGB(190, 180, 160), Color3.fromRGB(170, 160, 142), Color3.fromRGB(150, 142, 128) }

local function block(parent: Instance, size: Vector3, cf: CFrame, color: Color3, collide: boolean?): BasePart
	local p = Instance.new("Part")
	p.Anchored = true
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.CanCollide = if collide == nil then true else collide
	p.Parent = parent
	return p
end

-- A round floor made of faceted slabs, with a low rim of pillars.
function Arena.build(name: string, center: Vector3, radius: number, tint: Color3?): Built
	local model = Instance.new("Model")
	model.Name = name
	local rng = Random.new(#name * 97)
	local segments = {}
	block(model, Vector3.new(radius * 1.6, 4, radius * 1.6), CFrame.new(center - Vector3.new(0, 2, 0)) * CFrame.Angles(0, rng:NextNumber(0, math.pi), 0), STONE[1])
	for i = 1, 10 do
		local a = i / 10 * math.pi * 2
		local slab = block(model, Vector3.new(radius * 0.7, 4, radius * 0.7), CFrame.new(center + Vector3.new(math.cos(a) * radius * 0.6, -2, math.sin(a) * radius * 0.6)) * CFrame.Angles(0, rng:NextNumber(0, math.pi), 0), STONE[rng:NextInteger(1, 3)])
		table.insert(segments, slab)
	end
	for i = 1, 12 do
		local a = i / 12 * math.pi * 2
		local pos = center + Vector3.new(math.cos(a) * radius, 4, math.sin(a) * radius)
		block(model, Vector3.new(3, 8 + rng:NextNumber(0, 6), 3), CFrame.new(pos), STONE[rng:NextInteger(1, 3)])
	end
	if tint then
		local glow = block(model, Vector3.new(0.3, radius * 0.5, radius * 0.5), CFrame.new(center + Vector3.new(0, 0.2, 0)) * CFrame.Angles(0, 0, math.pi / 2), tint, false)
		glow.Shape = Enum.PartType.Cylinder
		glow.Material = Enum.Material.Neon
		glow.Transparency = 0.6
	end
	model.Parent = workspace
	return { model = model, center = center, radius = radius, segments = segments }
end

-- A straight bridge of segments that can collapse one by one (raid mechanic).
function Arena.bridge(parent: Instance, from: Vector3, to: Vector3, width: number): { BasePart }
	local segments = {}
	local dir = (to - from)
	local count = math.max(4, math.floor(dir.Magnitude / 12))
	for i = 0, count - 1 do
		local a = from + dir * (i + 0.5) / count
		local seg = block(parent, Vector3.new(width, 2, dir.Magnitude / count - 0.5), CFrame.lookAt(a, a + dir), STONE[(i % 3) + 1])
		table.insert(segments, seg)
	end
	return segments
end

-- Drops a segment: shake, then fall away.
function Arena.collapse(segment: BasePart)
	local origin = segment.CFrame
	task.spawn(function()
		for i = 1, 8 do
			segment.CFrame = origin * CFrame.new((i % 2) * 0.3 - 0.15, 0, 0)
			task.wait(0.1)
		end
		segment.Anchored = false
		segment.CanCollide = false
		task.delay(5, function()
			segment:Destroy()
		end)
	end)
end

function Arena.spawnPoint(arena: Built, index: number, count: number): Vector3
	local a = index / math.max(1, count) * math.pi * 2
	return arena.center + Vector3.new(math.cos(a) * arena.radius * 0.5, 5, math.sin(a) * arena.radius * 0.5)
end

-- Sky slots for arenas in a shared server: each run gets its own spot.
local slot = 0
function Arena.nextCenter(height: number?): Vector3
	slot += 1
	return Vector3.new(-6000 + (slot % 10) * 600, height or 900, -6000 + math.floor(slot / 10) * 600)
end

return Arena
