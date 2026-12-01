--!strict
--[[
	UI kit in the Tidebound "ship's cabin" style: dark planked wood, brass trim, silver corner
	plates and bolts, a brass title plaque with a ship's wheel behind it, parchment inputs.
	  * Panels pop in (scale + fade) the first time they open; Ui.close animates them out.
	    Every panel gets a title plaque (optional) and an X in its corner.
	  * Buttons are wooden plaques that grow on hover, squash on press and flash on click.
	    Setting a button's BackgroundColor3 tints the wood (selected, locked...).
	  * Text: Merriweather for reading, Fondamento for titles. Scaled text is capped so a big
	    box never shows giant letters, and has a dark outline so it reads on any background.
	  * Banners slide down on a wooden plank; Ui.floatText pops numbers over the world.
	  * Ui.addMenuButton builds the side menu (every panel reachable by touch, mouse or pad).
	  * Ui.scaleFactor() sizes pixel-based UI (HUD, menu) to the screen and the player's
	    UI size setting; Ui.fitToScreen(frame) keeps a frame scaled with it.
]]

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local StarterGui = game:GetService("StarterGui")
local UserInputService = game:GetService("UserInputService")

local Ui = {}

local rgb = Color3.fromRGB

Ui.Theme = {
	wood = rgb(116, 72, 42),
	woodDark = rgb(66, 40, 24),
	woodLight = rgb(150, 98, 56),
	seam = rgb(48, 28, 16),
	brass = rgb(226, 180, 92),
	brassDark = rgb(140, 98, 40),
	silver = rgb(196, 200, 208),
	parchment = rgb(242, 226, 190),
	ink = rgb(56, 34, 20),
	-- Names kept from the first theme; other screens use them.
	panel = rgb(116, 72, 42),
	panelEdge = rgb(226, 180, 92),
	button = rgb(150, 98, 56),
	buttonTop = rgb(176, 120, 72),
	gold = rgb(255, 214, 128),
	text = rgb(252, 242, 220),
}

local function fontOf(enum: Enum.Font, weight: Enum.FontWeight): Font
	local ok, font = pcall(function()
		return Font.new(Font.fromEnum(enum).Family, weight)
	end)
	return if ok and font then font else Font.fromEnum(Enum.Font.SourceSans)
end

Ui.Fonts = {
	title = fontOf(Enum.Font.Fondamento, Enum.FontWeight.Regular),
	heading = fontOf(Enum.Font.Merriweather, Enum.FontWeight.Bold),
	body = fontOf(Enum.Font.Merriweather, Enum.FontWeight.Regular),
}

----------------------------------------------------------------------------
-- layers: gameplay UI, cinematics and system messages are separate ScreenGuis, so
-- cutscenes never fight the HUD for draw order, and the HUD can be hidden as a whole.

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

----------------------------------------------------------------------------
-- screen scale for pixel-sized UI (HUD, side menu): follows the screen and a player setting

local userScale = 1
local scaled: { UIScale } = {}

function Ui.scaleFactor(): number
	local camera = workspace.CurrentCamera
	local size = if camera then camera.ViewportSize else Vector2.new(1280, 720)
	local fit = math.min(size.X / 1280, size.Y / 720)
	return math.clamp(fit, 0.55, 1.3) * userScale
end

local function rescale()
	local s = Ui.scaleFactor()
	for i = #scaled, 1, -1 do
		local scale = scaled[i]
		if scale.Parent then
			scale.Scale = s
		else
			table.remove(scaled, i)
		end
	end
end

-- Keeps a pixel-sized frame scaled to the screen.
function Ui.fitToScreen(frame: GuiObject): UIScale
	local scale = Instance.new("UIScale")
	scale.Scale = Ui.scaleFactor()
	scale.Parent = frame
	table.insert(scaled, scale)
	return scale
end

-- The player's UI size setting: 0.85 small, 1 normal, 1.15 large.
function Ui.setUserScale(value: number)
	userScale = math.clamp(value, 0.7, 1.4)
	rescale()
end

function Ui.userScale(): number
	return userScale
end

