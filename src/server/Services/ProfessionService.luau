--!strict
--[[
	Professions and crafting (design doc, section 10). Every player learns two of the six
	professions and can respec once a week. Each has 50 levels: gathering its materials and
	crafting its recipes earn XP, and levels 10 and 30 add +1 yield per gather.

	Also here: fishing at any pier, lore pages from discoveries, and using items:
	tonics, meals (buffs for 30–60 minutes, 50% longer when eaten aboard a ship with a Galley),
	treasure maps and Vagrant Isle charts.

	Remote "Profession": "State", "Choose" { profession }, "Respec", "Craft" { recipe }, "Use" { item }
]]

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local EconomyConfig = require(Shared.Config.EconomyConfig)

local Islands = require(script.Parent.Parent.World.Islands)
local DataService = require(script.Parent.DataService)
local ProgressionService = require(script.Parent.ProgressionService)
local AnnounceService = require(script.Parent.AnnounceService)
local CombatService = require(script.Parent.CombatService)
local GatherService = require(script.Parent.GatherService)
local QuestService = require(script.Parent.QuestService)
local FruitSpawnService = require(script.Parent.FruitSpawnService)
local VagrantService = require(script.Parent.VagrantService)
local ShipService = require(script.Parent.ShipService)
local EndgameService = require(script.Parent.EndgameService)

local ProfessionService = {}

local craftedEvent = Instance.new("BindableEvent")
ProfessionService.Crafted = craftedEvent.Event -- (player, recipeId)
local fishedEvent = Instance.new("BindableEvent")
ProfessionService.Fished = fishedEvent.Event -- (player, count)

local remote: RemoteEvent
local allow = Net.rateLimiter(4, 8)
local fishCooldown: { [Player]: number } = {}
local rng = Random.new()

local itemToMaterial: { [string]: string } = {}
for material, def in EconomyConfig.Materials do
	itemToMaterial[def.item] = material
end

----------------------------------------------------------------------------

local function has(data: DataService.PlayerData, profession: string): boolean
	return table.find(data.professions.chosen, profession) ~= nil
end

local function levelOf(data: DataService.PlayerData, profession: string): number
	local p = data.professions.levels[profession]
	return if p then p.level else 1
end

local function addXp(player: Player, data: DataService.PlayerData, profession: string, amount: number)
	local p = data.professions.levels[profession]
	if not p then
		p = { level = 1, xp = 0 }
		data.professions.levels[profession] = p
	end
	if p.level >= EconomyConfig.ProfessionMax then
		return
	end
	p.xp += amount
	while p.level < EconomyConfig.ProfessionMax and p.xp >= EconomyConfig.professionXp(p.level) do
		p.xp -= EconomyConfig.professionXp(p.level)
		p.level += 1
		AnnounceService.toPlayer(player, { text = `{EconomyConfig.Professions[profession].name} level {p.level}`, color = Color3.fromRGB(150, 220, 160), seconds = 3 })
	end
end

local function sendState(player: Player)
	local data = DataService.get(player)
	if not data then
		return
	end
	remote:FireClient(player, "State", {
		chosen = data.professions.chosen,
		levels = data.professions.levels,
		respecIn = math.max(0, data.professions.respecAt - os.time()),
		items = data.items,
		meal = data.meal,
		gold = data.gold,
	})
end

local function give(data: DataService.PlayerData, item: string, count: number)
	data.items[item] = (data.items[item] or 0) + count
end

----------------------------------------------------------------------------
-- consumables

local function mealActive(data: DataService.PlayerData): { [string]: number }?
	local meal = data.meal
	if meal and meal.untilTime > os.time() then
		local def = EconomyConfig.Consumables[meal.id]
		return def and def.stats
	end
	return nil
end

