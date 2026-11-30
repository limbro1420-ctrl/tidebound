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
	local panel = Ui.panel("Fruits", UDim2.fromScale(0.36, 0.5))
	local eaten = inventory.eaten and FruitConfig.Fruits[inventory.eaten]
	Ui.label(panel, `Resonance: {if eaten then eaten.name else "none"}`, UDim2.fromScale(0.9, 0.1), UDim2.fromScale(0.05, 0.04), Color3.fromRGB(236, 200, 120))
	Ui.label(panel, `Stored {#(inventory.stored or {})}/{inventory.slots or 3}   ·   Relic Shards: {inventory.shards or 0}`, UDim2.fromScale(0.9, 0.07), UDim2.fromScale(0.05, 0.16))

	for i, entry in inventory.stored or {} do
		local fruit = FruitConfig.Fruits[entry.id]
		local y = 0.28 + (i - 1) * 0.13
		local bound = entry.boundUntil and inventory.now and entry.boundUntil > inventory.now
		Ui.label(
			panel,
			`{if fruit then fruit.name else entry.id} ({entry.rarity}){if bound then "  · bound" else ""}`,
			UDim2.fromScale(0.6, 0.09),
			UDim2.fromScale(0.05, y),
			Rarity.get(Rarity.Fruit, entry.rarity).color
		)
		Ui.button(panel, "Eat", UDim2.fromScale(0.22, 0.09), UDim2.fromScale(0.72, y), function()
			remote:FireServer("Eat", { index = i })
		end)
	end
	Ui.button(panel, "Close", UDim2.fromScale(0.3, 0.09), UDim2.fromScale(0.35, 0.87), function()
		panel:Destroy()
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
				open:Destroy()
			else
				showInventory()
			end
		end
	end)

	-- Touch players have no keyboard.
	Ui.button(Ui.root(), "Compass", UDim2.fromOffset(110, 36), UDim2.new(0, 130, 1, -56), function()
		remote:FireServer("Compass")
	end)
	Ui.button(Ui.root(), "Fruits", UDim2.fromOffset(110, 36), UDim2.new(0, 248, 1, -56), function()
		local open = Ui.root():FindFirstChild("Fruits")
		if open then
			open:Destroy()
		else
			showInventory()
		end
	end)

	remote:FireServer("Inventory")
end

return FruitController