task.spawn(function()
	local camera = workspace.CurrentCamera
	while not camera do
		task.wait(0.1)
		camera = workspace.CurrentCamera
	end
	camera:GetPropertyChangedSignal("ViewportSize"):Connect(rescale)
	workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		local c = workspace.CurrentCamera
		if c then
			c:GetPropertyChangedSignal("ViewportSize"):Connect(rescale)
			rescale()
		end
	end)
end)

----------------------------------------------------------------------------
-- building blocks

local function corner(parent: Instance, radius: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
end

local function stroke(parent: Instance, color: Color3, thickness: number, transparency: number?): UIStroke
	local s = Instance.new("UIStroke")
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Color = color
	s.Thickness = thickness
	s.Transparency = transparency or 0
	s.Parent = parent
	return s
end

-- Light-to-shade gradient: multiplies whatever BackgroundColor3 the frame has.
local function shading(parent: Instance, top: number, bottom: number)
	local g = Instance.new("UIGradient")
	g.Color = ColorSequence.new(Color3.new(top, top, top), Color3.new(bottom, bottom, bottom))
	g.Rotation = 90
	g.Parent = parent
end

-- Planks: horizontal seams across a frame, drawn with one gradient (no images needed).
local function planks(parent: Instance, count: number)
	local keys = { ColorSequenceKeypoint.new(0, Color3.new(1, 1, 1)) }
	for i = 1, count - 1 do
		local t = i / count
		local light = if i % 2 == 0 then 1 else 0.93 -- alternate plank tones
		table.insert(keys, ColorSequenceKeypoint.new(t - 0.012, Color3.new(light, light, light)))
		table.insert(keys, ColorSequenceKeypoint.new(t - 0.004, Color3.new(0.55, 0.55, 0.55)))
		table.insert(keys, ColorSequenceKeypoint.new(t, Color3.new(if i % 2 == 0 then 0.93 else 1, if i % 2 == 0 then 0.93 else 1, if i % 2 == 0 then 0.93 else 1)))
	end
	table.insert(keys, ColorSequenceKeypoint.new(1, Color3.new(0.85, 0.85, 0.85)))
	local g = Instance.new("UIGradient")
	g.Color = ColorSequence.new(keys)
	g.Rotation = 90
	g.Parent = parent
end

local function textLimit(parent: Instance, max: number, min: number?)
	local c = Instance.new("UITextSizeConstraint")
	c.MaxTextSize = max
	c.MinTextSize = min or 8
	c.Parent = parent
end

local function bolt(parent: Instance, x: number, y: number, size: number)
	local b = Instance.new("Frame")
	b.Name = "Bolt"
	b.AnchorPoint = Vector2.new(0.5, 0.5)
	b.Position = UDim2.new(x, if x < 0.5 then 9 else -9, y, if y < 0.5 then 9 else -9)
	b.Size = UDim2.fromOffset(size, size)
	b.BackgroundColor3 = Ui.Theme.silver
	b.ZIndex = 2
	b.Parent = parent
	corner(b, size)
	stroke(b, Ui.Theme.seam, 1, 0.3)
end

-- A ship's wheel drawn from frames: rim, hub and eight spokes with handles.
function Ui.wheel(parent: Instance, size: number, position: UDim2, z: number?): Frame
	local holder = Instance.new("Frame")
	holder.Name = "Wheel"
	holder.AnchorPoint = Vector2.new(0.5, 0.5)
	holder.Position = position
	holder.Size = UDim2.fromOffset(size, size)
	holder.BackgroundTransparency = 1
	holder.ZIndex = z or 1
	holder.Parent = parent
	for i = 0, 3 do
		local spoke = Instance.new("Frame")
		spoke.AnchorPoint = Vector2.new(0.5, 0.5)
		spoke.Position = UDim2.fromScale(0.5, 0.5)
		spoke.Size = UDim2.new(0, math.max(3, size * 0.07), 1.2, 0)
		spoke.Rotation = i * 45
		spoke.BackgroundColor3 = Ui.Theme.woodDark
		spoke.BorderSizePixel = 0
		spoke.ZIndex = holder.ZIndex
		spoke.Parent = holder
		corner(spoke, 3)
	end
	local rim = Instance.new("Frame")
	rim.AnchorPoint = Vector2.new(0.5, 0.5)
	rim.Position = UDim2.fromScale(0.5, 0.5)
	rim.Size = UDim2.fromScale(0.8, 0.8)
	rim.BackgroundTransparency = 1
	rim.ZIndex = holder.ZIndex
	rim.Parent = holder
	corner(rim, size)
	stroke(rim, Ui.Theme.wood, math.max(3, size * 0.09))
	local hub = Instance.new("Frame")
	hub.AnchorPoint = Vector2.new(0.5, 0.5)
	hub.Position = UDim2.fromScale(0.5, 0.5)
	hub.Size = UDim2.fromScale(0.24, 0.24)
	hub.BackgroundColor3 = Ui.Theme.wood
	hub.ZIndex = holder.ZIndex
	hub.Parent = holder
	corner(hub, size)
	stroke(hub, Ui.Theme.brass, 2)
	return holder
end

function Ui.tween(inst: Instance, seconds: number, goal: { [string]: any }, style: Enum.EasingStyle?, direction: Enum.EasingDirection?): Tween
	local t = TweenService:Create(inst, TweenInfo.new(seconds, style or Enum.EasingStyle.Quint, direction or Enum.EasingDirection.Out), goal)
	t:Play()
	return t
end

-- Labels default to bold reading text, capped at 24 px so short text in a big box stays sane.
function Ui.label(parent: Instance, text: string, size: UDim2, position: UDim2?, color: Color3?): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Size = size
	l.Position = position or UDim2.new()
	l.FontFace = Ui.Fonts.heading
	l.TextScaled = true
	l.TextColor3 = color or Ui.Theme.text
	l.Text = text
	l.TextWrapped = true
	l.Parent = parent
	textLimit(l, 24)
	local outline = Instance.new("UIStroke")
	outline.Color = rgb(26, 14, 6)
	outline.Thickness = 1.2
	outline.Transparency = 0.25
	outline.Parent = l
	return l
end

-- Switches a label to the lighter reading weight (descriptions, lists).
function Ui.plain(label: TextLabel): TextLabel
	label.FontFace = Ui.Fonts.body
	return label
end

-- Removes a label's dark outline (dark text on light backgrounds doesn't need one).
function Ui.noOutline(label: TextLabel): TextLabel
	local outline = label:FindFirstChildOfClass("UIStroke")
	if outline then
		outline:Destroy()
	end
	return label
