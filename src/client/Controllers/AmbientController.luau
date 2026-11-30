--!strict
--[[
	Little touches that make the world feel alive, all on the client:
	  * windows and path lanterns glow warm at night
	  * surf foam pulses around every beach
	  * gulls circle over nearby islands
	  * quest markers bob, Relic Fruits spin, gathering crystals breathe
	  * villagers turn their heads to follow a player who comes close
	  * enemies flash white when hit
	  * each island has its own air: fireflies at night in the tropics, dust over the desert,
	    embers on volcanoes, snow on frozen isles, mist and spores in fog and eclipse waters,
	    plus a gentle colour grade per biome
]]

local Lighting = game:GetService("Lighting")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")

local Fx = require(script.Parent.Parent.Fx)

local AmbientController = {}

local WARM = Color3.fromRGB(255, 196, 110)

local function isNight(): boolean
	return Lighting.ClockTime < 6.5 or Lighting.ClockTime >= 18
end

local function setLight(part: Instance, on: boolean)
	if not part:IsA("BasePart") then
		return
	end
	if part:GetAttribute("DayColor") == nil then
		part:SetAttribute("DayColor", part.Color)
		part:SetAttribute("DayMaterial", part.Material.Name)
	end
	if on then
		part.Material = Enum.Material.Neon
		part.Color = WARM
	else
		part.Color = part:GetAttribute("DayColor") :: Color3
		part.Material = (Enum.Material :: any)[part:GetAttribute("DayMaterial") :: string]
	end
	local light = part:FindFirstChildOfClass("PointLight")
	if light then
		light.Enabled = on
	end
end

local function pulseFoam(part: Instance)
	if not part:IsA("BasePart") then
		return
	end
	local info = TweenInfo.new(1.8 + math.random() * 1.2, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true, math.random() * 2)
	TweenService:Create(part, info, { Transparency = 0.75 }):Play()
end

-- Gulls: two white wings and a body, circling.
local gulls: { { model: Model, center: Vector3, radius: number, height: number, speed: number, phase: number } } = {}
local function makeGull(): Model
	local model = Instance.new("Model")
	model.Name = "Gull"
	local function bit(size: Vector3, offset: CFrame, color: Color3)
		local p = Instance.new("Part")
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
		p.Size = size
		p.Color = color
		p.Material = Enum.Material.SmoothPlastic
		p.CFrame = offset
		p.Parent = model
		return p
	end
	local body = bit(Vector3.new(0.6, 0.5, 1.6), CFrame.new(), Color3.fromRGB(245, 245, 245))
	bit(Vector3.new(2.2, 0.12, 0.8), CFrame.new(-1.3, 0.1, 0) * CFrame.Angles(0, 0, math.rad(12)), Color3.fromRGB(235, 235, 240)).Name = "WingL"
	bit(Vector3.new(2.2, 0.12, 0.8), CFrame.new(1.3, 0.1, 0) * CFrame.Angles(0, 0, math.rad(-12)), Color3.fromRGB(235, 235, 240)).Name = "WingR"
	bit(Vector3.new(0.25, 0.2, 0.4), CFrame.new(0, 0, -0.95), Color3.fromRGB(240, 180, 60))
	model.PrimaryPart = body
	model.Parent = workspace
	return model
end

----------------------------------------------------------------------------
-- villagers look at you

type Looker = { neck: Motor6D, torso: BasePart, head: BasePart, base: CFrame, yaw: number, pitch: number }
local lookers: { [Model]: Looker } = {}
local LOOK_RANGE = 22

local function addLooker(model: Instance)
	if not model:IsA("Model") then
		return
	end
	task.spawn(function()
		local head = model:WaitForChild("Head", 10)
		local torso = model:WaitForChild("UpperTorso", 10)
		local neck = head and head:WaitForChild("Neck", 10)
		if head and torso and neck and neck:IsA("Motor6D") and head:IsA("BasePart") and torso:IsA("BasePart") then
			lookers[model] = { neck = neck, torso = torso, head = head, base = neck.C0, yaw = 0, pitch = 0 }
		end
	end)
end

