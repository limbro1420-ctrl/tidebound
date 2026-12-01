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
local levelText: TextLabel
local goldText: TextLabel

-- A labelled bar on a dark wooden backing: "HEALTH" on the left, the value on the right.
local function bar(parent: Frame, name: string, caption: string, color: Color3, y: number, width: number)
	local back = Instance.new("Frame")
	back.Name = name
	back.Size = UDim2.fromOffset(width, 22)
	back.Position = UDim2.fromOffset(0, y)
	back.BackgroundColor3 = Ui.Theme.woodDark
	back.Parent = parent
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 5)
	corner.Parent = back
	local edge = Instance.new("UIStroke")
	edge.Color = Ui.Theme.brass
	edge.Thickness = 1.5
	edge.Parent = back
	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.Size = UDim2.fromScale(1, 1)
	fill.BackgroundColor3 = color
	fill.Parent = back
	corner:Clone().Parent = fill
	local shine = Instance.new("UIGradient")
	shine.Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.new(0.7, 0.7, 0.7))
	shine.Rotation = 90
	shine.Parent = fill
	local cap = Ui.label(back, caption, UDim2.new(0.5, -6, 1, -4), UDim2.fromOffset(6, 2))
	cap.TextXAlignment = Enum.TextXAlignment.Left
	Ui.maxText(cap, 13)
	cap.ZIndex = 2
	local value = Ui.label(back, "", UDim2.new(0.5, -6, 1, -4), UDim2.new(0.5, 0, 0, 2))
	value.TextXAlignment = Enum.TextXAlignment.Right
	Ui.maxText(value, 13)
	value.ZIndex = 2
	bars[name] = fill
	barText[name] = value
end