end

-- Sets a label's largest text size (titles go bigger, fine print smaller).
function Ui.maxText(label: TextLabel | TextButton, max: number)
	local c = label:FindFirstChildOfClass("UITextSizeConstraint")
	if c then
		c.MaxTextSize = max
	end
end

function Ui.button(parent: Instance, text: string, size: UDim2, position: UDim2, onClick: () -> ()): TextButton
	local b = Instance.new("TextButton")
	b.Size = size
	b.Position = position
	b.BackgroundColor3 = Ui.Theme.woodLight
	b.FontFace = Ui.Fonts.heading
	b.TextScaled = true
	b.TextWrapped = true
	b.TextColor3 = Ui.Theme.text
	b.Text = text
	b.AutoButtonColor = false
	b.Parent = parent
	corner(b, 6)
	shading(b, 1, 0.72)
	local edge = stroke(b, Ui.Theme.brassDark, 1.5)
	textLimit(b, 22)
	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0.12, 0)
	pad.PaddingBottom = UDim.new(0.12, 0)
	pad.PaddingLeft = UDim.new(0, 6)
	pad.PaddingRight = UDim.new(0, 6)
	pad.Parent = b
	local scale = Instance.new("UIScale")
	scale.Parent = b

	-- Motion: grow on hover, squash on press, a brass flash on click.
	b.MouseEnter:Connect(function()
		Ui.tween(scale, 0.15, { Scale = 1.05 })
		Ui.tween(edge, 0.15, { Color = Ui.Theme.brass })
	end)
	b.MouseLeave:Connect(function()
		Ui.tween(scale, 0.2, { Scale = 1 })
		Ui.tween(edge, 0.2, { Color = Ui.Theme.brassDark })
	end)
	b.MouseButton1Down:Connect(function()
		Ui.tween(scale, 0.06, { Scale = 0.94 })
	end)
	b.MouseButton1Up:Connect(function()
		Ui.tween(scale, 0.25, { Scale = 1.03 }, Enum.EasingStyle.Back)
	end)
	b.Activated:Connect(function()
		local flash = Instance.new("Frame")
		flash.Size = UDim2.fromScale(1, 1)
		flash.BackgroundColor3 = Ui.Theme.brass
		flash.BackgroundTransparency = 0.45
		flash.ZIndex = b.ZIndex + 1
		flash.Parent = b
		corner(flash, 6)
		Ui.tween(flash, 0.35, { BackgroundTransparency = 1 })
		task.delay(0.36, function()
			flash:Destroy()
		end)
		onClick()
	end)
	return b
