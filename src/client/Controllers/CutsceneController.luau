--!strict
--[[
	Cutscenes: letterbox bars, title cards and scripted camera moves. Any key, click or tap skips.
	  Opening flyover   once per session: a sweep across this sea's islands, then the title
	  Island arrival    a title card whenever you set foot on a new island
	  Boss intro        the camera swings to a boss's face with its name card
	  Mythical spawn    a pan to the sky-splitting beam of a nearby Mythical fruit
	  Destiny reading   an orbit around you while the tides are read
	  Ultimate          a short camera punch when you fire your ultimate
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net = require(ReplicatedStorage:WaitForChild("Shared").Net)
local Ui = require(script.Parent.Parent.Ui)

local CutsceneController = {}

local player = Players.LocalPlayer :: Player
local playing = false
local skipRequested = false
local bars: { Frame } = {}

local SEA_NAMES = {
	VerdantReach = "Verdant Reach",
	SunscarSea = "Sunscar Sea",
	GalewindExpanse = "Galewind Expanse",
	TheFracture = "The Fracture",
}

----------------------------------------------------------------------------
-- pieces

local function letterbox(on: boolean)
	if #bars == 0 then
		for i, y in { 0, 1 } do
			local bar = Instance.new("Frame")
			bar.Name = "Letterbox"
			bar.AnchorPoint = Vector2.new(0, y)
			bar.Position = UDim2.fromScale(0, y)
			bar.Size = UDim2.fromScale(1, 0)
			bar.BackgroundColor3 = Color3.new(0, 0, 0)
			bar.BorderSizePixel = 0
			bar.ZIndex = 150
			bar.Parent = Ui.root()
			bars[i] = bar
		end
	end
	for _, bar in bars do
		Ui.tween(bar, 0.5, { Size = UDim2.fromScale(1, if on then 0.12 else 0) }, Enum.EasingStyle.Quad)
	end
end

-- A big centred title with a thin gold rule, fading in and out.
function CutsceneController.titleCard(title: string, subtitle: string?, seconds: number?)
	local holder = Instance.new("Frame")
	holder.Name = "TitleCard"
	holder.AnchorPoint = Vector2.new(0.5, 0.5)
	holder.Position = UDim2.fromScale(0.5, 0.3)
	holder.Size = UDim2.fromScale(0.6, 0.18)
	holder.BackgroundTransparency = 1
	holder.ZIndex = 160
	holder.Parent = Ui.root()
	local main = Ui.label(holder, title, UDim2.fromScale(1, 0.55), UDim2.new(), Color3.fromRGB(255, 240, 210))
	main.Font = Enum.Font.Fantasy
	main.ZIndex = 161
	local rule = Instance.new("Frame")
	rule.AnchorPoint = Vector2.new(0.5, 0)
	rule.Position = UDim2.fromScale(0.5, 0.6)
	rule.Size = UDim2.fromScale(0, 0.025)
	rule.BackgroundColor3 = Color3.fromRGB(236, 200, 120)
	rule.BorderSizePixel = 0
	rule.ZIndex = 161
	rule.Parent = holder
	local sub = Ui.label(holder, subtitle or "", UDim2.fromScale(1, 0.3), UDim2.fromScale(0, 0.68), Color3.fromRGB(236, 200, 120))
	sub.Font = Enum.Font.GothamMedium
	sub.ZIndex = 161
	for _, l in { main, sub } do
		l.TextTransparency = 1
		Ui.tween(l, 0.8, { TextTransparency = 0 })
	end
	local scale = Instance.new("UIScale")
	scale.Scale = 1.15
	scale.Parent = holder
	Ui.tween(scale, 1.2, { Scale = 1 }, Enum.EasingStyle.Quint)
	Ui.tween(rule, 0.9, { Size = UDim2.fromScale(0.5, 0.025) })
	task.delay(seconds or 3, function()
		for _, l in { main, sub } do
			Ui.tween(l, 0.6, { TextTransparency = 1 })
		end
		Ui.tween(rule, 0.6, { Size = UDim2.fromScale(0, 0.025) })
		task.wait(0.65)
		holder:Destroy()
	end)
end

-- Moves the camera through a list of shots; returns early if skipped.
local function shots(list: { { cf: CFrame, time: number } })
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	for _, shot in list do
		if skipRequested then
			return
		end
		local tween = TweenService:Create(camera, TweenInfo.new(shot.time, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), { CFrame = shot.cf })
		tween:Play()
		local start = os.clock()
		while os.clock() - start < shot.time and not skipRequested do
			RunService.RenderStepped:Wait()
		end
		tween:Cancel()
	end
end

-- Runs a cutscene: hands the camera over, letterboxes, restores everything after.
local function run(body: () -> ())
	if playing then
		return
	end
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	playing = true
	skipRequested = false
	local previousType = camera.CameraType
	local previousFov = camera.FieldOfView
	camera.CameraType = Enum.CameraType.Scriptable
	letterbox(true)
	local ok, err = pcall(body)
	if not ok then
		warn("[Cutscene]", err)
	end
	letterbox(false)
	camera.CameraType = if previousType == Enum.CameraType.Scriptable then Enum.CameraType.Custom else previousType
	camera.FieldOfView = previousFov
	playing = false
end

local function rootPart(): BasePart?
	local character = player.Character
	return character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
end

----------------------------------------------------------------------------
-- the scenes

local function openingFlyover()
	local islands = workspace:WaitForChild("Islands", 30)
	local root = rootPart()
	if not islands or not root then
		return
	end
	local list = {}
	for _, island in islands:GetChildren() do
		if island:IsA("Model") then
			table.insert(list, island)
		end
	end
	if #list == 0 then
		return
	end
	run(function()
		local plan: { { cf: CFrame, time: number } } = {}
		local first = list[1]:GetPivot().Position
		local camera = workspace.CurrentCamera :: Camera
		camera.CFrame = CFrame.lookAt(first + Vector3.new(-600, 260, 500), first)
		for i = 1, math.min(#list, 4) do
			local island = list[i]
			local center = island:GetPivot().Position
			local radius = island:GetAttribute("Radius")
			local r = if type(radius) == "number" then radius else 160
			table.insert(plan, { cf = CFrame.lookAt(center + Vector3.new(r * 1.2, r * 0.45, r * 0.9), center + Vector3.new(0, 10, 0)), time = 3.2 })
		end
		local pos = root.Position
		table.insert(plan, { cf = CFrame.lookAt(pos + Vector3.new(0, 12, 22), pos + Vector3.new(0, 3, 0)), time = 2.5 })
		task.delay(0.6, function()
			if not skipRequested then
				CutsceneController.titleCard("TIDEBOUND", "Relics of the Shattered Sea", 4)
			end
		end)
		shots(plan)
	end)
end

local function bossIntro(boss: Model, name: string, level: number)
	local head = boss:FindFirstChild("Head") :: BasePart?
	local root = rootPart()
	if not head or not root then
		return
	end
	run(function()
		local camera = workspace.CurrentCamera :: Camera
		local face = head.Position
		local look = head.CFrame.LookVector
		local size = boss:GetExtentsSize().Y
		camera.CFrame = CFrame.lookAt(root.Position + Vector3.new(0, 8, 14), face)
		CutsceneController.titleCard(string.upper(name), `Level {level}  ·  Boss`, 2.4)
		shots({
			{ cf = CFrame.lookAt(face + look * size * 0.9 + Vector3.new(0, size * 0.1, 0), face), time = 1 },
			{ cf = CFrame.lookAt(face + look * size * 0.7 + Vector3.new(size * 0.3, -size * 0.1, 0), face), time = 1.6 },
		})
	end)
end

local function mythicalPan(position: Vector3)
	local root = rootPart()
	if not root or (root.Position - position).Magnitude > 2500 then
		return
	end
	run(function()
		local camera = workspace.CurrentCamera :: Camera
		local from = root.Position + Vector3.new(0, 20, 0)
		camera.CFrame = CFrame.lookAt(from, position)
		CutsceneController.titleCard("A MYTHICAL RELIC FRUIT", "The sky splits open...", 3)
		shots({
			{ cf = CFrame.lookAt(from, position + Vector3.new(0, 300, 0)), time = 1.6 },
			{ cf = CFrame.lookAt(from + (position - from).Unit * 40, position), time = 1.6 },
		})
	end)
end

-- Public: the Destiny reading orbits the player while the cards turn.
function CutsceneController.destinyReading(seconds: number)
	local root = rootPart()
	if not root then
		return
	end
	task.spawn(run, function()
		local center = root.Position + Vector3.new(0, 2, 0)
		CutsceneController.titleCard("The Reading of the Tides", "The cards are turning", seconds)
		local list = {}
		for i = 1, 4 do
			local a = i / 4 * math.pi * 2
			table.insert(list, { cf = CFrame.lookAt(center + Vector3.new(math.cos(a) * 16, 6 + i, math.sin(a) * 16), center), time = seconds / 4 })
		end
		shots(list)
	end)
end

-- Public: a punch-in when an ultimate goes off.
function CutsceneController.ultimatePunch()
	local camera = workspace.CurrentCamera
	if not camera or playing then
		return
	end
	local fov = camera.FieldOfView
	Ui.tween(camera, 0.12, { FieldOfView = fov - 18 }, Enum.EasingStyle.Quad)
	letterbox(true)
	task.delay(0.5, function()
		Ui.tween(camera, 0.5, { FieldOfView = fov }, Enum.EasingStyle.Back)
		letterbox(false)
	end)
end

----------------------------------------------------------------------------

function CutsceneController.start()
	UserInputService.InputBegan:Connect(function(input)
		if playing and (input.UserInputType == Enum.UserInputType.Keyboard or input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.Gamepad1) then
			skipRequested = true
		end
	end)

	-- Opening flyover, once per session.
	task.spawn(function()
		if not player.Character then
			player.CharacterAdded:Wait()
		end
		task.wait(2)
		openingFlyover()
	end)

	-- Island arrival cards.
	local lastIsland: Instance? = nil
	task.spawn(function()
		local islands = workspace:WaitForChild("Islands", 60)
		if not islands then
			return
		end
		while true do
			task.wait(1)
			local root = rootPart()
			if root and not playing then
				local current: Instance? = nil
				for _, island in islands:GetChildren() do
					local radius = island:GetAttribute("Radius")
					if island:IsA("Model") and type(radius) == "number" then
						local flat = (root.Position - island:GetPivot().Position) * Vector3.new(1, 0, 1)
						if flat.Magnitude < radius * 0.75 then
							current = island
						end
					end
				end
				if current and current ~= lastIsland then
					local sea = current:GetAttribute("Sea")
					CutsceneController.titleCard(current.Name, SEA_NAMES[sea :: any] or "", 3)
				end
				if current then
					lastIsland = current
				end
			end
		end
	end)

	Net.get("Cutscene").OnClientEvent:Connect(function(action, payload)
		if action == "BossIntro" and type(payload) == "table" and typeof(payload.boss) == "Instance" then
			bossIntro(payload.boss, tostring(payload.name), tonumber(payload.level) or 1)
		end
	end)
	Net.get("Fruit").OnClientEvent:Connect(function(action, payload)
		if action == "Spawned" and type(payload) == "table" and payload.rarity == "Mythical" and typeof(payload.position) == "Vector3" then
			mythicalPan(payload.position)
		end
	end)
end

return CutsceneController
