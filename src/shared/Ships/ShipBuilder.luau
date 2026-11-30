--!strict
--[[
	Builds a ship from a saved ShipBuild (Shared/Config/ShipParts) in the island house style:
	flat-shaded SmoothPlastic blocks with two-tone planks. Shared, so the Shipwright can show a
	holographic preview on the client.

	Every part carries a "Section" attribute (Bow, Stern, Port, Starboard, Mast), so cannon hits
	know what they struck. Cannon seats are Seats named "Cannon" with Slot and Side attributes.
	The deck part "Hull" is the root; everything else is welded to it and massless.
]]

local ShipConfig = require(script.Parent.Parent.Config.ShipConfig)
local ShipParts = require(script.Parent.Parent.Config.ShipParts)

type Build = ShipParts.ShipBuild

local DARK = Color3.fromRGB(78, 56, 42)
local IRON = Color3.fromRGB(58, 60, 66)
local GOLD = Color3.fromRGB(236, 186, 64)

local ShipBuilder = {}

type Ctx = { model: Model, root: BasePart?, L: number, W: number, preview: boolean }

type Opts = { wedge: boolean?, cylinder: boolean?, ball: boolean?, collide: boolean?, neon: boolean?, section: string? }

local function part(ctx: Ctx, name: string, size: Vector3, offset: CFrame, color: Color3, opts: Opts?): BasePart
	local o: Opts = opts or {}
	local p: BasePart
	if o.wedge then
		p = Instance.new("WedgePart")
	else
		local block = Instance.new("Part")
		if o.cylinder then
			block.Shape = Enum.PartType.Cylinder
		elseif o.ball then
			block.Shape = Enum.PartType.Ball
		end
		p = block
	end
	p.Name = name
	p.Size = size
	p.Color = color
	p.Material = if o.neon then Enum.Material.Neon else Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.CanCollide = if o.collide == nil then true else o.collide
	p.CanTouch = false
	-- Which section a hit on this part damages: from its name, or from where it sits.
	local section = o.section
	if not section then
		local z = offset.Position.Z
		local x = offset.Position.X
		if z < -ctx.L / 4 then
			section = "Bow"
		elseif z > ctx.L / 4 then
			section = "Stern"
		else
			section = if x < 0 then "Port" else "Starboard"
		end
	end
	p:SetAttribute("Section", section)

	if ctx.preview then
		-- Holographic frame for the Shipwright.
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.Material = Enum.Material.ForceField
	end
	if ctx.root then
		p.CFrame = ctx.root.CFrame * offset
		if not ctx.preview then
			p.Anchored = false
			p.Massless = true
			local weld = Instance.new("WeldConstraint")
			weld.Part0 = ctx.root
			weld.Part1 = p
			weld.Parent = p
		end
	else
		p.CFrame = offset
		if not ctx.preview then
			p.Anchored = false
		end
	end
	p.Parent = ctx.model
	return p
end

local function mastPositions(hull: string, L: number): { number }
	if hull == "Skiff" or hull == "Sloop" then
		return { -L * 0.1 }
	elseif hull == "Brigantine" then
		return { -L * 0.2, L * 0.12 }
	end
	return { -L * 0.25, 0, L * 0.22 }
end

