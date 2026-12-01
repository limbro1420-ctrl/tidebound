--!strict
--[[
	PvP on the client (design doc, section 8):
	  Flag button     shows and toggles your open-world PvP flag (60 s delay)
	  B               your Bounty Ledger card and the Ledger Hunter board
	  P               the Crucible: queue for a mode, your ranks, Crucible Marks shop
	  V               spectator camera in tournaments (cycles fighters)
	Match scores show at the top of the screen.
]]

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local PvPConfig = require(Shared.Config.PvPConfig)
local Ui = require(script.Parent.Parent.Ui)

local PvPController = {}

local player = Players.LocalPlayer :: Player
local pvpRemote: RemoteEvent
local crucible: RemoteEvent
local crucibleState: { [string]: any } = {}
local matchHud: TextLabel? = nil
local spectating: Player? = nil

local GOLD = Color3.fromRGB(236, 200, 120)

-- Names for the Ledger board, looked up once each (the lookup is a web call that yields).
local nameCache: { [number]: string } = {}
local function nameOf(userId: number): string
	local cached = nameCache[userId]
	if cached then
		return cached
	end
	local live = Players:GetPlayerByUserId(userId)
	if live then
		nameCache[userId] = live.DisplayName
		return live.DisplayName
	end
	local ok, real = pcall(Players.GetNameFromUserIdAsync, Players, userId)
	local name = if ok and type(real) == "string" then real else `Sailor {userId}`
	nameCache[userId] = name
	return name
end

local function showLedger(payload: { [string]: any })
	-- Look every name up before building, so the board appears whole instead of row by row.
	local names: { string } = {}
	for i, entry in payload.list or {} do
		if i > 10 then
			break
		end
		names[i] = nameOf(entry.userId)
	end
	local panel = Ui.panel("Ledger", UDim2.fromScale(0.42, 0.66), "The Ledger")
	-- The player's own card.
	local card = Instance.new("Frame")
	card.Size = UDim2.fromScale(0.9, 0.24)
	card.Position = UDim2.fromScale(0.05, 0.08)
	card.BackgroundColor3 = Color3.fromRGB(230, 214, 170)
	card.Parent = panel
	local title = player:GetAttribute("Title")
	local crew = player:GetAttribute("CrewTag")
	Ui.label(card, `{if crew then `[{crew}] ` else ""}{player.DisplayName}`, UDim2.fromScale(0.9, 0.35), UDim2.fromScale(0.05, 0.05), Color3.fromRGB(60, 40, 30))
	Ui.label(card, if type(title) == "string" then title else (payload.faction or "No faction"), UDim2.fromScale(0.9, 0.2), UDim2.fromScale(0.05, 0.42), Color3.fromRGB(90, 70, 50))
	local value = if (payload.commendation or 0) > 0 then `Commendation {payload.commendation}` else `Bounty {payload.bounty or 0}`
	Ui.label(card, value, UDim2.fromScale(0.9, 0.28), UDim2.fromScale(0.05, 0.66), Color3.fromRGB(150, 50, 40))

	Ui.label(panel, "Ledger Hunter board: highest bounties this season", UDim2.fromScale(0.9, 0.05), UDim2.fromScale(0.05, 0.34), GOLD)
	for i, entry in payload.list or {} do
		if i > 10 then
			break
		end
		local name = names[i] or tostring(entry.userId)
		local listed = entry.bounty >= PvPConfig.LedgerThreshold
		local l = Ui.label(panel, `{i}. {name}  ·  {entry.bounty}{if listed then "  · LISTED" else ""}`, UDim2.fromScale(0.9, 0.045), UDim2.fromScale(0.05, 0.36 + i * 0.05), if listed then Color3.fromRGB(255, 150, 120) else nil)
		Ui.plain(l)
		l.TextXAlignment = Enum.TextXAlignment.Left
	end
	Ui.button(panel, "Close", UDim2.fromScale(0.3, 0.06), UDim2.fromScale(0.35, 0.92), function()
		Ui.close(panel)
	end)
end

local function showCrucible()
	local panel = Ui.panel("Crucible", UDim2.fromScale(0.52, 0.7), "The Crucible")
	local s = crucibleState
	local r = s.ratings or {}
	local function rank(key: string): string
		local info = r[key]
		if not info then
			return "Unranked"
		end
		return if info.rating then `{info.tier} ({info.rating})` else `Placement {info.games}/{PvPConfig.Placements}`
	end
	Ui.label(panel, `Duel: {rank("duel")}   ·   Clash: {rank("clash")}   ·   {s.wins or 0}W {s.losses or 0}L   ·   {s.marks or 0} Marks`, UDim2.fromScale(0.9, 0.05), UDim2.fromScale(0.05, 0.1))
	if (s.banned or 0) > 0 then
		Ui.label(panel, `Queue locked for {s.banned}s (dodged match)`, UDim2.fromScale(0.9, 0.04), UDim2.fromScale(0.05, 0.155), Color3.fromRGB(255, 150, 120))
	end
	local y = 0.21
	for _, id in PvPConfig.ModeOrder do
		local mode = PvPConfig.Modes[id]
		local l = Ui.label(panel, `{mode.name}  ·  {mode.notes}`, UDim2.fromScale(0.62, 0.05), UDim2.fromScale(0.05, y))
		Ui.plain(l)
		l.TextXAlignment = Enum.TextXAlignment.Left
		local queued = s.queued == id
		Ui.button(panel, if queued then "Leave" else "Queue", UDim2.fromScale(0.2, 0.05), UDim2.fromScale(0.72, y), function()
			crucible:FireServer(if queued then "Leave" else "Queue", { mode = id })
		end)
		y += 0.065
	end
	y += 0.02
	Ui.label(panel, "Marks shop", UDim2.fromScale(0.3, 0.05), UDim2.fromScale(0.05, y), GOLD)
	for i, item in PvPConfig.MarkShop do
		local owned = s.cosmetics and s.cosmetics[item.id]
		Ui.button(panel, if owned then `✔ {item.name}` else `{item.name} ({item.marks})`, UDim2.fromScale(0.44, 0.05), UDim2.fromScale(0.05 + ((i - 1) % 2) * 0.46, y + 0.055 * (1 + math.floor((i - 1) / 2))), function()
			crucible:FireServer("Buy", { id = item.id })
		end)
	end
	Ui.button(panel, "Close", UDim2.fromScale(0.25, 0.055), UDim2.fromScale(0.375, 0.93), function()
		Ui.close(panel)
	end)
