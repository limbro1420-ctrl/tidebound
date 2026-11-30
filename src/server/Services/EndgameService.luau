--!strict
--[[
	Endgame tracks after the level cap (design doc, sections 7, 9 and 14):

	  Relic Gear   5 slots (coat, hat, boots, charm, weapon); sets give bonuses at 2, 4 and 5
	               pieces. Crafted by Blacksmiths; raids give the top sets. Ranked PvP ignores gear.
	  Renown       XP earned at level 250 fills Renown 1–100 (reset each season): small
	               account-wide perks (fishing luck, compass range) and a cosmetic every 10 levels.
	  The Codex    every fruit, boss, island secret and rare fish, with titles at 25/50/75/100%.
	  Awakening    at mastery 300, a solo trial against your fruit's echo at any Relic Shrine.
	               Passing it lifts mastery to 400, grows the passive, and at 350 adds a second
	               ultimate (Y). The Burden stays.

	Remote "Endgame": "State", "Equip" { item }, "Unequip" { slot }, "Awaken"
]]

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local EndgameConfig = require(Shared.Config.EndgameConfig)
local Abilities = require(Shared.Config.Abilities)
local Enemies = require(Shared.Config.Enemies)
local FruitConfig = require(Shared.Config.FruitConfig)

local Store = require(script.Parent.Parent.Util.Store)
local Arena = require(script.Parent.Parent.World.Arena)
local Islands = require(script.Parent.Parent.World.Islands)
local DataService = require(script.Parent.DataService)
local ProgressionService = require(script.Parent.ProgressionService)
local CombatService = require(script.Parent.CombatService)
local EnemyService = require(script.Parent.EnemyService)
local AnnounceService = require(script.Parent.AnnounceService)
local QuestService = require(script.Parent.QuestService)
local FruitSpawnService = require(script.Parent.FruitSpawnService)

local EndgameService = {}

local remote: RemoteEvent
local allow = Net.rateLimiter(3, 6)
local trials: { [Player]: boolean } = {}

----------------------------------------------------------------------------
-- gear

local function gearStats(data: DataService.PlayerData): { [string]: number }
	local total: { [string]: number } = {}
	local counts: { [string]: number } = {}
	for _, item in data.gear do
		local set = EndgameConfig.parseGear(item)
		if set then
			counts[set] = (counts[set] or 0) + 1
			for k, v in EndgameConfig.GearSets[set].piece do
				total[k] = (total[k] or 0) + v
			end
		end
	end
	for set, n in counts do
		for need, bonus in EndgameConfig.GearSets[set].bonus do
			if n >= need then
				for k, v in bonus do
					total[k] = (total[k] or 0) + v
				end
			end
		end
	end
	-- Renown: compass range (never combat stats).
	total.compass = (total.compass or 0) + data.renown.level * EndgameConfig.RenownPerks.compass
	return total
end

----------------------------------------------------------------------------
-- codex

local function codexTotals(data: DataService.PlayerData): (number, number)
	local have, total = 0, 0
	for _ in FruitConfig.Fruits do
		total += 1
	end
	for _, def in Enemies.List do
		if def.boss then
			total += 1
		end
	end
	for _, info in Islands.Islands do
		total += #info.hidden
	end
	total += #EndgameConfig.RareFish
	for _, section in { data.codex.fruits, data.codex.bosses, data.codex.lore, data.codex.fish } do
		for _ in section do
			have += 1
		end
	end
	return have, total
end

function EndgameService.codexAdd(player: Player, section: string, key: string)
	local data = DataService.get(player)
	if not data then
		return
	end
	local list = (data.codex :: any)[section]
	if not list or list[key] then
		return
	end
	list[key] = true
	local have, total = codexTotals(data)
	local percent = math.floor(have / total * 100)
	for at, title in EndgameConfig.CodexTitles do
		if percent >= at and not data.codex.titlesGiven[title] then
			data.codex.titlesGiven[title] = true
			data.titles[title] = true
			AnnounceService.toPlayer(player, { text = `Codex {at}%: title "{title}"`, color = Color3.fromRGB(255, 220, 110), seconds = 5 })
		end
	end
	AnnounceService.toPlayer(player, { text = `Codex: {(string.gsub(key, "_", " "))} ({have}/{total})`, color = Color3.fromRGB(180, 220, 255), seconds = 2.5 })
