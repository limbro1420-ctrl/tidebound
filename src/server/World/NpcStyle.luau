--!strict
--[[
	Dresses R15 rigs in the island style: chunky SmoothPlastic pieces welded to the body.
	  villager  tricorn or bandana, a coat with tails, a belt, sometimes a lantern
	  enemy     a bandana or hood, glowing eyes in its element colour, a weapon, a faint aura
	  boss      a crown or horned helm, spiked pauldrons, a cape, a big weapon, a strong aura
	            and a glowing outline
	Also plays Roblox's standard R15 idle / walk / run animations, so NPCs don't stand frozen.
	Dress a rig before ScaleTo, so the pieces scale with it.
]]

local Abilities = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared").Config.Abilities)

local NpcStyle = {}

export type Kind = "villager" | "enemy" | "boss"

-- Roblox's default R15 animations.
local ANIMS = {
	idle = "rbxassetid://507766388",
	walk = "rbxassetid://507777826",
	run = "rbxassetid://507767714",
	slash = "rbxassetid://522635514",
}

local DARK = Color3.fromRGB(40, 32, 30)
local GOLD = Color3.fromRGB(236, 186, 64)
local CLOTH = { Color3.fromRGB(150, 40, 50), Color3.fromRGB(40, 70, 130), Color3.fromRGB(60, 110, 70), Color3.fromRGB(110, 70, 140), Color3.fromRGB(170, 120, 60), Color3.fromRGB(70, 70, 80) }

local function piece(model: Model, attach: BasePart, size: Vector3, offset: CFrame, color: Color3, opts: { wedge: boolean?, ball: boolean?, neon: boolean?, cylinder: boolean? }?): BasePart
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
	p.Name = "Outfit"
	p.Size = size
	p.Color = color
	p.Material = if o.neon then Enum.Material.Neon else Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Massless = true
	p.CastShadow = not o.neon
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

local function tricorn(model: Model, head: BasePart, color: Color3)
	piece(model, head, Vector3.new(2.2, 0.25, 2.2), CFrame.new(0, 0.7, 0), color)
	for i = 0, 2 do
		local a = i * math.pi * 2 / 3
		piece(model, head, Vector3.new(1.6, 0.55, 0.4), CFrame.new(0, 0.85, 0) * CFrame.Angles(0, a, 0) * CFrame.new(0, 0, -0.95) * CFrame.Angles(math.rad(-20), 0, 0), color)
	end
	piece(model, head, Vector3.new(1.2, 0.5, 1.2), CFrame.new(0, 1, 0), color)
	piece(model, head, Vector3.new(0.3, 0.3, 0.1), CFrame.new(0.45, 0.9, -0.8), GOLD) -- badge
end

local function bandana(model: Model, head: BasePart, color: Color3)
	piece(model, head, Vector3.new(1.32, 0.45, 1.32), CFrame.new(0, 0.35, 0), color)
	piece(model, head, Vector3.new(0.3, 0.5, 0.4), CFrame.new(0, 0.2, 0.75) * CFrame.Angles(math.rad(25), 0, 0), color)
end

local function eyes(model: Model, head: BasePart, color: Color3)
	for _, x in { -0.22, 0.22 } do
		piece(model, head, Vector3.new(0.18, 0.12, 0.05), CFrame.new(x, 0.12, -0.6), color, { neon = true })
	end
end

local function coat(model: Model, torso: BasePart, lower: BasePart?, color: Color3)
	piece(model, torso, Vector3.new(2.1, 1.7, 1.15), CFrame.new(0, 0, 0), color)
	piece(model, torso, Vector3.new(0.5, 1.6, 0.1), CFrame.new(0, 0, -0.6), color:Lerp(Color3.new(1, 1, 1), 0.3)) -- lapel
	if lower then
		for _, x in { -0.5, 0.5 } do
			piece(model, lower, Vector3.new(0.8, 1.5, 0.2), CFrame.new(x, -0.7, 0.45) * CFrame.Angles(math.rad(10), 0, 0), color) -- tails
		end
		piece(model, lower, Vector3.new(2.05, 0.3, 1.1), CFrame.new(0, 0.2, 0), DARK) -- belt
		piece(model, lower, Vector3.new(0.4, 0.35, 0.1), CFrame.new(0, 0.2, -0.57), GOLD) -- buckle
	end
end

local function cutlass(model: Model, hand: BasePart, big: boolean)
	local s = if big then 1.8 else 1
	piece(model, hand, Vector3.new(0.15, 0.9 * s, 0.15), CFrame.new(0, -0.3, 0), DARK) -- grip
	piece(model, hand, Vector3.new(0.7 * s, 0.12, 0.25), CFrame.new(0, -0.75 * s, 0), GOLD) -- guard
	piece(model, hand, Vector3.new(0.12, 3 * s, 0.35 * s), CFrame.new(0, -0.8 * s - 1.5 * s, 0), Color3.fromRGB(210, 215, 225)) -- blade
