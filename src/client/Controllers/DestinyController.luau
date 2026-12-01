--!strict
-- Destiny Roll screen: placeholder UI for "The Reading of the Tides" (design doc, section 4.1).
-- The real cinematic (fortune-teller, tarot cards, reacting ocean) replaces this later;
-- it only needs the same "State" messages.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local Rarity = require(Shared.Config.Rarity)
local DestinyPools = require(Shared.Config.DestinyPools)
local DestinyRoller = require(Shared.Rolls.DestinyRoller)
local Ui = require(script.Parent.Parent.Ui)

local DestinyController = {}

local remote: RemoteEvent
local state: { [string]: any } = {}

local SLOT_TITLES = {
	StartingIsland = "Starting Island",
	Faction = "Faction",
	Lineage = "Lineage",
	Traits = "Traits",
	Talent = "Talent",
}

local function close()
	local panel = Ui.root():FindFirstChild("Destiny")
	if panel then
		Ui.close(panel)
	end
end

local function showIntro()
	local panel = Ui.panel("Destiny", UDim2.fromScale(0.44, 0.38), "Destiny")
	local heading = Ui.label(panel, "The Reading of the Tides", UDim2.fromScale(0.9, 0.2), UDim2.fromScale(0.05, 0.14), Color3.fromRGB(236, 200, 120))
	heading.FontFace = Ui.Fonts.title
	Ui.maxText(heading, 34)
	Ui.plain(Ui.label(panel, "Five cards decide where your story begins.", UDim2.fromScale(0.9, 0.14), UDim2.fromScale(0.05, 0.38)))
	Ui.button(panel, "Read the Tides", UDim2.fromScale(0.5, 0.2), UDim2.fromScale(0.25, 0.66), function()
		-- Close the panel first, so it never sits on top of the reading; cards come after it.
		Ui.close(panel)
		remote:FireServer("Roll")
		task.spawn(require(script.Parent.CutsceneController).destinyReading, 3.5)
	end)
end

local function card(parent: Instance, slot: string, result: any, index: number, reveal: boolean)
	local frame = Instance.new("Frame")
	frame.Size = UDim2.fromScale(0.18, 0.62)
	frame.Position = UDim2.fromScale(0.02 + (index - 1) * 0.196, 0.14)
	frame.BackgroundColor3 = Color3.fromRGB(44, 30, 22) -- a dark card on the planks
	frame.Parent = parent
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 10)
	corner.Parent = frame

	local tier = Rarity.get(Rarity.Destiny, result.rarity)
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 3
	stroke.Color = tier.color
	stroke.Parent = frame

	local names = {}
	local descriptions = {}
	for _, id in result.ids do
		local option = DestinyRoller.describe(slot, id)
		table.insert(names, if option then option.name else id)
		if option and option.description ~= "" then
			table.insert(descriptions, option.description)
		end
	end
	if slot == "Talent" then
		table.insert(descriptions, `+{math.floor(DestinyPools.TalentXpBonus[result.rarity] * 100)}% skill XP`)
	end

	Ui.label(frame, SLOT_TITLES[slot] or slot, UDim2.fromScale(0.9, 0.1), UDim2.fromScale(0.05, 0.04))
	Ui.label(frame, result.rarity, UDim2.fromScale(0.9, 0.1), UDim2.fromScale(0.05, 0.16), tier.color)
	Ui.label(frame, table.concat(names, "\n"), UDim2.fromScale(0.9, 0.24), UDim2.fromScale(0.05, 0.3))
	local desc = Ui.label(frame, table.concat(descriptions, "\n"), UDim2.fromScale(0.9, 0.26), UDim2.fromScale(0.05, 0.56), Color3.fromRGB(200, 214, 228))
	Ui.plain(desc)
	Ui.button(frame, `Reroll ({DestinyPools.SlotRerollCost})`, UDim2.fromScale(0.8, 0.1), UDim2.fromScale(0.1, 0.86), function()
		remote:FireServer("Reroll", { slot = slot })
	end)

	if reveal then
		-- A quick staggered flip until the real card animation exists.
		frame.Visible = false
		task.delay(0.35 * index, function()
			frame.Visible = true
		end)
	end
end

local function showDestiny(rolled: { string }?)
	local panel = Ui.panel("Destiny", UDim2.fromScale(0.82, 0.66), "Your Destiny")
	Ui.label(panel, `Fate Shards: {state.fateShards or 0}`, UDim2.fromScale(0.3, 0.06), UDim2.fromScale(0.68, 0.06), Color3.fromRGB(236, 200, 120)).TextXAlignment = Enum.TextXAlignment.Right

	local rolledSet: { [string]: boolean } = {}
	for _, slot in rolled or {} do
		rolledSet[slot] = true
	end
	for index, slot in DestinyPools.SlotOrder do
		local result = state.destiny[slot]
		if result then
			card(panel, slot, result, index, rolledSet[slot] == true)
		end
	end

	local y = 0.85
	Ui.button(panel, `Reroll all ({DestinyPools.FullRerollCost})`, UDim2.fromScale(0.16, 0.08), UDim2.fromScale(0.02, y), function()
		remote:FireServer("Reroll")
	end)
	for i = 1, DestinyPools.MaxPresets do
		local saved = state.presets and state.presets[i]
		Ui.button(panel, `Save {i}`, UDim2.fromScale(0.08, 0.08), UDim2.fromScale(0.2 + (i - 1) * 0.18, y), function()
			remote:FireServer("SavePreset", { index = i })
		end)
		local load = Ui.button(panel, `Load {i}`, UDim2.fromScale(0.08, 0.08), UDim2.fromScale(0.29 + (i - 1) * 0.18, y), function()
			remote:FireServer("LoadPreset", { index = i })
		end)
		if not saved then
			load.BackgroundColor3 = Color3.fromRGB(70, 80, 90)
		end
	end
	Ui.button(panel, "Close", UDim2.fromScale(0.12, 0.08), UDim2.fromScale(0.86, y), close)
end

function DestinyController.start()
	remote = Net.get("Destiny")

	remote.OnClientEvent:Connect(function(action, payload)
		if action == "State" and type(payload) == "table" then
			state = payload
			if state.destiny == nil then
				showIntro()
			elseif payload.rolled or Ui.root():FindFirstChild("Destiny") then
				-- Reveal the cards after the reading cinematic, not on top of it.
				local cutscenes = require(script.Parent.CutsceneController)
				task.spawn(function()
					task.wait(0.1)
					while cutscenes.isPlaying() do
						task.wait(0.2)
					end
					showDestiny(payload.rolled)
				end)
			end
		elseif action == "Error" and type(payload) == "table" then
			Ui.banner(tostring(payload.message), Color3.fromRGB(255, 120, 110), 3)
		end
	end)

	-- Side-menu button to reopen the panel.
	Ui.addMenuButton({ id = "Destiny", label = "Destiny", icon = "🔮", order = 5, onClick = function()
		if Ui.root():FindFirstChild("Destiny") then
			close()
		elseif state.destiny then
			showDestiny(nil)
		else
			showIntro()
		end
	end })

	remote:FireServer("Request")
end

return DestinyController
