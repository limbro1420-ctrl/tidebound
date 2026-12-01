--!strict
--[[
	Dresses R15 rigs in the island style: chunky SmoothPlastic pieces welded to the body.
	  villager  a body built from a HumanoidDescription (skin tone, height, build), then hair,
	            brows, beards, earrings, eyepatches or spectacles, sleeves and boots, and an
	            outfit and hand tools that match the villager's job (a Cook's toque, apron and
	            ladle; a Smith's leather apron and hammer; a Lookout's spyglass...)
	  enemy     headgear, glowing eyes in its element colour, straps, boots, a weapon, an aura
	  boss      a crown or horned helm, spiked pauldrons, a cape, a big weapon, a strong aura
	            and a glowing outline
	Also plays Roblox's standard R15 idle / walk / run animations and the default emotes
	(wave, point, cheer, laugh, dance), so NPCs never stand frozen.
	Dress a rig before ScaleTo, so the pieces scale with it.
]]

local Abilities = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared").Config.Abilities)

local NpcStyle = {}

export type Kind = "villager" | "enemy" | "boss"

-- Roblox's default R15 animations and emotes.
local ANIMS = {
	idle = "rbxassetid://507766388",
	walk = "rbxassetid://507777826",
	run = "rbxassetid://507767714",
	slash = "rbxassetid://522635514",
}
local EMOTES = {
	wave = "rbxassetid://507770239",
	point = "rbxassetid://507770453",
	cheer = "rbxassetid://507770677",
	laugh = "rbxassetid://507770818",
	dance = "rbxassetid://507771019",
}

local rgb = Color3.fromRGB
local DARK = rgb(40, 32, 30)
local GOLD = rgb(236, 186, 64)
local STEEL = rgb(150, 156, 166)
local LEATHER = rgb(112, 72, 44)
local CLOTH = { rgb(150, 40, 50), rgb(40, 70, 130), rgb(60, 110, 70), rgb(110, 70, 140), rgb(170, 120, 60), rgb(70, 70, 80), rgb(30, 110, 120), rgb(190, 90, 40) }
local SKIN = {
	rgb(255, 224, 196), rgb(241, 194, 160), rgb(224, 172, 130), rgb(198, 144, 102), rgb(176, 120, 82),
	rgb(150, 98, 64), rgb(122, 78, 50), rgb(98, 62, 40), rgb(78, 50, 34), rgb(232, 190, 150),
}
local HAIR = { rgb(28, 22, 20), rgb(58, 38, 26), rgb(96, 62, 36), rgb(140, 64, 34), rgb(214, 176, 96), rgb(150, 150, 150), rgb(232, 230, 224), rgb(186, 98, 40) }
local SHIRT = { rgb(232, 222, 200), rgb(200, 210, 222), rgb(170, 60, 60), rgb(70, 100, 150), rgb(90, 130, 90), rgb(214, 180, 110), rgb(120, 90, 140), rgb(220, 220, 220) }
local PANTS = { rgb(70, 60, 55), rgb(60, 70, 96), rgb(110, 90, 66), rgb(50, 50, 56), rgb(130, 110, 80) }

local function piece(model: Model, attach: BasePart, size: Vector3, offset: CFrame, color: Color3, opts: { wedge: boolean?, ball: boolean?, neon: boolean?, cylinder: boolean?, name: string?, transparency: number?, material: Enum.Material? }?): BasePart
	local o = opts or {}
	local p: BasePart
	if o.wedge then
		p = Instance.new("WedgePart")
	else
		local part = Instance.new("Part")
		if o.ball then
			part.Shape = Enum.PartType.Ball
		elseif o.cylinder then
			part.Shape = Enum.PartType.Cylinder
		end
		p = part
	end
	p.Name = o.name or "Outfit"
	p.Size = size
	p.Color = color
	p.Material = if o.neon then Enum.Material.Neon else (o.material or Enum.Material.SmoothPlastic)
	p.Transparency = o.transparency or 0
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Massless = true
	p.CastShadow = not o.neon and size.Magnitude > 0.8 -- tiny trims don't need shadows
	p.CFrame = attach.CFrame * offset
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = attach
	weld.Part1 = p
	weld.Parent = p
	p.Parent = model
	return p
end

local function part(model: Model, name: string): BasePart?
	local p = model:FindFirstChild(name)
	return if p and p:IsA("BasePart") then p else nil
end

