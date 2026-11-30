--!strict
--[[
	UI kit: panels, buttons, labels and banners with motion.
	  * Panels pop in (scale + fade) the first time they open; Ui.close animates them out.
	  * Buttons have a two-tone gradient, grow on hover, squash on press and flash on click.
	  * Banners slide down from the top on a dark pill and slide back out.
	  * Ui.tweenBar smooths HUD bars; Ui.floatText pops numbers over the world.
	The look matches the islands: deep sea blue, warm gold trim, bold rounded type.
]]

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")

local Ui = {}

Ui.Theme = {
	panel = Color3.fromRGB(14, 34, 54),
	panelEdge = Color3.fromRGB(236, 200, 120),
	button = Color3.fromRGB(34, 98, 150),
	buttonTop = Color3.fromRGB(70, 150, 205),
	gold = Color3.fromRGB(236, 200, 120),
	text = Color3.fromRGB(245, 245, 250),
}

----------------------------------------------------------------------------
-- layers: gameplay UI, cinematics and system messages are separate ScreenGuis, so
-- cutscenes never fight the HUD for draw order, and the HUD can be hidden as a whole.

local StarterGui = game:GetService("StarterGui")

local layers: { [string]: ScreenGui } = {}

local function layer(name: string, order: number, ignoreInset: boolean): ScreenGui
	local existing = layers[name]
	if existing then
		return existing
	end
	local created = Instance.new("ScreenGui")
	created.Name = name
	created.ResetOnSpawn = false
	created.DisplayOrder = order
	created.IgnoreGuiInset = ignoreInset
	created.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	created.Parent = (Players.LocalPlayer :: Player):WaitForChild("PlayerGui")
	layers[name] = created
	return created
end

-- Gameplay UI: HUD, panels, banners, tracker.
function Ui.root(): ScreenGui
	return layer("TideboundUi", 1, false)
end

-- Cinematics: letterbox, title cards, subtitles, fades. Always above gameplay UI.
function Ui.overlay(): ScreenGui
	return layer("TideboundCinematic", 20, true)
end

-- System messages (startup errors) above everything.
function Ui.system(): ScreenGui
	return layer("TideboundSystem", 100, false)
end

-- Hiding the gameplay UI is reference-counted by reason ("cutscene", "photo"...), so two
-- systems hiding it at once can never re-show it early.
local hiddenBy: { [string]: boolean } = {}
local coreHidden = false

function Ui.setHidden(reason: string, hidden: boolean)
	hiddenBy[reason] = if hidden then true else nil
	local anyHidden = next(hiddenBy) ~= nil
	Ui.root().Enabled = not anyHidden
	if anyHidden ~= coreHidden then
		coreHidden = anyHidden
		for _, kind in { Enum.CoreGuiType.PlayerList, Enum.CoreGuiType.Backpack, Enum.CoreGuiType.Health } do
			pcall(StarterGui.SetCoreGuiEnabled, StarterGui, kind, not anyHidden)
		end
	end
end

function Ui.isHidden(): boolean
	return next(hiddenBy) ~= nil
end

----------------------------------------------------------------------------
-- camera ownership: one system drives the camera at a time (cutscenes, Shipwright, photo).

local cameraOwner: string? = nil

function Ui.claimCamera(owner: string): boolean
	if cameraOwner ~= nil and cameraOwner ~= owner then
		return false
	end
	cameraOwner = owner
	local camera = workspace.CurrentCamera
	if camera then
		camera.CameraType = Enum.CameraType.Scriptable
	end
	return true
end

function Ui.releaseCamera(owner: string)
	if cameraOwner ~= owner then
		return
	end
	cameraOwner = nil
	local camera = workspace.CurrentCamera
	if camera then
		camera.CameraType = Enum.CameraType.Custom
		camera.FieldOfView = 70
		local character = (Players.LocalPlayer :: Player).Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if humanoid then
			camera.CameraSubject = humanoid
		end
	end
end

function Ui.cameraOwner(): string?
	return cameraOwner
end

