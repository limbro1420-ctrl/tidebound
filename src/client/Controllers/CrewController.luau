--!strict
--[[
	The crew panel (side menu, L, or any Crew Board): founding, members and ranks, the banner editor,
	tithe and treasury, perks, contracts, the crew hall and stash, wars and rankings.
	Invites pop up as a small prompt. Everything is checked by the server.
]]

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local CrewConfig = require(Shared.Config.CrewConfig)
local Ui = require(script.Parent.Parent.Ui)

local CrewController = {}

local player = Players.LocalPlayer :: Player
local remote: RemoteEvent
local warRemote: RemoteEvent
local state: { [string]: any } = {}
local wars: { any } = {}
local rankings: { [string]: any } = {}
local tab = "Overview"
local draftBanner: { [string]: number }? = nil

local GOLD = Color3.fromRGB(236, 200, 120)
local TABS = { "Overview", "Members", "Ranks", "Banner", "Perks", "Contracts", "Hall", "Treasury", "Wars", "Rankings" }

local function line(panel: Frame, y: number, text: string, color: Color3?, x: number?, w: number?): TextLabel
	local l = Ui.label(panel, text, UDim2.fromScale(w or 0.7, 0.05), UDim2.fromScale(x or 0.25, y), color)
	l.TextXAlignment = Enum.TextXAlignment.Left
	Ui.plain(l)
	return l
end

local function small(panel: Frame, text: string, x: number, y: number, onClick: () -> ()): TextButton
	return Ui.button(panel, text, UDim2.fromScale(0.11, 0.045), UDim2.fromScale(x, y), onClick)
end

local function textBox(panel: Frame, name: string, placeholder: string, x: number, y: number, w: number): TextBox
	local box = Ui.textBox(panel, placeholder, UDim2.fromScale(w, 0.05), UDim2.fromScale(x, y))
	box.Name = name
	return box
end

local function bannerPreview(panel: Frame, banner: { [string]: number }, x: number, y: number)
	local frame = Instance.new("Frame")
	frame.Size = UDim2.fromScale(0.14, 0.2)
	frame.Position = UDim2.fromScale(x, y)
	frame.BackgroundColor3 = CrewConfig.BannerColors[banner.colorA] or Color3.new(1, 1, 1)
	frame.Parent = panel
	local pattern = CrewConfig.BannerPatterns[banner.pattern]
	if pattern ~= "Plain" then
		local stripe = Instance.new("Frame")
		stripe.BackgroundColor3 = CrewConfig.BannerColors[banner.colorB] or Color3.new(0, 0, 0)
		stripe.BorderSizePixel = 0
		stripe.Size = if pattern == "Stripes" then UDim2.fromScale(1, 0.25) elseif pattern == "Quartered" then UDim2.fromScale(0.5, 0.5) elseif pattern == "Border" then UDim2.fromScale(1, 0.08) else UDim2.fromScale(1, 0.15)
		stripe.Position = if pattern == "Stripes" then UDim2.fromScale(0, 0.375) elseif pattern == "Chevron" then UDim2.fromScale(0, 0.7) else UDim2.new()
		stripe.Rotation = if pattern == "Bend" then 30 else 0
		stripe.Parent = frame
	end
	local emblem = Ui.label(frame, CrewConfig.emblem(banner.emblem), UDim2.fromScale(0.7, 0.55), UDim2.fromScale(0.15, 0.2), CrewConfig.BannerColors[banner.colorB])
	emblem.ZIndex = 2
	Ui.maxText(emblem, 72) -- the banner's emblem is meant to be big
	local smallEmblem = Ui.label(frame, CrewConfig.emblem(banner.small), UDim2.fromScale(0.25, 0.2), UDim2.fromScale(0.72, 0.78), CrewConfig.BannerColors[banner.colorB])
	smallEmblem.ZIndex = 2
	Ui.label(frame, CrewConfig.BannerShapes[banner.shape], UDim2.fromScale(1, 0.15), UDim2.fromScale(0, 1.02))
end

local render: () -> ()