local function pickFrom<T>(rng: Random, list: { T }): T
	return list[rng:NextInteger(1, #list)]
end

----------------------------------------------------------------------------
-- headwear

local function tricorn(model: Model, head: BasePart, color: Color3, feather: Color3?)
	piece(model, head, Vector3.new(2.2, 0.25, 2.2), CFrame.new(0, 0.7, 0), color)
	for i = 0, 2 do
		local a = i * math.pi * 2 / 3
		piece(model, head, Vector3.new(1.6, 0.55, 0.4), CFrame.new(0, 0.85, 0) * CFrame.Angles(0, a, 0) * CFrame.new(0, 0, -0.95) * CFrame.Angles(math.rad(-20), 0, 0), color)
	end
	piece(model, head, Vector3.new(1.2, 0.5, 1.2), CFrame.new(0, 1, 0), color)
	piece(model, head, Vector3.new(0.3, 0.3, 0.1), CFrame.new(0.45, 0.9, -0.8), GOLD) -- badge
	if feather then
		piece(model, head, Vector3.new(0.18, 1.3, 0.35), CFrame.new(-0.55, 1.35, 0.2) * CFrame.Angles(math.rad(-25), 0, math.rad(20)), feather)
	end
end

local function bandana(model: Model, head: BasePart, color: Color3)
	piece(model, head, Vector3.new(1.32, 0.45, 1.32), CFrame.new(0, 0.35, 0), color, { name = "Cloth" })
	piece(model, head, Vector3.new(0.3, 0.5, 0.4), CFrame.new(0, 0.2, 0.75) * CFrame.Angles(math.rad(25), 0, 0), color, { name = "Cloth" })
end

local function strawHat(model: Model, head: BasePart, band: Color3)
	local straw = rgb(226, 196, 120)
	piece(model, head, Vector3.new(0.18, 2.8, 2.8), CFrame.new(0, 0.62, 0) * CFrame.Angles(0, 0, math.pi / 2), straw, { cylinder = true })
	piece(model, head, Vector3.new(0.7, 1.35, 1.35), CFrame.new(0, 0.95, 0) * CFrame.Angles(0, 0, math.pi / 2), straw, { cylinder = true })
	piece(model, head, Vector3.new(0.2, 1.38, 1.38), CFrame.new(0, 0.78, 0) * CFrame.Angles(0, 0, math.pi / 2), band, { cylinder = true })
end

local function wideHat(model: Model, head: BasePart, color: Color3, feather: Color3)
	piece(model, head, Vector3.new(0.15, 2.6, 2.6), CFrame.new(0, 0.66, 0) * CFrame.Angles(0, 0, math.pi / 2), color, { cylinder = true })
	piece(model, head, Vector3.new(1.3, 0.75, 1.3), CFrame.new(0, 1.05, 0), color)
	piece(model, head, Vector3.new(1.34, 0.18, 1.34), CFrame.new(0, 0.78, 0), GOLD)
	piece(model, head, Vector3.new(0.18, 1.4, 0.4), CFrame.new(0.6, 1.3, 0.25) * CFrame.Angles(math.rad(-30), 0, math.rad(-25)), feather)
end

local function toque(model: Model, head: BasePart)
	local white = rgb(248, 248, 244)
	piece(model, head, Vector3.new(0.35, 1.3, 1.3), CFrame.new(0, 0.72, 0) * CFrame.Angles(0, 0, math.pi / 2), white, { cylinder = true })
	piece(model, head, Vector3.new(1.0, 1.4, 1.4), CFrame.new(0, 1.35, 0) * CFrame.Angles(0, 0, math.pi / 2), white, { cylinder = true })
	piece(model, head, Vector3.new(1.5, 1.5, 1.5), CFrame.new(0, 1.95, 0), white, { ball = true })
end

local function flatCap(model: Model, head: BasePart, color: Color3)
	piece(model, head, Vector3.new(1.34, 0.4, 1.34), CFrame.new(0, 0.6, 0.02), color, { name = "Cloth" })
	piece(model, head, Vector3.new(1.1, 0.12, 0.6), CFrame.new(0, 0.45, -0.85) * CFrame.Angles(math.rad(-10), 0, 0), color:Lerp(DARK, 0.3))
end

local function headscarf(model: Model, head: BasePart, color: Color3)
	piece(model, head, Vector3.new(1.36, 0.7, 1.36), CFrame.new(0, 0.42, 0.04), color, { name = "Cloth" })
	piece(model, head, Vector3.new(0.5, 0.9, 0.2), CFrame.new(0.2, -0.1, 0.72) * CFrame.Angles(math.rad(15), 0, math.rad(10)), color, { name = "Cloth" })
end

local function hood(model: Model, head: BasePart, color: Color3)
	piece(model, head, Vector3.new(1.5, 1.4, 1.45), CFrame.new(0, 0.2, 0.1), color, { name = "Cloth" })
	piece(model, head, Vector3.new(0.9, 0.9, 0.6), CFrame.new(0, 0.55, 0.55) * CFrame.Angles(math.rad(35), 0, 0), color, { name = "Cloth" })
	-- Leave the face open: a dark inset so it reads as a cowl, not a box.
	piece(model, head, Vector3.new(1.0, 0.9, 0.05), CFrame.new(0, 0.05, -0.74), color:Lerp(DARK, 0.65))
end

----------------------------------------------------------------------------
-- faces and hair

local function hair(model: Model, head: BasePart, style: string, color: Color3, hatted: boolean)
	local o = { name = "Hair" }
	if style == "bald" then
		return
	end
	-- The back and sides show under any hat; the top only without one.
	if not hatted then
		piece(model, head, Vector3.new(1.28, 0.38, 1.28), CFrame.new(0, 0.52, 0.04), color, o)
	end
	piece(model, head, Vector3.new(1.26, 0.85, 0.3), CFrame.new(0, 0.2, 0.52), color, o)
	for _, x in { -0.6, 0.6 } do
		piece(model, head, Vector3.new(0.14, 0.55, 0.7), CFrame.new(x, 0.3, 0.2), color, o)
	end
	if style == "long" then
		piece(model, head, Vector3.new(1.3, 1.5, 0.34), CFrame.new(0, -0.45, 0.55), color, o)
		for _, x in { -0.62, 0.62 } do
			piece(model, head, Vector3.new(0.18, 1.2, 0.55), CFrame.new(x, -0.25, 0.3), color, o)
		end
	elseif style == "ponytail" then
		piece(model, head, Vector3.new(0.4, 1.3, 0.4), CFrame.new(0, -0.15, 0.85) * CFrame.Angles(math.rad(20), 0, 0), color, o)
		piece(model, head, Vector3.new(0.5, 0.18, 0.5), CFrame.new(0, 0.42, 0.72), DARK)
	elseif style == "bun" then
		piece(model, head, Vector3.new(0.75, 0.75, 0.75), CFrame.new(0, 0.62, 0.55), color, { ball = true, name = "Hair" })
	elseif style == "curly" and not hatted then
		for i = 0, 5 do
			local a = i * math.pi / 3
			piece(model, head, Vector3.new(0.6, 0.6, 0.6), CFrame.new(math.cos(a) * 0.45, 0.68, math.sin(a) * 0.45 + 0.05), color, { ball = true, name = "Hair" })
		end
	elseif style == "mohawk" and not hatted then
		piece(model, head, Vector3.new(0.3, 0.6, 1.3), CFrame.new(0, 0.85, 0.05), color, o)
	elseif style == "braids" then
		for _, x in { -0.5, 0.5 } do
			piece(model, head, Vector3.new(0.28, 1.4, 0.28), CFrame.new(x, -0.5, 0.35), color, o)
			piece(model, head, Vector3.new(0.32, 0.18, 0.32), CFrame.new(x, -1.15, 0.35), rgb(170, 40, 50))
		end
	end
end

local function brows(model: Model, head: BasePart, color: Color3, mood: number)
	for _, x in { -1, 1 } do
		-- mood > 0 lifts the outer ends (cheerful), < 0 drops them (stern).
		piece(model, head, Vector3.new(0.3, 0.07, 0.05), CFrame.new(x * 0.21, 0.3, -0.6) * CFrame.Angles(0, 0, x * math.rad(mood * 14)), color, { name = "Face" })
	end
end

local function beard(model: Model, head: BasePart, style: string, color: Color3)
	local o = { name = "Face" }
	if style == "full" then
		piece(model, head, Vector3.new(1.0, 0.55, 0.32), CFrame.new(0, -0.42, -0.46), color, o)
		piece(model, head, Vector3.new(0.6, 0.35, 0.28), CFrame.new(0, -0.78, -0.4), color, o)
		for _, x in { -0.52, 0.52 } do
			piece(model, head, Vector3.new(0.16, 0.6, 0.5), CFrame.new(x, -0.15, -0.25), color, o)
		end
	elseif style == "goatee" then
		piece(model, head, Vector3.new(0.35, 0.4, 0.2), CFrame.new(0, -0.55, -0.55), color, o)
	end
	if style ~= "none" then
		piece(model, head, Vector3.new(0.62, 0.12, 0.12), CFrame.new(0, -0.17, -0.62), color, o) -- moustache
	end
end

local function eyes(model: Model, head: BasePart, color: Color3)
	for _, x in { -0.22, 0.22 } do
		piece(model, head, Vector3.new(0.18, 0.12, 0.05), CFrame.new(x, 0.12, -0.6), color, { neon = true })
	end
end

----------------------------------------------------------------------------
-- body pieces

local function coat(model: Model, torso: BasePart, lower: BasePart?, color: Color3)
	local s = torso.Size
	piece(model, torso, Vector3.new(s.X + 0.1, s.Y + 0.1, s.Z + 0.15), CFrame.new(0, 0, 0), color, { name = "Cloth" })
	piece(model, torso, Vector3.new(0.5, s.Y, 0.1), CFrame.new(0, 0, -s.Z / 2 - 0.1), color:Lerp(Color3.new(1, 1, 1), 0.3)) -- lapel
	for i = 0, 2 do
		piece(model, torso, Vector3.new(0.14, 0.14, 0.06), CFrame.new(0.38, 0.45 - i * 0.45, -s.Z / 2 - 0.12), GOLD) -- buttons
	end
	if lower then
		for _, x in { -0.5, 0.5 } do
			piece(model, lower, Vector3.new(0.8, 1.5, 0.2), CFrame.new(x, -0.7, 0.45) * CFrame.Angles(math.rad(10), 0, 0), color, { name = "Cloth" }) -- tails
		end
	end
end

local function belt(model: Model, lower: BasePart, buckle: Color3)
	local s = lower.Size
	piece(model, lower, Vector3.new(s.X + 0.06, 0.3, s.Z + 0.1), CFrame.new(0, 0.2, 0), DARK)
	piece(model, lower, Vector3.new(0.4, 0.35, 0.1), CFrame.new(0, 0.2, -s.Z / 2 - 0.07), buckle)
end

local function vest(model: Model, torso: BasePart, color: Color3)
	local s = torso.Size
	for _, x in { -1, 1 } do
		piece(model, torso, Vector3.new(s.X * 0.38, s.Y + 0.05, s.Z + 0.12), CFrame.new(x * s.X * 0.31, 0, 0), color, { name = "Cloth" })
	end
	piece(model, torso, Vector3.new(s.X + 0.08, s.Y + 0.05, 0.12), CFrame.new(0, 0, s.Z / 2 + 0.03), color, { name = "Cloth" })
end

local function apron(model: Model, torso: BasePart, lower: BasePart?, color: Color3)
	local s = torso.Size
	piece(model, torso, Vector3.new(s.X * 0.7, s.Y * 0.75, 0.08), CFrame.new(0, -s.Y * 0.1, -s.Z / 2 - 0.06), color)
	if lower then
		piece(model, lower, Vector3.new(s.X * 0.75, 1.9, 0.08), CFrame.new(0, -0.75, -lower.Size.Z / 2 - 0.08), color)
	end
	for _, x in { -1, 1 } do
		piece(model, torso, Vector3.new(0.12, 0.12, s.Z + 0.2), CFrame.new(x * s.X * 0.3, s.Y * 0.45, 0), color:Lerp(DARK, 0.3)) -- straps
	end
end

local function sash(model: Model, torso: BasePart, color: Color3)
	local s = torso.Size
	piece(model, torso, Vector3.new(0.4, s.Y * 1.35, s.Z + 0.22), CFrame.new(0, 0, 0) * CFrame.Angles(0, 0, math.rad(38)), color, { name = "Cloth" })
end

local function satchel(model: Model, torso: BasePart, lower: BasePart?, color: Color3)
	local s = torso.Size
	piece(model, torso, Vector3.new(0.22, s.Y * 1.35, s.Z + 0.18), CFrame.new(0, 0, 0) * CFrame.Angles(0, 0, math.rad(-38)), LEATHER)
	if lower then
		piece(model, lower, Vector3.new(0.4, 0.75, 0.9), CFrame.new(lower.Size.X / 2 + 0.2, -0.1, 0), color)
		piece(model, lower, Vector3.new(0.42, 0.25, 0.92), CFrame.new(lower.Size.X / 2 + 0.21, 0.2, 0), color:Lerp(DARK, 0.3))
	end
end

local function scarf(model: Model, torso: BasePart, color: Color3)
	local s = torso.Size
	piece(model, torso, Vector3.new(s.X * 0.6, 0.4, s.Z + 0.3), CFrame.new(0, s.Y / 2 + 0.05, 0), color, { name = "Cloth" })
	piece(model, torso, Vector3.new(0.4, 0.9, 0.12), CFrame.new(0.3, s.Y / 2 - 0.45, -s.Z / 2 - 0.12) * CFrame.Angles(0, 0, math.rad(8)), color, { name = "Cloth" })
end

local function sleeves(model: Model, color: Color3)
	for _, name in { "LeftUpperArm", "RightUpperArm" } do
		local arm = part(model, name)
		if arm then
			local s = arm.Size
			piece(model, arm, Vector3.new(s.X + 0.08, s.Y * 0.8, s.Z + 0.08), CFrame.new(0, s.Y * 0.1, 0), color, { name = "Cloth" })
		end
	end
end

local function boots(model: Model, color: Color3)
	for _, side in { "Left", "Right" } do
		local foot = part(model, side .. "Foot")
		local shin = part(model, side .. "LowerLeg")
		if foot then
			local s = foot.Size
			piece(model, foot, Vector3.new(s.X + 0.1, s.Y + 0.12, s.Z + 0.14), CFrame.new(0, 0.03, -0.03), color)
		end
		if shin then
			local s = shin.Size
			piece(model, shin, Vector3.new(s.X + 0.1, s.Y * 0.5, s.Z + 0.1), CFrame.new(0, -s.Y * 0.25, 0), color)
			piece(model, shin, Vector3.new(s.X + 0.16, 0.18, s.Z + 0.16), CFrame.new(0, 0, 0), color:Lerp(Color3.new(0, 0, 0), 0.25)) -- cuff
		end
	end
end

----------------------------------------------------------------------------
-- tools (hands point down -Y while the arm hangs)

local function cutlass(model: Model, hand: BasePart, big: boolean)
	local s = if big then 1.8 else 1
	piece(model, hand, Vector3.new(0.15, 0.9 * s, 0.15), CFrame.new(0, -0.3, 0), DARK) -- grip
	piece(model, hand, Vector3.new(0.7 * s, 0.12, 0.25), CFrame.new(0, -0.75 * s, 0), GOLD) -- guard
	piece(model, hand, Vector3.new(0.12, 3 * s, 0.35 * s), CFrame.new(0, -0.8 * s - 1.5 * s, 0), rgb(210, 215, 225), { material = Enum.Material.Metal }) -- blade
end

local function staff(model: Model, hand: BasePart, color: Color3)
	piece(model, hand, Vector3.new(0.2, 4.5, 0.2), CFrame.new(0, -0.5, 0), DARK)
	piece(model, hand, Vector3.new(0.6, 0.6, 0.6), CFrame.new(0, 1.9, 0) * CFrame.Angles(math.rad(45), 0, math.rad(45)), color, { neon = true })
end

local VERTICAL = CFrame.Angles(0, 0, math.pi / 2) -- a Cylinder's axis is X; this stands it along Y

local TOOLS: { [string]: (Model, BasePart?, BasePart?, Random) -> () } = {
	spyglass = function(model, right)
		if right then
			piece(model, right, Vector3.new(1.6, 0.32, 0.32), CFrame.new(0, -0.7, -0.1) * VERTICAL, rgb(196, 150, 60), { cylinder = true, material = Enum.Material.Metal })
			piece(model, right, Vector3.new(0.6, 0.4, 0.4), CFrame.new(0, -1.6, -0.1) * VERTICAL, LEATHER, { cylinder = true })
		end
	end,
	ladle = function(model, right)
		if right then
			piece(model, right, Vector3.new(0.12, 1.6, 0.12), CFrame.new(0, -0.6, 0), STEEL, { material = Enum.Material.Metal })
			piece(model, right, Vector3.new(0.55, 0.55, 0.55), CFrame.new(0, -1.45, -0.12), STEEL, { ball = true, material = Enum.Material.Metal })
		end
	end,
	hammer = function(model, right)
		if right then
			piece(model, right, Vector3.new(0.18, 1.7, 0.18), CFrame.new(0, -0.55, 0), LEATHER)
			piece(model, right, Vector3.new(0.5, 0.5, 1.05), CFrame.new(0, -1.4, 0), rgb(70, 72, 78), { material = Enum.Material.Metal })
		end
	end,
	mallet = function(model, right)
		if right then
			piece(model, right, Vector3.new(0.18, 1.5, 0.18), CFrame.new(0, -0.5, 0), LEATHER)
			piece(model, right, Vector3.new(1.1, 0.6, 0.6), CFrame.new(0, -1.3, 0) * CFrame.Angles(0, math.pi / 2, 0), rgb(150, 110, 70), { cylinder = true, material = Enum.Material.Wood })
		end
	end,
	oar = function(model, right)
		if right then
			piece(model, right, Vector3.new(0.2, 5.5, 0.2), CFrame.new(0, 0.6, 0), rgb(150, 110, 70), { material = Enum.Material.Wood })
			piece(model, right, Vector3.new(0.12, 1.6, 0.7), CFrame.new(0, -2.6, 0), rgb(130, 92, 58), { material = Enum.Material.Wood })
		end
	end,
	basket = function(model, _right, left)
		if left then
			piece(model, left, Vector3.new(1.1, 0.7, 0.85), CFrame.new(0, -0.9, 0), rgb(190, 150, 90), { material = Enum.Material.Fabric })
			piece(model, left, Vector3.new(0.12, 0.9, 0.12), CFrame.new(0, -0.35, 0), rgb(160, 120, 70))
			for _, x in { -0.25, 0.2 } do
				piece(model, left, Vector3.new(0.5, 0.5, 0.5), CFrame.new(x, -0.55, 0.1), rgb(80, 170, 80), { ball = true })
			end
			piece(model, left, Vector3.new(0.3, 0.3, 0.3), CFrame.new(0.05, -0.5, -0.2), rgb(220, 90, 120), { ball = true })
		end
	end,
	net = function(model, right, left)
		if left then
			piece(model, left, Vector3.new(1.7, 1.8, 0.06), CFrame.new(0, -1.1, 0), rgb(214, 196, 150), { transparency = 0.35, material = Enum.Material.Fabric })
			for i = 0, 2 do
				piece(model, left, Vector3.new(0.18, 0.18, 0.18), CFrame.new(-0.6 + i * 0.6, -1.95, 0), rgb(240, 240, 240), { ball = true }) -- floats
			end
		end
		if right then
			piece(model, right, Vector3.new(0.08, 0.7, 0.08), CFrame.new(0, -0.45, 0), STEEL) -- netting needle
		end
	end,
	ledger = function(model, _right, left)
		if left then
			piece(model, left, Vector3.new(0.9, 1.1, 0.28), CFrame.new(0, -0.7, 0), rgb(120, 40, 40), { material = Enum.Material.Leather })
			piece(model, left, Vector3.new(0.8, 1.0, 0.3), CFrame.new(0.06, -0.7, 0), rgb(240, 232, 210))
		end
	end,
	candle = function(model, right, left)
		if left then
			piece(model, left, Vector3.new(0.6, 0.8, 0.6), CFrame.new(0, -0.7, 0), rgb(255, 214, 120), { neon = true, name = "Lantern" })
			piece(model, left, Vector3.new(0.7, 0.12, 0.7), CFrame.new(0, -0.25, 0), DARK)
		end
		if right then
			piece(model, right, Vector3.new(0.25, 0.9, 0.25), CFrame.new(0, -0.6, 0), rgb(250, 240, 220))
			piece(model, right, Vector3.new(0.12, 0.2, 0.12), CFrame.new(0, -1.15, 0), rgb(255, 200, 90), { neon = true })
		end
	end,
	rope = function(model, _right, _left)
		local torso = part(model, "UpperTorso")
		if torso then
			piece(model, torso, Vector3.new(0.4, 1.7, 1.7), CFrame.new(0, -0.05, torso.Size.Z / 2 + 0.22) * CFrame.Angles(0, math.pi / 2, 0), rgb(196, 170, 120), { cylinder = true, material = Enum.Material.Fabric })
			piece(model, torso, Vector3.new(0.42, 0.9, 0.9), CFrame.new(0, -0.05, torso.Size.Z / 2 + 0.22) * CFrame.Angles(0, math.pi / 2, 0), rgb(150, 126, 86), { cylinder = true })
		end
	end,
	compass = function(model, right)
		local lower = part(model, "LowerTorso")
		if lower then
			piece(model, lower, Vector3.new(0.12, 0.55, 0.55), CFrame.new(-lower.Size.X / 2 - 0.08, 0.05, -0.2), GOLD, { cylinder = true, material = Enum.Material.Metal })
		end
		if right then
			piece(model, right, Vector3.new(0.15, 2.4, 0.15), CFrame.new(0, -0.4, 0), rgb(120, 86, 58)) -- walking stick
		end
	end,
	sheathed = function(model)
		local lower = part(model, "LowerTorso")
		if lower then
			piece(model, lower, Vector3.new(0.18, 2.4, 0.42), CFrame.new(-lower.Size.X / 2 - 0.15, -1.0, 0.1) * CFrame.Angles(math.rad(-20), 0, 0), LEATHER)
			piece(model, lower, Vector3.new(0.5, 0.12, 0.25), CFrame.new(-lower.Size.X / 2 - 0.15, 0.2, -0.32) * CFrame.Angles(math.rad(-20), 0, 0), GOLD)
		end
	end,
	crate = function(model, _right, _left)
		local torso = part(model, "UpperTorso")
		if torso then
			piece(model, torso, Vector3.new(1.4, 1.2, 1.2), CFrame.new(-0.9, torso.Size.Y / 2 + 0.5, 0.1) * CFrame.Angles(0, 0.3, 0), rgb(150, 110, 70), { material = Enum.Material.WoodPlanks })
		end
	end,
}

-- Each job: headwear, body garment, tools, and the brow mood that suits it.
local JOBS: { [string]: { hats: { string }, body: string, tools: { string }, mood: number, boots: boolean?, patch: boolean?, specs: boolean? } } = {
	Captain = { hats = { "tricornFeather" }, body = "captain", tools = { "sheathed", "spyglass" }, mood = -0.5, boots = true, patch = true },
	Dockhand = { hats = { "bandana", "none", "flatCap" }, body = "vest", tools = { "crate" }, mood = 0.4, patch = true },
	["Net-mender"] = { hats = { "straw", "headscarf" }, body = "vest", tools = { "net" }, mood = 0.6 },
	Lookout = { hats = { "tricorn", "bandana" }, body = "coat", tools = { "spyglass" }, mood = -0.3, boots = true, patch = true },
	Cook = { hats = { "toque" }, body = "apron", tools = { "ladle" }, mood = 1 },
	Trader = { hats = { "wide", "tricorn" }, body = "coat", tools = { "ledger" }, mood = 0.8, boots = true, specs = true },
	Cartwright = { hats = { "flatCap", "none" }, body = "leather", tools = { "mallet" }, mood = 0.2, boots = true },
	Herbalist = { hats = { "headscarf", "straw", "none" }, body = "satchel", tools = { "basket" }, mood = 0.7 },
	Smith = { hats = { "bandana", "none" }, body = "leather", tools = { "hammer" }, mood = -0.6, boots = true },
	Scout = { hats = { "hood", "bandana" }, body = "scout", tools = { "compass" }, mood = -0.2, boots = true },
	Ferrier = { hats = { "straw", "flatCap" }, body = "vest", tools = { "oar" }, mood = 0.3 },
	Chandler = { hats = { "none", "flatCap" }, body = "vest", tools = { "candle" }, mood = 0.5, specs = true },
	Ropemaker = { hats = { "straw", "bandana", "none" }, body = "vest", tools = { "rope" }, mood = 0.1 },
}

----------------------------------------------------------------------------

local function aura(attach: BasePart, color: Color3, strength: number)
	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = "Aura"
	emitter.Rate = 3 * strength
	emitter.Lifetime = NumberRange.new(0.8, 1.4)
	emitter.Speed = NumberRange.new(1, 3)
	emitter.SpreadAngle = Vector2.new(180, 180)
	emitter.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.4 * strength), NumberSequenceKeypoint.new(1, 0) })
	emitter.Transparency = NumberSequence.new(0.3, 1)
	emitter.LightEmission = 0.8
	emitter.Color = ColorSequence.new(color)
	emitter.Parent = attach
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = 6 + 4 * strength
	light.Brightness = 0.6 * strength
	light.Parent = attach
