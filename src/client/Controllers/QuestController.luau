--!strict
-- NPC dialogue, the quest and tutorial tracker, titles (J), gathering feedback and the
-- sea-crossing cutscene. Everything here only shows what the server decided.

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net = require(ReplicatedStorage:WaitForChild("Shared").Net)
local Ui = require(script.Parent.Parent.Ui)
local WeatherController = require(script.Parent.WeatherController)

local QuestController = {}

local remote: RemoteEvent
local tracker: Frame
local quests: { any } = {}
local tutorial: { [string]: any }? = nil
local titles: { [string]: boolean } = {}
local currentTitle: string? = nil

local GOLD = Color3.fromRGB(236, 200, 120)

----------------------------------------------------------------------------
-- tracker (top right)

local function renderTracker()
	for _, child in tracker:GetChildren() do
		if child:IsA("TextLabel") then
			child:Destroy()
		end
	end
	local y = 0
	local function line(text: string, color: Color3?, size: number?)
		local l = Ui.label(tracker, text, UDim2.new(1, 0, 0, size or 20), UDim2.fromOffset(0, y), color)
		l.TextXAlignment = Enum.TextXAlignment.Right
		y += (size or 20) + 2
	end
	if tutorial and not tutorial.done then
		line(`First Hour {tutorial.step}/{tutorial.total}`, GOLD, 18)
		local count = if tutorial.count > 1 then `  ({tutorial.progress}/{tutorial.count})` else ""
		line(tutorial.text .. count, nil, 34)
	end
	for i, q in quests do
		if y > 240 then
			line(`+{#quests - i + 1} more quests`, nil, 14)
			break
		end
		line(q.title, GOLD, 18)
		line(`{q.island}: {q.progress}/{q.count}`, nil, 16)
	end
end

----------------------------------------------------------------------------
-- dialogue

local dialogAt: Vector3? = nil

local function showDialog(d: { [string]: any })
	local panel = Ui.panel("Dialog", UDim2.fromScale(0.52, 0.6), d.name)
	dialogAt = if typeof(d.at) == "Vector3" then d.at else nil
	Ui.label(panel, `{d.faction}  ·  {d.tier} ({d.rep})`, UDim2.fromScale(0.9, 0.05), UDim2.fromScale(0.05, 0.08), Color3.fromRGB(170, 200, 220))
	-- What they say, on a parchment strip so it reads like speech.
	local speech = Instance.new("Frame")
	speech.Size = UDim2.fromScale(0.9, 0.13)
	speech.Position = UDim2.fromScale(0.05, 0.14)
	speech.BackgroundColor3 = Ui.Theme.parchment
	speech.Parent = panel
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = speech
	local line = Ui.label(speech, `“{d.line}”`, UDim2.new(1, -20, 1, -10), UDim2.fromOffset(10, 5), Ui.Theme.ink)
	Ui.noOutline(Ui.plain(line))
	Ui.maxText(line, 20)

	local y = 0.31
	local hidden = 0
	for _, q in d.ready or {} do
		if y > 0.74 then
			hidden += 1
			continue
		end
		Ui.label(panel, `✔ {q.title}`, UDim2.fromScale(0.6, 0.06), UDim2.fromScale(0.05, y), Color3.fromRGB(150, 230, 150))
		Ui.button(panel, "Turn in", UDim2.fromScale(0.25, 0.07), UDim2.fromScale(0.7, y), function()
			remote:FireServer("TurnIn", { quest = q.id })
		end)
		y += 0.09
	end
	for _, q in d.available or {} do
		if y > 0.7 then
			hidden += 1
			continue
		end
		Ui.label(panel, q.title, UDim2.fromScale(0.6, 0.05), UDim2.fromScale(0.05, y), GOLD).TextXAlignment = Enum.TextXAlignment.Left
		local text = Ui.label(panel, `{q.text}  ({q.xp} XP, {q.gold} gold)`, UDim2.fromScale(0.6, 0.06), UDim2.fromScale(0.05, y + 0.05))
		text.TextXAlignment = Enum.TextXAlignment.Left
		Ui.plain(text)
		Ui.button(panel, "Accept", UDim2.fromScale(0.25, 0.07), UDim2.fromScale(0.7, y + 0.01), function()
			remote:FireServer("Accept", { quest = q.id })
		end)
		y += 0.13
	end
	if hidden > 0 then
		Ui.plain(Ui.label(panel, `{hidden} more: finish or turn in these first.`, UDim2.fromScale(0.6, 0.04), UDim2.fromScale(0.05, 0.83)))
	end
	if d.vendor and d.resource then
		Ui.button(panel, `Buy {d.resource.name}`, UDim2.fromScale(0.4, 0.07), UDim2.fromScale(0.05, 0.89), function()
			remote:FireServer("Buy", { npc = d.npc })
		end)
	end
	Ui.button(panel, "Close", UDim2.fromScale(0.25, 0.07), UDim2.fromScale(0.7, 0.89), function()
		Ui.close(panel)
	end)
end