local function sail(ctx: Ctx, build: Build, z: number, mastH: number)
	local W = ctx.W
	local a = ShipParts.Colors[build.sail.colorA] or ShipParts.Colors[1]
	local b = ShipParts.Colors[build.sail.colorB] or ShipParts.Colors[2]
	local opts = { collide = false, section = "Mast" }
	local style = build.sail.style
	if build.legendary == "wingsails_of_highmere" then
		style = "wing"
	end
	if style == "lateen" then
		local h = mastH * 0.7
		part(ctx, "Sail", Vector3.new(0.3, h, W * 0.9), CFrame.new(0, mastH * 0.25 + h / 2, z + W * 0.45) * CFrame.Angles(0, math.pi, 0), a, { wedge = true, collide = false, section = "Mast" })
		part(ctx, "SailStripe", Vector3.new(0.35, h * 0.12, W * 0.5), CFrame.new(0, mastH * 0.35, z + W * 0.25), b, opts)
	elseif style == "wing" then
		for _, side in { -1, 1 } do
			part(ctx, "Sail", Vector3.new(W * 0.55, mastH * 0.5, 0.3), CFrame.new(side * W * 0.3, mastH * 0.65, z - 0.6) * CFrame.Angles(0, side * math.rad(18), side * math.rad(-8)), a, opts)
			part(ctx, "SailStripe", Vector3.new(W * 0.56, mastH * 0.08, 0.35), CFrame.new(side * W * 0.3, mastH * 0.5, z - 0.6) * CFrame.Angles(0, side * math.rad(18), side * math.rad(-8)), b, opts)
		end
	else
		local h = mastH * 0.55
		part(ctx, "Yard", Vector3.new(W + 3, 0.6, 0.6), CFrame.new(0, mastH * 0.85, z - 0.4), DARK, opts)
		part(ctx, "Sail", Vector3.new(W + 2, h, 0.3), CFrame.new(0, mastH * 0.85 - h / 2, z - 0.6), a, opts)
		part(ctx, "SailStripe", Vector3.new(W + 2.05, h * 0.16, 0.35), CFrame.new(0, mastH * 0.85 - h * 0.45, z - 0.6), b, opts)
	end
end

local FIGUREHEADS: { [string]: (Ctx, number) -> () } = {
	plain = function() end,
	gull = function(ctx, z)
		part(ctx, "Figurehead", Vector3.new(0.8, 0.8, 2), CFrame.new(0, 1.2, z), Color3.fromRGB(240, 240, 240), { collide = false, section = "Bow" })
		for _, s in { -1, 1 } do
			part(ctx, "Figurehead", Vector3.new(2.5, 0.2, 1), CFrame.new(s * 1.4, 1.5, z + 0.3) * CFrame.Angles(0, 0, s * math.rad(20)), Color3.fromRGB(240, 240, 240), { collide = false, section = "Bow" })
		end
	end,
	mermaid = function(ctx, z)
		part(ctx, "Figurehead", Vector3.new(2.6, 1, 1), CFrame.new(0, 0.8, z) * CFrame.Angles(0, math.pi / 2, math.rad(30)), Color3.fromRGB(90, 200, 190), { cylinder = true, collide = false, section = "Bow" })
		part(ctx, "Figurehead", Vector3.new(1, 1, 1), CFrame.new(0, 2, z - 0.4), Color3.fromRGB(230, 190, 150), { ball = true, collide = false, section = "Bow" })
	end,
	kraken = function(ctx, z)
		part(ctx, "Figurehead", Vector3.new(2, 2, 2), CFrame.new(0, 1.2, z), Color3.fromRGB(110, 60, 120), { ball = true, collide = false, section = "Bow" })
		for i = 1, 4 do
			part(ctx, "Figurehead", Vector3.new(0.4, 0.4, 2.4), CFrame.new((i - 2.5) * 0.6, 0.2, z - 1) * CFrame.Angles(math.rad(-30), 0, 0), Color3.fromRGB(110, 60, 120), { collide = false, section = "Bow" })
		end
	end,
	roc = function(ctx, z)
		part(ctx, "Figurehead", Vector3.new(1.2, 1.2, 2.4), CFrame.new(0, 1.4, z), Color3.fromRGB(140, 220, 200), { wedge = true, collide = false, section = "Bow" })
	end,
}

