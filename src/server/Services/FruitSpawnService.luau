--!strict
--[[
	Relic Fruit spawns (design doc, sections 4.2 and 11).

	* Nodes are parts tagged FruitNode_<Zone> (IslandBuilder makes them), with a "Weight" attribute.
	* A seed from JobId + time picks which nodes are active, so no two servers share a layout.
	* Every 40–70 min: pick a zone, then a resting-free node, then a rarity, then a fruit.
	  (Each sea is its own place, so the doc's "pick a busier sea" step happens per place.)
	* Claiming takes a 3 s hold on a ProximityPrompt. The server checks the hold time itself,
	  and any damage interrupts it.
	* After 20 min a fruit wilts into a Relic Shard pickup.

	Client <-> server ("Fruit" remote):
	  client: "Compass", "Eat" { index }, "Inventory"
	  server: "Spawned" { id, rarity, position?, kind }, "Removed" { id },
	          "Compass" { distance?, direction? }, "Inventory" { ... }, "Error" { message }
]]

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local Lighting = game:GetService("Lighting")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local Rarity = require(Shared.Config.Rarity)
local FruitConfig = require(Shared.Config.FruitConfig)
local FruitRoller = require(Shared.Rolls.FruitRoller)
local WeightedRandom = require(Shared.Util.WeightedRandom)

local DataService = require(script.Parent.DataService)
local AnnounceService = require(script.Parent.AnnounceService)
local CombatService = require(script.Parent.CombatService)

type Node = { part: BasePart, zone: string, lastFired: number? }
type Channel = { startedAt: number }
type LiveFruit = {
	id: string,
	fruitId: string,
	rarity: string,
	node: Node?,
	model: Model,
	expiresAt: number,
	channels: { [Player]: Channel },
	claimed: boolean,
}

local FruitSpawnService = {}

local claimedEvent = Instance.new("BindableEvent")
FruitSpawnService.Claimed = claimedEvent.Event -- (player, fruitId, rarity)

local remote: RemoteEvent
local allowAction = Net.rateLimiter(2, 4)
local rng: Random
local seed: number

local activeNodes: { [string]: { Node } } = {} -- zone -> nodes
local live: { [string]: LiveFruit } = {}
local cycle = 0
local cyclesSinceRarePlus = 0
local fruitFolder: Folder

----------------------------------------------------------------------------
-- seed and nodes

local function makeSeed(): number
	local text = game.JobId .. tostring(os.time()) .. tostring(os.clock())
	local hash = 5381
	for i = 1, #text do
		hash = (hash * 33 + string.byte(text, i)) % 2147483647
	end
	return hash
end

local function collectNodes()
	for _, zone in FruitConfig.Zones do
		local nodes: { Node } = {}
		for _, inst in CollectionService:GetTagged(FruitConfig.NodeTagPrefix .. zone) do
			if inst:IsA("BasePart") then
				table.insert(nodes, { part = inst, zone = zone, lastFired = nil })
			end
		end
		-- Sort first so the same seed always gives the same shuffle.
		table.sort(nodes, function(a, b)
			return a.part:GetFullName() .. tostring(a.part.Position) < b.part:GetFullName() .. tostring(b.part.Position)
		end)
		WeightedRandom.shuffle(rng, nodes)
		local keep = if #nodes == 0 then 0 else math.max(1, math.ceil(#nodes * FruitConfig.ActiveNodeFraction))
		activeNodes[zone] = table.move(nodes, 1, keep, 1, {})
	end
end

local function nodeIsFree(node: Node): boolean
	if node.lastFired and cycle - node.lastFired <= FruitConfig.NodeRestCycles then
		return false
	end
	for _, fruit in live do
		if fruit.node == node then
			return false
		end
	end
	return true
end

----------------------------------------------------------------------------
-- weather

local function weather(): (boolean, boolean)
	local w = workspace:GetAttribute("Weather")
	local eclipse = w == "Eclipse"
	local night = Lighting.ClockTime < 6 or Lighting.ClockTime >= 18
	return night or w == "Storm" or eclipse, eclipse
end

local function seaName(): string
	local name = workspace:GetAttribute("SeaName")
	return if type(name) == "string" then name else "the sea"
end

----------------------------------------------------------------------------
-- fruit models

local function crystal(parent: Instance, cf: CFrame, size: number, color: Color3, material: Enum.Material)
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = material
	p.Color = color
	p.Size = Vector3.new(size, size * 1.6, size)
	p.CFrame = cf
	p.Parent = parent
	return p
end

-- Relic Fruits are crystal geodes (design doc, "Staying legally distinct").
local function buildGeode(name: string, position: Vector3, color: Color3, scale: number): (Model, BasePart)
	local model = Instance.new("Model")
	model.Name = name
	local core = crystal(model, CFrame.new(position) * CFrame.Angles(0, math.rad(45), math.rad(12)), 1.4 * scale, color, Enum.Material.Neon)
	core.Name = "Core"
	for i = 1, 4 do
		local a = i * math.pi / 2 + 0.4
		local offset = Vector3.new(math.cos(a), -0.5, math.sin(a)) * scale
		crystal(model, CFrame.new(position + offset) * CFrame.Angles(math.rad(25), a, 0), 0.7 * scale, color, Enum.Material.Glass)
	end
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = 12
	light.Brightness = 2
	light.Parent = core
	model.PrimaryPart = core
	model.Parent = fruitFolder
	return model, core
end

----------------------------------------------------------------------------
-- client messages

local function rootOf(player: Player): BasePart?
	local character = player.Character
	return character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function sendInventory(player: Player)
	local data = DataService.get(player)
	if not data then
		return
	end
	remote:FireClient(player, "Inventory", {
		eaten = data.fruit.eaten,
		stored = data.fruit.stored,
		slots = data.storageSlots,
		shards = data.relicShards,
		now = os.time(),
	})
end

local function announceSpawn(fruit: LiveFruit, position: Vector3)
	local tier = Rarity.get(Rarity.Fruit, fruit.rarity)
	local message: { [string]: any } = { id = fruit.id, rarity = fruit.rarity }

	if fruit.rarity == "Common" then
		-- A shimmer only nearby players notice.
		for _, player in Players:GetPlayers() do
			local root = rootOf(player)
			if root and (root.Position - position).Magnitude <= FruitConfig.CommonShimmerRadius then
				remote:FireClient(player, "Spawned", { id = fruit.id, rarity = fruit.rarity, position = position, kind = "Shimmer" })
			end
		end
		return
	end

	message.position = position
	message.kind = if Rarity.indexOf(Rarity.Fruit, fruit.rarity) >= Rarity.indexOf(Rarity.Fruit, "Legendary")
		then "Beam"
		else "Column"
	remote:FireAllClients("Spawned", message)

	if fruit.rarity == "Rare" or fruit.rarity == "Legendary" then
		AnnounceService.toAll({ text = `A {fruit.rarity} Relic Fruit has appeared in {seaName()}!`, color = tier.color, seconds = 6 })
	elseif fruit.rarity == "Mythical" then
		-- Every server hears about it: the sea is named, the island isn't.
		AnnounceService.crossServer({ text = `A MYTHICAL Relic Fruit has appeared in {seaName()}!`, color = tier.color, seconds = 10 })
	end
end

local function removeFruit(fruit: LiveFruit)
	live[fruit.id] = nil
	if fruit.model.Parent then
		fruit.model:Destroy()
	end
	remote:FireAllClients("Removed", { id = fruit.id })
end

----------------------------------------------------------------------------
-- claiming

local function claim(player: Player, fruit: LiveFruit)
	local data = DataService.get(player)
	if not data then
		return
	end
	if #data.fruit.stored >= data.storageSlots then
		remote:FireClient(player, "Error", { message = "Your fruit storage is full. Eat or drop a fruit first." })
		return
	end
	fruit.claimed = true
	table.insert(data.fruit.stored, {
		id = fruit.fruitId,
		rarity = fruit.rarity,
		boundUntil = if FruitConfig.BoundRarities[fruit.rarity] then os.time() + FruitConfig.BindSeconds else nil,
		foundAt = os.time(),
	})
	removeFruit(fruit)
	sendInventory(player)
	claimedEvent:Fire(player, fruit.fruitId, fruit.rarity)

	local name = FruitConfig.Fruits[fruit.fruitId].name
	AnnounceService.toPlayer(player, { text = `You claimed {name}!`, color = Rarity.get(Rarity.Fruit, fruit.rarity).color })
	if FruitRoller.isRarePlus(fruit.rarity) then
		AnnounceService.toAll({ text = `{player.DisplayName} claimed a {fruit.rarity} Relic Fruit.`, seconds = 5 })
	end
end

local function attachPrompt(fruit: LiveFruit, core: BasePart)
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Claim"
	prompt.ObjectText = `{fruit.rarity} Relic Fruit`
	prompt.HoldDuration = FruitConfig.ClaimChannelSeconds
	prompt.MaxActivationDistance = 10
	prompt.RequiresLineOfSight = false
	prompt.Parent = core

	prompt.PromptButtonHoldBegan:Connect(function(player)
		fruit.channels[player] = { startedAt = os.clock() }
	end)
	prompt.PromptButtonHoldEnded:Connect(function(player)
		fruit.channels[player] = nil
	end)
	prompt.Triggered:Connect(function(player)
		local channel = fruit.channels[player]
		fruit.channels[player] = nil
		if fruit.claimed or not channel or live[fruit.id] ~= fruit then
			return
		end
		-- The client's hold timer isn't trusted: check it here, with a little slack for latency.
		if os.clock() - channel.startedAt < FruitConfig.ClaimChannelSeconds - 0.3 then
			return
		end
		local root = rootOf(player)
		if not root or (root.Position - core.Position).Magnitude > FruitConfig.ClaimMaxDistance then
			return
		end
		claim(player, fruit)
	end)
end

function FruitSpawnService.refreshInventory(player: Player)
	sendInventory(player)
end

-- Cancels every claim channel this player has open. Combat calls this on hit;
-- any health loss already does it (see watchDamage).
function FruitSpawnService.interrupt(player: Player)
	for _, fruit in live do
		fruit.channels[player] = nil
	end
end

local function watchDamage(player: Player)
	local function hook(character: Model)
		local humanoid = character:WaitForChild("Humanoid") :: Humanoid
		local last = humanoid.Health
		humanoid.HealthChanged:Connect(function(health)
			if health < last then
				FruitSpawnService.interrupt(player)
			end
			last = health
		end)
	end
	player.CharacterAdded:Connect(hook)
	if player.Character then
		task.spawn(hook, player.Character)
	end
end

----------------------------------------------------------------------------
-- spawning

function FruitSpawnService.spawnAt(position: Vector3, rarity: string, fruitId: string?, node: Node?): string
	local id = HttpService:GenerateGUID(false)
	local chosen = fruitId or FruitRoller.pickFruit(rng, rarity)
	local color = Rarity.get(Rarity.Fruit, rarity).color
	local scale = 1 + (Rarity.indexOf(Rarity.Fruit, rarity) - 1) * 0.15
	local model, core = buildGeode("RelicFruit", position, color, scale)
	model:SetAttribute("Rarity", rarity)

	local fruit: LiveFruit = {
		id = id,
		fruitId = chosen,
		rarity = rarity,
		node = node,
		model = model,
		expiresAt = os.clock() + FruitConfig.FruitLifetime,
		channels = {},
		claimed = false,
	}
	live[id] = fruit
	attachPrompt(fruit, core)
	announceSpawn(fruit, position)
	return id
end

local function spawnShard(position: Vector3)
	local model, core = buildGeode("RelicShard", position, Color3.fromRGB(180, 190, 210), 0.5)
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Collect"
	prompt.ObjectText = "Relic Shard"
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = 10
	prompt.RequiresLineOfSight = false
	prompt.Parent = core
	prompt.Triggered:Connect(function(player)
		if not model.Parent then
			return
		end
		local root = rootOf(player)
		local data = DataService.get(player)
		if data and root and (root.Position - core.Position).Magnitude <= FruitConfig.ClaimMaxDistance then
			model:Destroy()
			data.relicShards += 1
			sendInventory(player)
		end
	end)
	task.delay(FruitConfig.ShardLifetime, function()
		if model.Parent then
			model:Destroy()
		end
	end)
end

-- Spawns a fruit of this rarity at the free node nearest `near` that can hold it.
function FruitSpawnService.spawnNear(near: Vector3, rarity: string): string?
	local _, eclipse = weather()
	local best: Node? = nil
	local bestDist = math.huge
	for zone, nodes in activeNodes do
		if FruitRoller.allowed(rarity, zone, eclipse) then
			for _, node in nodes do
				if node.part:IsDescendantOf(workspace) and nodeIsFree(node) then
					local d = (node.part.Position - near).Magnitude
					if d < bestDist then
						best, bestDist = node, d
					end
				end
			end
		end
	end
	if not best then
		return nil
	end
	best.lastFired = cycle
	return FruitSpawnService.spawnAt(best.part.Position + Vector3.new(0, 1.5, 0), rarity, nil, best)
end

function FruitSpawnService.hasLive(minRarity: string): boolean
	local min = Rarity.indexOf(Rarity.Fruit, minRarity)
	for _, fruit in live do
		if Rarity.indexOf(Rarity.Fruit, fruit.rarity) >= min then
			return true
		end
	end
	return false
end

-- One spawn cycle. Returns the new fruit's id, or nil if no node was free.
function FruitSpawnService.runCycle(): string?
	cycle += 1
	local boosted, eclipse = weather()
	local pityDue = cyclesSinceRarePlus >= FruitConfig.PityCycles

	local zones: { string } = {}
	local free: { [string]: { Node } } = {}
	for _, zone in FruitConfig.Zones do
		local list = {}
		for _, node in activeNodes[zone] or {} do
			if node.part:IsDescendantOf(workspace) and nodeIsFree(node) then
				table.insert(list, node)
			end
		end
		if #list > 0 then
			free[zone] = list
			table.insert(zones, zone)
		end
	end
	if #zones == 0 then
		return nil
	end

	local candidates = zones
	local minRare = false
	if pityDue then
		local rareZones = {}
		for _, zone in zones do
			if FruitRoller.zoneAllowsRarePlus(zone, eclipse) then
				table.insert(rareZones, zone)
			end
		end
		if #rareZones > 0 then
			candidates = rareZones
			minRare = true
		end
	end

	local zone = WeightedRandom.choice(rng, candidates)
	local entries: { WeightedRandom.Entry<Node> } = {}
	for _, node in free[zone] do
		local weight = node.part:GetAttribute("Weight")
		table.insert(entries, { value = node, weight = if type(weight) == "number" then weight else 1 })
	end
	local node = WeightedRandom.pick(rng, entries)

	local rarity = FruitRoller.rollRarity(rng, zone, boosted, eclipse, minRare)
	cyclesSinceRarePlus = if FruitRoller.isRarePlus(rarity) then 0 else cyclesSinceRarePlus + 1
	node.lastFired = cycle

	return FruitSpawnService.spawnAt(node.part.Position + Vector3.new(0, 1.5, 0), rarity, nil, node)
end

----------------------------------------------------------------------------
-- client requests

local handlers: { [string]: (Player, DataService.PlayerData, any) -> () } = {
	Inventory = function(player)
		sendInventory(player)
	end,

	Compass = function(player, data)
		local root = rootOf(player)
		if not root then
			return
		end
		local best: Vector3? = nil
		local bonus = player:GetAttribute("CompassBonus")
		local range = data.compassRange + (if type(bonus) == "number" then bonus else 0)
		local bestDist = math.min(range, FruitConfig.CompassMaxRange)
		for _, fruit in live do
			local pos = fruit.model:GetPivot().Position
			local dist = (pos - root.Position).Magnitude
			if dist <= bestDist then
				best, bestDist = pos, dist
			end
		end
		if best then
			local flat = (best - root.Position) * Vector3.new(1, 0, 1)
			remote:FireClient(player, "Compass", {
				distance = math.floor(bestDist),
				direction = if flat.Magnitude > 0.01 then flat.Unit else Vector3.zero,
			})
		else
			remote:FireClient(player, "Compass", {})
		end
	end,

	Eat = function(player, data, payload)
		local index = type(payload) == "table" and payload.index
		if type(index) ~= "number" or index % 1 ~= 0 or not data.fruit.stored[index] then
			return
		end
		-- No Purge Tonic yet: eating replaces the current Resonance (section 7).
		local entry = table.remove(data.fruit.stored, index) :: DataService.StoredFruit
		data.fruit.eaten = entry.id
		if not data.mastery[entry.id] then
			data.mastery[entry.id] = { level = 1, xp = 0, nodes = {}, awakened = false }
		end
		sendInventory(player)
		CombatService.sendProfile(player)
		AnnounceService.toPlayer(player, {
			text = `You ate {FruitConfig.Fruits[entry.id].name}. Its Resonance is yours.`,
			color = Rarity.get(Rarity.Fruit, entry.rarity).color,
		})
	end,
}

----------------------------------------------------------------------------

function FruitSpawnService.init()
	remote = Net.get("Fruit")
	seed = makeSeed()
	rng = Random.new(seed)
	fruitFolder = Instance.new("Folder")
	fruitFolder.Name = "RelicFruits"
	fruitFolder.Parent = workspace
end

function FruitSpawnService.start()
	collectNodes()
	local total = 0
	for _, nodes in activeNodes do
		total += #nodes
	end
	print(`[FruitSpawnService] seed {seed}, {total} active nodes`)

	-- Nodes added later (Vagrant Isles) are always active.
	for _, zone in FruitConfig.Zones do
		CollectionService:GetInstanceAddedSignal(FruitConfig.NodeTagPrefix .. zone):Connect(function(inst)
			if inst:IsA("BasePart") then
				activeNodes[zone] = activeNodes[zone] or {}
				table.insert(activeNodes[zone], { part = inst, zone = zone, lastFired = nil })
			end
		end)
	end

	remote.OnServerEvent:Connect(function(player, action, payload)
		if type(action) ~= "string" or not allowAction(player) then
			return
		end
		local handler = handlers[action]
		local data = DataService.get(player)
		if handler and data then
			handler(player, data, payload)
		end
	end)

	DataService.Loaded:Connect(function(player: Player)
		sendInventory(player)
	end)
	Players.PlayerAdded:Connect(watchDamage)
	for _, player in Players:GetPlayers() do
		watchDamage(player)
	end
	Players.PlayerRemoving:Connect(FruitSpawnService.interrupt)

	-- Spawn loop.
	task.spawn(function()
		local range = if RunService:IsStudio() then FruitConfig.StudioCycleSeconds else FruitConfig.CycleSeconds
		while true do
			local scale = require(script.Parent.Parent.Util.FeatureFlags).get("fruitCycleScale")
			task.wait(rng:NextInteger(range.min, range.max) * (if type(scale) == "number" and scale > 0 then scale else 1))
			FruitSpawnService.runCycle()
		end
	end)

	-- Wilting: expired fruits become Relic Shards.
	task.spawn(function()
		while true do
			task.wait(5)
			local now = os.clock()
			for _, fruit in live do
				if now >= fruit.expiresAt then
					local pos = fruit.model:GetPivot().Position
					removeFruit(fruit)
					spawnShard(pos)
				end
			end
		end
	end)
end

return FruitSpawnService
