--!strict
--[[
	The Journal (N): Relic Gear and Renown, the Codex, the Awakening, the Daily Bounty Board and
	Tide Calendar, the ship logbook, mentoring, news and the community vote, and the New Tide.
	Also shows raid and dungeon progress at the top of the screen.
]]

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local EndgameConfig = require(Shared.Config.EndgameConfig)
local Ui = require(script.Parent.Parent.Ui)

local EndgameController = {}

local player = Players.LocalPlayer :: Player
local endgame: RemoteEvent
local retention: RemoteEvent
local eState: { [string]: any } = {}
local rState: { [string]: any } = {}
local tab = "Gear"
local instanceHud: TextLabel? = nil

local GOLD = Color3.fromRGB(236, 200, 120)
local TABS = { "Gear", "Codex", "Awakening", "Bounties", "Logbook", "Mentor", "News", "New Tide" }

local function pretty(id: string): string
	return (string.gsub(id, "_", " "))
end

local function text(panel: Frame, s: string, x: number, y: number, w: number, color: Color3?): TextLabel
	local l = Ui.label(panel, s, UDim2.fromScale(w, 0.045), UDim2.fromScale(x, y), color)
	l.TextXAlignment = Enum.TextXAlignment.Left
	Ui.plain(l)
	return l
end

local function btn(panel: Frame, s: string, x: number, y: number, w: number, fn: () -> ()): TextButton
	return Ui.button(panel, s, UDim2.fromScale(w, 0.045), UDim2.fromScale(x, y), fn)
end

local render: () -> ()