local function buildHud()
	-- Status card, top left: portrait in a brass frame, level badge, three bars, gold.
	local card = Instance.new("Frame")
	card.Name = "StatusCard"
	card.Position = UDim2.fromOffset(10, 8)
	card.Size = UDim2.fromOffset(330, 112)
	card.BackgroundTransparency = 1
	card.Parent = Ui.root()
	Ui.fitToScreen(card)

	local portrait = Instance.new("Frame")
	portrait.Name = "Portrait"
	portrait.Size = UDim2.fromOffset(84, 92)
	portrait.BackgroundColor3 = Ui.Theme.wood
	portrait.Parent = card
	local pc = Instance.new("UICorner")
	pc.CornerRadius = UDim.new(0, 10)
	pc.Parent = portrait
	local ps = Instance.new("UIStroke")
	ps.Color = Ui.Theme.silver
	ps.Thickness = 3
	ps.Parent = portrait
	local face = Instance.new("ImageLabel")
	face.Name = "Face"
	face.BackgroundTransparency = 1
	face.Size = UDim2.new(1, -10, 1, -14)
	face.Position = UDim2.fromOffset(5, 4)
	face.Parent = portrait
	task.spawn(function()
		local ok, image = pcall(Players.GetUserThumbnailAsync, Players, player.UserId, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size150x150)
		if ok and type(image) == "string" then
			face.Image = image
		end
	end)
	local badge = Instance.new("Frame")
	badge.Name = "LevelBadge"
	badge.AnchorPoint = Vector2.new(0.5, 0.5)
	badge.Position = UDim2.new(0.5, 0, 1, 2)
	badge.Size = UDim2.fromOffset(40, 28)
	badge.BackgroundColor3 = Color3.fromRGB(30, 70, 76)
	badge.ZIndex = 2
	badge.Parent = portrait
	local bc = Instance.new("UICorner")
	bc.CornerRadius = UDim.new(0, 8)
	bc.Parent = badge
	local bs = Instance.new("UIStroke")
	bs.Color = Ui.Theme.brass
	bs.Thickness = 2
	bs.Parent = badge
	levelText = Ui.label(badge, "1", UDim2.fromScale(1, 1), UDim2.new())
	Ui.maxText(levelText, 16)
	levelText.ZIndex = 3

	local stack = Instance.new("Frame")
	stack.Name = "Bars"
	stack.Position = UDim2.fromOffset(94, 4)
	stack.Size = UDim2.fromOffset(230, 100)
	stack.BackgroundTransparency = 1
	stack.Parent = card
	bar(stack, "Health", "HEALTH", Color3.fromRGB(196, 52, 46), 0, 230)
	bar(stack, "Energy", "ENERGY", Color3.fromRGB(52, 112, 200), 26, 214)
	bar(stack, "Xp", "XP", Color3.fromRGB(60, 150, 150), 52, 198)
	local purse = Instance.new("Frame")
	purse.Name = "Gold"
	purse.Position = UDim2.fromOffset(0, 79)
	purse.Size = UDim2.fromOffset(150, 22)
	purse.BackgroundColor3 = Ui.Theme.woodDark
	purse.BackgroundTransparency = 0.15
	purse.Parent = stack
	local gc = Instance.new("UICorner")
	gc.CornerRadius = UDim.new(0, 5)
	gc.Parent = purse
	local gs = Instance.new("UIStroke")
	gs.Color = Ui.Theme.brassDark
	gs.Parent = purse
	goldText = Ui.label(purse, "", UDim2.new(1, -10, 1, -4), UDim2.fromOffset(6, 2), Ui.Theme.gold)
	goldText.TextXAlignment = Enum.TextXAlignment.Left
	Ui.maxText(goldText, 14)

	-- Ability hotbar, bottom centre: wooden slots with a key badge. On phones it sits higher,
	-- clear of the thumbstick and the jump button.
	local touchOnly = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
	hud = Instance.new("Frame")
	hud.Name = "CombatHud"
	hud.AnchorPoint = Vector2.new(0.5, 1)
	hud.Position = UDim2.new(0.5, 0, 1, if touchOnly then -96 else -14)
	hud.Size = UDim2.fromOffset(#slots * 64, 66)
	hud.BackgroundTransparency = 1
	hud.Parent = Ui.root()
	Ui.fitToScreen(hud)

	for i, s in slots do
		local frame = Instance.new("Frame")
		frame.Size = UDim2.fromOffset(58, 58)
		frame.Position = UDim2.fromOffset((i - 1) * 64 + 3, 4)
		frame.BackgroundColor3 = Ui.Theme.wood
		frame.ClipsDescendants = false
		frame.Parent = hud
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 9)
		corner.Parent = frame
		local edge = Instance.new("UIStroke")
		edge.Color = Ui.Theme.silver
		edge.Thickness = 2
		edge.Parent = frame
		local label = Ui.label(frame, "", UDim2.new(1, -6, 0.62, 0), UDim2.new(0, 3, 0.1, 0))
		Ui.plain(label)
		Ui.maxText(label, 12)
		local keyBadge = Instance.new("Frame")
		keyBadge.AnchorPoint = Vector2.new(0.5, 0.5)
		keyBadge.Position = UDim2.new(0.5, 0, 1, 0)
		keyBadge.Size = UDim2.fromOffset(if #s.key > 2 then 40 else 24, 18)
		keyBadge.BackgroundColor3 = Color3.fromRGB(40, 92, 70)
		keyBadge.ZIndex = 5
		keyBadge.Parent = frame
		local kc = Instance.new("UICorner")
		kc.CornerRadius = UDim.new(0, 5)
		kc.Parent = keyBadge
		local ks = Instance.new("UIStroke")
		ks.Color = Ui.Theme.brass
		ks.Parent = keyBadge
		local keyText = if touchOnly then (if s.slot == "basic" then "Hit" else tostring(s.key)) else s.key
		local key = Ui.label(keyBadge, keyText, UDim2.fromScale(1, 1), UDim2.new())
		Ui.maxText(key, 11)
		key.ZIndex = 6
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
			button.ZIndex = 7
			button.Parent = frame
			button.Activated:Connect(function()
				cast(s.slot)
			end)
		end
	end
end

local function percent(a: number, b: number): string
	return `{math.floor(math.clamp(a / math.max(b, 1), 0, 1) * 100 + 0.5)}%`
end

local function withCommas(n: number): string
	local s = tostring(math.floor(n))
	local formatted = s
	repeat
		local k
		formatted, k = string.gsub(formatted, "^(-?%d+)(%d%d%d)", "%1,%2")
	until k == 0
	return formatted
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
	barText.Energy.Text = percent(e, maxEnergy)
	local xp = player:GetAttribute("Xp") or 0
	local need = player:GetAttribute("XpToNext") or 1
	Ui.tweenBar(bars.Xp, xp / math.max(need, 1))
	barText.Xp.Text = percent(xp, need)
	levelText.Text = tostring(player:GetAttribute("Level") or 1)
	goldText.Text = `💰 {withCommas(player:GetAttribute("Gold") or 0)} gold`

	local now = os.clock()
	for _, s in slots do
		local ability, unlocked = abilityIn(s.slot)
		if s.label and s.shade and s.frame then
			s.label.Text = if ability then ability.name else "—"
			s.frame.BackgroundColor3 = if ability and unlocked
				then (Abilities.ElementColors[ability.element] or Color3.new(1, 1, 1)):Lerp(Ui.Theme.wood, 0.55)
				else Ui.Theme.woodDark
			local remaining = if ability then (readyAt[ability.id] or 0) - now else 0
			local total = if ability then ability.cooldown else 1
			s.shade.Size = UDim2.fromScale(1, if remaining > 0 then math.clamp(remaining / total, 0, 1) else 0)
		end
	end
end

----------------------------------------------------------------------------
-- mastery and discipline panel (K)

local function showMastery()
	local panel = Ui.panel("Mastery", UDim2.fromScale(0.7, 0.74), "Mastery")
	local fruit = profile.fruit
	local m = profile.mastery
	local title = if fruit and m
		then `{(string.gsub(fruit, "_", " "))}   ·   Mastery {m.level}   ·   {m.points} Resonance Points`
		else "No Resonance: fighting Unbound (+15% Discipline damage)"
	Ui.label(panel, title, UDim2.fromScale(0.9, 0.06), UDim2.fromScale(0.05, 0.065), Ui.Theme.gold)

	-- Sea Disciplines: one button each; pass-only styles show a lock until owned.
	local count = #Abilities.DisciplineOrder
	local width = 0.92 / count
	for i, name in Abilities.DisciplineOrder do
		local def = Abilities.Disciplines[name]
		local d = profile.disciplines and profile.disciplines[name]
		local locked = def.pass ~= nil and player:GetAttribute(`Pass_{def.pass}`) ~= true
		local display = Abilities.DisciplineNames[name] or name
		local text = if locked then `🔒 {display}` else `{display} {if d then d.level else 1}`
		local b = Ui.button(panel, text, UDim2.fromScale(width - 0.015, 0.06), UDim2.fromScale(0.04 + (i - 1) * width, 0.13), function()
			remote:FireServer("SetDiscipline", { name = name })
		end)
		if profile.discipline == name then
			b.BackgroundColor3 = Color3.fromRGB(196, 140, 52)
		elseif locked then
			b.BackgroundColor3 = Color3.fromRGB(84, 70, 60)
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
	Ui.addMenuButton({ id = "Mastery", label = "Mastery", icon = "⚔", order = 30, key = "K", onClick = function()
		Ui.toggle("Mastery", showMastery)
	end })
	-- A pass bought mid-session unlocks its style in the open panel straight away.
	player.AttributeChanged:Connect(function(name)
		if string.sub(name, 1, 5) == "Pass_" and Ui.root():FindFirstChild("Mastery") then
			showMastery()
		end
	end)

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
			Ui.toggle("Mastery", showMastery)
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