end

local function fighters(): { Player }
	local list = {}
	for _, p in Players:GetPlayers() do
		if p:GetAttribute("MatchTeam") and p ~= player then
			table.insert(list, p)
		end
	end
	return list
end

function PvPController.start()
	pvpRemote = Net.get("PvP")
	crucible = Net.get("Crucible")

	-- PvP flag in the side menu: red when flagged, grey in harbour.
	Ui.addMenuButton({ id = "Flag", label = "PvP: off", icon = "🏴", order = 80, onClick = function()
		pvpRemote:FireServer("Toggle")
	end })
	local function refreshFlag()
		local on = player:GetAttribute("PvPFlag") == true
		local wanted = player:GetAttribute("FlagWanted") == true
		Ui.setMenuLabel(
			"Flag",
			if on then "PvP: ON" elseif wanted then "Harbour" else "PvP: off",
			if on then Color3.fromRGB(170, 56, 46) elseif wanted then Color3.fromRGB(120, 104, 80) else nil
		)
	end
	player:GetAttributeChangedSignal("PvPFlag"):Connect(refreshFlag)
	player:GetAttributeChangedSignal("FlagWanted"):Connect(refreshFlag)
	refreshFlag()
	-- Siege score, shown while a siege runs (only when it changes, not every frame).
	local function refreshSiege()
		local text = workspace:GetAttribute("SiegeScore")
		if type(text) == "string" then
			if not matchHud then
				matchHud = Ui.label(Ui.root(), "", UDim2.fromScale(0.5, 0.05), UDim2.fromScale(0.25, 0.02), GOLD)
			end
			local label = matchHud :: TextLabel
			label.Text = text
		end
	end
	workspace:GetAttributeChangedSignal("SiegeScore"):Connect(refreshSiege)
	refreshSiege()

	local function toggleLedger()
		local open = Ui.root():FindFirstChild("Ledger")
		if open then
			Ui.close(open)
		else
			pvpRemote:FireServer("Ledger")
		end
	end
	local function toggleCrucible()
		local open = Ui.root():FindFirstChild("Crucible")
		if open then
			Ui.close(open)
		else
			crucible:FireServer("State")
			showCrucible()
		end
	end
	Ui.addMenuButton({ id = "Ledger", label = "Bounties", icon = "📜", order = 90, key = "B", onClick = toggleLedger })
	Ui.addMenuButton({ id = "Crucible", label = "Crucible", icon = "🏆", order = 100, key = "P", onClick = toggleCrucible })

	pvpRemote.OnClientEvent:Connect(function(action, payload)
		if action == "Ledger" and type(payload) == "table" then
			showLedger(payload)
		end
	end)

	crucible.OnClientEvent:Connect(function(action, payload)
		if type(payload) ~= "table" then
			return
		end
		if action == "State" then
			crucibleState = payload
			if Ui.root():FindFirstChild("Crucible") then
				showCrucible()
			end
		elseif action == "MatchHud" then
			if not matchHud then
				matchHud = Ui.label(Ui.root(), "", UDim2.fromScale(0.5, 0.05), UDim2.fromScale(0.25, 0.02), GOLD)
			end
			local label = matchHud :: TextLabel
			label.Text = tostring(payload.text)
		end
	end)

	UserInputService.InputBegan:Connect(function(input, processed)
		if processed then
			return
		end
		if input.KeyCode == Enum.KeyCode.B then
			toggleLedger()
		elseif input.KeyCode == Enum.KeyCode.P then
			toggleCrucible()
		elseif input.KeyCode == Enum.KeyCode.V then
			-- Spectator camera: cycle through fighters; V on the last one returns to you.
			local list = fighters()
			local camera = workspace.CurrentCamera
			if #list == 0 or not camera then
				return
			end
			local index = if spectating then (table.find(list, spectating) or 0) + 1 else 1
			spectating = list[index]
			local target = spectating and spectating.Character and spectating.Character:FindFirstChildOfClass("Humanoid")
			camera.CameraSubject = target or (player.Character and player.Character:FindFirstChildOfClass("Humanoid"))
			if not spectating then
				Ui.banner("Back to your own view.", nil, 1.5)
			else
				Ui.banner(`Watching {spectating.DisplayName}`, nil, 1.5)
			end
		end
	end)
end

return PvPController