end

-- A villager's body: skin tone, height and build, shirt and trousers. Deterministic per seed.
function NpcStyle.villagerDescription(seed: number): HumanoidDescription
	local rng = Random.new(seed)
	local desc = Instance.new("HumanoidDescription")
	local skin = pickFrom(rng, SKIN)
	desc.HeadColor, desc.LeftArmColor, desc.RightArmColor = skin, skin, skin
	desc.TorsoColor = pickFrom(rng, SHIRT)
	local pants = pickFrom(rng, PANTS)
	desc.LeftLegColor, desc.RightLegColor = pants, pants
	desc.HeightScale = rng:NextNumber(0.9, 1.08)
	desc.WidthScale = rng:NextNumber(0.85, 1.1)
	desc.DepthScale = rng:NextNumber(0.9, 1.05)
	desc.HeadScale = 1 -- headwear is sized for the standard head
	desc.BodyTypeScale = rng:NextNumber(0, 0.3)
	desc.ProportionScale = rng:NextNumber(0, 0.6)
	return desc
end

local HATS: { [string]: (Model, BasePart, Color3) -> () } = {
	tricorn = function(m, h, _c)
		tricorn(m, h, DARK)
	end,
	tricornFeather = function(m, h, c)
		tricorn(m, h, DARK, c)
	end,
	bandana = bandana,
	straw = strawHat,
	wide = function(m, h, c)
		wideHat(m, h, rgb(70, 50, 40), c)
	end,
	toque = function(m, h, _c)
		toque(m, h)
	end,
	flatCap = flatCap,
	headscarf = headscarf,
	hood = hood,
}

