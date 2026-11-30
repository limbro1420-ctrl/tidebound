--!strict
--[[
	VFX library (design doc, section 12): effects are data, played with Fx.play(name, params).
	Built from pooled Neon parts in the island style: bold shapes, a bright core, fast fades.
	Every power effect gets a faint ring of Old Sky glyph facets: the game's visual signature.

	Quality tiers cap how many effect parts can be alive at once. Faraway effects
	play a simpler version, and Low keeps only the silhouette and colour code.

	name = "<element>_<Kind>" (e.g. "fire_Projectile") or an ultimate's own name ("fire_Meteor").
	params = { from: Vector3, to: Vector3?, radius: number?, width: number?, duration: number?,
	           speed: number?, hostile: boolean? }
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Abilities = require(ReplicatedStorage:WaitForChild("Shared").Config.Abilities)
local Ui = require(script.Parent.Ui)

export type Params = {
	from: Vector3,
	to: Vector3?,
	radius: number?,
	width: number?,
	duration: number?,
	speed: number?,
	hostile: boolean?,
}

local Fx = {}

----------------------------------------------------------------------------
-- quality tiers

local TIER_CAPS = { Low = 40, Medium = 90, High = 180, Ultra = 300 }
local tier = "Medium"
local override: string? = nil
local alive = 0

local function detectTier(): string
	local ok, level = pcall(function()
		return UserSettings():GetService("UserGameSettings").SavedQualityLevel
	end)
	local n = 5
	if ok and level ~= Enum.SavedQualitySetting.Automatic then
		n = tonumber(string.match(tostring(level), "%d+")) or 5
	end
	if n >= 9 then
		return "Ultra"
	elseif n >= 6 then
		return "High"
	elseif n >= 3 then
		return "Medium"
	end
	return "Low"
end

-- Live frame rate pulls the tier down when the device struggles.
local fpsSamples, fpsTime = 0, 0
RunService.RenderStepped:Connect(function(dt)
	fpsSamples += 1
	fpsTime += dt
	if fpsTime >= 5 then
		local fps = fpsSamples / fpsTime
		fpsSamples, fpsTime = 0, 0
		local base = override or detectTier()
		if fps < 30 and base ~= "Low" then
			base = if base == "Ultra" then "High" elseif base == "High" then "Medium" else "Low"
		end
		tier = base
	end
end)
tier = detectTier()

function Fx.setTier(newTier: string?) -- player setting; nil = automatic
	override = newTier
	tier = newTier or detectTier()
end

function Fx.tier(): string
	return tier
end

----------------------------------------------------------------------------
-- parts

local folder = Instance.new("Folder")
folder.Name = "Fx"
folder.Parent = workspace

local pool: { Part } = {}

local function take(): Part?
	if alive >= TIER_CAPS[tier] then
		return nil
	end
	alive += 1
	local p = table.remove(pool)
	if not p then
		local created = Instance.new("Part")
		created.Anchored = true
		created.CanCollide = false
		created.CanQuery = false
		created.CanTouch = false
		created.CastShadow = false
		created.Material = Enum.Material.Neon
		created.TopSurface = Enum.SurfaceType.Smooth
		created.BottomSurface = Enum.SurfaceType.Smooth
		p = created
	end
	local part = p :: Part
	part.Transparency = 0
	part.Shape = Enum.PartType.Block
	part.Parent = folder
	return part
end

local function give(p: Part)
	alive -= 1
	p.Parent = nil
	table.insert(pool, p)
end

-- Spawns a part, tweens it to `goal` over `time`, then returns it to the pool.
local function flash(shape: Enum.PartType, size: Vector3, cf: CFrame, color: Color3, time: number, goal: { [string]: any }, transparency: number?)
	local p = take()
	if not p then
		return
	end
	p.Shape = shape
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Transparency = transparency or 0.1
	local tween = TweenService:Create(p, TweenInfo.new(time, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), goal)
	tween:Play()
	task.delay(time, give, p)
end

local function sphere(at: Vector3, color: Color3, size: number, grow: number, time: number)
	flash(Enum.PartType.Ball, Vector3.one * size, CFrame.new(at), color, time, { Size = Vector3.one * grow, Transparency = 1 })
end

local function ring(at: Vector3, color: Color3, radius: number, time: number, startScale: number?)
	-- A flat cylinder: axis is X, so lay it down.
	local cf = CFrame.new(at) * CFrame.Angles(0, 0, math.pi / 2)
	local s = startScale or 0.2
	flash(Enum.PartType.Cylinder, Vector3.new(0.3, radius * 2 * s, radius * 2 * s), cf, color, time, {
		Size = Vector3.new(0.2, radius * 2, radius * 2),
		Transparency = 1,
	}, 0.35)
end

local function line(a: Vector3, b: Vector3, color: Color3, width: number, time: number)
	local length = (b - a).Magnitude
	if length < 0.1 then
		return
	end
	local cf = CFrame.lookAt((a + b) / 2, b)
	flash(Enum.PartType.Block, Vector3.new(width, width, length), cf, color, time, {
		Size = Vector3.new(width * 0.1, width * 0.1, length),
		Transparency = 1,
	})
end

-- The Old Sky glyph ring: eight small crystal facets turning around a point.
local function glyphs(at: Vector3, color: Color3, radius: number, time: number)
	if tier == "Low" then
		return
	end
	local spin = math.random() * math.pi
	for i = 1, 8 do
		local a = spin + i * math.pi / 4
		local pos = at + Vector3.new(math.cos(a) * radius, 0.3, math.sin(a) * radius)
		local cf = CFrame.new(pos) * CFrame.Angles(0, -a, math.rad(45))
		flash(Enum.PartType.Block, Vector3.new(0.5, 0.5, 1.4), cf, color:Lerp(Color3.new(1, 1, 1), 0.5), time, {
			CFrame = cf * CFrame.new(0, 1.5, 0) * CFrame.Angles(0, math.pi / 2, 0),
			Transparency = 1,
		}, 0.4)
	end
end

local function lightning(a: Vector3, b: Vector3, color: Color3, width: number)
	-- Branching bolt with random midpoints; one frame of full brightness (photosensitivity rule).
	local points = { a }
	local segments = if tier == "Low" then 3 else 7
	for i = 1, segments - 1 do
		local t = i / segments
		local jitter = Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * (a - b).Magnitude * 0.08
		table.insert(points, a:Lerp(b, t) + jitter)
	end
	table.insert(points, b)
	for i = 1, #points - 1 do
		line(points[i], points[i + 1], color, width * 0.4, 0.18)
	end
end

local function shake(at: Vector3, strength: number)
	local camera = workspace.CurrentCamera
	if not camera or (camera.CFrame.Position - at).Magnitude > 120 then
		return
	end
	local humanoid = Players.LocalPlayer.Character and Players.LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return
	end
	task.spawn(function()
		for i = 1, 6 do
			local fall = 1 - i / 6
			humanoid.CameraOffset = Vector3.new(math.random() - 0.5, math.random() - 0.5, 0) * strength * fall
			task.wait(0.016)
		end
		humanoid.CameraOffset = Vector3.zero
	end)
end

----------------------------------------------------------------------------
-- kinds

type Painter = (Params, Color3, boolean) -> () -- params, colour, simple (far away / Low)

local Kinds: { [string]: Painter } = {
	Projectile = function(p, color, simple)
		local to = p.to or p.from
		local speed = p.speed or 150
		local time = math.clamp((to - p.from).Magnitude / speed, 0.05, 2)
		local size = (p.width or 2) * 1.2
		local orb = take()
		if orb then
			orb.Shape = Enum.PartType.Ball
			orb.Size = Vector3.one * size
			orb.CFrame = CFrame.new(p.from)
			orb.Color = color
			local tween = TweenService:Create(orb, TweenInfo.new(time, Enum.EasingStyle.Linear), { CFrame = CFrame.new(to) })
			tween:Play()
			task.delay(time, give, orb)
		end
		if not simple then
			line(p.from, to, color, size * 0.3, time + 0.1)
		end
		task.delay(time, function()
			sphere(to, color, size, (p.radius or 3) * 2, 0.25)
			if p.radius and not simple then
				ring(to, color, p.radius, 0.35)
			end
		end)
	end,

	Strike = function(p, color, simple)
		local to = p.to or p.from
		local dir = (to - p.from) * Vector3.new(1, 0, 1)
		if dir.Magnitude < 0.1 then
			dir = Vector3.zAxis
		end
		local reach = math.max(p.radius or 6, 4)
		local cf = CFrame.lookAt(p.from, p.from + dir.Unit) * CFrame.new(0, 0, -reach * 0.6)
		flash(Enum.PartType.Block, Vector3.new(reach * 1.6, 0.4, 1), cf, color, 0.18, {
			Size = Vector3.new(reach * 2, 0.1, 2.5),
			Transparency = 1,
		})
		if not simple then
			sphere(cf.Position, color, 1, reach, 0.2)
		end
	end,

	Nova = function(p, color, simple)
		local r = p.radius or 12
		sphere(p.from, color, 2, r * 1.4, 0.3)
		ring(p.from - Vector3.new(0, 2.5, 0), if p.hostile then Color3.fromRGB(255, 60, 60) else color, r, 0.45)
		if not simple then
			glyphs(p.from - Vector3.new(0, 2.5, 0), color, r * 0.6, 0.6)
		end
		if r >= 25 then
			shake(p.from, 1.2)
		end
	end,

	Beam = function(p, color, simple)
		local to = p.to or p.from
		local w = p.width or 2
		if color == Abilities.ElementColors.lightning then
			lightning(p.from, to, color, w)
		else
			line(p.from, to, color, w, 0.3)
			if not simple then
				line(p.from, to, Color3.new(1, 1, 1), w * 0.35, 0.15)
			end
		end
		sphere(to, color, w, w * 3, 0.25)
	end,

	Zone = function(p, color, simple)
		local at = p.to or p.from
		local r = p.radius or 12
		local duration = p.duration or 3
		local edge = if p.hostile then Color3.fromRGB(255, 60, 60) else color
		local disc = take()
		if disc then
			disc.Shape = Enum.PartType.Cylinder
			disc.Size = Vector3.new(0.3, r * 2, r * 2)
			disc.CFrame = CFrame.new(at) * CFrame.Angles(0, 0, math.pi / 2)
			disc.Color = color
			disc.Transparency = 0.65
			task.delay(duration, function()
				local fade = TweenService:Create(disc, TweenInfo.new(0.3), { Transparency = 1 })
				fade:Play()
				task.delay(0.3, give, disc)
			end)
		end
		ring(at, edge, r, 0.5, 0.95)
		if not simple then
			local pulses = math.floor(duration / 0.6)
			for i = 0, pulses do
				task.delay(i * 0.6, function()
					sphere(at + Vector3.new((math.random() - 0.5) * r, 0, (math.random() - 0.5) * r), color, 1, r * 0.5, 0.4)
				end)
			end
			glyphs(at, color, r * 0.8, duration)
		end
		if r >= 25 then
			shake(at, 1)
		end
	end,

	Dash = function(p, color, simple)
		local to = p.to or p.from
		line(p.from, to, color, p.width or 3, 0.35)
		if not simple then
			line(p.from, to, Color3.new(1, 1, 1), (p.width or 3) * 0.3, 0.2)
		end
		sphere(to, color, 2, (p.width or 3) * 2.5, 0.25)
	end,

	Buff = function(p, color, simple)
		ring(p.from - Vector3.new(0, 2.5, 0), color, p.radius or 6, 0.6)
		flash(Enum.PartType.Cylinder, Vector3.new(14, 4, 4), CFrame.new(p.from) * CFrame.Angles(0, 0, math.pi / 2), color, 0.5, {
			Size = Vector3.new(20, 1, 1),
			Transparency = 1,
		}, 0.5)
		if not simple then
			glyphs(p.from - Vector3.new(0, 2.5, 0), color, 4, 0.8)
		end
	end,

	Heal = function(p, color, simple)
		local r = p.radius or 20
		ring(p.from - Vector3.new(0, 2.5, 0), color, r, 0.8)
		if not simple then
			for _ = 1, 8 do
				local at = p.from + Vector3.new((math.random() - 0.5) * r, -2, (math.random() - 0.5) * r)
				flash(Enum.PartType.Ball, Vector3.one * 0.8, CFrame.new(at), color, 0.9, { CFrame = CFrame.new(at + Vector3.new(0, 8, 0)), Transparency = 1 })
			end
		end
	end,

	Reveal = function(p, color, _simple)
		ring(p.from, color, math.min(p.radius or 200, 400), 1.2, 0.05)
	end,

	-- Ultimates: a column of light, a huge ring and a camera kick, then the kind's own effect.
	Ultimate = function(p, color, simple)
		local at = p.to or p.from
		flash(Enum.PartType.Cylinder, Vector3.new(300, 8, 8), CFrame.new(at + Vector3.new(0, 150, 0)) * CFrame.Angles(0, 0, math.pi / 2), color, 0.8, {
			Size = Vector3.new(300, 30, 30),
			Transparency = 1,
		}, 0.2)
		ring(at, color, (p.radius or 30) * 1.3, 0.9, 0.1)
		if not simple then
			glyphs(at, color, (p.radius or 30) * 0.7, 1.2)
			sphere(at, Color3.new(1, 1, 1), 4, 20, 0.15)
		end
		shake(at, 2)
	end,

	-- Explosions in three sizes, reused by cannons and abilities.
	Explosion = function(p, _color, simple)
		local r = p.radius or 8
		sphere(p.from, Color3.fromRGB(255, 240, 200), 1, r * 1.2, 0.12)
		sphere(p.from, Color3.fromRGB(255, 140, 50), 2, r * 2, 0.35)
		if not simple then
			ring(p.from, Color3.fromRGB(90, 80, 75), r * 1.5, 0.8)
		end
		shake(p.from, r / 8)
	end,

	Splash = function(p, _color, simple)
		local r = p.radius or 4
		flash(Enum.PartType.Cylinder, Vector3.new(r * 2, r, r), CFrame.new(p.from + Vector3.new(0, r, 0)) * CFrame.Angles(0, 0, math.pi / 2), Color3.fromRGB(220, 245, 255), 0.5, {
			Size = Vector3.new(r * 4, r * 0.3, r * 0.3),
			Transparency = 1,
		}, 0.2)
		if not simple then
			ring(p.from, Color3.new(1, 1, 1), r * 1.5, 0.6)
		end
	end,

	Hit = function(p, color, simple)
		sphere(p.from, color, 0.6, 3.5, 0.15)
		-- Damage numbers pop over the target.
		local amount = (p :: any).amount
		if type(amount) == "number" and not simple and not Ui.isHidden() then
			local big = (p :: any).crit == true
			Ui.floatText(p.from, tostring(math.floor(amount)), if big then Color3.fromRGB(255, 120, 80) else color:Lerp(Color3.new(1, 1, 1), 0.5), big)
		end
	end,
}

local STANDARD = {
	Projectile = true,
	Strike = true,
	Nova = true,
	Beam = true,
	Zone = true,
	Dash = true,
	Buff = true,
	Heal = true,
	Reveal = true,
	Explosion = true,
	Splash = true,
	Hit = true,
}

-- kind: the ability kind behind an ultimate's custom fx name, so both play.
function Fx.play(name: string, params: Params, kind: string?)
	local element, suffix = string.match(name, "^(%w+)_(%w+)$")
	local tint = (params :: any).tint
	local color = if typeof(tint) == "Color3" then tint else Abilities.ElementColors[element or ""] or Color3.new(1, 1, 1)
	local camera = workspace.CurrentCamera
	local far = camera and (camera.CFrame.Position - params.from).Magnitude > 250
	local simple = tier == "Low" or far == true

	if suffix and STANDARD[suffix] then
		Kinds[suffix](params, color, simple)
		return
	end
	-- A named ultimate: the big flourish plus its kind's effect.
	Kinds.Ultimate(params, color, simple)
	local base = kind and Kinds[kind]
	if base then
		base(params, color, simple)
	end
end

return Fx