end

----------------------------------------------------------------------------
-- renown

local function addRenown(player: Player, amount: number)
	local data = DataService.get(player)
	if not data then
		return
	end
	local season = Store.season()
	if data.renown.season ~= season then
		data.renown = { season = season, level = 0, xp = 0 }
	end
	if data.renown.level >= EndgameConfig.RenownMax then
		return
	end
	data.renown.xp += amount
	while data.renown.level < EndgameConfig.RenownMax and data.renown.xp >= EndgameConfig.renownXp(data.renown.level + 1) do
		data.renown.xp -= EndgameConfig.renownXp(data.renown.level + 1)
		data.renown.level += 1
		if data.renown.level % 10 == 0 then
			data.cosmetics[`renown_{data.renown.level}_s{season}`] = true
		end
		AnnounceService.toPlayer(player, { text = `Renown {data.renown.level}`, color = Color3.fromRGB(200, 180, 255), seconds = 3 })
	end
	player:SetAttribute("Renown", data.renown.level)
end

----------------------------------------------------------------------------
-- awakening trials

local function nearShrine(player: Player): boolean
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root then
		return false
	end
	for _, tag in { "RelicShrine", "DestinyShrine" } do
		for _, shrine in CollectionService:GetTagged(tag) do
			if shrine:IsA("BasePart") and (shrine.Position - root.Position).Magnitude < 25 then
				return true
			end
		end
	end
	return false
end

local function awaken(player: Player)
	local data = DataService.get(player)
	local fruit = data and data.fruit.eaten
	local m = fruit and data and data.mastery[fruit]
	if not data or not fruit or not m or trials[player] then
		return
	end
	if m.awakened then
		AnnounceService.toPlayer(player, { text = "This Resonance is already Awakened.", seconds = 3 })
		return
	end
	if m.level < EndgameConfig.AwakeningMastery then
		AnnounceService.toPlayer(player, { text = `The Awakening Trial needs mastery {EndgameConfig.AwakeningMastery}.`, seconds = 3 })
		return
	end
	if not nearShrine(player) then
		AnnounceService.toPlayer(player, { text = "Begin the trial at a Relic Shrine.", seconds = 3 })
		return
	end
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not character or not root then
		return
	end
	trials[player] = true
	local home = root.CFrame
	local arena = Arena.build(`Awakening {player.Name}`, Arena.nextCenter(1200), 60, Abilities.ElementColors[Abilities.Fruits[fruit].element])
	player:SetAttribute("ServerMovedAt", os.clock()) -- not a cheat (SecurityService)
	character:PivotTo(CFrame.new(Arena.spawnPoint(arena, 0, 2)))

	-- The echo fights with your own fruit's powers.
	local resonance = Abilities.Fruits[fruit]
	local echoDef: Enemies.Enemy = {
		id = `echo_{fruit}`,
		name = `Echo of {(string.gsub(fruit, "_", " "))}`,
		level = ProgressionService.level(player),
		health = 14,
		color = Abilities.ElementColors[resonance.element],
		scale = 1.6,
		speed = 18,
		aggro = 200,
		basic = resonance.abilities[1],
		abilities = { resonance.abilities[3], resonance.abilities[5], resonance.ultimate },
		boss = true,
		respawn = 0,
	}
	local finished = false
	local function finish(won: boolean)
		if finished then
			return
		end
		finished = true
		trials[player] = nil
		EnemyService.despawnAll(arena.model)
		task.delay(2, function()
			arena.model:Destroy()
		end)
		if won then
			m.awakened = true
			player:SetAttribute("Awakened", true)
			data.titles[`Awakened {(string.gsub(fruit, "_", " "))}`] = true
			AnnounceService.crossServer({ text = `{player.DisplayName} has Awakened {(string.gsub(fruit, "_", " "))}!`, color = Color3.fromRGB(255, 220, 110), seconds = 7 })
			CombatService.sendProfile(player)
		else
			AnnounceService.toPlayer(player, { text = "The echo endures. Train and try again.", seconds = 4 })
		end
		if player.Character and player.Character.Parent then
			player:SetAttribute("ServerMovedAt", os.clock()) -- not a cheat (SecurityService)
			player.Character:PivotTo(home)
		end
	end
	EnemyService.spawnCustom(echoDef, Arena.spawnPoint(arena, 1, 2), {
		parent = arena.model,
		leash = 120,
		onDeath = function()
			finish(true)
		end,
	})
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.Died:Connect(function()
			finish(false)
		end)
	end
	task.delay(EndgameConfig.AwakeningSeconds, function()
		finish(false)
	end)