end

-- A parchment text field.
function Ui.textBox(parent: Instance, placeholder: string, size: UDim2, position: UDim2, text: string?): TextBox
	local b = Instance.new("TextBox")
	b.Size = size
	b.Position = position
	b.BackgroundColor3 = Ui.Theme.parchment
	b.PlaceholderText = placeholder
	b.PlaceholderColor3 = rgb(140, 116, 86)
	b.Text = text or ""
	b.TextColor3 = Ui.Theme.ink
	b.FontFace = Ui.Fonts.body
	b.TextScaled = true
	b.ClearTextOnFocus = false
	b.TextXAlignment = Enum.TextXAlignment.Left
	b.Parent = parent
	corner(b, 5)
	stroke(b, Ui.Theme.brassDark, 1.5)
	textLimit(b, 20)
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 8)
	pad.PaddingRight = UDim.new(0, 8)
	pad.PaddingTop = UDim.new(0.15, 0)
	pad.PaddingBottom = UDim.new(0.15, 0)
	pad.Parent = b
	return b
end

-- A scrolling list area: children stack top to bottom; the canvas grows to fit.
function Ui.scroll(parent: Instance, size: UDim2, position: UDim2, rowGap: number?): ScrollingFrame
	local s = Instance.new("ScrollingFrame")
	s.Size = size
	s.Position = position
	s.BackgroundColor3 = Ui.Theme.woodDark
	s.BackgroundTransparency = 0.55
	s.BorderSizePixel = 0
	s.ScrollBarThickness = 6
	s.ScrollBarImageColor3 = Ui.Theme.brass
	s.CanvasSize = UDim2.new()
	s.AutomaticCanvasSize = Enum.AutomaticSize.Y
	s.ScrollingDirection = Enum.ScrollingDirection.Y
	s.Parent = parent
	corner(s, 6)
	local list = Instance.new("UIListLayout")
	list.Padding = UDim.new(0, rowGap or 4)
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = s
	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, 4)
	pad.PaddingLeft = UDim.new(0, 4)
	pad.PaddingRight = UDim.new(0, 10)
	pad.Parent = s
	return s
end

----------------------------------------------------------------------------
-- panels