local function dressVillager(model: Model, rng: Random, job: string, head: BasePart, torso: BasePart, lower: BasePart?)
	local spec = JOBS[job] or JOBS.Dockhand
	local cloth = pickFrom(rng, CLOTH)
	local hairColor = pickFrom(rng, HAIR)
	local hatName = pickFrom(rng, spec.hats)
	if hatName ~= "toque" and hatName ~= "tricornFeather" and rng:NextNumber() < 0.2 then
		hatName = "none" -- now and then, show the hair
	end
	local hatted = hatName ~= "none"
	local styles = { "crop", "long", "ponytail", "bun", "curly", "bald", "mohawk", "braids" }
	hair(model, head, pickFrom(rng, styles), hairColor, hatted)
	brows(model, head, hairColor:Lerp(DARK, 0.4), spec.mood + rng:NextNumber(-0.4, 0.4))
	if rng:NextNumber() < 0.4 then
		beard(model, head, if rng:NextNumber() < 0.6 then "full" else "goatee", hairColor)
	end
	if hatted then
		HATS[hatName](model, head, cloth)
	end
	if spec.patch and rng:NextNumber() < 0.35 then
		piece(model, head, Vector3.new(0.32, 0.28, 0.06), CFrame.new(0.22, 0.12, -0.63), DARK, { name = "Face" })
		piece(model, head, Vector3.new(1.27, 0.07, 1.27), CFrame.new(0, 0.18, 0) * CFrame.Angles(0, 0, math.rad(-12)), DARK)
	elseif spec.specs or rng:NextNumber() < 0.08 then
		for _, x in { -0.22, 0.22 } do
			piece(model, head, Vector3.new(0.05, 0.3, 0.3), CFrame.new(x, 0.12, -0.63) * CFrame.Angles(0, math.pi / 2, 0), GOLD, { cylinder = true, transparency = 0.2 })
		end
	end
	if rng:NextNumber() < 0.3 then
		for _, x in { -0.62, 0.62 } do
			piece(model, head, Vector3.new(0.16, 0.16, 0.16), CFrame.new(x, -0.15, 0), GOLD, { ball = true, name = "Face" })
		end
	end

	local colors = model:FindFirstChildOfClass("BodyColors")
	sleeves(model, (if colors then colors.TorsoColor3 else torso.Color):Lerp(Color3.new(1, 1, 1), 0.1))
	local body = spec.body
	if body == "captain" then
		coat(model, torso, lower, rgb(30, 40, 80))
		sash(model, torso, rgb(170, 40, 50))
		for _, x in { -1, 1 } do
			piece(model, torso, Vector3.new(0.7, 0.2, 0.9), CFrame.new(x * (torso.Size.X / 2 + 0.05), torso.Size.Y / 2, 0), GOLD) -- epaulettes
		end
	elseif body == "coat" then
		coat(model, torso, lower, cloth)
	elseif body == "vest" then
		vest(model, torso, cloth)
	elseif body == "apron" then
		apron(model, torso, lower, rgb(246, 244, 236))
	elseif body == "leather" then
		apron(model, torso, lower, LEATHER)
	elseif body == "satchel" then
		satchel(model, torso, lower, rgb(150, 110, 70))
	elseif body == "scout" then
		scarf(model, torso, cloth)
		satchel(model, torso, lower, rgb(90, 80, 60))
	end
	if lower then
		belt(model, lower, if body == "captain" then GOLD else rgb(190, 170, 120))
	end
	if spec.boots or rng:NextNumber() < 0.4 then
		boots(model, if rng:NextNumber() < 0.5 then rgb(60, 40, 28) else rgb(30, 28, 30))
	end
	local right, left = part(model, "RightHand"), part(model, "LeftHand")
	for _, tool in spec.tools do
		TOOLS[tool](model, right, left, rng)
	end