local function renderTab(panel: Frame)
	local x, y = 0.25, 0.07
	if tab == "Gear" then
		local renown = eState.renown or { level = 0, xp = 0 }
		text(panel, `Renown {renown.level}/{EndgameConfig.RenownMax}  ·  {renown.xp}/{EndgameConfig.renownXp(renown.level + 1)} (earned at level 250)`, x, y, 0.7, GOLD)
		y += 0.07
		text(panel, "Relic Gear:", x, y, 0.3, GOLD)
		for _, slot in EndgameConfig.GearSlots do
			y += 0.05
			local item = eState.gear and eState.gear[slot]
			text(panel, `{slot}: {if item then pretty(item) else "empty"}`, x, y, 0.4)
			if item then
				btn(panel, "Remove", x + 0.42, y, 0.08, function()
					endgame:FireServer("Unequip", { slot = slot })
				end)
			end
		end
		y += 0.08
		text(panel, "Gear in your bag:", x, y, 0.3, GOLD)
		for item, n in eState.items or {} do
			if n > 0 and string.sub(item, 1, 5) == "gear_" and y < 0.85 then
				y += 0.05
				text(panel, `{pretty(item)} x{n}`, x, y, 0.4)
				btn(panel, "Equip", x + 0.42, y, 0.08, function()
					endgame:FireServer("Equip", { item = item })
				end)
			end
		end
		local sx = 0.75
		local sy = 0.11
		text(panel, "Set bonuses (2/4/5 pieces):", sx, sy, 0.24, GOLD)
		for _, set in EndgameConfig.GearSets do
			sy += 0.05
			text(panel, `{set.name}  ·  {set.source}`, sx, sy, 0.24)
		end
	elseif tab == "Codex" then
		local c = eState.codex or { have = 0, total = 1, sections = {} }
		text(panel, `The Relic Codex: {c.have}/{c.total} ({math.floor(c.have / math.max(1, c.total) * 100)}%)`, x, y, 0.7, GOLD)
		local col = 0
		for _, section in { "fruits", "bosses", "lore", "fish" } do
			local sy = 0.12
			text(panel, section, x + col * 0.18, sy, 0.17, GOLD)
			for key in (c.sections and c.sections[section]) or {} do
				sy += 0.04
				if sy < 0.9 then
					text(panel, pretty(key), x + col * 0.18, sy, 0.17)
				end
			end
			col += 1
		end
	elseif tab == "Awakening" then
		text(panel, if eState.awakened then "Your Resonance is Awakened. Your second ultimate joins the hotbar (Y) at mastery 350." else `At mastery {EndgameConfig.AwakeningMastery}, face your fruit's echo alone at any Relic Shrine.`, x, y, 0.7, GOLD)
		text(panel, "Passing the trial: mastery to 400, a stronger passive, new visuals and a second ultimate. The Burden stays.", x, y + 0.06, 0.7)
		btn(panel, "Begin the Awakening Trial", x, y + 0.14, 0.3, function()
			endgame:FireServer("Awaken")
		end)
		text(panel, "Raids (level 200+, weekly lockout): portals on the Fracture islands.", x, y + 0.24, 0.7, GOLD)
		for _, raid in EndgameConfig.Raids do
			y += 0.05
			text(panel, `• {raid.name}: {#raid.phases} phases, {EndgameConfig.GearSets[raid.gear].name} gear`, x, y + 0.26, 0.7)
		end
		text(panel, "Dungeons: Endless Depths (Sunken Throne, 3 a day) and the Shipwreck Labyrinth (Wrecker's Graveyard).", x, 0.7, 0.7)
	elseif tab == "Bounties" then
		text(panel, "Daily Bounty Board (unfinished bounties wait 3 days):", x, y, 0.7, GOLD)
		for i, t in rState.dailies or {} do
			y += 0.055
			local status = if t.done then "✔" else `{t.progress}/{t.count}`
			text(panel, `{t.text}{if t.comeback then " (comeback)" else ""}  ·  {status}`, x, y, 0.5)
			if not t.done and t.progress >= t.count then
				btn(panel, "Claim", x + 0.52, y, 0.08, function()
					retention:FireServer("ClaimDaily", { index = i })
				end)
			end
		end
		y += 0.1
		local cal = rState.calendar or { day = 0 }
		text(panel, `Tide Calendar: day {cal.day}/28 (missed days pause, never reset)`, x, y, 0.6, GOLD)
		if rState.calendarReady then
			btn(panel, "Claim today", x + 0.52, y, 0.12, function()
				retention:FireServer("ClaimCalendar")
			end)
		end
		if (rState.comebackUntil or 0) > os.time() then
			text(panel, `Comeback Tide: 2x XP for {math.ceil((rState.comebackUntil - os.time()) / 3600)} more hours`, x, y + 0.07, 0.6, Color3.fromRGB(150, 220, 255))
		end
	elseif tab == "Logbook" then
		local log = rState.logbook or { studs = 0, sunk = 0, storms = 0, claimed = {} }
		text(panel, `Studs sailed {log.studs}  ·  ships sunk {log.sunk}  ·  storms survived {log.storms}`, x, y, 0.7, GOLD)
		for _, m in rState.logMilestones or {} do
			y += 0.055
			local reached = (log :: any)[m.stat] >= m.at
			local claimed = log.claimed and log.claimed[m.reward]
			text(panel, `{m.name}  ·  {if claimed then "✔ claimed" elseif reached then "ready" else "not yet"}`, x, y, 0.5)
			if reached and not claimed then
				btn(panel, "Claim", x + 0.52, y, 0.08, function()
					retention:FireServer("ClaimLog", { reward = m.reward })
				end)
			end
		end
	elseif tab == "Mentor" then
		local m = rState.mentor or { tokens = 0 }
		text(panel, `Mentor tokens: {m.tokens}. Level {EndgameConfig.MentorLevel}+ can mentor new players (under 50).`, x, y, 0.7, GOLD)
		y += 0.06
		text(panel, "Offer to mentor someone nearby:", x, y, 0.4)
		local bx = x
		for _, other in Players:GetPlayers() do
			if other ~= player and bx < 0.9 then
				btn(panel, other.DisplayName, bx, y + 0.05, 0.12, function()
					retention:FireServer("Mentor", { userId = other.UserId })
				end)
				bx += 0.13
			end
		end
		y += 0.14
		text(panel, "Mentor shop:", x, y, 0.3, GOLD)
		for _, item in rState.mentorShop or {} do
			if y > 0.8 then
				break
			end
			y += 0.05
			text(panel, `{item.name}  ·  {item.tokens} tokens`, x, y, 0.4)
			btn(panel, "Buy", x + 0.42, y, 0.07, function()
				retention:FireServer("MentorBuy", { id = item.id })
			end)
		end
	elseif tab == "News" then
		text(panel, `Update log  ·  Discord: {rState.discord or ""}`, x, y, 0.7, GOLD)
		-- Newest first, and only as much as fits above the vote.
		local limit = if rState.poll then 0.55 else 0.86
		for _, entry in rState.news or {} do
			if y + 0.09 > limit then
				break
			end
			y += 0.05
			text(panel, `{entry.version}  ({entry.date})`, x, y, 0.5, GOLD)
			for _, note in entry.notes do
				if y + 0.04 > limit then
					break
				end
				y += 0.04
				Ui.plain(text(panel, `• {note}`, x, y, 0.7))
			end
		end
		local poll = rState.poll
		if poll then
			y = math.max(y, 0.55)
			y += 0.08
			text(panel, `Community vote: {poll.question}`, x, y, 0.6, GOLD)
			for _, option in poll.options do
				y += 0.05
				local votes = rState.tallies and rState.tallies[option] or 0
				local mine = rState.myVote == option
				text(panel, `{option}  ·  {votes} votes{if mine then "  (your vote)" else ""}`, x, y, 0.45)
				if not rState.myVote then
					btn(panel, "Vote", x + 0.46, y, 0.07, function()
						retention:FireServer("Vote", { option = option })
					end)
				end
			end
		end
	elseif tab == "New Tide" then
		text(panel, `New Tide: at level {EndgameConfig.LegacyLevel}, start again with a new Destiny roll.`, x, y, 0.7, GOLD)
		text(panel, "You keep the Codex, cosmetics, titles and one Heirloom item, and earn a legacy star.", x, y + 0.05, 0.7)
		text(panel, `Legacy stars: {rState.legacyStars or 0}  ·  your level: {rState.level or 1}`, x, y + 0.1, 0.7)
		y += 0.18
		text(panel, "Choose your Heirloom to begin:", x, y, 0.4, GOLD)
		for item, n in rState.heirlooms or {} do
			if n > 0 and y < 0.88 then
				y += 0.05
				text(panel, pretty(item), x, y, 0.4)
				btn(panel, "Keep this, begin", x + 0.42, y, 0.16, function()
					retention:FireServer("NewTide", { heirloom = item })
				end)
			end
		end
	end
