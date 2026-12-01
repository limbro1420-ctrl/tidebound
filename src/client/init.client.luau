--!strict
-- Client bootstrap: one script, ModuleScript controllers (design doc, section 11).
-- Each controller starts on its own, so one failure can't stop the others. Any startup
-- errors (server or client) show in a box on screen that can be selected and copied.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Ui = require(script.Ui)

-- Roblox's chat window opens at the top left by default, right over the status card and
-- side menu. Move it to the bottom left, under the menu.
pcall(function()
	local window = game:GetService("TextChatService"):FindFirstChildOfClass("ChatWindowConfiguration")
	if window then
		window.VerticalAlignment = Enum.VerticalAlignment.Bottom
		window.HorizontalAlignment = Enum.HorizontalAlignment.Left
	end
end)

local clientErrors: { string } = {}
local errorBox: TextBox? = nil

local function showErrors()
	local serverValue = ReplicatedStorage:FindFirstChild("StartupErrors")
	local serverText = if serverValue and serverValue:IsA("StringValue") then serverValue.Value else ""
	local all = serverText
	if #clientErrors > 0 then
		all = (if all ~= "" then all .. "\n" else "") .. table.concat(clientErrors, "\n")
	end
	if all == "" then
		return
	end
	if not errorBox then
		local box = Instance.new("TextBox")
		box.Name = "StartupErrors"
		box.Size = UDim2.fromScale(0.6, 0.35)
		box.Position = UDim2.fromScale(0.2, 0.05)
		box.BackgroundColor3 = Color3.fromRGB(40, 10, 10)
		box.BackgroundTransparency = 0.1
		box.TextColor3 = Color3.fromRGB(255, 190, 180)
		box.Font = Enum.Font.Code
		box.TextSize = 13
		box.TextWrapped = true
		box.TextXAlignment = Enum.TextXAlignment.Left
		box.TextYAlignment = Enum.TextYAlignment.Top
		box.ClearTextOnFocus = false
		box.TextEditable = false -- click, Ctrl+A, Ctrl+C to copy
		box.MultiLine = true
		box.ZIndex = 10
		box.Parent = Ui.system() -- above everything, and never hidden by cutscenes
		errorBox = box
		local close = Instance.new("TextButton")
		close.Size = UDim2.fromOffset(28, 28)
		close.Position = UDim2.new(1, -30, 0, 2)
		close.Text = "X"
		close.ZIndex = 201
		close.Parent = box
		close.Activated:Connect(function()
			box.Visible = false
		end)
	end
	local box = errorBox :: TextBox
	box.Visible = true
	box.Text = "Tidebound startup errors (click here, Ctrl+A, Ctrl+C to copy):\n\n" .. all
end

local Controllers = script.Controllers
for _, name in {
	"OceanController",
	"WeatherController",
	"AmbientController",
	"CutsceneController",
	"UpdraftController",
	"DestinyController",
	"FruitController",
	"ShipController",
	"ShipwrightController",
	"CombatController",
	"QuestController",
	"CrewController",
	"PvPController",
	"EconomyController",
	"EndgameController",
	"PhotoController",
	"ToolsController",
} do
	task.spawn(function()
		local ok, err = xpcall(function()
			local controller = require(Controllers:WaitForChild(name) :: ModuleScript) :: any
			controller.start()
		end, function(e)
			return tostring(e) .. "\n" .. debug.traceback(nil, 2)
		end)
		if not ok then
			table.insert(clientErrors, `[client {name}] {err}`)
			warn(`[Tidebound] client {name}: {err}`)
			showErrors()
		end
	end)
end

task.spawn(function()
	local value = ReplicatedStorage:WaitForChild("StartupErrors", 15)
	if value and value:IsA("StringValue") then
		showErrors()
		value.Changed:Connect(showErrors)
	else
		table.insert(clientErrors, "The server script never started. In Explorer, check ServerScriptService has a script named Server (Rojo connected?), and look in the Output window for a red error from it.")
		showErrors()
	end
end)

task.spawn(function()
	local Net = require(ReplicatedStorage:WaitForChild("Shared").Net)
	Net.get("Announce").OnClientEvent:Connect(function(banner)
		if type(banner) == "table" and type(banner.text) == "string" then
			Ui.banner(banner.text, banner.color, banner.seconds)
		end
	end)
end)