end

-- The villager jobs this module can dress (QuestService picks names from the same list).
NpcStyle.Jobs = { "Dockhand", "Net-mender", "Lookout", "Cook", "Trader", "Cartwright", "Herbalist", "Smith", "Scout", "Ferrier", "Chandler", "Ropemaker" }

function NpcStyle.dress(model: Model, kind: Kind, element: string?, seed: number?, job: string?)
	local rng = Random.new(seed or 1)
	local head = part(model, "Head")
	local torso = part(model, "UpperTorso")
	local lower = part(model, "LowerTorso")
	local hand = part(model, "RightHand")
	if not head or not torso then
		return
	end
	local elementColor = (element and Abilities.ElementColors[element]) or rgb(255, 80, 70)
	local cloth = pickFrom(rng, CLOTH)

	-- Hide the default face decal on enemies: glowing eyes replace it.
	if kind ~= "villager" then
		local face = head:FindFirstChildOfClass("Decal")
		if face then
			face.Transparency = 1
		end
	end

	if kind == "villager" then
		dressVillager(model, rng, job or "Dockhand", head, torso, lower)
	elseif kind == "enemy" then
		local dark = cloth:Lerp(Color3.new(0, 0, 0), 0.3)
		local caster = element ~= nil and element ~= "physical" and rng:NextNumber() < 0.5
		local roll = rng:NextNumber()
		if caster then
			hood(model, head, dark)
		elseif roll < 0.45 then
			bandana(model, head, dark)
		elseif roll < 0.7 then
			-- A dented iron skull-cap.
			piece(model, head, Vector3.new(1.36, 0.55, 1.36), CFrame.new(0, 0.45, 0), STEEL, { material = Enum.Material.Metal })
			piece(model, head, Vector3.new(0.2, 0.6, 0.12), CFrame.new(0, 0.05, -0.68), STEEL, { material = Enum.Material.Metal }) -- nose guard
		else
			hair(model, head, "mohawk", pickFrom(rng, HAIR), false)
		end
		eyes(model, head, elementColor)
		if rng:NextNumber() < 0.5 then
			piece(model, head, Vector3.new(0.06, 0.45, 0.05), CFrame.new(-0.25, 0.1, -0.61) * CFrame.Angles(0, 0, math.rad(20)), rgb(150, 60, 60), { name = "Face" }) -- scar
		end
		if lower then
			belt(model, lower, STEEL)
		end
		satchel(model, torso, lower, dark)
		-- One rough shoulder guard.
		piece(model, torso, Vector3.new(0.95, 0.45, 1.15), CFrame.new(-torso.Size.X / 2 - 0.05, torso.Size.Y / 2 - 0.05, 0) * CFrame.Angles(0, 0, math.rad(15)), LEATHER)
		sleeves(model, dark)
		boots(model, rgb(40, 32, 30))
		if hand then
			if caster then
				staff(model, hand, elementColor)
			else
				cutlass(model, hand, false)
			end
		end
		aura(torso, elementColor, 1)
	else -- boss
		eyes(model, head, elementColor)
		if rng:NextNumber() < 0.5 then
			-- A crown of glowing spikes.
			piece(model, head, Vector3.new(1.5, 0.3, 1.5), CFrame.new(0, 0.7, 0), GOLD, { material = Enum.Material.Metal })
			for i = 1, 6 do
				local a = i * math.pi / 3
				piece(model, head, Vector3.new(0.25, 0.7, 0.25), CFrame.new(math.cos(a) * 0.6, 1.1, math.sin(a) * 0.6), elementColor, { neon = true })
			end
		else
			-- A horned helm.
			piece(model, head, Vector3.new(1.4, 0.8, 1.4), CFrame.new(0, 0.4, 0), DARK, { material = Enum.Material.Metal })
			for _, x in { -1, 1 } do
				piece(model, head, Vector3.new(0.3, 1.2, 0.3), CFrame.new(x * 0.75, 0.9, 0) * CFrame.Angles(0, 0, x * math.rad(-30)), rgb(230, 220, 200))
			end
		end
		for _, x in { -1, 1 } do
			piece(model, torso, Vector3.new(1, 0.5, 1.2), CFrame.new(x * 1.15, 0.7, 0), DARK, { material = Enum.Material.Metal }) -- pauldron
			piece(model, torso, Vector3.new(0.25, 0.7, 0.25), CFrame.new(x * 1.3, 1.15, 0), elementColor, { neon = true }) -- spike
		end
		piece(model, torso, Vector3.new(2.2, 3.4, 0.15), CFrame.new(0, -1.1, 0.7) * CFrame.Angles(math.rad(8), 0, 0), cloth, { name = "Cloth" }) -- cape
		piece(model, torso, Vector3.new(2.1, 1.7, 1.15), CFrame.new(0, 0, 0), DARK:Lerp(elementColor, 0.2), { material = Enum.Material.Metal }) -- armour
		piece(model, torso, Vector3.new(0.7, 0.7, 0.1), CFrame.new(0, 0.1, -0.62) * CFrame.Angles(0, 0, math.rad(45)), elementColor, { neon = true }) -- chest gem
		if lower then
			belt(model, lower, GOLD)
		end
		boots(model, DARK)
		if hand then
			cutlass(model, hand, true)
		end
		aura(torso, elementColor, 2.5)
		local outline = Instance.new("Highlight")
		outline.FillTransparency = 1
		outline.OutlineColor = elementColor
		outline.OutlineTransparency = 0.2
		outline.DepthMode = Enum.HighlightDepthMode.Occluded
		outline.Parent = model
	end