end

----------------------------------------------------------------------------

local function sendState(player: Player)
	local data = DataService.get(player)
	if not data then
		return
	end
	local have, total = codexTotals(data)
	remote:FireClient(player, "State", {
		gear = data.gear,
		items = data.items,
		renown = data.renown,
		codex = { have = have, total = total, sections = data.codex },
		awakened = (function()
			local fruit = data.fruit.eaten
			return fruit ~= nil and data.mastery[fruit] ~= nil and data.mastery[fruit].awakened
		end)(),
	})
end

local handlers: { [string]: (Player, DataService.PlayerData, any) -> () } = {
	State = function(player)
		sendState(player)
	end,
	Equip = function(player, data, p)
		local item = p.item
		local set, slot = EndgameConfig.parseGear(if type(item) == "string" then item else "")
		if not set or not slot or (data.items[item] or 0) < 1 then
			return
		end
		local old = data.gear[slot]
		if old then
			data.items[old] = (data.items[old] or 0) + 1
		end
		data.items[item] -= 1
		data.gear[slot] = item
		sendState(player)
	end,
	Unequip = function(player, data, p)
		local slot = p.slot
		local item = type(slot) == "string" and data.gear[slot]
		if item then
			data.gear[slot] = nil
			data.items[item] = (data.items[item] or 0) + 1
			sendState(player)
		end
	end,
	Awaken = function(player)
		awaken(player)
	end,
}

function EndgameService.init()
	remote = Net.get("Endgame")
end

function EndgameService.start()
	remote.OnServerEvent:Connect(function(player, action, payload)
		if type(action) ~= "string" or not allow(player) then
			return
		end
		local data = DataService.get(player)
		local handler = handlers[action]
		if data and handler then
			handler(player, data, if type(payload) == "table" then payload else {})
		end
	end)

	CombatService.addStatProvider(function(player: Player)
		local data = DataService.get(player)
		return if data then gearStats(data) else nil
	end)
	ProgressionService.XpAtCap:Connect(addRenown)

	-- Codex feeds.
	FruitSpawnService.Claimed:Connect(function(player: Player, fruitId: string)
		EndgameService.codexAdd(player, "fruits", fruitId)
	end)
	EnemyService.Killed:Connect(function(enemyId: string, players: { Player })
		local def = Enemies.List[enemyId]
		if def and def.boss then
			for _, p in players do
				EndgameService.codexAdd(p, "bosses", enemyId)
			end
		end
	end)
	QuestService.Discovered:Connect(function(player: Player, key: string)
		EndgameService.codexAdd(player, "lore", key)
	end)

	DataService.Loaded:Connect(function(player: Player, data: DataService.PlayerData)
		if data.fruit.eaten then
			EndgameService.codexAdd(player, "fruits", data.fruit.eaten)
		end
		player:SetAttribute("Renown", data.renown.level)
		local fruit = data.fruit.eaten
		player:SetAttribute("Awakened", fruit ~= nil and data.mastery[fruit] ~= nil and data.mastery[fruit].awakened)
	end)
	Players.PlayerRemoving:Connect(function(player)
		trials[player] = nil
	end)
end

-- Rare fish for the Codex (called by ProfessionService when fishing).
function EndgameService.rareFish(player: Player): string?
	local data = DataService.get(player)
	local luck = if data then data.renown.level * EndgameConfig.RenownPerks.fishingLuck else 0
	if math.random() < EndgameConfig.RareFishChance + luck then
		local fish = EndgameConfig.RareFish[math.random(1, #EndgameConfig.RareFish)]
		EndgameService.codexAdd(player, "fish", fish)
		return fish
	end
	return nil
end

return EndgameService