local function updateLookers(dt: number)
	local character = Players.LocalPlayer.Character
	local myHead = character and character:FindFirstChild("Head")
	local target = if myHead and myHead:IsA("BasePart") then myHead.Position else nil
	local blend = math.min(1, dt * 5)
	for model, l in lookers do
		if not model.Parent then
			lookers[model] = nil
			continue
		end
		local yaw, pitch = 0, 0
		if target and (target - l.head.Position).Magnitude < LOOK_RANGE then
			local dir = l.torso.CFrame:VectorToObjectSpace(target - l.head.Position)
			local wantYaw = math.atan2(-dir.X, -dir.Z)
			if math.abs(wantYaw) < math.rad(110) then -- not when you're behind them
				yaw = math.clamp(wantYaw, -math.rad(70), math.rad(70))
				pitch = math.clamp(math.atan2(dir.Y, Vector2.new(dir.X, dir.Z).Magnitude), -math.rad(30), math.rad(30))
			end
		elseif math.abs(l.yaw) < 0.01 and math.abs(l.pitch) < 0.01 then
			continue -- at rest: nothing to update
		end
		l.yaw += (yaw - l.yaw) * blend
		l.pitch += (pitch - l.pitch) * blend
		l.neck.C0 = l.base * CFrame.Angles(0, l.yaw, 0) * CFrame.Angles(l.pitch, 0, 0)
	end
end

----------------------------------------------------------------------------
-- enemies flash when hit

local activeFlashes = 0
local function flashEnemy(model: Model)
	local existing = model:FindFirstChildOfClass("Highlight")
	if existing then
		-- Bosses already wear an outline: pulse its fill instead of adding another.
		existing.FillColor = Color3.new(1, 1, 1)
		existing.FillTransparency = 0.5
		TweenService:Create(existing, TweenInfo.new(0.2), { FillTransparency = 1 }):Play()
		return
	end
	if activeFlashes >= 6 then
		return -- Roblox draws a limited number of highlights; keep room for the bosses
	end
	activeFlashes += 1
	local h = Instance.new("Highlight")
	h.FillColor = Color3.new(1, 1, 1)
	h.FillTransparency = 0.35
	h.OutlineTransparency = 1
	h.DepthMode = Enum.HighlightDepthMode.Occluded
	h.Parent = model
	TweenService:Create(h, TweenInfo.new(0.16), { FillTransparency = 1 }):Play()
	task.delay(0.17, function()
		h:Destroy()
		activeFlashes -= 1
	end)
end

local function watchEnemy(model: Instance)
	if not model:IsA("Model") then
		return
	end
	task.spawn(function()
		local humanoid = model:WaitForChild("Humanoid", 10)
		if not humanoid or not humanoid:IsA("Humanoid") then
			return
		end
		local last = humanoid.Health
		humanoid.HealthChanged:Connect(function(health)
			if health < last - 0.5 and health > 0 then
				flashEnemy(model)
			end
			last = health
		end)
	end)
end

----------------------------------------------------------------------------
-- island air: particles around the camera and a colour grade per biome

type Air = { texture: string, color: Color3, size: NumberSequence, rate: number, life: NumberRange, speed: NumberRange, accel: Vector3, light: number, transparency: NumberSequence, night: boolean? }

local SPARK = "rbxasset://textures/particles/sparkles_main.dds"
local SMOKE = "rbxasset://textures/particles/smoke_main.dds"
local FIRE = "rbxasset://textures/particles/fire_main.dds"

local function fade(peak: number): NumberSequence
	return NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.3, peak), NumberSequenceKeypoint.new(1, 1) })
end