end

----------------------------------------------------------------------------
-- player weapons: what each Sea Discipline holds

local function blade(model: Model, hand: BasePart, length: number, tint: Color3?)
	piece(model, hand, Vector3.new(0.16, 0.8, 0.16), CFrame.new(0, -0.35, 0), DARK) -- grip
	piece(model, hand, Vector3.new(0.6, 0.12, 0.26), CFrame.new(0, -0.78, 0), GOLD, { material = Enum.Material.Metal }) -- guard
	piece(model, hand, Vector3.new(0.1, length, 0.32), CFrame.new(0, -0.84 - length / 2, -0.04), tint or rgb(214, 220, 230), { material = Enum.Material.Metal })
end

local WEAPONS: { [string]: (Model, BasePart?, BasePart?, BasePart?) -> () } = {
	blade = function(gear, right)
		if right then
			blade(gear, right, 2.8)
		end
	end,
	triple_blade = function(gear, right, left, torso)
		if right then
			blade(gear, right, 2.8)
		end
		if left then
			blade(gear, left, 2.8)
		end
		if torso then
			-- The third blade hangs at the shoulder, edge glowing faintly.
			local s = torso.Size
			piece(gear, torso, Vector3.new(0.12, 3, 0.34), CFrame.new(s.X / 2 + 0.25, 0.9, s.Z / 2 + 0.2) * CFrame.Angles(0, 0, math.rad(-25)), rgb(190, 225, 255), { material = Enum.Material.Metal })
			piece(gear, torso, Vector3.new(0.6, 0.12, 0.26), CFrame.new(s.X / 2 - 0.35, -0.45, s.Z / 2 + 0.2) * CFrame.Angles(0, 0, math.rad(-25)), GOLD)
			local glow = piece(gear, torso, Vector3.new(0.05, 2.6, 0.06), CFrame.new(s.X / 2 + 0.33, 0.95, s.Z / 2 + 0.2) * CFrame.Angles(0, 0, math.rad(-25)), rgb(150, 210, 255), { neon = true })
			glow.Transparency = 0.3
		end
	end,
	gun = function(gear, right)
		if right then
			piece(gear, right, Vector3.new(0.22, 0.7, 0.3), CFrame.new(0, -0.4, 0.05) * CFrame.Angles(math.rad(-15), 0, 0), LEATHER) -- grip
			piece(gear, right, Vector3.new(0.2, 0.2, 1.4), CFrame.new(0, -0.75, -0.55), rgb(70, 72, 78), { material = Enum.Material.Metal }) -- barrel
			piece(gear, right, Vector3.new(0.12, 0.12, 0.12), CFrame.new(0, -0.62, -1.2), GOLD) -- muzzle ring
		end
	end,
	fist = function(gear, right, left)
		for _, hand in { right, left } do
			if hand then
				local s = hand.Size
				piece(gear, hand, Vector3.new(s.X + 0.12, s.Y * 0.7, s.Z + 0.12), CFrame.new(0, 0.05, 0), rgb(236, 226, 200), { material = Enum.Material.Fabric }) -- wraps
				piece(gear, hand, Vector3.new(s.X + 0.16, 0.12, s.Z + 0.16), CFrame.new(0, -s.Y * 0.3, 0), GOLD, { material = Enum.Material.Metal }) -- knuckle band
			end
		end
	end,
	harpoon = function(gear, right)
		if right then
			piece(gear, right, Vector3.new(0.18, 6, 0.18), CFrame.new(0, -0.6, 0), rgb(130, 92, 58), { material = Enum.Material.Wood })
			piece(gear, right, Vector3.new(0.12, 1.1, 0.4), CFrame.new(0, -4, 0), rgb(200, 205, 215), { wedge = true, material = Enum.Material.Metal })
			piece(gear, right, Vector3.new(0.3, 0.3, 0.3), CFrame.new(0, 2.3, 0), rgb(196, 170, 120), { ball = true }) -- rope knot
		end
	end,
}