local function treasureMap(player: Player)
	local specs = Islands.forCurrentSea()
	local spec = specs[rng:NextInteger(1, #specs)]
	local a = rng:NextNumber(0, math.pi * 2)
	local pos = spec.center + Vector3.new(math.cos(a) * spec.radius * 0.6, 6, math.sin(a) * spec.radius * 0.6)
	local chest = Instance.new("Model")
	chest.Name = "BuriedChest"
	local box = Instance.new("Part")
	box.Anchored = true
	box.Size = Vector3.new(3.5, 2.5, 2.5)
	box.Color = Color3.fromRGB(150, 100, 50)
	box.Material = Enum.Material.SmoothPlastic
	box.Position = pos
	box.Parent = chest
	chest.Parent = workspace
	CollectionService:AddTag(chest, "Treasure")
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Dig up"
	prompt.ObjectText = "Buried chest"
	prompt.HoldDuration = 2
	prompt.RequiresLineOfSight = false
	prompt.Parent = box
	prompt.Triggered:Connect(function(who)
		if who ~= player or not chest.Parent then
			return
		end
		chest:Destroy()
		local level = ProgressionService.level(player)
		ProgressionService.addGold(player, 200 + level * 20)
		local data = DataService.get(player)
		if data then
			data.relicShards += 2
			-- A small chance of a Rare-or-better relic (section 4.2: 0.5%).
			if rng:NextNumber() < 0.005 and #data.fruit.stored < data.storageSlots then
				table.insert(data.fruit.stored, { id = "stormglass", rarity = "Rare", foundAt = os.time() })
				AnnounceService.toAll({ text = `{player.DisplayName} dug up a Relic Fruit!`, seconds = 5 })
			end
		end
		AnnounceService.toPlayer(player, { text = "Treasure! Gold and Relic Shards.", color = Color3.fromRGB(255, 220, 110) })
	end)
	task.delay(1800, function()
		if chest.Parent then
			chest:Destroy()
		end
	end)
	AnnounceService.toPlayer(player, { text = `The map marks a chest on {spec.name}.`, color = Color3.fromRGB(230, 210, 160), seconds = 6 })
	remote:FireClient(player, "Waypoint", { position = pos, label = "Buried chest" })
end

local USE: { [string]: (Player, DataService.PlayerData, any) -> boolean } = {
	heal = function(player, _data, def)
		local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
		if not humanoid or humanoid.Health <= 0 then
			return false
		end
		CombatService.heal(humanoid, def.amount)
		return true
	end,
	purge = function(player, data)
		local eaten = data.fruit.eaten
		if not eaten or #data.fruit.stored >= data.storageSlots then
			AnnounceService.toPlayer(player, { text = "You need a Resonance and a free fruit slot.", seconds = 3 })
			return false
		end
		data.fruit.eaten = nil
		table.insert(data.fruit.stored, { id = eaten, rarity = "Rare", foundAt = os.time() })
		FruitSpawnService.refreshInventory(player)
		CombatService.sendProfile(player)
		AnnounceService.toPlayer(player, { text = "Your Resonance crystallises back into a fruit. Mastery is kept.", seconds = 4 })
		return true
	end,
	meal = function(player, data, def)
		local minutes = def.minutes
		local ship = ShipService.aboard(player)
		if ship and ShipService.hasCabin(ship.model, "galley") then
			minutes *= 1.5
		end
		data.meal = { id = "", untilTime = os.time() + minutes * 60 }
		return true
	end,
	map = function(player)
		treasureMap(player)
		return true
	end,
	chart = function(player)
		local isle = VagrantService.current()
		if not isle then
			AnnounceService.toPlayer(player, { text = "No Vagrant Isle is out of the fog right now. The chart keeps.", seconds = 3 })
			return false
		end
		remote:FireClient(player, "Waypoint", { position = isle:GetPivot().Position, label = isle.Name })
		AnnounceService.toPlayer(player, { text = `The chart points to {isle.Name}.`, seconds = 4 })
		return true
	end,
}

----------------------------------------------------------------------------

local handlers: { [string]: (Player, DataService.PlayerData, any) -> () } = {}

handlers.State = function(player)
	sendState(player)
end

handlers.Choose = function(player, data, p)
	local id = p.profession
	if not EconomyConfig.Professions[id] or has(data, id) then
		return
	end
	if #data.professions.chosen >= EconomyConfig.MaxProfessions then
		AnnounceService.toPlayer(player, { text = "You know two professions. Respec to change.", seconds = 3 })
		return
	end
	table.insert(data.professions.chosen, id)
	sendState(player)
end

handlers.Respec = function(player, data)
	if data.professions.respecAt > os.time() then
		return
	end
	data.professions.chosen = {}
	data.professions.respecAt = os.time() + EconomyConfig.RespecDays * 86400
	AnnounceService.toPlayer(player, { text = "Professions cleared. Your levels are kept if you pick them again.", seconds = 4 })
	sendState(player)
end

handlers.Craft = function(player, data, p)
	local recipe: EconomyConfig.Recipe? = nil
	for _, r in EconomyConfig.Recipes do
		if r.id == p.recipe then
			recipe = r
		end
	end
	if not recipe then
		return
	end
	if not has(data, recipe.profession) or levelOf(data, recipe.profession) < recipe.level then
		AnnounceService.toPlayer(player, { text = `Needs {EconomyConfig.Professions[recipe.profession].name} level {recipe.level}.`, seconds = 3 })
		return
	end
	for item, n in recipe.inputs do
		if (data.items[item] or 0) < n then
			AnnounceService.toPlayer(player, { text = `Missing {n} {(string.gsub(item, "_", " "))}.`, seconds = 3 })
			return
		end
	end
	local cost = recipe.gold
	if levelOf(data, recipe.profession) >= 25 then
		cost = math.floor(cost * 0.8)
	end
	if not ProgressionService.addGold(player, -cost) then -- crafting costs gold: a sink
		AnnounceService.toPlayer(player, { text = `Crafting costs {cost} gold.`, seconds = 3 })
		return
	end
	for item, n in recipe.inputs do
		data.items[item] -= n
	end
	give(data, recipe.output, recipe.count)
	addXp(player, data, recipe.profession, 20 + recipe.level * 3)
	craftedEvent:Fire(player, recipe.id)
	AnnounceService.toPlayer(player, { text = `Crafted {recipe.name}`, color = Color3.fromRGB(150, 220, 160), seconds = 2 })
	sendState(player)
end

handlers.Use = function(player, data, p)
	local item = p.item
	local def = type(item) == "string" and EconomyConfig.Consumables[item]
	if not def or (data.items[item] or 0) < 1 then
		return
	end
	local use = USE[def.kind]
	if use and use(player, data, def) then
		data.items[item] -= 1
		if def.kind == "meal" and data.meal then
			data.meal.id = item
		end
		sendState(player)
	end
end

----------------------------------------------------------------------------

function ProfessionService.init()
	remote = Net.get("Profession")
end

function ProfessionService.start()
	remote.OnServerEvent:Connect(function(player, action, payload)
		if type(action) ~= "string" or not allow(player) then
			return
		end
		local handler = handlers[action]
		local data = DataService.get(player)
		if handler and data then
			handler(player, data, if type(payload) == "table" then payload else {})
		end
	end)

	-- Gathering XP and the yield bonus.
	GatherService.Gathered:Connect(function(player: Player, resource: string, _amount: number)
		local data = DataService.get(player)
		local material = itemToMaterial[resource]
		if not data or not material then
			return
		end
		for _, id in data.professions.chosen do
			if table.find(EconomyConfig.Professions[id].gathers, material) then
				addXp(player, data, id, 8)
				local bonus = 0
				for _, at in EconomyConfig.YieldBonusLevels do
					if levelOf(data, id) >= at then
						bonus += 1
					end
				end
				if bonus > 0 then
					give(data, resource, bonus)
				end
				break
			end
		end
	end)

	-- Lore pages for Cartographers come from discoveries and quests.
	QuestService.Discovered:Connect(function(player: Player)
		local data = DataService.get(player)
		if data then
			give(data, "lore_page", 2)
		end
	end)
	QuestService.QuestDone:Connect(function(player: Player)
		local data = DataService.get(player)
		if data then
			give(data, "lore_page", 1)
			if has(data, "cartographer") then
				addXp(player, data, "cartographer", 15)
			end
		end
	end)

	-- Fishing from any pier: hold E at the dock lantern's fishing spot.
	local function fishingSpot(dock: Instance)
		if not dock:IsA("BasePart") then
			return
		end
		local spot = Instance.new("Part")
		spot.Name = "FishingSpot"
		spot.Anchored = true
		spot.CanCollide = false
		spot.Transparency = 1
		spot.Size = Vector3.new(2, 2, 2)
		spot.CFrame = dock.CFrame * CFrame.new(-8, -1, 0)
		spot.Parent = dock.Parent
		local prompt = Instance.new("ProximityPrompt")
		prompt.ActionText = "Fish"
		prompt.ObjectText = "Fishing spot"
		prompt.HoldDuration = 3
		prompt.RequiresLineOfSight = false
		prompt.Parent = spot
		prompt.Triggered:Connect(function(player)
			local data = DataService.get(player)
			if not data or (fishCooldown[player] or 0) > os.clock() then
				return
			end
			fishCooldown[player] = os.clock() + 4
			local catch = rng:NextInteger(1, 2)
			-- Storms bring up Sunken Relics (section 4.2).
			if workspace:GetAttribute("Weather") == "Storm" and rng:NextNumber() < 0.01 then
				data.relicShards += 5
				AnnounceService.toPlayer(player, { text = "A Sunken Relic on the line! +5 Relic Shards", color = Color3.fromRGB(255, 220, 110) })
			end
			give(data, "fish", catch)
			fishedEvent:Fire(player, catch)
			local rare = EndgameService.rareFish(player)
			if rare then
				give(data, rare, 1)
				AnnounceService.toPlayer(player, { text = `A rare catch: {(string.gsub(rare, "_", " "))}!`, color = Color3.fromRGB(150, 220, 255), seconds = 3 })
			end
			if has(data, "cook") then
				addXp(player, data, "cook", 6)
			end
			AnnounceService.toPlayer(player, { text = `+{catch} fish`, seconds = 1.5 })
		end)
	end
	for _, dock in CollectionService:GetTagged("ShipDock") do
		fishingSpot(dock)
	end
	Players.PlayerRemoving:Connect(function(player)
		fishCooldown[player] = nil
	end)

	-- Meals feed combat and XP.
	CombatService.addStatProvider(function(player: Player)
		local data = DataService.get(player)
		local stats = data and mealActive(data)
		if not stats then
			return nil
		end
		return { damage = stats.damage, regen = stats.regen, shipSpeed = stats.shipSpeed }
	end)
	ProgressionService.addXpProvider(function(player: Player): number
		local data = DataService.get(player)
		local stats = data and mealActive(data)
		return if stats and stats.xp then stats.xp else 0
	end)
end

return ProfessionService
