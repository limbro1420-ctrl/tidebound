--!strict
--[[
	Settings (the gear button): effects quality (Auto, Low, Medium, High, Ultra) and reporting a
	player. The quality tier follows the Roblox graphics level and the live frame rate unless
	the player picks one (design doc, section 12).

	Admin panel (F8, admins only): spawn fruits, weather and time, start events, give test items,
	inspect a profile, jump between islands, flip feature flags and broadcast an announcement.
]]

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net = require(ReplicatedStorage:WaitForChild("Shared").Net)
local Ui = require(script.Parent.Parent.Ui)
local Fx = require(script.Parent.Parent.Fx)

local ToolsController = {}

local player = Players.LocalPlayer :: Player
local admin: RemoteEvent
local report: RemoteEvent
local adminState: { [string]: any } = {}
local profile: { [string]: any }? = nil

local GOLD = Color3.fromRGB(236, 200, 120)

local function btn(panel: Frame, s: string, x: number, y: number, w: number, fn: () -> ()): TextButton
	return Ui.button(panel, s, UDim2.fromScale(w, 0.05), UDim2.fromScale(x, y), fn)
end

local function box(panel: Frame, placeholder: string, x: number, y: number, w: number): TextBox
	local b = Instance.new("TextBox")
	b.PlaceholderText = placeholder
	b.Text = ""
	b.Size = UDim2.fromScale(w, 0.05)
	b.Position = UDim2.fromScale(x, y)
	b.Parent = panel
	return b
end

local function settings()
	local panel = Ui.panel("Settings", UDim2.fromScale(0.42, 0.5))
	Ui.label(panel, `Effects quality: {Fx.tier()}`, UDim2.fromScale(0.9, 0.08), UDim2.fromScale(0.05, 0.04), GOLD)
	for i, tier in { "Auto", "Low", "Medium", "High", "Ultra" } do
		btn(panel, tier, 0.05 + (i - 1) * 0.18, 0.15, 0.17, function()
			Fx.setTier(if tier == "Auto" then nil else tier)
			Ui.close(panel)
			settings()
		end)
	end
	Ui.label(panel, "Report a player:", UDim2.fromScale(0.9, 0.07), UDim2.fromScale(0.05, 0.3), GOLD)
	local reason = box(panel, "What happened?", 0.05, 0.4, 0.9)
	local y = 0.5
	local x = 0.05
	for _, other in Players:GetPlayers() do
		if other ~= player and y < 0.85 then
			btn(panel, other.DisplayName, x, y, 0.28, function()
				report:FireServer({ userId = other.UserId, reason = reason.Text })
			end)
			x += 0.3
			if x > 0.8 then
				x = 0.05
				y += 0.07
			end
		end
	end
	btn(panel, "Close", 0.35, 0.9, 0.3, function()
		Ui.close(panel)
	end)
end