end

render = function()
	local panel = Ui.panel("Journal", UDim2.fromScale(0.76, 0.78), "Captain's Journal")
	for i, name in TABS do
		local b = btn(panel, name, 0.03, 0.07 + (i - 1) * 0.07, 0.19, function()
			tab = name
			render()
		end)
		if name == tab then
			b.BackgroundColor3 = Color3.fromRGB(70, 130, 90)
		end
	end
	btn(panel, "Close", 0.03, 0.92, 0.19, function()
		Ui.close(panel)
	end)
	renderTab(panel)
end

function EndgameController.start()
	endgame = Net.get("Endgame")
	retention = Net.get("Retention")

	endgame.OnClientEvent:Connect(function(action, payload)
		if action == "State" and type(payload) == "table" then
			eState = payload
			if Ui.root():FindFirstChild("Journal") then
				render()
			end
		end
	end)
	retention.OnClientEvent:Connect(function(action, payload)
		if type(payload) ~= "table" then
			return
		end
		if action == "State" then
			rState = payload
			if Ui.root():FindFirstChild("Journal") then
				render()
			end
		elseif action == "MentorOffer" then
			local panel = Ui.panel("MentorOffer", UDim2.fromScale(0.34, 0.2))
			panel.Position = UDim2.fromScale(0.5, 0.3)
			Ui.label(panel, `{payload.from} offers to mentor you`, UDim2.fromScale(0.84, 0.35), UDim2.fromScale(0.08, 0.14), GOLD)
			Ui.button(panel, "Accept", UDim2.fromScale(0.4, 0.3), UDim2.fromScale(0.06, 0.58), function()
				retention:FireServer("AcceptMentor")
				Ui.close(panel)
			end)
			Ui.button(panel, "No thanks", UDim2.fromScale(0.4, 0.3), UDim2.fromScale(0.54, 0.58), function()
				Ui.close(panel)
			end)
		elseif action == "NewTide" then
			local open = Ui.root():FindFirstChild("Journal")
			if open then
				Ui.close(open)
			end
			Ui.banner("A New Tide begins. Read the Tides again (Destiny button).", GOLD, 8)
		end
	end)
	Net.get("Instance").OnClientEvent:Connect(function(action, payload)
		if action == "Hud" and type(payload) == "table" then
			if not instanceHud then
				-- Top centre, above where banners slide in (they sit at 7.5% down).
				instanceHud = Ui.label(Ui.root(), "", UDim2.fromScale(0.5, 0.045), UDim2.fromScale(0.25, 0.02), GOLD)
			end
			local label = instanceHud :: TextLabel
			label.Text = tostring(payload.text)
		end
	end)

	local function toggle()
		local open = Ui.root():FindFirstChild("Journal")
		if open then
			Ui.close(open)
		else
			endgame:FireServer("State")
			retention:FireServer("State")
			render()
		end
	end
	Ui.addMenuButton({ id = "Journal", label = "Journal", icon = "📖", order = 60, key = "N", onClick = toggle })
	UserInputService.InputBegan:Connect(function(input, processed)
		if not processed and input.KeyCode == Enum.KeyCode.N then
			toggle()
		end
	end)
end

return EndgameController
