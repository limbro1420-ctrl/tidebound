--!strict
--[[
	Little touches that make the world feel alive, all on the client:
	  * windows and path lanterns glow warm at night
	  * surf foam pulses around every beach
	  * gulls circle over nearby islands
	  * quest markers bob, Relic Fruits spin, gathering crystals breathe
]]

local Lighting = game:GetService("Lighting")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local CollectionService = game:GetService("CollectionService")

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

function AmbientController.start()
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