-- Replaces whatever weapon the character holds with the one for this Sea Discipline.
function NpcStyle.equipWeapon(character: Model?, discipline: string?)
	if not character then
		return
	end
	local old = character:FindFirstChild("DisciplineGear")
	if old then
		old:Destroy()
	end
	local build = discipline and WEAPONS[discipline]
	if not build then
		return
	end
	local gear = Instance.new("Model")
	gear.Name = "DisciplineGear"
	-- R15 hands, or R6 arms.
	local right = part(character, "RightHand") or part(character, "Right Arm")
	local left = part(character, "LeftHand") or part(character, "Left Arm")
	local torso = part(character, "UpperTorso") or part(character, "Torso")
	build(gear, right, left, torso)
	gear.Parent = character
end

----------------------------------------------------------------------------
-- animation

local emoteTracks: { [Humanoid]: { [string]: AnimationTrack } } = setmetatable({}, { __mode = "k" }) :: any

local function load(animator: Animator, id: string): AnimationTrack?
	local ok, track = pcall(function()
		local anim = Instance.new("Animation")
		anim.AnimationId = id
		return animator:LoadAnimation(anim)
	end)
	return if ok then track else nil
end

-- Idle / walk / run, switched by the humanoid's speed. Returns a function that plays a swing.
-- withEmotes also loads the default emotes for NpcStyle.emote.
function NpcStyle.animate(humanoid: Humanoid, withEmotes: boolean?): () -> ()
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if not animator then
		local created = Instance.new("Animator")
		created.Parent = humanoid
		animator = created
	end
	local tracks: { [string]: AnimationTrack } = {}
	for name, id in ANIMS do
		tracks[name] = load(animator :: Animator, id)
	end
	if withEmotes then
		local emotes = {}
		for name, id in EMOTES do
			local track = load(animator :: Animator, id)
			if track then
				track.Looped = false
				track.Priority = Enum.AnimationPriority.Action
				emotes[name] = track
			end
		end
		emoteTracks[humanoid] = emotes
	end
	local current: AnimationTrack? = nil
	local function play(name: string)
		local track = tracks[name]
		if not track or track == current then
			return
		end
		if current then
			current:Stop(0.25)
		end
		track.Looped = name ~= "slash"
		-- Small speed differences keep a crowd from moving in lockstep.
		track:Play(0.25, 1, if name == "idle" then 0.9 + math.random() * 0.2 else 1)
		current = track
	end
	play("idle")
	humanoid.Running:Connect(function(speed)
		if speed > 17 then
			play("run")
		elseif speed > 1 then
			play("walk")
		else
			play("idle")
		end
	end)
	return function()
		local slash = tracks.slash
		if slash then
			slash.Priority = Enum.AnimationPriority.Action
			slash:Play(0.05)
		end
	end
end

-- Plays a default emote once (wave, point, cheer, laugh, dance). Needs animate(h, true).
function NpcStyle.emote(humanoid: Humanoid, name: string, seconds: number?)
	local tracks = emoteTracks[humanoid]
	local track = tracks and tracks[name]
	if not track then
		return
	end
	for _, other in tracks do
		if other ~= track and other.IsPlaying then
			other:Stop(0.2)
		end
	end
	track:Play(0.2)
	if seconds then
		task.delay(seconds, function()
			if track.IsPlaying then
				track:Stop(0.4)
			end
		end)
	end
end

return NpcStyle
