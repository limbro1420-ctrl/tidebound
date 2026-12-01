--!strict
--[[
	UI self-test: opens every screen in the side menu, one at a time, and measures it.
	Run it from the Admin panel (F8, Studio or admins) with "Run UI test". To test phone and
	tablet layouts, pick a device in Studio's Device Emulator first and run it again.

	It reports:
	  * text that doesn't fit its box, even at the smallest allowed size (cut off)
	  * text or buttons sticking out of their panel
	  * text elements overlapping each other
	  * panels larger than the screen
	  * HUD pieces (status card, hotbar, side menu, quest tracker) overlapping each other
	Results show in a window with a copyable box, and in the Output window.
]]

local Ui = require(script.Parent.Ui)

local UiSelfTest = {}

local SKIP = { Photo = true, Flag = true, Compass = true } -- actions, not screens

type Rect = { x: number, y: number, w: number, h: number }

local function rectOf(g: GuiObject): Rect
	return { x = g.AbsolutePosition.X, y = g.AbsolutePosition.Y, w = g.AbsoluteSize.X, h = g.AbsoluteSize.Y }
end

local function overlapArea(a: Rect, b: Rect): number
	local w = math.min(a.x + a.w, b.x + b.w) - math.max(a.x, b.x)
	local h = math.min(a.y + a.h, b.y + b.h) - math.max(a.y, b.y)
	return if w > 0 and h > 0 then w * h else 0
end

local function visible(g: GuiObject): boolean
	local node: Instance? = g
	while node and node:IsA("GuiObject") do
		if not node.Visible then
			return false
		end
		node = node.Parent
	end
	return true
end

-- Decoration that is meant to overhang a panel's edge.
local function isTrim(g: Instance, panel: Instance): boolean
	local node: Instance? = g
	while node and node ~= panel do
		if node.Name == "Plaque" or node.Name == "CloseX" or node.Name == "Wheel" or node.Name == "Corner" or node.Name == "Bolt" then
			return true
		end
		node = node.Parent
	end
	return false
end

local function inScroll(g: Instance, panel: Instance): boolean
	local node: Instance? = g.Parent
	while node and node ~= panel do
		if node:IsA("ScrollingFrame") then
			return true
		end
		node = node.Parent
	end
	return false
end

local function short(text: string): string
	local s = string.gsub(text, "\n", " ")
	return if #s > 40 then string.sub(s, 1, 40) .. "…" else s
end

local function inspect(panel: Frame, screenName: string, problems: { string })
	local camera = workspace.CurrentCamera
	local view = if camera then camera.ViewportSize else Vector2.new(1280, 720)
	local p = rectOf(panel)
	if p.x < -2 or p.y < -2 or p.x + p.w > view.X + 2 or p.y + p.h > view.Y + 2 then
		table.insert(problems, `{screenName}: panel is bigger than the screen`)
	end
	local texts: { GuiObject } = {}
	for _, d in panel:GetDescendants() do
		if (d:IsA("TextLabel") or d:IsA("TextButton") or d:IsA("TextBox")) and d.Text ~= "" and visible(d) and not isTrim(d, panel) then
			table.insert(texts, d)
			if not d.TextFits then
				table.insert(problems, `{screenName}: text cut off: "{short(d.Text)}"`)
			end
			if not inScroll(d, panel) then
				local r = rectOf(d)
				if r.x < p.x - 2 or r.y < p.y - 2 or r.x + r.w > p.x + p.w + 2 or r.y + r.h > p.y + p.h + 2 then
					table.insert(problems, `{screenName}: outside the panel: "{short(d.Text)}"`)
				end
			end
		end
	end
	for i = 1, #texts do
		for j = i + 1, #texts do
			local a, b = texts[i], texts[j]
			if not a:IsDescendantOf(b) and not b:IsDescendantOf(a) then
				local ra, rb = rectOf(a), rectOf(b)
				local area = overlapArea(ra, rb)
				local smaller = math.min(ra.w * ra.h, rb.w * rb.h)
				if area > 30 and area > smaller * 0.12 then
					table.insert(problems, `{screenName}: overlap: "{short(a.Text)}" and "{short(b.Text)}"`)
				end
			end
		end
	end
end

local function openPanels(): { Frame }
	local list = {}
	for _, child in Ui.root():GetChildren() do
		if child:IsA("Frame") and child:FindFirstChild("CloseX") and child:GetAttribute("Closing") ~= true then
			table.insert(list, child)
		end
	end
	return list
end

local function closeAll()
	for _, panel in openPanels() do
		Ui.close(panel)
	end
	task.wait(0.3)
end

local function showReport(lines: { string })
	local panel = Ui.panel("UiTestReport", UDim2.fromScale(0.6, 0.7), "UI test")
	local text = table.concat(lines, "\n")
	local box = Instance.new("TextBox")
	box.Size = UDim2.fromScale(0.92, 0.78)
	box.Position = UDim2.fromScale(0.04, 0.08)
	box.BackgroundColor3 = Ui.Theme.parchment
	box.TextColor3 = Ui.Theme.ink
	box.FontFace = Ui.Fonts.body
	box.TextSize = 14
	box.TextWrapped = true
	box.TextXAlignment = Enum.TextXAlignment.Left
	box.TextYAlignment = Enum.TextYAlignment.Top
	box.ClearTextOnFocus = false
	box.TextEditable = false
	box.MultiLine = true
	box.Text = text
	box.Parent = panel
	Ui.button(panel, "Close", UDim2.fromScale(0.25, 0.07), UDim2.fromScale(0.375, 0.89), function()
		Ui.close(panel)
	end)
end

local running = false

function UiSelfTest.run()
	if running then
		return
	end
	running = true
	local problems: { string } = {}
	local checked = 0
	closeAll()

	for _, entry in Ui.menuEntries() do
		if not SKIP[entry.id] then
			entry.onClick()
			task.wait(1.6) -- server data arrives and the pop-in animation finishes
			for _, panel in openPanels() do
				checked += 1
				inspect(panel, entry.label, problems)
			end
			closeAll()
		end
	end

	-- HUD pieces must not sit on each other.
	local hud: { [string]: GuiObject } = {}
	for _, name in { "StatusCard", "CombatHud", "SideMenu", "QuestTracker" } do
		local g = Ui.root():FindFirstChild(name)
		if g and g:IsA("GuiObject") and g.Visible then
			hud[name] = g
		end
	end
	local names = {}
	for name in hud do
		table.insert(names, name)
	end
	for i = 1, #names do
		for j = i + 1, #names do
			if overlapArea(rectOf(hud[names[i]]), rectOf(hud[names[j]])) > 40 then
				table.insert(problems, `HUD: {names[i]} overlaps {names[j]}`)
			end
		end
	end

	local camera = workspace.CurrentCamera
	local view = if camera then camera.ViewportSize else Vector2.zero
	local lines = {
		`Screen {math.floor(view.X)}x{math.floor(view.Y)}  ·  {checked} panels checked  ·  {#problems} problems`,
		"",
	}
	for _, problem in problems do
		table.insert(lines, "• " .. problem)
	end
	if #problems == 0 then
		table.insert(lines, "Everything fits. Try another size in the Device Emulator and run it again.")
	end
	print("[Tidebound] UI test\n" .. table.concat(lines, "\n"))
	showReport(lines)
	running = false
end

return UiSelfTest
