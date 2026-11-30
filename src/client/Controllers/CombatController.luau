--!strict
--[[
	Fighting on the client: input, aiming, predicted effects and the combat HUD.

	Click: basic attack (Sea Discipline)   1–5: abilities   T: ultimate   K: mastery and disciplines
	Touch players get on-screen buttons.

	The client only sends intents. It plays the effect at once so attacks feel instant,
	and the server resolves the hits.
]]

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local Abilities = require(Shared.Config.Abilities)
local Progression = require(Shared.Config.Progression)
local Ui = require(script.Parent.Parent.Ui)
local Fx = require(script.Parent.Parent.Fx)

local CombatController = {}

local player = Players.LocalPlayer :: Player
local remote: RemoteEvent
local profile: { [string]: any } = {}
local readyAt: { [string]: number } = {}

type Slot = { key: string, slot: any, label: TextLabel?, shade: Frame?, frame: Frame? }
local slots: { Slot } = {
	{ key = "Click", slot = "basic" },
	{ key = "1", slot = 1 },
	{ key = "2", slot = 2 },
	{ key = "3", slot = 3 },
	{ key = "4", slot = 4 },
	{ key = "5", slot = 5 },
	{ key = "T", slot = "ult" },
	{ key = "Y", slot = "ult2" },
}

----------------------------------------------------------------------------
-- which ability sits in a slot (mirrors CombatService's rules for the HUD)

local function abilityIn(slot: any): (Abilities.Ability?, boolean)
	local discipline = Abilities.Disciplines[profile.discipline or "blade"]
	if slot == "basic" then
		return discipline.basic, true
	end
	local fruit = profile.fruit
	local mastery = profile.mastery
	if slot == "ult" then
		if not fruit then
			return nil, false
		end
		return Abilities.Fruits[fruit].ultimate, mastery and mastery.level >= Progression.UltimateUnlock or false
	end
	if slot == "ult2" then
		if not fruit or not mastery or not mastery.awakened then
			return nil, false
		end
		local base = Abilities.Fruits[fruit].ultimate
		local awakened = table.clone(base) :: any
		awakened.id = base.id .. "_awakened"
		awakened.name = base.name .. " (Awakened)"
		awakened.fx = `{base.element}_AwakenedUlt`
		return awakened, mastery.level >= 350
	end
	if fruit then
		local level = if mastery then mastery.level else 1
		return Abilities.Fruits[fruit].abilities[slot], level >= Progression.AbilityUnlocks[slot]
	end
	local d = profile.disciplines and profile.disciplines[profile.discipline]
	local level = if d then d.level else 1
	return discipline.abilities[slot], level >= Progression.DisciplineUnlocks[slot]
end

----------------------------------------------------------------------------
-- aiming

local function aimPoint(): Vector3?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local camera = workspace.CurrentCamera
	if not root or not camera then
		return nil
	end
	local screen = if UserInputService.TouchEnabled and not UserInputService.MouseEnabled
		then camera.ViewportSize / 2
		else UserInputService:GetMouseLocation()
	local ray = camera:ViewportPointToRay(screen.X, screen.Y)
	local params = RaycastParams.new()
	local ignore: { Instance } = { character :: Model }
	for _, name in { "Fx", "Ocean" } do
		local f = workspace:FindFirstChild(name)
		if f then
			table.insert(ignore, f)
		end
	end
	params.FilterDescendantsInstances = ignore
	local hit = workspace:Raycast(ray.Origin, ray.Direction * 600, params)
	if hit then
		return hit.Position
	end
	-- Aiming at open sea: use the point on the water plane, or straight ahead.
	if ray.Direction.Y < -0.01 then
		local t = (0 - ray.Origin.Y) / ray.Direction.Y
		return ray.Origin + ray.Direction * t
	end
	return root.Position + ray.Direction * 120
end

----------------------------------------------------------------------------
-- casting

local function cast(slot: any)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = humanoid and humanoid.RootPart
	if not humanoid or not root or humanoid.Health <= 0 or humanoid:GetAttribute("Stunned") then
		return
	end
	-- At the helm, clicks steer the camera, not attacks.
	local seat = humanoid.SeatPart
	if seat and (seat:IsA("VehicleSeat") or seat.Name == "CannonSeat") then
		return
	end
	local ability, unlocked = abilityIn(slot)
	if not ability or not unlocked then
		remote:FireServer("Cast", { slot = slot, aim = root.Position }) -- server explains why
		return
	end
	if (readyAt[ability.id] or 0) > os.clock() then
		return
	end
	if (player:GetAttribute("Energy") or 0) < ability.energy then
		Ui.banner("Not enough Energy.", Color3.fromRGB(255, 160, 120), 1.2)
		return
	end
	local aim = aimPoint() or root.Position
	remote:FireServer("Cast", { slot = slot, aim = aim })
	if slot == "ult" or slot == "ult2" then
		require(script.Parent.CutsceneController).ultimatePunch()
	end

	-- Predicted effect: the server's version goes to everyone else.
	local reach = ability.range or ability.radius or 20
	local offset = aim - root.Position
	if offset.Magnitude > reach then
		aim = root.Position + offset.Unit * reach
	end
	local dir = (aim - root.Position) * Vector3.new(1, 0, 1)
	dir = if dir.Magnitude > 0.1 then dir.Unit else root.CFrame.LookVector
	local isDash = ability.kind == "Dash"
	Fx.play(ability.fx or `{ability.element}_{ability.kind}`, {
		from = root.Position,
		to = if isDash then root.Position + dir * (ability.range or 20) else aim,
		radius = ability.radius,
		width = ability.width,
		duration = ability.duration,
		speed = ability.speed,
		tint = player:GetAttribute("VfxTint"),
	} :: any, ability.kind)
	readyAt[ability.id] = os.clock() + ability.cooldown -- refined by the server's "Cooldown"
end

----------------------------------------------------------------------------
-- HUD

local hud: Frame
local bars: { [string]: Frame } = {}
local barText: { [string]: TextLabel } = {}

local function bar(name: string, color: Color3, y: number)
	local back = Instance.new("Frame")
	back.Name = name
	back.Size = UDim2.new(1, 0, 0, 14)
	back.Position = UDim2.new(0, 0, 0, y)
	back.BackgroundColor3 = Color3.fromRGB(20, 30, 40)
	back.BackgroundTransparency = 0.3
	back.Parent = hud
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 6)
	corner.Parent = back
	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.Size = UDim2.fromScale(1, 1)
	fill.BackgroundColor3 = color
	fill.Parent = back
	local c2 = corner:Clone()
	c2.Parent = fill
	local text = Ui.label(back, "", UDim2.fromScale(1, 1), UDim2.new(), Color3.new(1, 1, 1))
	text.ZIndex = 2
	bars[name] = fill
	barText[name] = text