function ShipBuilder.build(build: Build, at: CFrame, ownerId: number, preview: boolean?): Model
	local cfg = ShipConfig.Hulls[build.hull] or ShipConfig.Hulls.Skiff
	local material = ShipParts.Materials[build.material] or ShipParts.Materials.driftoak
	local L, W = cfg.length, cfg.width
	local plankA = material.color
	local plankB = material.color:Lerp(Color3.new(0, 0, 0), 0.18)

	local model = Instance.new("Model")
	model.Name = build.hull
	model:SetAttribute("Hull", build.hull)
	model:SetAttribute("OwnerId", ownerId)

	local ctx: Ctx = { model = model, root = nil, L = L, W = W, preview = preview == true }

	-- Root: the walkable deck.
	local hull = part(ctx, "Hull", Vector3.new(W, 1, L), at, plankA, { section = "Port" })
	if not preview then
		hull.CustomPhysicalProperties = PhysicalProperties.new(0.5, 0.6, 0, 1, 1)
	end
	model.PrimaryPart = hull
	ctx.root = hull

	for i = 0, math.floor(W / 1.6) - 1 do
		part(ctx, "Plank", Vector3.new(1.4, 0.1, L - 0.6), CFrame.new(-W / 2 + 0.8 + i * 1.6, 0.55, 0), if i % 2 == 0 then plankA else plankB, { collide = false })
	end

	-- Body below the deck, the bow wedge (tall side +Z, so it tapers to the bow at -Z), and rails.
	local bodyLen = L - 4
	local depth = 2 + W * 0.12
	part(ctx, "BodyBow", Vector3.new(W - 0.6, depth, bodyLen / 3), CFrame.new(0, -depth / 2 - 0.5, -bodyLen / 3), DARK, { section = "Bow" })
	part(ctx, "BodyPort", Vector3.new((W - 0.6) / 2, depth, bodyLen / 3), CFrame.new(-(W - 0.6) / 4, -depth / 2 - 0.5, 0), DARK, { section = "Port" })
	part(ctx, "BodyStarboard", Vector3.new((W - 0.6) / 2, depth, bodyLen / 3), CFrame.new((W - 0.6) / 4, -depth / 2 - 0.5, 0), DARK, { section = "Starboard" })
	part(ctx, "BodyStern", Vector3.new(W - 0.6, depth, bodyLen / 3), CFrame.new(0, -depth / 2 - 0.5, bodyLen / 3), DARK, { section = "Stern" })
	part(ctx, "Bow", Vector3.new(W - 0.6, depth + 0.6, 4), CFrame.new(0, -depth / 2 - 0.2, -bodyLen / 2 - 2), DARK, { wedge = true, section = "Bow" })
	part(ctx, "BowDeck", Vector3.new(W - 1.6, 1, 3), CFrame.new(0, 0, -L / 2 - 1), plankB, { section = "Bow" })
	for _, x in { -1, 1 } do
		part(ctx, "Rail", Vector3.new(0.6, 1.6, L), CFrame.new(x * (W / 2 - 0.3), 1.3, 0), plankB, { section = if x < 0 then "Port" else "Starboard" })
	end
	part(ctx, "Transom", Vector3.new(W, 1.6, 0.6), CFrame.new(0, 1.3, L / 2 - 0.3), plankB, { section = "Stern" })
	if L >= 40 then
		-- Raised quarterdeck at the stern on bigger hulls.
		part(ctx, "Quarterdeck", Vector3.new(W, 3, L * 0.2), CFrame.new(0, 1.5, L / 2 - L * 0.1), plankB, { section = "Stern" })
	end

	-- Masts and sails.
	local mastH = math.min(L * 0.7, 46)
	for _, z in mastPositions(build.hull, L) do
		part(ctx, "Mast", Vector3.new(0.9 + W * 0.03, mastH, 0.9 + W * 0.03), CFrame.new(0, mastH / 2 + 0.5, z), DARK, { section = "Mast" })
		sail(ctx, build, z, mastH)
	end
	local flagColor = ShipParts.Colors[build.sail.colorB] or ShipParts.Colors[2]
	part(ctx, "Flag", Vector3.new(0.2, 1.4, 2.4), CFrame.new(0, mastH + 1.2, mastPositions(build.hull, L)[1] + 1.2), flagColor, { collide = false, section = "Mast" })

	-- Figurehead.
	local figure = FIGUREHEADS[build.figurehead] or FIGUREHEADS.plain
	figure(ctx, -L / 2 - 3)

	-- Helm: a VehicleSeat gives replicated Throttle/Steer from the seated player.
	local helmZ = L / 2 - 3 - (if L >= 40 then 2 else 0)
	local helmY = if L >= 40 then 3.5 else 1
	if preview then
		part(ctx, "Helm", Vector3.new(2, 1, 2), CFrame.new(0, helmY, helmZ), plankB, { section = "Stern" })
	else
		local seat = Instance.new("VehicleSeat")
		seat.Name = "Helm"
		seat.Size = Vector3.new(2, 1, 2)
		seat.Color = plankB
		seat.Material = Enum.Material.SmoothPlastic
		seat.MaxSpeed = 0
		seat.Torque = 0
		seat.HeadsUpDisplay = false
		seat.CFrame = hull.CFrame * CFrame.new(0, helmY, helmZ)
		seat.Massless = true
		seat:SetAttribute("Section", "Stern")
		local seatWeld = Instance.new("WeldConstraint")
		seatWeld.Part0 = hull
		seatWeld.Part1 = seat
		seatWeld.Parent = seat
		seat.Parent = model
	end
	part(ctx, "Wheel", Vector3.new(0.4, 3, 3), CFrame.new(0, helmY + 2, helmZ - 2) * CFrame.Angles(0, math.pi / 2, 0), DARK, { cylinder = true, collide = false, section = "Stern" })

	-- Cannons, split between the sides, each with a gunner's seat behind it.
	for i = 1, cfg.slots.cannon do
		local cannonId = build.cannons[tostring(i)]
		if cannonId then
			local side = if i % 2 == 1 then -1 else 1
			local row = math.ceil(i / 2)
			local rows = math.ceil(cfg.slots.cannon / 2)
			local z = -L * 0.35 + (row - 1) * (L * 0.7 / math.max(1, rows - 1))
			if rows == 1 then
				z = 0
			end
			local section = if side < 0 then "Port" else "Starboard"
			local barrel = part(ctx, "Cannon", Vector3.new(2.8, 1, 1), CFrame.new(side * (W / 2 + 0.6), 1.6, z), if cannonId == "relic_cannon" then GOLD else IRON, { cylinder = true, collide = false, section = section })
			barrel:SetAttribute("Slot", i)
			if not preview then
				local seat = Instance.new("Seat")
				seat.Name = "CannonSeat"
				seat.Size = Vector3.new(1.6, 0.6, 1.6)
				seat.Transparency = 0.6
				seat.Color = DARK
				seat.CFrame = hull.CFrame * CFrame.new(side * (W / 2 - 2), 0.9, z) * CFrame.Angles(0, side * math.pi / 2, 0)
				seat.Massless = true
				seat:SetAttribute("Slot", i)
				seat:SetAttribute("CannonType", cannonId)
				seat:SetAttribute("Side", side)
				seat:SetAttribute("Section", section)
				local weld = Instance.new("WeldConstraint")
				weld.Part0 = hull
				weld.Part1 = seat
				weld.Parent = seat
				seat.Parent = model
			end
		end
	end

	-- Cabins: small deck houses along the centre line.
	local cabinIndex = 0
	for i = 1, cfg.slots.cabin do
		if build.cabins[tostring(i)] then
			cabinIndex += 1
			local z = L * 0.15 - (cabinIndex - 1) * 6
			part(ctx, "Cabin", Vector3.new(W * 0.45, 4, 5), CFrame.new(0, 2.5, z), plankB, { section = if cabinIndex % 2 == 0 then "Port" else "Starboard" })
			part(ctx, "CabinRoof", Vector3.new(W * 0.5, 0.6, 5.6), CFrame.new(0, 4.8, z), DARK, { section = "Port" })
		end
	end

	-- Decorations.
	for i = 1, cfg.slots.deco do
		local decor = build.decor[tostring(i)]
		local z = -L * 0.4 + (i - 1) * (L * 0.8 / math.max(1, cfg.slots.deco - 1))
		local side = if i % 2 == 0 then 1 else -1
		if decor == "lanterns" then
			part(ctx, "Lantern", Vector3.new(0.8, 1, 0.8), CFrame.new(side * (W / 2 - 0.3), 2.6, z), Color3.fromRGB(255, 214, 120), { neon = true, collide = false })
		elseif decor == "rigging_lights" then
			for k = 1, 3 do
				part(ctx, "RiggingLight", Vector3.new(0.5, 0.5, 0.5), CFrame.new(side * k * W * 0.12, mastH * (0.4 + k * 0.12), z * 0.3), Color3.fromRGB(255, 230, 160), { neon = true, collide = false, section = "Mast" })
			end
		elseif decor == "flag" then
			part(ctx, "Flag", Vector3.new(0.2, 1.6, 2.6), CFrame.new(side * (W / 2 - 0.3), 4, z), flagColor, { collide = false })
		elseif decor == "trophy" then
			part(ctx, "Trophy", Vector3.new(2, 2, 2), CFrame.new(0, 1.5, -L / 2 + 2) * CFrame.Angles(0, math.rad(45), 0), GOLD, { collide = false, section = "Bow" })
		elseif decor == "deck_props" then
			part(ctx, "Crate", Vector3.new(2.2, 2.2, 2.2), CFrame.new(side * W * 0.25, 1.6, z), plankB)
		elseif decor == "wake_trail" and not preview then
			local a0 = Instance.new("Attachment")
			a0.Position = Vector3.new(-W / 2, -1, L / 2)
			a0.Parent = hull
			local a1 = Instance.new("Attachment")
			a1.Position = Vector3.new(W / 2, -1, L / 2)
			a1.Parent = hull
			local trail = Instance.new("Trail")
			trail.Attachment0 = a0
			trail.Attachment1 = a1
			trail.Lifetime = 1.5
			trail.Color = ColorSequence.new(Color3.fromRGB(220, 245, 255))
			trail.Transparency = NumberSequence.new(0.3, 1)
			trail.LightEmission = 0.5
			trail.Parent = hull
		end
	end

	-- Legendary component visuals.
	local legendary = build.legendary
	if legendary == "stormheart_core" then
		part(ctx, "Stormheart", Vector3.new(2, 2, 2), CFrame.new(0, 1.8, L * 0.05) * CFrame.Angles(math.rad(45), 0, math.rad(45)), Color3.fromRGB(150, 230, 255), { neon = true, collide = false })
	elseif legendary == "leviathan_spine_keel" then
		part(ctx, "Keel", Vector3.new(1.2, 2, L * 0.9), CFrame.new(0, -depth - 1.4, 0), Color3.fromRGB(40, 70, 90), { section = "Bow" })
	elseif legendary == "hollowbones_lantern" then
		part(ctx, "GhostLantern", Vector3.new(1.4, 2, 1.4), CFrame.new(0, 2, L * 0.3), Color3.fromRGB(150, 255, 200), { neon = true, collide = false, section = "Stern" })
	elseif legendary == "sun_kings_figurehead" then
		part(ctx, "SunFigure", Vector3.new(0.4, 3.6, 3.6), CFrame.new(0, 1.6, -L / 2 - 3.4) * CFrame.Angles(0, math.pi / 2, 0), GOLD, { cylinder = true, neon = true, collide = false, section = "Bow" })
	elseif legendary == "everfrost_ram" then
		part(ctx, "Ram", Vector3.new(W * 0.5, 2.4, 4), CFrame.new(0, -1, -L / 2 - 4) * CFrame.Angles(0, math.pi, 0), Color3.fromRGB(170, 220, 255), { wedge = true, section = "Bow" })
	end

	if not preview then
		-- Physics drivers (see Shared/Ships/ShipPhysics).
		local attachment = Instance.new("Attachment")
		attachment.Name = "Center"
		attachment.Parent = hull

		local drive = Instance.new("LinearVelocity")
		drive.Name = "Drive"
		drive.Attachment0 = attachment
		drive.RelativeTo = Enum.ActuatorRelativeTo.World
		drive.VelocityConstraintMode = Enum.VelocityConstraintMode.Vector
		drive.MaxForce = 1e7 * (L / 22)
		drive.VectorVelocity = Vector3.zero
		drive.Parent = hull

		local steer = Instance.new("AlignOrientation")
		steer.Name = "Steer"
		steer.Mode = Enum.OrientationAlignmentMode.OneAttachment
		steer.Attachment0 = attachment
		steer.MaxTorque = 1e8 * (L / 22) ^ 2
		steer.Responsiveness = 18
		steer.CFrame = at.Rotation
		steer.Parent = hull
	end

	return model
end

return ShipBuilder
