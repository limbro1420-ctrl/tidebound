--!strict
--[[
	Vagrant Isles (design doc, section 3): small islands that drift out of the fog at a random
	point every 2–3 hours of server time (every 3–5 minutes in Studio). 12 templates; each
	server picks layout, loot and position from its own seed. They are the best places for
	high-tier fruit: every fruit node on them is a Secret zone, which allows Legendary and Mythical.

	Each isle has a treasure chest (tagged "Treasure", so Wayfinder's Eye reveals it) and lasts
	40 minutes before the fog takes it back.
]]

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Enemies = require(Shared.Config.Enemies)

local IslandBuilder = require(script.Parent.Parent.World.IslandBuilder)
local Islands = require(script.Parent.Parent.World.Islands)
local DataService = require(script.Parent.DataService)
local ProgressionService = require(script.Parent.ProgressionService)
local EnemyService = require(script.Parent.EnemyService)
local AnnounceService = require(script.Parent.AnnounceService)

local LIFETIME = 40 * 60
local INTERVAL = { min = 2 * 3600, max = 3 * 3600 }
local STUDIO_INTERVAL = { min = 180, max = 300 }

type Template = { name: string, biome: string, landmark: string?, houses: number, palms: number }

-- The 12 templates.
local TEMPLATES: { Template } = {
	{ name = "Cursed Treasure Isle", biome = "eclipse", landmark = "moon_arch", houses = 0, palms = 4 },
	{ name = "Bird-Nest Rock", biome = "sky", houses = 0, palms = 6 },
	{ name = "Merchant Raft City", biome = "haven", landmark = "haven_tavern", houses = 6, palms = 2 },
	{ name = "Glass Dune", biome = "desert", houses = 1, palms = 8 },
	{ name = "Ember Key", biome = "volcanic", landmark = "volcano", houses = 0, palms = 0 },
	{ name = "Wreck Atoll", biome = "wreck", landmark = "beached_wreck", houses = 0, palms = 6 },
	{ name = "Mirror Lagoon", biome = "reef", landmark = "coral_spire", houses = 1, palms = 8 },
	{ name = "Frost Floe", biome = "frozen", landmark = "ice_spire", houses = 0, palms = 0 },
	{ name = "Glyph Stack", biome = "ruins", landmark = "glyph_ruins", houses = 0, palms = 6 },
	{ name = "Mossback Turtle Isle", biome = "jungle", houses = 0, palms = 14 },
	{ name = "Fogbound Light", biome = "fog", landmark = "watch_light", houses = 1, palms = 4 },
	{ name = "Hermit's Rest", biome = "tropical", landmark = "jungle_shrine", houses = 2, palms = 10 },
}

local VagrantService = {}

local rng = Random.new()
local current: Model? = nil
local container: Folder

local DIRECTIONS = { "north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west" }

local function bearing(v: Vector3): string
	local degrees = math.deg(math.atan2(v.X, -v.Z)) % 360
	return DIRECTIONS[math.floor((degrees + 22.5) / 45) % 8 + 1]
end

-- A spot in open sea, clear of every fixed island.
local function findPosition(radius: number): Vector3?
	local specs = Islands.forCurrentSea()
	local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
	for _, spec in specs do
		minX = math.min(minX, spec.center.X - spec.radius)
		maxX = math.max(maxX, spec.center.X + spec.radius)
		minZ = math.min(minZ, spec.center.Z - spec.radius)
		maxZ = math.max(maxZ, spec.center.Z + spec.radius)
	end
	for _ = 1, 40 do
		local pos = Vector3.new(rng:NextNumber(minX - 600, maxX + 600), 0, rng:NextNumber(minZ - 700, maxZ + 700))
		local clear = true
		for _, spec in specs do
			if (pos - spec.center).Magnitude < spec.radius + radius + 300 then
				clear = false
				break
			end
		end
		if clear then
			return pos
		end
	end
	return nil
end

local function chest(model: Model, at: Vector3, level: number)
	local box = Instance.new("Part")
	box.Name = "TreasureChest"
	box.Anchored = true
	box.Size = Vector3.new(4, 3, 3)
	box.Material = Enum.Material.SmoothPlastic
	box.Color = Color3.fromRGB(150, 100, 50)
	box.CFrame = CFrame.new(at + Vector3.new(0, 1.5, 0))
	box.Parent = model
	local lid = Instance.new("Part")
	lid.Anchored = true
	lid.CanCollide = false
	lid.Size = Vector3.new(4.2, 0.8, 3.2)
	lid.Material = Enum.Material.SmoothPlastic
	lid.Color = Color3.fromRGB(230, 190, 80)
	lid.CFrame = box.CFrame * CFrame.new(0, 1.9, 0)
	lid.Parent = model
	local holder = Instance.new("Model")
	holder.Name = "Treasure"
	box.Parent = holder
	lid.Parent = holder
	holder.Parent = model
	CollectionService:AddTag(holder, "Treasure")

	local opened: { [Player]: boolean } = {}
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Open"
	prompt.ObjectText = "Vagrant Chest"
	prompt.HoldDuration = 1
	prompt.RequiresLineOfSight = false
	prompt.Parent = box
	prompt.Triggered:Connect(function(player)
		if opened[player] then
			return
		end
		opened[player] = true -- one chest per player per isle
		local gold = Enemies.gold(level, true)
		ProgressionService.addGold(player, gold)
		local data = DataService.get(player)
		if data then
			data.relicShards += rng:NextInteger(1, 3)
		end
		AnnounceService.toPlayer(player, { text = `Vagrant Chest: +{gold} gold and Relic Shards`, color = Color3.fromRGB(255, 220, 110), seconds = 4 })
	end)
end

function VagrantService.spawn(): Model?
	if current then
		VagrantService.despawn()
	end
	local template = TEMPLATES[rng:NextInteger(1, #TEMPLATES)]
	local radius = rng:NextInteger(70, 100)
	local pos = findPosition(radius)
	if not pos then
		return nil
	end
	local sea = Islands.Seas[Islands.currentSea()]
	local level = math.floor((sea.levels[1] + sea.levels[2]) / 2)
	local spec: IslandBuilder.Spec = {
		name = template.name,
		biome = template.biome,
		seed = rng:NextInteger(1, 1e6),
		center = pos,
		radius = radius,
		houses = template.houses,
		palms = template.palms,
		rockClusters = 5,
		landmark = template.landmark,
		props = 10,
		fruitZone = "Secret",
		noSpawn = true,
		npcs = 0,
	} :: any
	local model = IslandBuilder.build(spec)
	model:SetAttribute("Vagrant", true)
	chest(model, pos + Vector3.new(rng:NextNumber(-20, 20), 5, rng:NextNumber(-20, 20)), level)
	model.Parent = container
	current = model
	EnemyService.refreshIsland(model, true)

	-- Tell everyone roughly where, from the middle of the sea.
	local specs = Islands.forCurrentSea()
	local middle = Vector3.zero
	for _, s in specs do
		middle += s.center
	end
	middle /= math.max(1, #specs)
	AnnounceService.toAll({
		text = `A Vagrant Isle, {template.name}, drifts out of the fog to the {bearing(pos - middle)}.`,
		color = Color3.fromRGB(190, 220, 255),
		seconds = 7,
	})
	task.delay(LIFETIME, function()
		if current == model then
			VagrantService.despawn()
		end
	end)
	return model
end

function VagrantService.current(): Model?
	return current
end

function VagrantService.despawn()
	local model = current
	current = nil
	if model then
		EnemyService.refreshIsland(model, false)
		AnnounceService.toAll({ text = `The fog swallows {model.Name} again.`, seconds = 4 })
		model:Destroy()
	end
end

function VagrantService.init()
	container = Instance.new("Folder")
	container.Name = "VagrantIsles"
	container.Parent = workspace
end

function VagrantService.start()
	task.spawn(function()
		local range = if RunService:IsStudio() then STUDIO_INTERVAL else INTERVAL
		while true do
			task.wait(rng:NextNumber(range.min, range.max))
			local ok, err = pcall(VagrantService.spawn)
			if not ok then
				warn("[VagrantService]", err)
			end
		end
	end)
end

return VagrantService