local AIRS: { [string]: Air } = {
	fireflies = {
		texture = SPARK, color = Color3.fromRGB(220, 255, 140), size = NumberSequence.new(0.25), rate = 7,
		life = NumberRange.new(4, 7), speed = NumberRange.new(0.3, 1.2), accel = Vector3.new(0, 0.2, 0), light = 1,
		transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.2, 0.1), NumberSequenceKeypoint.new(0.5, 0.7), NumberSequenceKeypoint.new(0.7, 0.1), NumberSequenceKeypoint.new(1, 1) }),
		night = true,
	},
	pollen = {
		texture = SPARK, color = Color3.fromRGB(255, 244, 200), size = NumberSequence.new(0.12), rate = 5,
		life = NumberRange.new(5, 8), speed = NumberRange.new(0.3, 0.8), accel = Vector3.new(0.3, -0.1, 0.2), light = 0.3, transparency = fade(0.3),
	},
	dust = {
		texture = SMOKE, color = Color3.fromRGB(236, 214, 170), size = NumberSequence.new(0.5, 1.5), rate = 6,
		life = NumberRange.new(4, 7), speed = NumberRange.new(2, 4), accel = Vector3.new(1.5, 0, 0.5), light = 0, transparency = fade(0.75),
	},
	embers = {
		texture = FIRE, color = Color3.fromRGB(255, 140, 50), size = NumberSequence.new(0.25, 0), rate = 14,
		life = NumberRange.new(2, 4), speed = NumberRange.new(1, 3), accel = Vector3.new(0.5, 4, 0), light = 1, transparency = NumberSequence.new(0.1, 1),
	},
	snow = {
		texture = SPARK, color = Color3.fromRGB(250, 252, 255), size = NumberSequence.new(0.3), rate = 40,
		life = NumberRange.new(6, 9), speed = NumberRange.new(0.5, 1.5), accel = Vector3.new(0.4, -3, 0.2), light = 0.2, transparency = NumberSequence.new(0.1, 0.6),
	},
	mist = {
		texture = SMOKE, color = Color3.fromRGB(225, 232, 238), size = NumberSequence.new(8, 14), rate = 3,
		life = NumberRange.new(8, 12), speed = NumberRange.new(0.5, 1.5), accel = Vector3.new(0.4, 0, 0.2), light = 0, transparency = fade(0.86),
	},
	spores = {
		texture = SPARK, color = Color3.fromRGB(190, 140, 255), size = NumberSequence.new(0.2), rate = 10,
		life = NumberRange.new(5, 8), speed = NumberRange.new(0.2, 0.8), accel = Vector3.new(0, 0.5, 0), light = 1, transparency = fade(0.2),
	},
	bubbles = {
		texture = SPARK, color = Color3.fromRGB(200, 240, 255), size = NumberSequence.new(0.2, 0.35), rate = 8,
		life = NumberRange.new(4, 6), speed = NumberRange.new(0.5, 1), accel = Vector3.new(0, 2, 0), light = 0.4, transparency = NumberSequence.new(0.3, 1),
	},
}

local BIOME_AIR: { [string]: { string } } = {
	tropical = { "fireflies", "pollen" },
	jungle = { "fireflies", "pollen" },
	haven = { "fireflies" },
	reef = { "fireflies", "pollen" },
	sky = { "pollen", "fireflies" },
	fortress = { "pollen" },
	desert = { "dust" },
	ruins = { "dust", "fireflies" },
	industrial = { "dust" },
	volcanic = { "embers" },
	storm = { "mist" },
	frozen = { "snow" },
	fog = { "mist", "fireflies" },
	wreck = { "mist" },
	sunken = { "bubbles", "mist" },
	eclipse = { "spores", "mist" },
}

local BIOME_GRADE: { [string]: { tint: Color3, saturation: number, contrast: number } } = {
	desert = { tint = Color3.fromRGB(255, 246, 230), saturation = 0.05, contrast = 0.04 },
	ruins = { tint = Color3.fromRGB(255, 248, 236), saturation = 0, contrast = 0.03 },
	jungle = { tint = Color3.fromRGB(242, 255, 240), saturation = 0.08, contrast = 0.02 },
	volcanic = { tint = Color3.fromRGB(255, 232, 222), saturation = 0.04, contrast = 0.1 },
	industrial = { tint = Color3.fromRGB(250, 244, 236), saturation = -0.08, contrast = 0.06 },
	frozen = { tint = Color3.fromRGB(232, 242, 255), saturation = -0.05, contrast = 0.03 },
	fog = { tint = Color3.fromRGB(238, 244, 246), saturation = -0.15, contrast = -0.02 },
	wreck = { tint = Color3.fromRGB(240, 244, 248), saturation = -0.1, contrast = 0.02 },
	sunken = { tint = Color3.fromRGB(226, 246, 255), saturation = 0, contrast = 0 },
	eclipse = { tint = Color3.fromRGB(238, 226, 255), saturation = -0.05, contrast = 0.06 },
	storm = { tint = Color3.fromRGB(236, 240, 250), saturation = -0.12, contrast = 0.05 },
	sky = { tint = Color3.fromRGB(246, 250, 255), saturation = 0.04, contrast = 0 },
}