-- Panels animate in only when first opened; re-renders (same name) appear instantly.
-- title: shown on a brass plaque across the top edge, with a ship's wheel behind it.
function Ui.panel(name: string, size: UDim2, title: string?): Frame
	local existing = Ui.root():FindFirstChild(name)
	local reopening = existing ~= nil and existing:GetAttribute("Closing") ~= true
	if existing then
		-- Removed after the new panel is in place (below): no blank frame between renders.
		existing.Name ..= "_old"
	end
	local f = Instance.new("Frame")
	f.Name = name
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Position = UDim2.fromScale(0.5, 0.52)
	f.Size = size
	f.BackgroundColor3 = Ui.Theme.wood
	f.BackgroundTransparency = 0.02
	f.ZIndex = 5 -- above the HUD and side menu
	f.Parent = Ui.root()
	corner(f, 10)
	planks(f, 6) -- a ColorSequence holds at most 20 keypoints: 5 seams x 3 + ends
	stroke(f, Ui.Theme.woodDark, 4)

	-- Brass inner frame, silver corner plates and bolts.
	local inner = Instance.new("Frame")
	inner.Name = "Trim"
	inner.Size = UDim2.new(1, -14, 1, -14)
	inner.Position = UDim2.fromOffset(7, 7)
	inner.BackgroundTransparency = 1
	inner.Parent = f
	corner(inner, 7)
	stroke(inner, Ui.Theme.brass, 1.5, 0.35)
	for _, c in { { 0, 0 }, { 1, 0 }, { 0, 1 }, { 1, 1 } } do
		local plate = Instance.new("Frame")
		plate.Name = "Corner"
		plate.AnchorPoint = Vector2.new(c[1], c[2])
		plate.Position = UDim2.new(c[1], if c[1] == 0 then -4 else 4, c[2], if c[2] == 0 then -4 else 4)
		plate.Size = UDim2.fromOffset(22, 22)
		plate.BackgroundColor3 = Ui.Theme.silver
		plate.Parent = f
		corner(plate, 5)
		shading(plate, 1, 0.7)
		stroke(plate, Ui.Theme.seam, 1, 0.4)
		bolt(f, c[1], c[2], 5)
	end

	if title then
		Ui.wheel(f, 74, UDim2.new(0.5, 0, 0, -16), 1)
		local plaque = Instance.new("Frame")
		plaque.Name = "Plaque"
		plaque.AnchorPoint = Vector2.new(0.5, 0.5)
		plaque.Position = UDim2.new(0.5, 0, 0, 0)
		plaque.Size = UDim2.fromOffset(0, 40)
		plaque.AutomaticSize = Enum.AutomaticSize.X
		plaque.BackgroundColor3 = Ui.Theme.brass
		plaque.ZIndex = 6
		plaque.Parent = f
		corner(plaque, 8)
		shading(plaque, 1, 0.68)
		stroke(plaque, Ui.Theme.woodDark, 2.5)
		local pad = Instance.new("UIPadding")
		pad.PaddingLeft = UDim.new(0, 22)
		pad.PaddingRight = UDim.new(0, 22)
		pad.Parent = plaque
		local t = Instance.new("TextLabel")
		t.Name = "Title"
		t.BackgroundTransparency = 1
		t.AutomaticSize = Enum.AutomaticSize.X
		t.Size = UDim2.fromScale(0, 1)
		t.FontFace = Ui.Fonts.title
		t.TextSize = 28
		t.TextColor3 = Ui.Theme.woodDark
		t.Text = title
		t.ZIndex = 7
		t.Parent = plaque
	end

	-- An X in the corner on every panel (the Close buttons stay too).
	local x = Instance.new("TextButton")
	x.Name = "CloseX"
	x.AnchorPoint = Vector2.new(0.5, 0.5)
	x.Position = UDim2.new(1, -6, 0, 6)
	x.Size = UDim2.fromOffset(32, 32)
	x.BackgroundColor3 = rgb(160, 58, 44)
	x.FontFace = Ui.Fonts.heading
	x.Text = "✕"
	x.TextSize = 18
	x.TextColor3 = Ui.Theme.text
	x.AutoButtonColor = true
	x.ZIndex = 8
	x.Parent = f
	corner(x, 16)
	stroke(x, Ui.Theme.brass, 2)
	x.Activated:Connect(function()
		Ui.close(f)
	end)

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
		Ui.tween(f, 0.25, { BackgroundTransparency = 0.02 })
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

-- Opens or closes a panel by name: open(render) when closed, animate out when open.
function Ui.toggle(name: string, open: () -> ())
	local existing = Ui.root():FindFirstChild(name)
	if existing then
		Ui.close(existing)
	else
		open()
	end
end

-- Smoothly resizes a HUD bar's fill.
function Ui.tweenBar(fill: Frame, share: number)
	Ui.tween(fill, 0.25, { Size = UDim2.fromScale(math.clamp(share, 0, 1), 1) })
end

