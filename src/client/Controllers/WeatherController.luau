--!strict
--[[
	Weather visuals (design doc, section 12): Atmosphere, colour grade, rain sheets, storm
	lightning and the eclipse, blended when workspace.Weather changes. Wave height is handled
	by the shared wave function, so the sea gets rougher by itself.
	localStorm(seconds) plays a storm for this player only (the tutorial and sea crossings).
]]

local Lighting = game:GetService("Lighting")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local WeatherController = {}

type Look = {
	density: number,
	haze: number,
	color: Color3,
	saturation: number,
	tint: Color3,
	brightness: number,
	rain: number, -- particles per second
	lightning: boolean,
}

local LOOKS: { [string]: Look } = {
	Clear = { density = 0.28, haze = 1.2, color = Color3.fromRGB(200, 225, 245), saturation = 0.15, tint = Color3.new(1, 1, 1), brightness = 3, rain = 0, lightning = false },
	Rain = { density = 0.4, haze = 2, color = Color3.fromRGB(170, 185, 200), saturation = -0.05, tint = Color3.fromRGB(225, 232, 240), brightness = 2, rain = 400, lightning = false },
	Fog = { density = 0.6, haze = 3, color = Color3.fromRGB(205, 210, 215), saturation = -0.1, tint = Color3.fromRGB(235, 238, 240), brightness = 2, rain = 0, lightning = false },
	Storm = { density = 0.5, haze = 2.5, color = Color3.fromRGB(110, 120, 140), saturation = -0.2, tint = Color3.fromRGB(190, 200, 220), brightness = 1.2, rain = 900, lightning = true },
	Eclipse = { density = 0.35, haze = 1.5, color = Color3.fromRGB(110, 90, 160), saturation = 0.1, tint = Color3.fromRGB(190, 170, 255), brightness = 1, rain = 0, lightning = false },
}

local atmosphere: Atmosphere
local grade: ColorCorrectionEffect
local rainPart: Part
local rain: ParticleEmitter
local lightning = false
local stormUntil = 0

local function apply(name: string)
	local look = LOOKS[name] or LOOKS.Clear
	local info = TweenInfo.new(4)
	TweenService:Create(atmosphere, info, { Density = look.density, Haze = look.haze, Color = look.color }):Play()
	TweenService:Create(grade, info, { Saturation = look.saturation, TintColor = look.tint }):Play()
	TweenService:Create(Lighting, info, { Brightness = look.brightness }):Play()
	rain.Rate = look.rain
	lightning = look.lightning
end

local function current(): string
	if os.clock() < stormUntil then
		return "Storm"
	end
	local w = workspace:GetAttribute("Weather")
	return if type(w) == "string" then w else "Clear"
end

function WeatherController.localStorm(seconds: number)
	stormUntil = os.clock() + seconds
	apply("Storm")
	task.delay(seconds, function()
		if os.clock() >= stormUntil then
			apply(current())
		end
	end)
end

local function flash()
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	-- One bright frame only (photosensitivity rule), then a quick fall-off.
	grade.Brightness = 0.35
	task.delay(0.05, function()
		TweenService:Create(grade, TweenInfo.new(0.3), { Brightness = 0.02 }):Play()
	end)
	local at = camera.CFrame.Position + Vector3.new(math.random(-400, 400), 0, math.random(-400, 400))
	local bolt = Instance.new("Part")
	bolt.Anchored = true
	bolt.CanCollide = false
	bolt.CanQuery = false
	bolt.Material = Enum.Material.Neon
	bolt.Color = Color3.fromRGB(220, 240, 255)
	bolt.Size = Vector3.new(1.2, 300, 1.2)
	bolt.CFrame = CFrame.new(at + Vector3.new(0, 150, 0)) * CFrame.Angles(math.rad(math.random(-8, 8)), 0, math.rad(math.random(-8, 8)))
	bolt.Parent = workspace
	task.delay(0.12, function()
		bolt:Destroy()
	end)
end

function WeatherController.start()
	atmosphere = Lighting:FindFirstChildOfClass("Atmosphere") or Instance.new("Atmosphere")
	atmosphere.Parent = Lighting
	local existing = Lighting:FindFirstChild("WeatherGrade")
	if existing and existing:IsA("ColorCorrectionEffect") then
		grade = existing
	else
		grade = Instance.new("ColorCorrectionEffect")
		grade.Name = "WeatherGrade"
		grade.Parent = Lighting
	end

	-- Rain sheets: an emitter on a plane that follows the camera.
	rainPart = Instance.new("Part")
	rainPart.Name = "RainEmitter"
	rainPart.Anchored = true
	rainPart.CanCollide = false
	rainPart.CanQuery = false
	rainPart.Transparency = 1
	rainPart.Size = Vector3.new(160, 1, 160)
	rainPart.Parent = workspace
	rain = Instance.new("ParticleEmitter")
	rain.Rate = 0
	rain.Lifetime = NumberRange.new(1.2)
	rain.Speed = NumberRange.new(90)
	rain.EmissionDirection = Enum.NormalId.Bottom
	rain.Size = NumberSequence.new(0.12)
	rain.Squash = NumberSequence.new(3) -- stretched into streaks
	rain.Color = ColorSequence.new(Color3.fromRGB(200, 215, 235))
	rain.Transparency = NumberSequence.new(0.35)
	rain.LightEmission = 0.2
	rain.Parent = rainPart

	apply(current())
	workspace:GetAttributeChangedSignal("Weather"):Connect(function()
		if os.clock() >= stormUntil then
			apply(current())
		end
	end)

	local nextFlash = 0
	RunService.RenderStepped:Connect(function()
		local camera = workspace.CurrentCamera
		if camera then
			rainPart.CFrame = CFrame.new(camera.CFrame.Position + Vector3.new(0, 60, 0))
		end
		if lightning and os.clock() >= nextFlash then
			nextFlash = os.clock() + math.random(4, 12)
			flash()
		end
	end)
end

return WeatherController