local airPart: Part
local emitters: { [string]: ParticleEmitter } = {}
local biomeGrade: ColorCorrectionEffect
local currentBiome = ""

local function makeAir()
	airPart = Instance.new("Part")
	airPart.Name = "IslandAir"
	airPart.Anchored = true
	airPart.CanCollide = false
	airPart.CanQuery = false
	airPart.CanTouch = false
	airPart.CastShadow = false
	airPart.Transparency = 1
	airPart.Size = Vector3.new(90, 30, 90)
	airPart.Parent = workspace
	for name, a in AIRS do
		local e = Instance.new("ParticleEmitter")
		e.Name = name
		e.Texture = a.texture
		e.Color = ColorSequence.new(a.color)
		e.Size = a.size
		e.Rate = 0
		e.Lifetime = a.life
		e.Speed = a.speed
		e.SpreadAngle = Vector2.new(180, 180)
		e.Acceleration = a.accel
		e.LightEmission = a.light
		e.Transparency = a.transparency
		e.RotSpeed = NumberRange.new(-30, 30)
		e.Parent = airPart
		emitters[name] = e
	end
	biomeGrade = Instance.new("ColorCorrectionEffect")
	biomeGrade.Name = "BiomeGrade"
	biomeGrade.Parent = Lighting
end

-- The biome of the island under the camera, or "" at sea.
local function biomeHere(camPos: Vector3): string
	local islands = workspace:FindFirstChild("Islands")
	if not islands then
		return ""
	end
	local best, bestDist = "", math.huge
	for _, island in islands:GetChildren() do
		if island:IsA("Model") then
			local biome = island:GetAttribute("Biome")
			local radius = island:GetAttribute("Radius")
			if type(biome) == "string" and type(radius) == "number" then
				local p = island:GetPivot().Position
				local d = Vector2.new(p.X - camPos.X, p.Z - camPos.Z).Magnitude
				if d < radius * 1.3 and d < bestDist then
					best, bestDist = biome, d
				end
			end
		end
	end
	return best
end

local function refreshAir(camPos: Vector3)
	local biome = biomeHere(camPos)
	local tier = Fx.tier()
	local scale = if tier == "Low" then 0 elseif tier == "Medium" then 0.6 else 1
	local wanted: { [string]: boolean } = {}
	for _, name in BIOME_AIR[biome] or {} do
		if not AIRS[name].night or isNight() then
			wanted[name] = true
		end
	end
	for name, e in emitters do
		e.Rate = if wanted[name] then AIRS[name].rate * scale else 0
	end
	if biome ~= currentBiome then
		currentBiome = biome
		local g = BIOME_GRADE[biome]
		TweenService:Create(biomeGrade, TweenInfo.new(3, Enum.EasingStyle.Sine), {
			TintColor = if g then g.tint else Color3.new(1, 1, 1),
			Saturation = if g then g.saturation else 0,
			Contrast = if g then g.contrast else 0,
		}):Play()
	end
end