end

local function buildHud()
	hud = Instance.new("Frame")
	hud.Name = "CombatHud"
	hud.AnchorPoint = Vector2.new(0.5, 1)
	hud.Position = UDim2.new(0.5, 0, 1, -100)
	hud.Size = UDim2.fromOffset(480, 120)
	hud.BackgroundTransparency = 1
	hud.Parent = Ui.root()

	bar("Health", Color3.fromRGB(220, 70, 70), 0)
	bar("Energy", Color3.fromRGB(80, 180, 255), 18)
	bar("Xp", Color3.fromRGB(240, 200, 90), 36)

	for i, s in slots do
		local frame = Instance.new("Frame")
		frame.Size = UDim2.fromOffset(56, 56)
		frame.Position = UDim2.fromOffset((i - 1) * 60, 58)
		frame.BackgroundColor3 = Color3.fromRGB(24, 48, 72)
		frame.Parent = hud
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 8)
		corner.Parent = frame
		local key = Ui.label(frame, s.key, UDim2.new(1, -6, 0.3, 0), UDim2.fromOffset(3, 2), Color3.fromRGB(236, 200, 120))
		key.TextXAlignment = Enum.TextXAlignment.Left
		local label = Ui.label(frame, "", UDim2.new(1, -6, 0.6, 0), UDim2.new(0, 3, 0.35, 0))
		label.Font = Enum.Font.Gotham
		local shade = Instance.new("Frame")
		shade.Size = UDim2.fromScale(1, 0)
		shade.AnchorPoint = Vector2.new(0, 1)
		shade.Position = UDim2.fromScale(0, 1)
		shade.BackgroundColor3 = Color3.new(0, 0, 0)
		shade.BackgroundTransparency = 0.45
		shade.ZIndex = 3
		shade.Parent = frame
		s.label, s.shade, s.frame = label, shade, frame

		if UserInputService.TouchEnabled then
			local button = Instance.new("TextButton")
			button.BackgroundTransparency = 1
			button.Text = ""
			button.Size = UDim2.fromScale(1, 1)
			button.ZIndex = 4
			button.Parent = frame
			button.Activated:Connect(function()
				cast(s.slot)
			end)
		end
	end
