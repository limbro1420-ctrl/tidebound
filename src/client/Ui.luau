--!strict
-- Minimal UI helpers until the real UI art arrives: banners, panels, buttons, labels.

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")

local Ui = {}

local gui: ScreenGui? = nil

function Ui.root(): ScreenGui
	if gui then
		return gui
	end
	local created = Instance.new("ScreenGui")
	created.Name = "TideboundUi"
	created.ResetOnSpawn = false
	created.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	created.Parent = (Players.LocalPlayer :: Player):WaitForChild("PlayerGui")
	gui = created
	return created
end

local function corner(parent: Instance, radius: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
end

function Ui.label(parent: Instance, text: string, size: UDim2, position: UDim2?, color: Color3?): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Size = size
	l.Position = position or UDim2.new()
	l.Font = Enum.Font.GothamBold
	l.TextScaled = true
	l.TextColor3 = color or Color3.new(1, 1, 1)
	l.Text = text
	l.TextWrapped = true
	l.Parent = parent
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 1.5
	stroke.Transparency = 0.4
	stroke.Parent = l
	return l
end

function Ui.button(parent: Instance, text: string, size: UDim2, position: UDim2, onClick: () -> ()): TextButton
	local b = Instance.new("TextButton")
	b.Size = size
	b.Position = position
	b.BackgroundColor3 = Color3.fromRGB(32, 92, 140)
	b.Font = Enum.Font.GothamBold
	b.TextScaled = true
	b.TextColor3 = Color3.new(1, 1, 1)
	b.Text = text
	b.AutoButtonColor = true
	b.Parent = parent
	corner(b, 8)
	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, 4)
	pad.PaddingBottom = UDim.new(0, 4)
	pad.Parent = b
	b.Activated:Connect(onClick)
	return b
end

function Ui.panel(name: string, size: UDim2): Frame
	local existing = Ui.root():FindFirstChild(name)
	if existing then
		existing:Destroy()
	end
	local f = Instance.new("Frame")
	f.Name = name
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Position = UDim2.fromScale(0.5, 0.5)
	f.Size = size
	f.BackgroundColor3 = Color3.fromRGB(18, 40, 62)
	f.BackgroundTransparency = 0.1
	f.Parent = Ui.root()
	corner(f, 14)
	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(236, 200, 120)
	stroke.Thickness = 2
	stroke.Parent = f
	return f
end

local bannerQueue: { { text: string, color: Color3?, seconds: number? } } = {}
local showing = false

local function showNext()
	local item = table.remove(bannerQueue, 1)
	if not item then
		showing = false
		return
	end
	showing = true
	local label = Ui.label(Ui.root(), item.text, UDim2.new(0.7, 0, 0.06, 0), UDim2.new(0.15, 0, 0.08, 0), item.color)
	label.Name = "Banner"
	label.TextTransparency = 1
	TweenService:Create(label, TweenInfo.new(0.3), { TextTransparency = 0 }):Play()
	task.delay(item.seconds or 4, function()
		local fade = TweenService:Create(label, TweenInfo.new(0.4), { TextTransparency = 1 })
		fade:Play()
		fade.Completed:Wait()
		label:Destroy()
		showNext()
	end)
end

function Ui.banner(text: string, color: Color3?, seconds: number?)
	table.insert(bannerQueue, { text = text, color = color, seconds = seconds })
	if not showing then
		showNext()
	end
end

return Ui