local function renderNoCrew(panel: Frame)
	line(panel, 0.1, "You're not in a crew.", GOLD)
	line(panel, 0.18, `Found one: level {CrewConfig.MinLevelToFound}+ and {CrewConfig.FoundingCost} gold. Or ask a crew to invite you.`)
	local name = textBox(panel, "Name", "Crew name (3–20)", 0.25, 0.3, 0.3)
	local tag = textBox(panel, "Tag", "Tag (2–4)", 0.57, 0.3, 0.12)
	Ui.button(panel, "Found crew", UDim2.fromScale(0.2, 0.06), UDim2.fromScale(0.25, 0.4), function()
		remote:FireServer("Create", { name = name.Text, tag = tag.Text })
	end)
end

local function members(crew: any): { { id: string, m: any } }
	local list = {}
	for id, m in crew.members do
		table.insert(list, { id = id, m = m })
	end
	table.sort(list, function(a, b)
		local ra = table.find(CrewConfig.RankOrder, a.m.rank) or 9
		local rb = table.find(CrewConfig.RankOrder, b.m.rank) or 9
		return if ra == rb then a.m.name < b.m.name else ra < rb
	end)
	return list
end

local function renderTab(panel: Frame, crew: any)
	local y = 0.1
	local isCaptain = crew.myRank == "Captain"
	if tab == "Overview" then
		line(panel, y, `[{crew.tag}] {crew.name}`, GOLD)
		line(panel, y + 0.06, `Crew level {crew.level}  ·  XP {crew.xp}/{crew.nextXp}  ·  members up to {crew.slots}`)
		line(panel, y + 0.12, `Treasury {crew.treasury} gold  ·  Banner Tokens {crew.tokens}  ·  Ladder {crew.ladder}  ·  Towers {#crew.towers}/{CrewConfig.MaxTowers}`)
		line(panel, y + 0.2, `Your tithe: {state.tithe}% of gold you earn goes to the treasury.`)
		for i = 0, CrewConfig.MaxTithe, 2 do
			small(panel, `{i}%`, 0.25 + (i / 2) * 0.115, y + 0.26, function()
				remote:FireServer("SetTithe", { percent = i })
			end)
		end
		bannerPreview(panel, crew.banner, 0.8, 0.1)
		Ui.button(panel, "Leave crew", UDim2.fromScale(0.15, 0.05), UDim2.fromScale(0.25, 0.85), function()
			remote:FireServer("Leave")
		end)
		if isCaptain then
			Ui.button(panel, "Disband", UDim2.fromScale(0.15, 0.05), UDim2.fromScale(0.42, 0.85), function()
				remote:FireServer("Disband")
			end)
		end
	elseif tab == "Members" then
		for _, entry in members(crew) do
			if y > 0.72 then
				break
			end
			local online = if crew.online[entry.id] then "●" else "○"
			local rankName = (crew.ranks[entry.m.rank] or { name = entry.m.rank }).name
			line(panel, y, `{online} {entry.m.name}  ·  {rankName}`, nil, 0.25, 0.24)
			local uid = tonumber(entry.id)
			local index = table.find(CrewConfig.RankOrder, entry.m.rank) or 5
			if uid ~= player.UserId then
				if index > 2 then
					small(panel, "Promote", 0.5, y, function()
						remote:FireServer("SetRank", { userId = uid, rank = CrewConfig.RankOrder[index - 1] })
					end)
				end
				if index < #CrewConfig.RankOrder then
					small(panel, "Demote", 0.62, y, function()
						remote:FireServer("SetRank", { userId = uid, rank = CrewConfig.RankOrder[index + 1] })
					end)
				end
				small(panel, "Kick", 0.74, y, function()
					remote:FireServer("Kick", { userId = uid })
				end)
				if isCaptain then
					small(panel, "Make captain", 0.86, y, function()
						remote:FireServer("TransferCaptain", { userId = uid })
					end)
				end
			end
			y += 0.06
		end
		line(panel, 0.78, "Invite players nearby:", GOLD)
		local x = 0.25
		for _, other in Players:GetPlayers() do
			if other ~= player and not other:GetAttribute("CrewId") and x < 0.9 then
				small(panel, other.DisplayName, x, 0.84, function()
					remote:FireServer("Invite", { userId = other.UserId })
				end)
				x += 0.12
			end
		end
	elseif tab == "Ranks" then
		for _, rank in CrewConfig.RankOrder do
			local r = crew.ranks[rank]
			line(panel, y, r.name, GOLD, 0.25, 0.15)
			if isCaptain and rank ~= "Captain" then
				local x = 0.4
				for _, perm in CrewConfig.Permissions do
					local b = Ui.button(panel, perm, UDim2.fromScale(0.07, 0.045), UDim2.fromScale(x, y), function()
						remote:FireServer("TogglePerm", { rank = rank, perm = perm })
					end)
					b.BackgroundColor3 = if r.perms[perm] then Color3.fromRGB(70, 140, 90) else Color3.fromRGB(70, 70, 80)
					x += 0.072
				end
			end
			y += 0.08
		end
		if isCaptain then
			local box = textBox(panel, "RankName", "New name for the selected rank", 0.25, 0.6, 0.3)
			for i, rank in CrewConfig.RankOrder do
				small(panel, `Rename {i}`, 0.25 + (i - 1) * 0.12, 0.67, function()
					remote:FireServer("RenameRank", { rank = rank, name = box.Text })
				end)
			end
		end
	elseif tab == "Banner" then
		local b = draftBanner or table.clone(crew.banner)
		draftBanner = b
		bannerPreview(panel, b, 0.8, 0.1)
		local fields = {
			{ key = "shape", name = "Shape", max = #CrewConfig.BannerShapes },
			{ key = "pattern", name = "Pattern", max = #CrewConfig.BannerPatterns },
			{ key = "colorA", name = "Field colour", max = #CrewConfig.BannerColors },
			{ key = "colorB", name = "Charge colour", max = #CrewConfig.BannerColors },
			{ key = "emblem", name = "Main emblem", max = CrewConfig.EmblemCount },
			{ key = "small", name = "Small emblem", max = CrewConfig.EmblemCount },
		}
		for _, f in fields do
			line(panel, y, `{f.name}: {b[f.key]}`, nil, 0.25, 0.25)
			small(panel, "◀", 0.5, y, function()
				b[f.key] = (b[f.key] - 2) % f.max + 1
				render()
			end)
			small(panel, "▶", 0.62, y, function()
				b[f.key] = b[f.key] % f.max + 1
				render()
			end)
			y += 0.07
		end
		Ui.button(panel, "Save banner", UDim2.fromScale(0.2, 0.06), UDim2.fromScale(0.25, y + 0.03), function()
			remote:FireServer("SetBanner", { banner = b })
			draftBanner = nil
		end)
	elseif tab == "Perks" then
		for slot, level in CrewConfig.PerkSlots do
			local chosen = crew.perks[tostring(slot)]
			line(panel, y, `Slot {slot} (crew level {level}): {if chosen then CrewConfig.Perks[chosen].name else "empty"}`, GOLD)
			y += 0.06
		end
		y += 0.02
		for id, perk in CrewConfig.Perks do
			if y > 0.88 then
				break
			end
			line(panel, y, `{perk.name}: {perk.text}`, nil, 0.25, 0.36)
			if isCaptain then
				for slot = 1, 3 do
					small(panel, `→{slot}`, 0.62 + (slot - 1) * 0.12, y, function()
						remote:FireServer("ChoosePerk", { slot = slot, perk = id })
					end)
				end
			end
			y += 0.055
		end
	elseif tab == "Contracts" then
		for _, t in CrewConfig.ContractTemplates do
			local entry = crew.contracts.list[t.id]
			if entry then
				local people = 0
				for _ in entry.participants do
					people += 1
				end
				local status = if entry.done then "✔ done" else `{math.min(entry.progress, t.count)}/{t.count}`
				local need = if t.weekly then `  · weekly, {people}/{CrewConfig.WeeklyMinMembers} members` else "  · daily"
				line(panel, y, `{t.name}: {status}{need}  ·  {t.xp} XP, {t.gold}g{if t.tokens > 0 then `, {t.tokens} tokens` else ""}`, if entry.done then Color3.fromRGB(150, 230, 150) else nil, 0.25, 0.6)
				if t.kind == "deliver" and not entry.done then
					local item = t.target
					small(panel, "Deliver 10", 0.86, y, function()
						remote:FireServer("Deliver", { item = item or "driftoak_planks", count = 10 })
					end)
				end
				y += 0.07
			end
		end
	elseif tab == "Hall" then
		for _, room in CrewConfig.HallRooms do
			local owned = crew.hall[room.id]
			line(panel, y, `{room.name}  ·  crew level {room.level}, {room.gold}g{if owned then "  ✔" else ""}`, if owned then GOLD else nil, 0.25, 0.5)
			if not owned then
				small(panel, "Build", 0.86, y, function()
					remote:FireServer("BuyRoom", { room = room.id })
				end)
			end
			y += 0.06
		end
		if crew.hall.stash then
			y += 0.02
			line(panel, y, "Crew stash:", GOLD)
			for item, n in crew.stash do
				if y > 0.76 then
					break
				end
				y += 0.05
				line(panel, y, `{(string.gsub(item, "_", " "))} x{n}`, nil, 0.25, 0.4)
				small(panel, "Take 1", 0.86, y, function()
					remote:FireServer("StashTake", { item = item, count = 1 })
				end)
			end
		end
		local trophies = {}
		for boss in crew.trophies do
			table.insert(trophies, (string.gsub(boss, "_", " ")))
		end
		line(panel, 0.86, `Trophy room: {if #trophies > 0 then table.concat(trophies, ", ") else "no trophies yet"}`, nil, 0.25, 0.7)
		line(panel, 0.92, "Token shop:", GOLD, 0.25, 0.15)
		for i, item in CrewConfig.TokenShop do
			local b = small(panel, `{item.tokens}t`, 0.4 + (i - 1) * 0.12, 0.92, function()
				remote:FireServer("TokenBuy", { id = item.id })
			end)
			b.Text = if crew.unlocks[item.id] then "✔" else `{item.tokens}t`
		end
	elseif tab == "Treasury" then
		line(panel, y, `Treasury: {crew.treasury} gold. Every withdrawal is logged here.`, GOLD)
		for i = #crew.ledger, math.max(1, #crew.ledger - 12), -1 do
			local e = crew.ledger[i]
			y += 0.055
			line(panel, y, `{os.date("%m/%d %H:%M", e.t)}  {e.who}: {e.what}  {if e.amount >= 0 then "+" else ""}{e.amount}`, if e.amount < 0 then Color3.fromRGB(255, 170, 150) else nil, 0.25, 0.7)
		end
	elseif tab == "Wars" then
		line(panel, y, "Declare war (costs treasury gold, 24-hour preparation):", GOLD)
		local box = textBox(panel, "Target", "Enemy crew name", 0.25, y + 0.06, 0.3)
		Ui.button(panel, "Declare", UDim2.fromScale(0.15, 0.05), UDim2.fromScale(0.57, y + 0.06), function()
			warRemote:FireServer("Declare", { name = box.Text })
		end)
		y += 0.14
		for i, war in wars do
			if i > 10 then
				break
			end
			local when = if war.siegeIn > 0 then `siege in {math.floor(war.siegeIn / 60)} min` else "siege open"
			line(panel, y, `{if war.attacking then "vs" else "attacked by"} {war.vs}  ·  {war.state}  ·  {if war.state == "done" then (if war.result == crew.id then "won" else "lost") else when}`, nil, 0.25, 0.48)
			if not war.attacking and war.state == "prep" then
				small(panel, "Accept", 0.74, y, function()
					warRemote:FireServer("Respond", { war = war.id, accept = true })
				end)
				small(panel, "Tribute", 0.86, y, function()
					warRemote:FireServer("Respond", { war = war.id, accept = false })
				end)
			elseif war.state == "accepted" and war.siegeIn <= 0 then
				small(panel, "Join siege", 0.86, y, function()
					warRemote:FireServer("Join", { war = war.id })
				end)
			end
			y += 0.06
		end
	elseif tab == "Rankings" then
		local x = 0.25
		for _, board in { "CrewLadder", "CrewLevel", "CrewBounty", "CrewTerritory" } do
			line(panel, 0.1, string.gsub(board, "Crew", "") :: string, GOLD, x, 0.17)
			for i, entry in rankings[board] or {} do
				if i > 11 then
					break
				end
				line(panel, 0.1 + i * 0.06, `{entry.rank}. {entry.name}`, nil, x, 0.17)
			end
			x += 0.18
		end
		Ui.button(panel, "Refresh", UDim2.fromScale(0.15, 0.05), UDim2.fromScale(0.25, 0.85), function()
			remote:FireServer("Rankings")
		end)
	end
end

render = function()
	local panel = Ui.panel("Crew", UDim2.fromScale(0.74, 0.78), "Crew")
	local crew = state.crew
	Ui.button(panel, "Close", UDim2.fromScale(0.18, 0.05), UDim2.fromScale(0.02, 0.93), function()
		Ui.close(panel)
	end)
	if not crew then
		renderNoCrew(panel)
		return
	end
	for i, name in TABS do
		local b = Ui.button(panel, name, UDim2.fromScale(0.18, 0.055), UDim2.fromScale(0.03, 0.07 + (i - 1) * 0.064), function()
			tab = name
			if name == "Wars" then
				warRemote:FireServer("List")
			elseif name == "Rankings" then
				remote:FireServer("Rankings")
			end
			render()
		end)
		if name == tab then
			b.BackgroundColor3 = Color3.fromRGB(70, 130, 90)
		end
	end
	renderTab(panel, crew)
end

local function toggle()
	local open = Ui.root():FindFirstChild("Crew")
	if open then
		Ui.close(open)
	else
		remote:FireServer("Refresh")
		render()
	end
end

function CrewController.start()
	remote = Net.get("Crew")
	warRemote = Net.get("War")

	remote.OnClientEvent:Connect(function(action, payload)
		if type(payload) ~= "table" then
			return
		end
		if action == "State" then
			state = payload
			if Ui.root():FindFirstChild("Crew") then
				render()
			end
		elseif action == "Open" then
			render()
		elseif action == "Rankings" then
			rankings = payload
			if Ui.root():FindFirstChild("Crew") then
				render()
			end
		elseif action == "Invite" then
			local panel = Ui.panel("CrewInvite", UDim2.fromScale(0.36, 0.22))
			panel.Position = UDim2.fromScale(0.5, 0.25)
			Ui.label(panel, `{payload.from} invites you to [{payload.tag}] {payload.crew}`, UDim2.fromScale(0.84, 0.35), UDim2.fromScale(0.08, 0.14), GOLD)
			Ui.button(panel, "Join", UDim2.fromScale(0.4, 0.3), UDim2.fromScale(0.06, 0.58), function()
				remote:FireServer("Accept")
				Ui.close(panel)
			end)
			Ui.button(panel, "No thanks", UDim2.fromScale(0.4, 0.3), UDim2.fromScale(0.54, 0.58), function()
				remote:FireServer("Decline")
				Ui.close(panel)
			end)
		elseif action == "Error" then
			Ui.banner(tostring(payload.message), Color3.fromRGB(255, 160, 120), 3)
		end
	end)

	warRemote.OnClientEvent:Connect(function(action, payload)
		if type(payload) ~= "table" then
			return
		end
		if action == "Wars" then
			wars = payload.list or {}
			if Ui.root():FindFirstChild("Crew") and tab == "Wars" then
				render()
			end
		elseif action == "SiegeReady" then
			Ui.banner(`To arms! The siege against {payload.vs} has begun. Open Crew → Wars to join.`, Color3.fromRGB(255, 120, 100), 8)
		elseif action == "Error" then
			Ui.banner(tostring(payload.message), Color3.fromRGB(255, 160, 120), 3)
		end
	end)

	Ui.addMenuButton({ id = "Crew", label = "Crew", icon = "⚓", order = 50, key = "L", onClick = toggle })
	UserInputService.InputBegan:Connect(function(input, processed)
		if not processed and input.KeyCode == Enum.KeyCode.L then
			toggle()
		end
	end)
end

return CrewController
