--!strict
-- Builds a ship in the island house style: flat-shaded SmoothPlastic blocks, two-tone planks.
-- Placeholder geometry until the modular Shipwright parts exist (design doc, section 5).
-- The deck part "Hull" is the root; everything else is welded to it and massless.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ShipConfig = require(ReplicatedStorage:WaitForChild("Shared").Config.ShipConfig)

local PLANK = { Color3.fromRGB(132, 92, 64), Color3.fromRGB(110, 76, 54) }
local DARK = Color3.fromRGB(78, 56, 42)
local SAIL = Color3.fromRGB(242, 234, 214)
local SAIL_STRIPE = Color3.fromRGB(64, 132, 200)
local IRON = Color3.fromRGB(58, 60, 66)

local ShipBuilder = {}

local function part(model: Model, root: BasePart?, name: string, size: Vector3, offset: CFrame, color: Color3, opts: { wedge: boolean?, cylinder: boolean?, collide: boolean? }?): BasePart
	local o = opts or {}
	local p: BasePart
	if o.wedge then
		p = Instance.new("WedgePart")
	else
		local block = Instance.new("Part")
		if o.cylinder then
			block.Shape = Enum.PartType.Cylinder
		end
		p = block
	end
	p.Name = name
	p.Size = size
	p.Color = color
	p.Material = Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.CanCollide = if o.collide == nil then true else o.collide
	p.CanTouch = false
	p.Anchored = false
	if root then
		p.CFrame = root.CFrame * offset
		p.Massless = true
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = root
		weld.Part1 = p
		weld.Parent = p
	else
		p.CFrame = offset
	end
	p.Parent = model
	return p
end

function ShipBuilder.build(hullType: string, at: CFrame, ownerId: number): Model
	local cfg = ShipConfig.Hulls[hullType]
	assert(cfg, `Unknown hull "{hullType}"`)
	local L, W = cfg.length, cfg.width

	local model = Instance.new("Model")
	model.Name = hullType
	model:SetAttribute("Hull", hullType)
	model:SetAttribute("OwnerId", ownerId)

	-- Root: the walkable deck.
	local hull = part(model, nil, "Hull", Vector3.new(W, 1, L), at, PLANK[1])
	hull.CustomPhysicalProperties = PhysicalProperties.new(0.5, 0.6, 0, 1, 1)
	model.PrimaryPart = hull

	-- Deck planks as stripes (decoration only).
	for i = 0, math.floor(W / 1.6) - 1 do
		part(model, hull, "Plank", Vector3.new(1.4, 0.1, L - 0.6), CFrame.new(-W / 2 + 0.8 + i * 1.6, 0.55, 0), PLANK[(i % 2) + 1], { collide = false })
	end

	-- Body below the deck, and a bow wedge (a wedge's tall side is +Z, so it tapers toward -Z: the bow).
	local bodyLen = L - 4
	part(model, hull, "Body", Vector3.new(W - 0.6, 3, bodyLen), CFrame.new(0, -2, 0), DARK)
	part(model, hull, "Bow", Vector3.new(W - 0.6, 3.6, 4), CFrame.new(0, -1.7, -bodyLen / 2 - 2), DARK, { wedge = true })
	part(model, hull, "BowDeck", Vector3.new(W - 1.6, 1, 3), CFrame.new(0, 0, -L / 2 - 1), PLANK[2])

	-- Rails.
	for _, x in { -1, 1 } do
		part(model, hull, "Rail", Vector3.new(0.6, 1.6, L), CFrame.new(x * (W / 2 - 0.3), 1.3, 0), PLANK[2])
	end
	part(model, hull, "Transom", Vector3.new(W, 1.6, 0.6), CFrame.new(0, 1.3, L / 2 - 0.3), PLANK[2])

	-- Mast and sail.
	local mastZ = -L * 0.1
	local mastH = L * 0.7
	part(model, hull, "Mast", Vector3.new(0.9, mastH, 0.9), CFrame.new(0, mastH / 2 + 0.5, mastZ), DARK)
	part(model, hull, "Yard", Vector3.new(W + 3, 0.6, 0.6), CFrame.new(0, mastH * 0.85, mastZ - 0.4), DARK, { collide = false })
	local sailH = mastH * 0.55
	local sail = part(model, hull, "Sail", Vector3.new(W + 2, sailH, 0.3), CFrame.new(0, mastH * 0.85 - sailH / 2, mastZ - 0.6), SAIL, { collide = false })
	sail.CastShadow = true
	part(model, hull, "SailStripe", Vector3.new(W + 2.05, sailH * 0.16, 0.35), CFrame.new(0, mastH * 0.85 - sailH * 0.45, mastZ - 0.6), SAIL_STRIPE, { collide = false })
	part(model, hull, "Flag", Vector3.new(0.2, 1.4, 2.4), CFrame.new(0, mastH + 1.2, mastZ + 1.2), SAIL_STRIPE, { collide = false })

	-- Helm: a VehicleSeat gives replicated Throttle/Steer from the seated player.
	local helmZ = L / 2 - 3
	local seat = Instance.new("VehicleSeat")
	seat.Name = "Helm"
	seat.Size = Vector3.new(2, 1, 2)
	seat.Color = PLANK[2]
	seat.Material = Enum.Material.SmoothPlastic
	seat.MaxSpeed = 0
	seat.Torque = 0
	seat.HeadsUpDisplay = false
	seat.CFrame = hull.CFrame * CFrame.new(0, 1, helmZ)
	seat.Massless = true
	local seatWeld = Instance.new("WeldConstraint")
	seatWeld.Part0 = hull
	seatWeld.Part1 = seat
	seatWeld.Parent = seat
	seat.Parent = model
	part(model, hull, "Wheel", Vector3.new(0.4, 3, 3), CFrame.new(0, 3, helmZ - 2) * CFrame.Angles(0, math.pi / 2, 0), DARK, { cylinder = true, collide = false })

	-- Cannon placeholders, split between the two sides.
	for i = 1, cfg.slots.cannon do
		local x = if i % 2 == 1 then -1 else 1
		local row = math.ceil(i / 2)
		local z = -L / 4 + (row - 1) * 5
		part(model, hull, "Cannon", Vector3.new(2.6, 1, 1), CFrame.new(x * (W / 2 + 0.6), 1.6, z), IRON, { cylinder = true, collide = false })
	end

	-- Physics drivers (see Shared/Ships/ShipPhysics).
	local attachment = Instance.new("Attachment")
	attachment.Name = "Center"
	attachment.Parent = hull

	local drive = Instance.new("LinearVelocity")
	drive.Name = "Drive"
	drive.Attachment0 = attachment
	drive.RelativeTo = Enum.ActuatorRelativeTo.World
	drive.VelocityConstraintMode = Enum.VelocityConstraintMode.Vector
	drive.MaxForce = 1e7
	drive.VectorVelocity = Vector3.zero
	drive.Parent = hull

	local steer = Instance.new("AlignOrientation")
	steer.Name = "Steer"
	steer.Mode = Enum.OrientationAlignmentMode.OneAttachment
	steer.Attachment0 = attachment
	steer.MaxTorque = 1e8
	steer.Responsiveness = 18
	steer.CFrame = at.Rotation
	steer.Parent = hull

	return model
end

return ShipBuilder