----------------------------------------------------------------------------
-- side menu: one wooden button per screen, so everything opens by touch, mouse or gamepad

type MenuEntry = { id: string, label: string, icon: string, order: number, key: string?, onClick: () -> () }
local menuFrame: Frame? = nil
local menuButtons: { [string]: TextButton } = {}
local menuEntries: { [string]: MenuEntry } = {}

-- Every side-menu entry, in menu order (the UI self-test opens each one).
function Ui.menuEntries(): { MenuEntry }
	local list = {}
	for _, entry in menuEntries do
		table.insert(list, entry)
	end
	table.sort(list, function(x, y)
		return x.order < y.order
	end)
	return list
end

local MENU_CELL = 62
local MENU_GAP = 6

local function layoutMenu()
	local frame = menuFrame
	if not frame then
		return
	end
	local grid = frame:FindFirstChildOfClass("UIGridLayout")
	local camera = workspace.CurrentCamera
	if not grid or not camera then
		return
	end
	-- As many per column as fit between the status card and the chat window, which sits at
	-- the bottom left (init.client moves it there, off the status card).
	local s = Ui.scaleFactor()
	local free = camera.ViewportSize.Y * 0.66 - frame.AbsolutePosition.Y
	grid.FillDirectionMaxCells = math.max(2, math.floor(free / ((MENU_CELL + MENU_GAP) * s)))
end

local function menu(): Frame
	if menuFrame then
		return menuFrame
	end
	local f = Instance.new("Frame")
	f.Name = "SideMenu"
	f.Position = UDim2.fromOffset(10, 136)
	f.Size = UDim2.fromOffset(MENU_CELL, MENU_CELL)
	f.AutomaticSize = Enum.AutomaticSize.XY
	f.BackgroundTransparency = 1
	f.Parent = Ui.root()
	local grid = Instance.new("UIGridLayout")
	grid.CellSize = UDim2.fromOffset(MENU_CELL, MENU_CELL)
	grid.CellPadding = UDim2.fromOffset(MENU_GAP, MENU_GAP)
	grid.FillDirection = Enum.FillDirection.Vertical
	grid.SortOrder = Enum.SortOrder.LayoutOrder
	grid.Parent = f
	local scale = Ui.fitToScreen(f)
	scale:GetPropertyChangedSignal("Scale"):Connect(function()
		f.Position = UDim2.fromOffset(10, math.floor(136 * scale.Scale))
		layoutMenu()
	end)
	f.Position = UDim2.fromOffset(10, math.floor(136 * scale.Scale))
	menuFrame = f
	task.defer(layoutMenu)
	return f
end

