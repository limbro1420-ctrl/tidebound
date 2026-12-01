--!strict
-- Relic Fruit feedback on the client: shimmers, light columns, sky beams, the Relic Compass (C)
-- and fruit storage (F). The server decides everything; this only shows it.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local Rarity = require(Shared.Config.Rarity)
local FruitConfig = require(Shared.Config.FruitConfig)
local Ui = require(script.Parent.Parent.Ui)

local FruitController = {}

local remote: RemoteEvent
local markers: { [string]: Instance } = {}
local inventory: { [string]: any } = {}

local function column(position: Vector3, color: Color3, width: number, height: number, transparency: number): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.Neon
	p.Color = color
	p.Transparency = transparency
	p.Shape = Enum.PartType.Cylinder
	p.Size = Vector3.new(height, width, width)
	-- A cylinder's axis is X; stand it up.
	p.CFrame = CFrame.new(position + Vector3.new(0, height / 2, 0)) * CFrame.Angles(0, 0, math.pi / 2)
	p.Parent = workspace
	return p
end

local function onSpawned(payload: { [string]: any })
	local position = payload.position
	if typeof(position) ~= "Vector3" then
		return
	end
	local color = Rarity.get(Rarity.Fruit, payload.rarity).color
	local marker: Instance
	if payload.kind == "Shimmer" then
		local anchor = Instance.new("Part")
		anchor.Anchored = true
		anchor.CanCollide = false
		anchor.CanQuery = false
		anchor.Transparency = 1
		anchor.Size = Vector3.one
		anchor.Position = position
		local sparkles = Instance.new("Sparkles")
		sparkles.SparkleColor = color
		sparkles.Parent = anchor
		anchor.Parent = workspace
		marker = anchor
		task.delay(15, function()
			anchor:Destroy()
		end)
	elseif payload.kind == "Beam" then
		marker = column(position, color, 5, 1200, 0.35)
	else
		marker = column(position, color, 1.2, 220, 0.5)
	end
	markers[payload.id] = marker
end

local DIRECTIONS = { "north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west" }

local function bearing(direction: Vector3): string
	-- North is -Z.
	local degrees = math.deg(math.atan2(direction.X, -direction.Z)) % 360
	return DIRECTIONS[math.floor((degrees + 22.5) / 45) % 8 + 1]
end

local function showInventory()
	local panel = Ui.panel("Fruits", UDim2.fromScale(0.38, 0.56), "Relic Fruits")
	local eaten = inventory.eaten and FruitConfig.Fruits[inventory.eaten]
	Ui.label(panel, `Resonance: {if eaten then eaten.name else "none"}`, UDim2.fromScale(0.9, 0.08), UDim2.fromScale(0.05, 0.1), Color3.fromRGB(236, 200, 120))
	Ui.plain(Ui.label(panel, `Stored {#(inventory.stored or {})}/{inventory.slots or 3}   ·   Relic Shards: {inventory.shards or 0}`, UDim2.fromScale(0.9, 0.06), UDim2.fromScale(0.05, 0.19)))

	-- Storage can grow (levels, the +3 Fruit Storage pass), so the list scrolls.
	local list = Ui.scroll(panel, UDim2.fromScale(0.9, 0.56), UDim2.fromScale(0.05, 0.27), 6)
	local stored = inventory.stored or {}
	if #stored == 0 then
		Ui.plain(Ui.label(list, "No fruits stored. Find Relic Fruits around the islands (Compass helps).", UDim2.new(1, 0, 0, 44)))
	end
	for i, entry in stored do
		local fruit = FruitConfig.Fruits[entry.id]
		local bound = entry.boundUntil and inventory.now and entry.boundUntil > inventory.now
		local row = Instance.new("Frame")
		row.BackgroundTransparency = 1
		row.Size = UDim2.new(1, 0, 0, 40)
		row.LayoutOrder = i
		row.Parent = list
		Ui.label(
			row,
			`{if fruit then fruit.name else entry.id} ({entry.rarity}){if bound then "  · bound" else ""}`,
			UDim2.fromScale(0.68, 1),
			UDim2.new(),
			Rarity.get(Rarity.Fruit, entry.rarity).color
		).TextXAlignment = Enum.TextXAlignment.Left
		Ui.button(row, "Eat", UDim2.fromScale(0.28, 0.9), UDim2.fromScale(0.71, 0.05), function()
			remote:FireServer("Eat", { index = i })
		end)
	end
	Ui.button(panel, "Close", UDim2.fromScale(0.3, 0.08), UDim2.fromScale(0.35, 0.88), function()
		Ui.close(panel)
	end)
end

function FruitController.start()
	remote = Net.get("Fruit")

	remote.OnClientEvent:Connect(function(action, payload)
		if type(payload) ~= "table" then
			return
		end
		if action == "Spawned" then
			onSpawned(payload)
		elseif action == "Removed" then
			local marker = markers[payload.id]
			markers[payload.id] = nil
			if marker then
				marker:Destroy()
			end
		elseif action == "Compass" then
			if payload.distance then
				Ui.banner(`Relic Compass: {payload.distance} studs to the {bearing(payload.direction)}`, Color3.fromRGB(236, 200, 120), 4)
			else
				Ui.banner("Your Relic Compass is still. No fruit in range.", nil, 3)
			end
		elseif action == "Inventory" then
			inventory = payload
			if Ui.root():FindFirstChild("Fruits") then
				showInventory()
			end
		elseif action == "Error" then
			Ui.banner(tostring(payload.message), Color3.fromRGB(255, 120, 110), 3)
		end
	end)

	UserInputService.InputBegan:Connect(function(input, processed)
		if processed then
			return
		end
		if input.KeyCode == Enum.KeyCode.C then
			remote:FireServer("Compass")
		elseif input.KeyCode == Enum.KeyCode.F then
			local open = Ui.root():FindFirstChild("Fruits")
			if open then
				Ui.close(open)
			else
				showInventory()
			end
		end
	end)

	-- Side menu (touch and gamepad players have no keyboard).
	Ui.addMenuButton({ id = "Fruits", label = "Fruits", icon = "🍎", order = 20, key = "F", onClick = function()
		Ui.toggle("Fruits", showInventory)
	end })
	Ui.addMenuButton({ id = "Compass", label = "Compass", icon = "🧭", order = 25, key = "C", onClick = function()
		remote:FireServer("Compass")
	end })

	remote:FireServer("Inventory")
end

return FruitController