local function adminPanel()
	local panel = Ui.panel("Admin", UDim2.fromScale(0.7, 0.8))
	Ui.label(panel, "Admin", UDim2.fromScale(0.5, 0.05), UDim2.fromScale(0.02, 0.01), GOLD)
	local y = 0.08
	for i, rarity in { "Common", "Uncommon", "Rare", "Legendary", "Mythical" } do
		btn(panel, `Fruit: {rarity}`, 0.02 + (i - 1) * 0.135, y, 0.13, function()
			admin:FireServer("SpawnFruit", { rarity = rarity })
		end)
	end
	y += 0.07
	for i, weather in { "Clear", "Rain", "Fog", "Storm", "Eclipse" } do
		btn(panel, weather, 0.02 + (i - 1) * 0.1, y, 0.095, function()
			admin:FireServer("Weather", { weather = weather })
		end)
	end
	btn(panel, "Noon", 0.53, y, 0.08, function()
		admin:FireServer("Time", { hour = 12 })
	end)
	btn(panel, "Night", 0.62, y, 0.08, function()
		admin:FireServer("Time", { hour = 22 })
	end)
	y += 0.07
	local events = { "world_boss", "vagrant", "invasion", "ghost_fleet", "whirlpool", "convoy", "meteor_rain", "krakens_wake" }
	for i, event in events do
		btn(panel, event, 0.02 + ((i - 1) % 4) * 0.16, y + math.floor((i - 1) / 4) * 0.06, 0.155, function()
			admin:FireServer("Event", { event = event })
		end)
	end
	y += 0.14
	-- Give.
	local target = box(panel, "player name", 0.02, y, 0.15)
	local amount = box(panel, "amount", 0.18, y, 0.08)
	local item = box(panel, "item id (for items)", 0.27, y, 0.18)
	for i, kind in { "gold", "xp", "shards", "item" } do
		btn(panel, `Give {kind}`, 0.46 + (i - 1) * 0.12, y, 0.115, function()
			admin:FireServer("Give", { target = target.Text, kind = kind, amount = tonumber(amount.Text), item = item.Text })
		end)
	end
	y += 0.07
	btn(panel, "Inspect player", 0.02, y, 0.15, function()
		admin:FireServer("Inspect", { target = target.Text })
	end)
	local text = box(panel, "announcement to every server", 0.18, y, 0.4)
	btn(panel, "Announce", 0.59, y, 0.12, function()
		admin:FireServer("Announce", { text = text.Text })
	end)
	y += 0.07
	-- Islands.
	for i, name in adminState.islands or {} do
		btn(panel, name, 0.02 + ((i - 1) % 5) * 0.135, y + math.floor((i - 1) / 5) * 0.06, 0.13, function()
			admin:FireServer("Teleport", { island = name })
		end)
	end
	y += 0.14
	-- Feature flags.
	Ui.label(panel, "Feature flags (live, every server):", UDim2.fromScale(0.5, 0.04), UDim2.fromScale(0.02, y), GOLD)
	local fy = y + 0.05
	local fx = 0.02
	for name, value in adminState.flags or {} do
		if type(value) == "boolean" then
			local b = btn(panel, `{name}: {if value then "on" else "off"}`, fx, fy, 0.18, function()
				admin:FireServer("Flag", { name = name, value = not value })
			end)
			b.BackgroundColor3 = if value then Color3.fromRGB(70, 140, 90) else Color3.fromRGB(90, 70, 70)
		elseif type(value) == "number" then
			local input = box(panel, `{name} = {value}`, fx, fy, 0.12)
			btn(panel, "Set", fx + 0.125, fy, 0.05, function()
				local n = tonumber(input.Text)
				if n then
					admin:FireServer("Flag", { name = name, value = n })
				end
			end)
		elseif type(value) == "string" then
			local input = box(panel, `{name}: {value}`, fx, fy, 0.12)
			btn(panel, "Set", fx + 0.125, fy, 0.05, function()
				admin:FireServer("Flag", { name = name, value = input.Text })
			end)
		end
		fx += 0.19
		if fx > 0.8 then
			fx = 0.02
			fy += 0.06
		end
	end
	if profile then
		local p = profile :: any
		local lines = {
			`{p.name}: level {p.level}, {p.gold} gold, crew {p.crewId or "none"}`,
			`fruit: {p.fruit.eaten or "none"}, stored {#p.fruit.stored}`,
			`bounty {p.pvp.bounty}, {p.pvp.wins}W {p.pvp.losses}L`,
		}
		for i, l in lines do
			Ui.label(panel, l, UDim2.fromScale(0.6, 0.035), UDim2.fromScale(0.02, 0.82 + i * 0.035))
		end
	end
	btn(panel, "Close", 0.8, 0.93, 0.18, function()
		Ui.close(panel)
	end)
end

function ToolsController.start()
	admin = Net.get("Admin")
	report = Net.get("Report")

	admin.OnClientEvent:Connect(function(action, payload)
		if type(payload) ~= "table" then
			return
		end
		if action == "State" then
			adminState = payload
		elseif action == "Profile" then
			profile = payload
		end
		if Ui.root():FindFirstChild("Admin") then
			adminPanel()
		end
	end)

	Ui.button(Ui.root(), "⚙", UDim2.fromOffset(36, 30), UDim2.new(1, -140, 1, -46), function()
		local open = Ui.root():FindFirstChild("Settings")
		if open then
			Ui.close(open)
		else
			settings()
		end
	end)

	UserInputService.InputBegan:Connect(function(input, processed)
		if not processed and input.KeyCode == Enum.KeyCode.F8 and player:GetAttribute("IsAdmin") then
			local open = Ui.root():FindFirstChild("Admin")
			if open then
				Ui.close(open)
			else
				admin:FireServer("State")
				adminPanel()
			end
		end
	end)
end

return ToolsController