local function corner(parent: Instance, radius: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
end

local function gradient(parent: Instance, top: Color3, bottom: Color3)
	local g = Instance.new("UIGradient")
	g.Color = ColorSequence.new(top, bottom)
	g.Rotation = 90
	g.Parent = parent
end

function Ui.tween(inst: Instance, seconds: number, goal: { [string]: any }, style: Enum.EasingStyle?, direction: Enum.EasingDirection?): Tween
	local t = TweenService:Create(inst, TweenInfo.new(seconds, style or Enum.EasingStyle.Quint, direction or Enum.EasingDirection.Out), goal)
	t:Play()
	return t
end

function Ui.label(parent: Instance, text: string, size: UDim2, position: UDim2?, color: Color3?): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Size = size
	l.Position = position or UDim2.new()
	l.Font = Enum.Font.GothamBold
	l.TextScaled = true
	l.TextColor3 = color or Ui.Theme.text
	l.Text = text
	l.TextWrapped = true
	l.Parent = parent
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 1.5
	stroke.Transparency = 0.35
	stroke.Parent = l
	return l
end

function Ui.button(parent: Instance, text: string, size: UDim2, position: UDim2, onClick: () -> ()): TextButton
	local b = Instance.new("TextButton")
	b.Size = size
	b.Position = position
	b.BackgroundColor3 = Color3.new(1, 1, 1)
	b.Font = Enum.Font.GothamBold
	b.TextScaled = true
	b.TextColor3 = Ui.Theme.text
	b.Text = text
	b.AutoButtonColor = false
	b.Parent = parent
	corner(b, 8)
	gradient(b, Ui.Theme.buttonTop, Ui.Theme.button)
	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Color = Color3.fromRGB(10, 30, 50)
	stroke.Thickness = 1.5
	stroke.Transparency = 0.3
	stroke.Parent = b
	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, 4)
	pad.PaddingBottom = UDim.new(0, 4)
	pad.PaddingLeft = UDim.new(0, 4)
	pad.PaddingRight = UDim.new(0, 4)
	pad.Parent = b
	local scale = Instance.new("UIScale")
	scale.Parent = b

	-- Motion: grow on hover, squash on press, a gold flash on click.
	b.MouseEnter:Connect(function()
		Ui.tween(scale, 0.15, { Scale = 1.06 })
		Ui.tween(stroke, 0.15, { Color = Ui.Theme.gold, Transparency = 0 })
	end)
	b.MouseLeave:Connect(function()
		Ui.tween(scale, 0.2, { Scale = 1 })
		Ui.tween(stroke, 0.2, { Color = Color3.fromRGB(10, 30, 50), Transparency = 0.3 })
	end)
	b.MouseButton1Down:Connect(function()
		Ui.tween(scale, 0.06, { Scale = 0.94 })
	end)
	b.MouseButton1Up:Connect(function()
		Ui.tween(scale, 0.25, { Scale = 1.04 }, Enum.EasingStyle.Back)
	end)
	b.Activated:Connect(function()
		local flash = Instance.new("Frame")
		flash.Size = UDim2.fromScale(1, 1)
		flash.BackgroundColor3 = Ui.Theme.gold
		flash.BackgroundTransparency = 0.4
		flash.ZIndex = b.ZIndex + 1
		flash.Parent = b
		corner(flash, 8)
		Ui.tween(flash, 0.35, { BackgroundTransparency = 1 })
		task.delay(0.36, function()
			flash:Destroy()
		end)
		onClick()
	end)
	return b
end

-- Panels animate in only when first opened; re-renders (same name) appear instantly.
function Ui.panel(name: string, size: UDim2): Frame
	local existing = Ui.root():FindFirstChild(name)
	local reopening = existing ~= nil and existing:GetAttribute("Closing") ~= true
	if existing then
		-- Removed after the new panel is in place (below): no blank frame between renders.
		existing.Name ..= "_old"
	end
	local f = Instance.new("Frame")
	f.Name = name
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Position = UDim2.fromScale(0.5, 0.5)
	f.Size = size
	f.BackgroundColor3 = Color3.new(1, 1, 1)
	f.BackgroundTransparency = 0.06
	f.Parent = Ui.root()
	corner(f, 14)
	gradient(f, Color3.fromRGB(26, 58, 88), Ui.Theme.panel)
	local stroke = Instance.new("UIStroke")
	stroke.Color = Ui.Theme.panelEdge
	stroke.Thickness = 2
	stroke.Parent = f
	local scale = Instance.new("UIScale")
	scale.Parent = f
	if existing then
		task.defer(function()
			existing:Destroy()
		end)
	end
	if not reopening then
		scale.Scale = 0.85
		f.BackgroundTransparency = 1
		Ui.tween(scale, 0.35, { Scale = 1 }, Enum.EasingStyle.Back)
		Ui.tween(f, 0.25, { BackgroundTransparency = 0.06 })
	end
	return f