end

local function updateHud()
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		Ui.tweenBar(bars.Health, humanoid.Health / math.max(humanoid.MaxHealth, 1))
		barText.Health.Text = `{math.floor(humanoid.Health)} / {math.floor(humanoid.MaxHealth)}`
	end
	local maxEnergy = profile.maxEnergy or 100
	local e = player:GetAttribute("Energy") or 0
	Ui.tweenBar(bars.Energy, e / maxEnergy)
	barText.Energy.Text = `Energy {e}`
	local xp = player:GetAttribute("Xp") or 0
	local need = player:GetAttribute("XpToNext") or 1
	Ui.tweenBar(bars.Xp, xp / math.max(need, 1))
	barText.Xp.Text = `Lv {player:GetAttribute("Level") or 1}   ·   {player:GetAttribute("Gold") or 0} gold`

	local now = os.clock()
	for _, s in slots do
		local ability, unlocked = abilityIn(s.slot)
		if s.label and s.shade and s.frame then
			s.label.Text = if ability then ability.name else "—"
			s.frame.BackgroundColor3 = if ability and unlocked
				then (Abilities.ElementColors[ability.element] or Color3.new(1, 1, 1)):Lerp(Color3.fromRGB(24, 48, 72), 0.6)
				else Color3.fromRGB(40, 44, 50)
			local remaining = if ability then (readyAt[ability.id] or 0) - now else 0
			local total = if ability then ability.cooldown else 1
			s.shade.Size = UDim2.fromScale(1, if remaining > 0 then math.clamp(remaining / total, 0, 1) else 0)
		end
	end
end

----------------------------------------------------------------------------
-- mastery and discipline panel (K)

local function showMastery()
	local panel = Ui.panel("Mastery", UDim2.fromScale(0.7, 0.72))
	local fruit = profile.fruit
	local m = profile.mastery
	local title = if fruit and m
		then `{(string.gsub(fruit, "_", " "))}   ·   Mastery {m.level}   ·   {m.points} Resonance Points`
		else "No Resonance: fighting Unbound (+15% Discipline damage)"
	Ui.label(panel, title, UDim2.fromScale(0.9, 0.06), UDim2.fromScale(0.05, 0.02), Color3.fromRGB(236, 200, 120))

	-- Disciplines
	for i, name in Abilities.DisciplineOrder do
		local d = profile.disciplines and profile.disciplines[name]
		local text = `{name} {if d then d.level else 1}`
		local b = Ui.button(panel, text, UDim2.fromScale(0.2, 0.06), UDim2.fromScale(0.04 + (i - 1) * 0.235, 0.1), function()
			remote:FireServer("SetDiscipline", { name = name })
		end)
		if profile.discipline == name then
			b.BackgroundColor3 = Color3.fromRGB(180, 130, 50)
		end
	end

	if fruit and m then
		for col, branch in Abilities.TreeBranches do
			local x = 0.03 + (col - 1) * 0.325
			Ui.label(panel, branch, UDim2.fromScale(0.3, 0.05), UDim2.fromScale(x, 0.19), Color3.fromRGB(200, 220, 240))
			for row, node in Abilities.Tree[branch] do
				local rank = m.nodes[node.id] or 0
				local need = 100 + (row - 1) * 25
				local y = 0.25 + (row - 1) * 0.075
				local text = `{node.name}  {rank}/{node.maxRank}` .. (if m.level < need then `  (M{need})` else "")
				local b = Ui.button(panel, text, UDim2.fromScale(0.3, 0.065), UDim2.fromScale(x, y), function()
					remote:FireServer("Spend", { node = node.id })
				end)
				if m.level < need then
					b.BackgroundColor3 = Color3.fromRGB(60, 64, 70)
				elseif rank >= node.maxRank then
					b.BackgroundColor3 = Color3.fromRGB(150, 110, 40)
				end
			end
		end
		Ui.button(panel, "Respec (at a Relic Shrine)", UDim2.fromScale(0.3, 0.06), UDim2.fromScale(0.03, 0.9), function()
			remote:FireServer("Respec")
		end)
	end
	Ui.button(panel, "Close", UDim2.fromScale(0.15, 0.06), UDim2.fromScale(0.82, 0.9), function()
		Ui.close(panel)
	end)
