--!strict
--[[
	Cutscenes: letterbox bars, title cards, subtitles and scripted camera moves.

	Rendering rules (these fix the old overlay bugs at the source):
	  * Everything cinematic draws on its own ScreenGui layer (Ui.overlay), above gameplay UI.
	  * While a cutscene plays, the gameplay UI is hidden through Ui.setHidden("cutscene"),
	    so HUD bars, buttons, banners and the tracker can't cover the shot. Banners wait.
	  * The camera is claimed through Ui.claimCamera; a cutscene never starts while the
	    Shipwright orbit or photo mode owns it, and the camera is always handed back cleanly.
	  * Letterbox bars are reference-counted, so a short ultimate punch can't close the bars
	    in the middle of a longer scene.
	  * One title card at a time: a new card replaces the old one instead of stacking on it.
	  * Cuts in and out of a scene dip through black, so the camera never visibly snaps.

	Scenes: opening flyover, island arrival cards, boss intros with a spoken line, the
	Mythical fruit pan, the Destiny reading orbit, and the ultimate camera punch.
	Any key, click or tap skips.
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
local quietUntil = 0 -- no arrival cards right after a scene

local SEA_NAMES = {
	VerdantReach = "Verdant Reach",
	SunscarSea = "Sunscar Sea",
	GalewindExpanse = "Galewind Expanse",
	TheFracture = "The Fracture",
}

local BOSS_LINES = {
	"You sail into my waters uninvited.",
	"This island answers to me.",
	"Another fool chasing relics.",
	"The tide turns against you today.",
	"Turn back, or sink with the rest.",
}

----------------------------------------------------------------------------
-- layer pieces (all on the cinematic overlay)

local barCount = 0
local bars: { Frame } = {}

local function ensureBars()
	if #bars > 0 then
		return
	end
	for i, y in { 0, 1 } do
		local bar = Instance.new("Frame")
		bar.Name = "Letterbox"
		bar.AnchorPoint = Vector2.new(0, y)
		bar.Position = UDim2.fromScale(0, y)
		bar.Size = UDim2.fromScale(1, 0)
		bar.BackgroundColor3 = Color3.new(0, 0, 0)
		bar.BorderSizePixel = 0
		bar.ZIndex = 10
		bar.Parent = Ui.overlay()
		bars[i] = bar
	end
end

local function letterbox(on: boolean)
	ensureBars()
	barCount = math.max(0, barCount + (if on then 1 else -1))
	local open = barCount > 0
	for _, bar in bars do
		Ui.tween(bar, 0.45, { Size = UDim2.fromScale(1, if open then 0.11 else 0) }, Enum.EasingStyle.Quad)
	end
end

local fader: Frame? = nil
local function fade(toBlack: boolean, seconds: number)
	if not fader then
		local f = Instance.new("Frame")
		f.Name = "Fade"
		f.Size = UDim2.fromScale(1, 1)
		f.BackgroundColor3 = Color3.new(0, 0, 0)
		f.BackgroundTransparency = 1
		f.BorderSizePixel = 0
		f.ZIndex = 30
		f.Parent = Ui.overlay()
		fader = f
	end
	local t = Ui.tween(fader :: Frame, seconds, { BackgroundTransparency = if toBlack then 0 else 1 }, Enum.EasingStyle.Sine)
	t.Completed:Wait()
end

local currentCard: Frame? = nil
local cardToken = 0

-- A big title with a thin gold rule. Replaces any card already showing.
function CutsceneController.titleCard(title: string, subtitle: string?, seconds: number?)
	cardToken += 1
	local token = cardToken
	if currentCard then
		local old = currentCard
		for _, d in old:GetDescendants() do
			if d:IsA("TextLabel") then
				Ui.tween(d, 0.25, { TextTransparency = 1 })
			end
		end
		task.delay(0.26, function()
			old:Destroy()
		end)
	end
	local holder = Instance.new("Frame")
	holder.Name = "TitleCard"
	holder.AnchorPoint = Vector2.new(0.5, 0.5)
	holder.Position = UDim2.fromScale(0.5, 0.3)
	holder.Size = UDim2.fromScale(0.6, 0.16)
	holder.BackgroundTransparency = 1
	holder.ZIndex = 20
	holder.Parent = Ui.overlay()
	currentCard = holder
	local main = Ui.label(holder, title, UDim2.fromScale(1, 0.55), UDim2.new(), Color3.fromRGB(255, 240, 210))
	main.FontFace = Ui.Fonts.title
	Ui.maxText(main, 64)
	main.ZIndex = 21
	local rule = Instance.new("Frame")
	rule.AnchorPoint = Vector2.new(0.5, 0)
	rule.Position = UDim2.fromScale(0.5, 0.6)
	rule.Size = UDim2.fromScale(0, 0.025)
	rule.BackgroundColor3 = Ui.Theme.gold
	rule.BorderSizePixel = 0
	rule.ZIndex = 21
	rule.Parent = holder
	local sub = Ui.label(holder, subtitle or "", UDim2.fromScale(1, 0.3), UDim2.fromScale(0, 0.68), Ui.Theme.gold)
	sub.FontFace = Ui.Fonts.body
	Ui.maxText(sub, 30)
	sub.ZIndex = 21
	for _, l in { main, sub } do
		l.TextTransparency = 1
		Ui.tween(l, 0.8, { TextTransparency = 0 })
	end
	local scale = Instance.new("UIScale")
	scale.Scale = 1.12
	scale.Parent = holder
	Ui.tween(scale, 1.2, { Scale = 1 }, Enum.EasingStyle.Quint)
	Ui.tween(rule, 0.9, { Size = UDim2.fromScale(0.5, 0.025) })
	task.delay(seconds or 3, function()
		if token ~= cardToken then
			return -- replaced already
		end
		for _, l in { main, sub } do
			Ui.tween(l, 0.6, { TextTransparency = 1 })
		end
		Ui.tween(rule, 0.6, { Size = UDim2.fromScale(0, 0.025) })
		task.wait(0.65)
		holder:Destroy()
		if currentCard == holder then
			currentCard = nil
		end
	end)
end

-- One subtitle line at a time, just above the bottom bar, with the speaker's name.
local subtitleLabel: TextLabel? = nil
local subtitleBack: Frame? = nil
local subtitleToken = 0
local function subtitle(speaker: string?, line: string, seconds: number)
	if not subtitleLabel then
		-- A soft dark backing keeps the line readable over sky, sea or sand.
		local back = Instance.new("Frame")
		back.Name = "SubtitleBack"
		back.AnchorPoint = Vector2.new(0.5, 0)
		back.Position = UDim2.fromScale(0.5, 0.775)
		back.Size = UDim2.fromScale(0.72, 0.085)
		back.BackgroundColor3 = Color3.new(0, 0, 0)
		back.BackgroundTransparency = 1
		back.ZIndex = 24
		back.Parent = Ui.overlay()
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 10)
		corner.Parent = back
		subtitleBack = back
		local l = Ui.label(back, "", UDim2.new(1, -24, 1, -10), UDim2.fromOffset(12, 5), Color3.new(1, 1, 1))
		l.Name = "Subtitle"
		l.FontFace = Ui.Fonts.body
		Ui.maxText(l, 26)
		l.RichText = true
		l.ZIndex = 25
		subtitleLabel = l
	end
	-- Each line gets a token, so an older line's timer can't fade out a newer line.
	subtitleToken += 1
	local token = subtitleToken
	local l = subtitleLabel :: TextLabel
	local back = subtitleBack :: Frame
	l.Text = if speaker then `<font color="#ECC878"><b>{speaker}:</b></font> {line}` else line
	l.TextTransparency = 1
	Ui.tween(l, 0.3, { TextTransparency = 0 })
	Ui.tween(back, 0.3, { BackgroundTransparency = 0.55 })
	task.delay(seconds, function()
		if token == subtitleToken then
			Ui.tween(l, 0.4, { TextTransparency = 1 })
			Ui.tween(back, 0.4, { BackgroundTransparency = 1 })
		end
	end)
end

local skipHint: TextLabel? = nil
local function showSkipHint(on: boolean)
	if not skipHint then
		local hint = if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then "Tap to skip" else "Press any key to skip"
		local l = Ui.label(Ui.overlay(), hint, UDim2.fromScale(0.2, 0.03), UDim2.fromScale(0.78, 0.935), Color3.fromRGB(220, 220, 228))
		Ui.plain(l)
		l.ZIndex = 26
		skipHint = l
	end
	Ui.tween(skipHint :: TextLabel, 0.4, { TextTransparency = if on then 0.3 else 1 })
end

----------------------------------------------------------------------------
-- running a scene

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

local function rootPart(): BasePart?
	local character = player.Character
	return character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function atHelm(): boolean
	local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
	return humanoid ~= nil and humanoid.SeatPart ~= nil and humanoid.SeatPart:IsA("VehicleSeat")
end

-- Hands the camera to the scene, hides gameplay UI, and restores everything afterwards.
-- setup positions the first shot while the screen is black; body plays the scene.
local function run(setup: (Camera) -> (), body: () -> ()): boolean
	if playing or player:GetAttribute("MatchTeam") then
		return false
	end
	if not Ui.claimCamera("cutscene") then
		return false -- the Shipwright or photo mode has the camera
	end
	local camera = workspace.CurrentCamera :: Camera
	playing = true
	skipRequested = false
	fade(true, 0.25)
	Ui.setHidden("cutscene", true)
	letterbox(true)
	local ok, err = pcall(setup, camera)
	if not ok then
		warn("[Cutscene] setup:", err)
	end
	fade(false, 0.35)
	showSkipHint(true)
	ok, err = pcall(body)
	if not ok then
		warn("[Cutscene]", err)
	end
	showSkipHint(false)
	fade(true, 0.25)
	if subtitleLabel then
		subtitleToken += 1 -- cancels any pending fade
		subtitleLabel.Text = ""
	end
	if subtitleBack then
		subtitleBack.BackgroundTransparency = 1
	end
	letterbox(false)
	Ui.releaseCamera("cutscene")
	Ui.setHidden("cutscene", false)
	fade(false, 0.35)
	playing = false
	quietUntil = os.clock() + 4
	return true
end

function CutsceneController.isPlaying(): boolean
	return playing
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
	local plan: { { cf: CFrame, time: number } } = {}
	for i = 1, math.min(#list, 4) do
		local island = list[i]
		local center = island:GetPivot().Position
		local radius = island:GetAttribute("Radius")
		local r = if type(radius) == "number" then radius else 160
		table.insert(plan, { cf = CFrame.lookAt(center + Vector3.new(r * 1.2, r * 0.45, r * 0.9), center + Vector3.new(0, 10, 0)), time = 3.2 })
	end
	local pos = root.Position
	table.insert(plan, { cf = CFrame.lookAt(pos + Vector3.new(0, 12, 22), pos + Vector3.new(0, 3, 0)), time = 2.5 })
	run(function(camera)
		local first = list[1]:GetPivot().Position
		camera.CFrame = CFrame.lookAt(first + Vector3.new(-600, 260, 500), first)
	end, function()
		task.delay(0.4, function()
			if playing and not skipRequested then
				CutsceneController.titleCard("TIDEBOUND", "Relics of the Shattered Sea", 4)
			end
		end)
		shots(plan)
	end)
end

local function bossIntro(boss: Model, name: string, level: number)
	local head = boss:FindFirstChild("Head") :: BasePart?
	local root = rootPart()
	if not head or not root or atHelm() then
		return
	end
	local face = head.Position
	local look = head.CFrame.LookVector
	local size = math.max(boss:GetExtentsSize().Y, 6)
	run(function(camera)
		camera.CFrame = CFrame.lookAt(face + look * size * 1.6 + Vector3.new(0, size * 0.25, 0), face)
	end, function()
		CutsceneController.titleCard(string.upper(name), `Level {level}  ·  Boss`, 2.6)
		task.delay(0.9, function()
			if playing then
				subtitle(name, BOSS_LINES[math.random(1, #BOSS_LINES)], 2)
			end
		end)
		shots({
			{ cf = CFrame.lookAt(face + look * size * 0.9 + Vector3.new(0, size * 0.1, 0), face), time = 1.2 },
			{ cf = CFrame.lookAt(face + look * size * 0.7 + Vector3.new(size * 0.3, -size * 0.1, 0), face), time = 1.6 },
		})
	end)
end

local function mythicalPan(position: Vector3)
	local root = rootPart()
	if not root or (root.Position - position).Magnitude > 2500 or atHelm() then
		return
	end
	local from = root.Position + Vector3.new(0, 20, 0)
	run(function(camera)
		camera.CFrame = CFrame.lookAt(from, position)
	end, function()
		CutsceneController.titleCard("A MYTHICAL RELIC FRUIT", "The sky splits open...", 3)
		shots({
			{ cf = CFrame.lookAt(from, position + Vector3.new(0, 300, 0)), time = 1.6 },
			{ cf = CFrame.lookAt(from + (position - from).Unit * 40, position), time = 1.6 },
		})
	end)
end

-- The Destiny reading orbits the player. Returns once the scene is over, so the caller can
-- reveal the cards after it instead of on top of it.
function CutsceneController.destinyReading(seconds: number)
	local root = rootPart()
	if not root then
		return
	end
	local center = root.Position + Vector3.new(0, 2, 0)
	run(function(camera)
		camera.CFrame = CFrame.lookAt(center + Vector3.new(16, 6, 0), center)
	end, function()
		CutsceneController.titleCard("The Reading of the Tides", "The cards are turning", seconds)
		subtitle("The Fortune-Teller", "Five cards. Five tides. Let us see what the sea has written.", seconds * 0.8)
		local list = {}
		for i = 1, 4 do
			local a = i / 4 * math.pi * 2
			table.insert(list, { cf = CFrame.lookAt(center + Vector3.new(math.cos(a) * 16, 6 + i, math.sin(a) * 16), center), time = seconds / 4 })
		end
		shots(list)
	end)
end

-- A punch-in when an ultimate fires. Doesn't take the camera away from the player.
function CutsceneController.ultimatePunch()
	local camera = workspace.CurrentCamera
	if not camera or playing or Ui.cameraOwner() then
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

	-- Island arrival cards: never during or right after a scene, never twice for one island.
	local lastIsland: Instance? = nil
	task.spawn(function()
		local islands = workspace:WaitForChild("Islands", 60)
		if not islands then
			return
		end
		while true do
			task.wait(1)
			local root = rootPart()
			if root then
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
				if current and current ~= lastIsland and not playing and os.clock() >= quietUntil and not Ui.isHidden() then
					local sea = current:GetAttribute("Sea")
					CutsceneController.titleCard(current.Name, SEA_NAMES[sea :: any] or "", 3)
				end
				if current then
					lastIsland = current -- also set during scenes, so the card isn't owed afterwards
				end
			end
		end
	end)

	Net.get("Cutscene").OnClientEvent:Connect(function(action, payload)
		if action == "BossIntro" and type(payload) == "table" and typeof(payload.boss) == "Instance" then
			task.spawn(bossIntro, payload.boss, tostring(payload.name), tonumber(payload.level) or 1)
		end
	end)
	Net.get("Fruit").OnClientEvent:Connect(function(action, payload)
		if action == "Spawned" and type(payload) == "table" and payload.rarity == "Mythical" and typeof(payload.position) == "Vector3" then
			task.spawn(mythicalPan, payload.position)
		end
	end)
end

return CutsceneController