end

-- Animates a panel out, then removes it.
function Ui.close(panel: Instance?)
	if not panel or not panel.Parent or panel:GetAttribute("Closing") then
		return
	end
	panel:SetAttribute("Closing", true)
	panel.Name ..= "_closing" -- so toggles and re-renders treat it as gone right away
	local scale = panel:FindFirstChildOfClass("UIScale")
	if scale then
		Ui.tween(scale, 0.18, { Scale = 0.85 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	end
	if panel:IsA("Frame") then
		Ui.tween(panel, 0.18, { BackgroundTransparency = 1 })
	end
	task.delay(0.19, function()
		panel:Destroy()
	end)
end

-- Smoothly resizes a HUD bar's fill.
function Ui.tweenBar(fill: Frame, share: number)
	Ui.tween(fill, 0.25, { Size = UDim2.fromScale(math.clamp(share, 0, 1), 1) })
end

----------------------------------------------------------------------------
-- banners

local bannerQueue: { { text: string, color: Color3?, seconds: number? } } = {}
local showing = false

local function showNext()
	local item = table.remove(bannerQueue, 1)
	if not item then
		showing = false
		return
	end
	showing = true
	-- Hold banners while a cutscene or photo mode has the screen; they show afterwards.
	while Ui.isHidden() do
		task.wait(0.25)
	end
	local pill = Instance.new("Frame")
	pill.Name = "Banner"
	pill.AnchorPoint = Vector2.new(0.5, 0)
	pill.Size = UDim2.fromScale(0.56, 0.06)
	pill.Position = UDim2.fromScale(0.5, -0.1)
	pill.BackgroundColor3 = Color3.fromRGB(8, 20, 34)
	pill.BackgroundTransparency = 0.25
	pill.ZIndex = 50
	pill.Parent = Ui.root()
	corner(pill, 20)
	local stroke = Instance.new("UIStroke")
	stroke.Color = item.color or Ui.Theme.gold
	stroke.Thickness = 2
	stroke.Parent = pill
	local label = Ui.label(pill, item.text, UDim2.fromScale(0.94, 0.8), UDim2.fromScale(0.03, 0.1), item.color)
	label.ZIndex = 51
	Ui.tween(pill, 0.45, { Position = UDim2.fromScale(0.5, 0.075) }, Enum.EasingStyle.Back)
	task.delay(item.seconds or 4, function()
		local out = Ui.tween(pill, 0.3, { Position = UDim2.fromScale(0.5, -0.1) }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		out.Completed:Wait()
		pill:Destroy()
		showNext()
	end)
end

function Ui.banner(text: string, color: Color3?, seconds: number?)
	table.insert(bannerQueue, { text = text, color = color, seconds = seconds })
	if not showing then
		showNext()
	end
end

----------------------------------------------------------------------------
-- world text: damage numbers and pickups

function Ui.floatText(position: Vector3, text: string, color: Color3?, big: boolean?)
	local anchor = Instance.new("Part")
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.CanTouch = false
	anchor.Transparency = 1
	anchor.Size = Vector3.one
	anchor.Position = position + Vector3.new(math.random() * 2 - 1, 2, math.random() * 2 - 1)
	anchor.Parent = workspace
	local billboard = Instance.new("BillboardGui")
	billboard.Size = UDim2.fromOffset(if big then 140 else 90, if big then 54 else 36)
	billboard.AlwaysOnTop = true
	billboard.Parent = anchor
	local label = Ui.label(billboard, text, UDim2.fromScale(1, 1), UDim2.new(), color or Color3.fromRGB(255, 230, 150))
	local scale = Instance.new("UIScale")
	scale.Scale = 0.3
	scale.Parent = label
	Ui.tween(scale, 0.25, { Scale = 1 }, Enum.EasingStyle.Back)
	Ui.tween(billboard, 0.9, { StudsOffset = Vector3.new(0, 4, 0) }, Enum.EasingStyle.Quad)
	task.delay(0.55, function()
		Ui.tween(label, 0.35, { TextTransparency = 1 })
	end)
	task.delay(0.95, function()
		anchor:Destroy()
	end)
end

return Ui