end

----------------------------------------------------------------------------
-- server messages

local function blind(seconds: number)
	local cover = Instance.new("Frame")
	cover.Size = UDim2.fromScale(1, 1)
	cover.BackgroundColor3 = Color3.new(0, 0, 0)
	cover.BackgroundTransparency = 0.15
	cover.ZIndex = 50
	cover.Parent = Ui.root()
	task.delay(seconds, function()
		local fade = TweenService:Create(cover, TweenInfo.new(0.4), { BackgroundTransparency = 1 })
		fade:Play()
		fade.Completed:Wait()
		cover:Destroy()
	end)
end

local function reveal(radius: number, seconds: number)
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root then
		return
	end
	local shown: { Highlight } = {}
	local function mark(model: Instance, color: Color3)
		if model:IsA("Model") and (model:GetPivot().Position - root.Position).Magnitude <= radius then
			local h = Instance.new("Highlight")
			h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
			h.FillColor = color
			h.FillTransparency = 0.5
			h.OutlineColor = color
			h.Parent = model
			table.insert(shown, h)
		end
	end
	local fruits = workspace:FindFirstChild("RelicFruits")
	for _, model in if fruits then fruits:GetChildren() else {} do
		mark(model, Color3.fromRGB(255, 220, 110))
	end
	for _, model in CollectionService:GetTagged("Treasure") do
		mark(model, Color3.fromRGB(120, 230, 160))
	end
	for _, model in CollectionService:GetTagged("Enemy") do
		mark(model, Color3.fromRGB(255, 90, 80))
	end
	task.delay(seconds, function()
		for _, h in shown do
			h:Destroy()
		end
	end)
end

function CombatController.start()
	remote = Net.get("Combat")
	buildHud()

	remote.OnClientEvent:Connect(function(action, payload)
		if type(payload) ~= "table" then
			return
		end
		if action == "Profile" then
			profile = payload
			if Ui.root():FindFirstChild("Mastery") then
				showMastery()
			end
		elseif action == "Cooldown" then
			readyAt[payload.id] = os.clock() + payload.seconds
		elseif action == "Error" then
			Ui.banner(tostring(payload.message), Color3.fromRGB(255, 160, 120), 2)
		elseif action == "Push" and typeof(payload.velocity) == "Vector3" then
			local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
			if root then
				root.AssemblyLinearVelocity += payload.velocity
			end
		elseif action == "Blind" then
			blind(math.clamp(tonumber(payload.seconds) or 1, 0, 3))
		elseif action == "Reveal" then
			reveal(tonumber(payload.radius) or 600, math.clamp(tonumber(payload.seconds) or 10, 0, 30))
		end
	end)

	Net.get("Fx").OnClientEvent:Connect(function(name, params, kind)
		if type(name) == "string" and type(params) == "table" and typeof(params.from) == "Vector3" then
			Fx.play(name, params, kind)
		end
	end)

	local keys: { [Enum.KeyCode]: any } = {
		[Enum.KeyCode.One] = 1,
		[Enum.KeyCode.Two] = 2,
		[Enum.KeyCode.Three] = 3,
		[Enum.KeyCode.Four] = 4,
		[Enum.KeyCode.Five] = 5,
		[Enum.KeyCode.T] = "ult",
		[Enum.KeyCode.Y] = "ult2",
		[Enum.KeyCode.ButtonX] = "basic",
		[Enum.KeyCode.ButtonY] = 1,
		[Enum.KeyCode.ButtonB] = 2,
		[Enum.KeyCode.ButtonR1] = 3,
		[Enum.KeyCode.ButtonL1] = 4,
		[Enum.KeyCode.ButtonR2] = 5,
		[Enum.KeyCode.ButtonL2] = "ult",
	}
	UserInputService.InputBegan:Connect(function(input, processed)
		if processed then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			cast("basic")
		elseif input.KeyCode == Enum.KeyCode.K then
			local open = Ui.root():FindFirstChild("Mastery")
			if open then
				Ui.close(open)
			else
				showMastery()
			end
		elseif keys[input.KeyCode] ~= nil then
			cast(keys[input.KeyCode])
		end
	end)

	local acc = 0
	RunService.RenderStepped:Connect(function(dt)
		acc += dt
		if acc >= 0.1 then
			acc = 0
			updateHud()
		end
	end)

	remote:FireServer("Profile")
end

return CombatController