function AmbientController.start()
	-- Villagers and enemies, as they stream in.
	for _, model in CollectionService:GetTagged("Villager") do
		addLooker(model)
	end
	CollectionService:GetInstanceAddedSignal("Villager"):Connect(addLooker)
	CollectionService:GetInstanceRemovedSignal("Villager"):Connect(function(model)
		if model:IsA("Model") then
			lookers[model] = nil
		end
	end)
	for _, model in CollectionService:GetTagged("Enemy") do
		watchEnemy(model)
	end
	CollectionService:GetInstanceAddedSignal("Enemy"):Connect(watchEnemy)

	makeAir()
	local airAcc = 1

	-- Campfire lights flicker (only the ones near the camera).
	local fires: { PointLight } = {}
	local function addFire(coals: Instance)
		local light = coals:FindFirstChildOfClass("PointLight")
		if light then
			table.insert(fires, light)
		end
	end
	for _, coals in CollectionService:GetTagged("Campfire") do
		addFire(coals)
	end
	CollectionService:GetInstanceAddedSignal("Campfire"):Connect(addFire)
	-- Night lights.
	local lastNight: boolean? = nil
	local function refreshLights()
		local night = isNight()
		if night == lastNight then
			return
		end
		lastNight = night
		for _, part in CollectionService:GetTagged("NightLight") do
			setLight(part, night)
		end
	end
	CollectionService:GetInstanceAddedSignal("NightLight"):Connect(function(part)
		if lastNight ~= nil then
			setLight(part, lastNight)
		end
	end)

	-- Foam.
	for _, part in CollectionService:GetTagged("Foam") do
		pulseFoam(part)
	end
	CollectionService:GetInstanceAddedSignal("Foam"):Connect(pulseFoam)

	-- Quest markers, found once and as they appear (never by scanning every frame).
	local markers: { BillboardGui } = {}
	local function watchMarkers(root: Instance)
		for _, d in root:GetDescendants() do
			if d:IsA("BillboardGui") and d.Name == "QuestMarker" then
				table.insert(markers, d)
			end
		end
		root.DescendantAdded:Connect(function(d)
			if d:IsA("BillboardGui") and d.Name == "QuestMarker" then
				table.insert(markers, d)
			end
		end)
	end
	task.spawn(function()
		local islands = workspace:WaitForChild("Islands", 60)
		if islands then
			watchMarkers(islands)
		end
	end)

	-- Gulls over the islands (a few each, only for islands in view range).
	task.spawn(function()
		local islands = workspace:WaitForChild("Islands", 60)
		if not islands then
			return
		end
		task.wait(3)
		for _, island in islands:GetChildren() do
			if island:IsA("Model") then
				local radius = island:GetAttribute("Radius")
				local center = island:GetPivot().Position
				for _ = 1, 4 do
					table.insert(gulls, {
						model = makeGull(),
						center = center,
						radius = (if type(radius) == "number" then radius else 150) * (0.4 + math.random() * 0.5),
						height = center.Y + 35 + math.random() * 30,
						speed = 0.15 + math.random() * 0.15,
						phase = math.random() * math.pi * 2,
					})
				end
			end
		end
	end)

	local acc = 0
	RunService.RenderStepped:Connect(function(dt)
		local t = os.clock()
		local camera = workspace.CurrentCamera
		local camPos = if camera then camera.CFrame.Position else Vector3.zero

		updateLookers(dt)
		airPart.CFrame = CFrame.new(camPos)
		airAcc += dt
		if airAcc >= 1 then
			airAcc = 0
			refreshAir(camPos)
		end

		for _, g in gulls do
			local far = (g.center - camPos).Magnitude > 900
			if far then
				continue
			end
			local a = g.phase + t * g.speed
			local pos = g.center + Vector3.new(math.cos(a) * g.radius, 0, math.sin(a) * g.radius)
			pos = Vector3.new(pos.X, g.height + math.sin(t * 0.7 + g.phase) * 3, pos.Z)
			local tangent = Vector3.new(-math.sin(a), 0, math.cos(a))
			local flap = math.sin(t * 6 + g.phase) * 0.35
			local cf = CFrame.lookAt(pos, pos + tangent) * CFrame.Angles(0, 0, math.rad(-15))
			g.model:PivotTo(cf)
			local wl = g.model:FindFirstChild("WingL") :: BasePart?
			local wr = g.model:FindFirstChild("WingR") :: BasePart?
			if wl and wr then
				wl.CFrame = cf * CFrame.new(-1.3, 0.1, 0) * CFrame.Angles(0, 0, flap)
				wr.CFrame = cf * CFrame.new(1.3, 0.1, 0) * CFrame.Angles(0, 0, -flap)
			end
		end

		acc += dt
		if acc < 0.05 then
			return
		end
		acc = 0
		refreshLights()
		for i = #fires, 1, -1 do
			local light = fires[i]
			local parent = light.Parent
			if not parent then
				table.remove(fires, i)
			elseif parent:IsA("BasePart") and (parent.Position - camPos).Magnitude < 200 then
				light.Brightness = 1.3 + math.noise(t * 3, i) * 0.9
			end
		end

		-- Quest markers bob; fruit crystals spin.
		local bob = math.sin(t * 3) * 0.35
		for _, gui in markers do
			gui.StudsOffset = Vector3.new(0, 3 + bob, 0)
		end
		local fruits = workspace:FindFirstChild("RelicFruits")
		if fruits then
			for _, fruit in fruits:GetChildren() do
				local core = fruit:FindFirstChild("Core")
				if core and core:IsA("BasePart") then
					core.CFrame = CFrame.new(core.Position) * CFrame.Angles(0, t * 1.5, math.rad(12))
				end
			end
		end
	end)
end

return AmbientController