local function showTitles()
	local panel = Ui.panel("Titles", UDim2.fromScale(0.36, 0.56), "Titles")
	local y = 0.1
	Ui.button(panel, if currentTitle == nil then "• No title" else "No title", UDim2.fromScale(0.9, 0.07), UDim2.fromScale(0.05, y), function()
		remote:FireServer("SetTitle", { title = false })
	end)
	for title in titles do
		y += 0.08
		if y > 0.8 then
			break
		end
		Ui.button(panel, if currentTitle == title then `• {title}` else title, UDim2.fromScale(0.9, 0.07), UDim2.fromScale(0.05, y), function()
			remote:FireServer("SetTitle", { title = title })
		end)
	end
	Ui.button(panel, "Close", UDim2.fromScale(0.4, 0.07), UDim2.fromScale(0.3, 0.9), function()
		Ui.close(panel)
	end)
end

----------------------------------------------------------------------------

local function crossingCutscene(to: string)
	local cover = Instance.new("Frame")
	cover.Size = UDim2.fromScale(1, 1)
	cover.BackgroundColor3 = Color3.fromRGB(20, 30, 50)
	cover.BackgroundTransparency = 1
	cover.ZIndex = 40
	cover.Parent = Ui.overlay() -- the cinematic layer, above the HUD
	Ui.setHidden("crossing", true)
	local label = Ui.label(cover, `The Fracture Crossing\n{to}`, UDim2.fromScale(0.6, 0.15), UDim2.fromScale(0.2, 0.42), GOLD)
	label.ZIndex = 41
	TweenService:Create(cover, TweenInfo.new(1.5), { BackgroundTransparency = 0 }):Play()
	WeatherController.localStorm(10)
	task.delay(15, function()
		cover:Destroy() -- if the teleport failed, give the screen back
		Ui.setHidden("crossing", false)
	end)
end

function QuestController.start()
	remote = Net.get("Quest")

	-- Right side, below where Roblox's player list opens, so the two never overlap.
	tracker = Instance.new("Frame")
	tracker.Name = "QuestTracker"
	tracker.AnchorPoint = Vector2.new(1, 0)
	tracker.Position = UDim2.new(1, -16, 0.34, 0)
	tracker.Size = UDim2.fromOffset(300, 300)
	tracker.BackgroundTransparency = 1
	tracker.Parent = Ui.root()
	Ui.fitToScreen(tracker)

	-- Walking away from an NPC closes their window.
	task.spawn(function()
		while true do
			task.wait(0.5)
			local open = Ui.root():FindFirstChild("Dialog")
			local character = Players.LocalPlayer.Character
			local root = character and character:FindFirstChild("HumanoidRootPart")
			if open and dialogAt and root and root:IsA("BasePart") and (root.Position - dialogAt).Magnitude > 24 then
				dialogAt = nil
				Ui.close(open)
			end
		end
	end)

	remote.OnClientEvent:Connect(function(action, payload)
		if type(payload) ~= "table" then
			return
		end
		if action == "Dialog" then
			showDialog(payload)
		elseif action == "Quests" then
			quests = payload.list or {}
			titles = payload.titles or {}
			currentTitle = payload.title
			renderTracker()
			if Ui.root():FindFirstChild("Titles") then
				showTitles()
			end
		elseif action == "Tutorial" then
			tutorial = payload
			renderTracker()
		elseif action == "TutorialStorm" then
			WeatherController.localStorm(tonumber(payload.seconds) or 60)
			Ui.banner("A storm rolls in!", Color3.fromRGB(180, 200, 230), 3)
		elseif action == "CrewPrompt" then
			Ui.banner("Sailors do better together: join a crew at the Crew Board.", Color3.fromRGB(180, 220, 255), 6)
		elseif action == "Error" then
			Ui.banner(tostring(payload.message), Color3.fromRGB(255, 160, 120), 3)
		end
	end)

	Net.get("Gather").OnClientEvent:Connect(function(action, payload)
		if action == "Gathered" and type(payload) == "table" and typeof(payload.node) == "Instance" then
			local node = payload.node :: BasePart
			local prompt = node:FindFirstChildOfClass("ProximityPrompt")
			local before = node.Transparency
			node.Transparency = 1
			if prompt then
				prompt.Enabled = false
			end
			Ui.banner(`+{payload.amount} {payload.name}`, GOLD, 2)
			task.delay(tonumber(payload.seconds) or 90, function()
				node.Transparency = before
				if prompt then
					prompt.Enabled = true
				end
			end)
		end
	end)

	Net.get("Travel").OnClientEvent:Connect(function(action, payload)
		if action == "Crossing" and type(payload) == "table" then
			crossingCutscene(tostring(payload.to))
		end
	end)

	UserInputService.InputBegan:Connect(function(input, processed)
		if not processed and input.KeyCode == Enum.KeyCode.J then
			Ui.toggle("Titles", showTitles)
		end
	end)
	Ui.addMenuButton({ id = "Titles", label = "Titles", icon = "🏅", order = 70, key = "J", onClick = function()
		Ui.toggle("Titles", showTitles)
	end })
end

return QuestController