end

local function staff(model: Model, hand: BasePart, color: Color3)
	piece(model, hand, Vector3.new(0.2, 4.5, 0.2), CFrame.new(0, -0.5, 0), DARK)
	piece(model, hand, Vector3.new(0.6, 0.6, 0.6), CFrame.new(0, 1.9, 0) * CFrame.Angles(math.rad(45), 0, math.rad(45)), color, { neon = true })
end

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

function NpcStyle.dress(model: Model, kind: Kind, element: string?, seed: number?)
	local rng = Random.new(seed or 1)
	local head = part(model, "Head")
	local torso = part(model, "UpperTorso")
	local lower = part(model, "LowerTorso")
	local hand = part(model, "RightHand")
	if not head or not torso then
		return
	end
	local elementColor = (element and Abilities.ElementColors[element]) or Color3.fromRGB(255, 80, 70)
	local cloth = CLOTH[rng:NextInteger(1, #CLOTH)]

	-- Hide the default face decal on enemies: glowing eyes replace it.
	if kind ~= "villager" then
		local face = head:FindFirstChildOfClass("Decal")
		if face then
			face.Transparency = 1
		end
	end

	if kind == "villager" then
		if rng:NextNumber() < 0.5 then
			tricorn(model, head, DARK)
		else
			bandana(model, head, cloth)
		end
		coat(model, torso, lower, cloth)
		local left = part(model, "LeftHand")
		if left and rng:NextNumber() < 0.3 then
			piece(model, left, Vector3.new(0.6, 0.8, 0.6), CFrame.new(0, -0.7, 0), Color3.fromRGB(255, 214, 120), { neon = true }) -- lantern
		end
	elseif kind == "enemy" then
		bandana(model, head, cloth:Lerp(Color3.new(0, 0, 0), 0.3))
		eyes(model, head, elementColor)
		if lower then
			piece(model, lower, Vector3.new(2.05, 0.3, 1.1), CFrame.new(0, 0.2, 0), DARK)
		end
		if hand then
			if element and element ~= "physical" and rng:NextNumber() < 0.5 then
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
			piece(model, head, Vector3.new(1.5, 0.3, 1.5), CFrame.new(0, 0.7, 0), GOLD)
			for i = 1, 6 do
				local a = i * math.pi / 3
				piece(model, head, Vector3.new(0.25, 0.7, 0.25), CFrame.new(math.cos(a) * 0.6, 1.1, math.sin(a) * 0.6), elementColor, { neon = true })
			end
		else
			-- A horned helm.
			piece(model, head, Vector3.new(1.4, 0.8, 1.4), CFrame.new(0, 0.4, 0), DARK)
			for _, x in { -1, 1 } do
				piece(model, head, Vector3.new(0.3, 1.2, 0.3), CFrame.new(x * 0.75, 0.9, 0) * CFrame.Angles(0, 0, x * math.rad(-30)), Color3.fromRGB(230, 220, 200))
			end
		end
		for _, x in { -1, 1 } do
			piece(model, torso, Vector3.new(1, 0.5, 1.2), CFrame.new(x * 1.15, 0.7, 0), DARK) -- pauldron
			piece(model, torso, Vector3.new(0.25, 0.7, 0.25), CFrame.new(x * 1.3, 1.15, 0), elementColor, { neon = true }) -- spike
		end
		piece(model, torso, Vector3.new(2.2, 3.4, 0.15), CFrame.new(0, -1.1, 0.7) * CFrame.Angles(math.rad(8), 0, 0), cloth) -- cape
		piece(model, torso, Vector3.new(2.1, 1.7, 1.15), CFrame.new(0, 0, 0), DARK:Lerp(elementColor, 0.2)) -- armour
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

-- Idle / walk / run, switched by the humanoid's speed. Returns a function that plays a swing.
function NpcStyle.animate(humanoid: Humanoid): () -> ()
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if not animator then
		local created = Instance.new("Animator")
		created.Parent = humanoid
		animator = created
	end
	local tracks: { [string]: AnimationTrack } = {}
	for name, id in ANIMS do
		local ok, track = pcall(function()
			local anim = Instance.new("Animation")
			anim.AnimationId = id
			return (animator :: Animator):LoadAnimation(anim)
		end)
		if ok and track then
			tracks[name] = track
		end
	end
	local current: AnimationTrack? = nil
	local function play(name: string)
		local track = tracks[name]
		if not track or track == current then
			return
		end
		if current then
			current:Stop(0.2)
		end
		track.Looped = name ~= "slash"
		track:Play(0.2)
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
			slash:Play(0.05)
		end
	end
end

return NpcStyle