-- Adds a button to the side menu. Returns it so callers can update its text or colour.
function Ui.addMenuButton(entry: MenuEntry): TextButton
	local existing = menuButtons[entry.id]
	if existing then
		existing:Destroy()
	end
	local b = Instance.new("TextButton")
	b.Name = entry.id
	b.LayoutOrder = entry.order
	b.Text = ""
	b.AutoButtonColor = false
	b.BackgroundColor3 = Ui.Theme.wood
	b.Parent = menu()
	corner(b, 10)
	shading(b, 1, 0.72)
	local edge = stroke(b, Ui.Theme.brass, 2)
	local icon = Instance.new("TextLabel")
	icon.Name = "Icon"
	icon.BackgroundTransparency = 1
	icon.Size = UDim2.fromScale(1, 0.58)
	icon.Position = UDim2.fromScale(0, 0.04)
	icon.Text = entry.icon
	icon.TextScaled = true
	icon.FontFace = Ui.Fonts.heading
	icon.TextColor3 = Ui.Theme.text
	icon.Parent = b
	textLimit(icon, 30)
	local label = Instance.new("TextLabel")
	label.Name = "Label"
	label.BackgroundTransparency = 1
	label.Size = UDim2.new(1, -4, 0.3, 0)
	label.Position = UDim2.new(0, 2, 0.66, 0)
	label.Text = entry.label
	label.TextScaled = true
	label.FontFace = Ui.Fonts.heading
	label.TextColor3 = Ui.Theme.text
	label.Parent = b
	textLimit(label, 13, 7)
	local outline = Instance.new("UIStroke")
	outline.Color = rgb(26, 14, 6)
	outline.Thickness = 1
	outline.Parent = label
	if entry.key and UserInputService.KeyboardEnabled then
		local key = Instance.new("TextLabel")
		key.Name = "Key"
		key.AnchorPoint = Vector2.new(1, 0)
		key.Position = UDim2.new(1, 2, 0, -2)
		key.Size = UDim2.fromOffset(18, 18)
		key.BackgroundColor3 = rgb(40, 92, 70)
		key.Text = entry.key
		key.TextSize = 11
		key.FontFace = Ui.Fonts.heading
		key.TextColor3 = Ui.Theme.text
		key.ZIndex = 2
		key.Parent = b
		corner(key, 5)
		stroke(key, Ui.Theme.brass, 1)
	end
	local scale = Instance.new("UIScale")
	scale.Parent = b
	b.MouseEnter:Connect(function()
		Ui.tween(scale, 0.15, { Scale = 1.08 })
		Ui.tween(edge, 0.15, { Color = Ui.Theme.gold })
	end)
	b.MouseLeave:Connect(function()
		Ui.tween(scale, 0.2, { Scale = 1 })
		Ui.tween(edge, 0.2, { Color = Ui.Theme.brass })
	end)
	b.Activated:Connect(function()
		scale.Scale = 0.9
		Ui.tween(scale, 0.25, { Scale = 1 }, Enum.EasingStyle.Back)
		entry.onClick()
	end)
	menuButtons[entry.id] = b
	menuEntries[entry.id] = entry
	task.defer(layoutMenu)
	return b
end

-- Changes a side-menu button's caption (for toggles such as the PvP flag).
function Ui.setMenuLabel(id: string, text: string, tint: Color3?)
	local b = menuButtons[id]
	if not b then
		return
	end
	local label = b:FindFirstChild("Label")
	if label and label:IsA("TextLabel") then
		label.Text = text
	end
	b.BackgroundColor3 = tint or Ui.Theme.wood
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
	local plank = Instance.new("Frame")
	plank.Name = "Banner"
	plank.AnchorPoint = Vector2.new(0.5, 0)
	plank.Size = UDim2.fromScale(0.5, 0.06)
	plank.Position = UDim2.fromScale(0.5, -0.1)
	plank.BackgroundColor3 = Ui.Theme.woodDark
	plank.BackgroundTransparency = 0.08
	plank.ZIndex = 50
	plank.Parent = Ui.root()
	local sizeLimit = Instance.new("UISizeConstraint")
	sizeLimit.MinSize = Vector2.new(260, 34)
	sizeLimit.MaxSize = Vector2.new(760, 56)
	sizeLimit.Parent = plank
	corner(plank, 8)
	shading(plank, 1, 0.75)
	stroke(plank, item.color or Ui.Theme.brass, 2)
	local label = Ui.label(plank, item.text, UDim2.new(1, -24, 0.8, 0), UDim2.new(0, 12, 0.1, 0), item.color or Ui.Theme.text)
	Ui.maxText(label, 22)
	label.ZIndex = 51
	Ui.tween(plank, 0.45, { Position = UDim2.fromScale(0.5, 0.075) }, Enum.EasingStyle.Back)
	task.delay(item.seconds or 4, function()
		local out = Ui.tween(plank, 0.3, { Position = UDim2.fromScale(0.5, -0.1) }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		out.Completed:Wait()
		plank:Destroy()
		showNext()
	end)
end

function Ui.banner(text: string, color: Color3?, seconds: number?)
	-- The same message twice in a row (spam clicks, repeated errors) shows once.
	local last = bannerQueue[#bannerQueue]
	if last and last.text == text then
		return
	end
	if #bannerQueue >= 6 then
		table.remove(bannerQueue, 1) -- never build a minute-long backlog
	end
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
	local label = Ui.label(billboard, text, UDim2.fromScale(1, 1), UDim2.new(), color or rgb(255, 230, 150))
	Ui.maxText(label, if big then 40 else 28)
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
