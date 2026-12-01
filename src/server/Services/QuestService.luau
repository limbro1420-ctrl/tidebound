--!strict
--[[
	Quests, NPCs, local faction reputation and hidden spots (design doc, section 3).

	Every island has 6–12 quest givers standing on its "NpcSpot" markers:
	  * NPC 1 is the island's key NPC with a 4-step story chain:
	      defeat its enemies -> gather its unique resource -> find a hidden spot -> defeat its boss
	  * the others offer repeatable bounties (defeat enemies, or deliver the island's resource)
	Quests pay XP, gold and reputation with the island's local faction:
	  Friendly 300 (vendor opens) · Honored 1,000 (faction title) · Revered 3,000 (champion title)

	Hidden spots ("HiddenSpot" markers) reward the first visit and count toward the Codex.

	Client <-> server ("Quest" remote):
	  client: "Talk" { npc }, "Accept" { quest }, "TurnIn" { quest }, "Buy" { npc, item }, "SetTitle" { title }
	  server: "Dialog" { ... }, "Quests" { list }, "Error" { message }
]]

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local Enemies = require(Shared.Config.Enemies)

local Islands = require(script.Parent.Parent.World.Islands)
local DataService = require(script.Parent.DataService)
local ProgressionService = require(script.Parent.ProgressionService)
local EnemyService = require(script.Parent.EnemyService)
local AnnounceService = require(script.Parent.AnnounceService)
local NpcStyle = require(script.Parent.Parent.World.NpcStyle)
local VillagerLife = require(script.Parent.Parent.World.VillagerLife)

export type Quest = {
	id: string,
	island: string,
	faction: string,
	giver: string, -- npc id
	title: string,
	text: string,
	kind: "kill" | "gather" | "discover",
	target: string, -- enemy id, item id or "Island/Spot"
	count: number,
	xp: number,
	gold: number,
	rep: number,
	repeatable: boolean,
	requires: string?, -- quest id
	level: number,
}

local QuestService = {}

local remote: RemoteEvent
local allow = Net.rateLimiter(4, 8)

local quests: { [string]: Quest } = {}
local byGiver: { [string]: { Quest } } = {}
local npcInfo: { [string]: { name: string, island: string, faction: string, key: boolean, model: Model, job: string } } = {}

local questDoneEvent = Instance.new("BindableEvent")
QuestService.QuestDone = questDoneEvent.Event -- (player, quest)
local discoveredEvent = Instance.new("BindableEvent")
QuestService.Discovered = discoveredEvent.Event -- (player, "Island/Spot")

local REP_TIERS = {
	{ name = "Revered", points = 3000 },
	{ name = "Honored", points = 1000 },
	{ name = "Friendly", points = 300 },
	{ name = "Neutral", points = 0 },
}

local FIRST_NAMES = { "Bren", "Ossa", "Tamsin", "Kell", "Marlo", "Yara", "Dov", "Quill", "Seren", "Hask", "Lio", "Pell", "Wren", "Corin", "Nadi", "Fenn" }
local JOBS = NpcStyle.Jobs -- each job has its own outfit and tools (NpcStyle)

-- How each trade says hello, so villagers don't all sound alike.
local GREETINGS: { [string]: { string } } = {
	Dockhand = { "Mind the ropes, sailor. Need a hand?", "Cargo doesn't haul itself. What's yours?" },
	["Net-mender"] = { "Every hole I fix, the sea makes two. Got a moment?", "Careful where you step, that net's half done." },
	Lookout = { "I saw your sails an hour ago. Been waiting.", "Keep your voice down, I'm counting gulls." },
	Cook = { "Hungry? No? Then you're here for work.", "Smell that? Fish stew. Earn a bowl." },
	Trader = { "Everything has a price, friend. Even favours.", "Ah, a customer! Or a hero. Same thing, really." },
	Cartwright = { "Wheels, axles, wagons. And odd jobs.", "Hand me that peg? Thanks. What do you need?" },
	Herbalist = { "These leaves cure fever. Those ones cause it. Don't mix them up.", "You look pale. Sea air, or something worse?" },
	Smith = { "Speak up, the forge is loud.", "Steel or trouble? I deal in both." },
	Scout = { "I've walked every path on this island. Some twice.", "Tracks by the rocks. Not ours. Interested?" },
	Ferrier = { "Rowed this crossing a thousand times. Never bored.", "Need a ride? No? A job, then." },
	Chandler = { "Candles, wax and lamp oil. Light's precious out here.", "Mind the flame. What brings you in?" },
	Ropemaker = { "A good knot's worth more than a good sword.", "Hold this end. Tight. Good. Now, what do you want?" },
}

----------------------------------------------------------------------------
-- quest generation

local function repTier(points: number): string
	for _, tier in REP_TIERS do
		if points >= tier.points then
			return tier.name
		end
	end
	return "Neutral"
end

local function islandLevel(info: Islands.IslandInfo): number
	local level = math.huge
	for _, id in info.enemies or {} do
		local def = Enemies.List[id]
		if def then
			level = math.min(level, def.level)
		end
	end
	return if level == math.huge then 1 else level
end

local function reward(level: number, weight: number): (number, number)
	return math.floor(Enemies.xp(level) * 4 * weight), math.floor(Enemies.gold(level) * 6 * weight)
end

local function add(q: Quest)
	quests[q.id] = q
	byGiver[q.giver] = byGiver[q.giver] or {}
	table.insert(byGiver[q.giver], q)
end

local function generate(info: Islands.IslandInfo)
	local level = islandLevel(info)
	local key = `{info.name}#1`
	local mob = Enemies.List[(info.enemies or {})[1] or ""]
	local mob2 = Enemies.List[(info.enemies or {})[2] or ""] or mob
	local bossDef = Enemies.List[info.boss or ""]
	local resource = info.resource
	local hidden = info.hidden[1]

	-- The key NPC's story chain.
	local chain: { { kind: string, target: string, count: number, title: string, text: string, weight: number } } = {}
	if mob then
		table.insert(chain, { kind = "kill", target = mob.id, count = 6, title = `Trouble on {info.name}`, text = `{mob.name}s are getting bold. Drive them back.`, weight = 1 })
	end
	table.insert(chain, { kind = "gather", target = resource.id, count = 3, title = `The Island's Gift`, text = `Bring me 3 {resource.name}. You'll find it glowing in the rocks.`, weight = 1.2 })
	if hidden then
		table.insert(chain, { kind = "discover", target = `{info.name}/{hidden}`, count = 1, title = `What the Old Ones Hid`, text = `Find the place they call the {hidden}.`, weight = 1.4 })
	end
	if bossDef then
		table.insert(chain, { kind = "kill", target = bossDef.id, count = 1, title = `The Terror of {info.name}`, text = `{bossDef.name} rules this island. End that.`, weight = 3 })
	end
	local previous: string? = nil
	for i, step in chain do
		local xp, gold = reward(level, step.weight)
		local id = `{info.name}:story{i}`
		add({
			id = id,
			island = info.name,
			faction = info.faction,
			giver = key,
			title = step.title,
			text = step.text,
			kind = step.kind :: any,
			target = step.target,
			count = step.count,
			xp = xp,
			gold = gold,
			rep = 150,
			repeatable = false,
			requires = previous,
			level = level,
		})
		previous = id
	end

	-- Repeatable bounties from everyone else.
	for n = 2, info.npcs or 6 do
		local giver = `{info.name}#{n}`
		local useGather = n % 2 == 0
		local enemy = if n % 3 == 0 then mob2 else mob
		local xp, gold = reward(level, 0.6)
		if useGather or not enemy then
			add({
				id = `{giver}:bounty`, island = info.name, faction = info.faction, giver = giver,
				title = `Supplies: {resource.name}`, text = `We always need {resource.name}. Bring me 2.`,
				kind = "gather", target = resource.id, count = 2, xp = xp, gold = gold, rep = 40,
				repeatable = true, level = level,
			})
		else
			add({
				id = `{giver}:bounty`, island = info.name, faction = info.faction, giver = giver,
				title = `Bounty: {enemy.name}`, text = `Defeat 8 {enemy.name}s and I'll make it worth your while.`,
				kind = "kill", target = enemy.id, count = 8, xp = xp, gold = gold, rep = 40,
				repeatable = true, level = level,
			})
		end
	end
end

----------------------------------------------------------------------------
-- client sync

local function questList(data: DataService.PlayerData): { any }
	local list = {}
	for id, progress in data.quests.active do
		local q = quests[id]
		if q then
			local have = progress
			if q.kind == "gather" then
				have = data.items[q.target] or 0
			elseif q.kind == "discover" then
				have = if data.discovered[q.target] then 1 else 0
			end
			table.insert(list, { id = id, title = q.title, text = q.text, island = q.island, progress = math.min(have, q.count), count = q.count })
		end
	end
	return list
end

function QuestService.sync(player: Player)
	local data = DataService.get(player)
	if data then
		remote:FireClient(player, "Quests", { list = questList(data), title = data.title, titles = data.titles })
	end
end

local function addRep(player: Player, data: DataService.PlayerData, faction: string, amount: number)
	local before = data.reputation[faction] or 0
	local after = before + amount
	data.reputation[faction] = after
	local oldTier, newTier = repTier(before), repTier(after)
	if oldTier ~= newTier then
		AnnounceService.toPlayer(player, { text = `{faction}: {newTier}`, color = Color3.fromRGB(140, 220, 160), seconds = 4 })
		if newTier == "Honored" then
			data.titles[`Friend of the {faction}`] = true
		elseif newTier == "Revered" then
			data.titles[`{faction} Champion`] = true
		end
	end
end

----------------------------------------------------------------------------
-- NPCs

local function spawnNpc(spot: Instance)
	if not spot:IsA("BasePart") then
		return
	end
	local islandName = spot:GetAttribute("Island")
	local index = spot:GetAttribute("Index")
	local info = type(islandName) == "string" and Islands.byName(islandName)
	if not info or type(index) ~= "number" then
		return
	end
	local id = `{info.name}#{index}`
	local isKey = index == 1
	local rng = Random.new(info.seed * 100 + index)
	local job = "Captain" -- key NPCs lead their island
	local name = info.keyNpc
	if not isKey then
		local first = FIRST_NAMES[rng:NextInteger(1, #FIRST_NAMES)]
		job = JOBS[rng:NextInteger(1, #JOBS)]
		name = `{first} the {job}`
	end

	local seed = info.seed * 100 + index
	local model = Players:CreateHumanoidModelFromDescription(NpcStyle.villagerDescription(seed), Enum.HumanoidRigType.R15)
	model.Name = name
	NpcStyle.dress(model, "villager", nil, seed, job)
	local humanoid = model:FindFirstChildOfClass("Humanoid") :: Humanoid
	humanoid.DisplayName = if isKey then `{name}  ★` else name
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	local root = model:FindFirstChild("HumanoidRootPart") :: BasePart
	root.Anchored = true
	-- Stand exactly on the ground whatever the villager's height.
	local groundY = spot.Position.Y - spot.Size.Y / 2
	local hip = if humanoid.HipHeight > 0.5 then humanoid.HipHeight else 2
	local standY = groundY + hip + root.Size.Y / 2
	model:PivotTo(CFrame.new(spot.Position.X, standY, spot.Position.Z) * CFrame.Angles(0, rng:NextNumber(0, math.pi * 2), 0))
	model.Parent = spot.Parent
	NpcStyle.animate(humanoid, true)
	VillagerLife.add(model, seed, { key = isKey, groundY = groundY })

	-- A bobbing golden "!" over the island's key NPC.
	if isKey then
		local head = model:FindFirstChild("Head")
		if head then
			local marker = Instance.new("BillboardGui")
			marker.Name = "QuestMarker" -- clients bob it (AmbientController)
			marker.Size = UDim2.fromOffset(40, 50)
			marker.StudsOffset = Vector3.new(0, 3, 0)
			marker.Parent = head
			local mark = Instance.new("TextLabel")
			mark.BackgroundTransparency = 1
			mark.Size = UDim2.fromScale(1, 1)
			mark.Text = "!"
			mark.TextScaled = true
			mark.Font = Enum.Font.GothamBlack
			mark.TextColor3 = Color3.fromRGB(255, 210, 90)
			mark.Parent = marker
			local stroke = Instance.new("UIStroke")
			stroke.Thickness = 2
			stroke.Parent = mark
		end
	end

	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Talk"
	prompt.ObjectText = name
	prompt.MaxActivationDistance = 10
	prompt.RequiresLineOfSight = false
	prompt.Parent = root
	prompt.Triggered:Connect(function(player)
		VillagerLife.talk(model, player)
		QuestService.talk(player, id)
	end)
	npcInfo[id] = { name = name, island = info.name, faction = info.faction, key = isKey, model = model, job = job }
end

-- What an NPC offers this player right now.
local function offersFor(data: DataService.PlayerData, giver: string): ({ Quest }, { Quest })
	local available, ready = {}, {}
	for _, q in byGiver[giver] or {} do
		local active = data.quests.active[q.id]
		if active ~= nil then
			local have = active
			if q.kind == "gather" then
				have = data.items[q.target] or 0
			elseif q.kind == "discover" then
				have = if data.discovered[q.target] then 1 else 0
			end
			if have >= q.count then
				table.insert(ready, q)
			end
		elseif (q.repeatable or not data.quests.done[q.id]) and (q.requires == nil or data.quests.done[q.requires]) then
			table.insert(available, q)
		end
	end
	return available, ready
end

local function greeting(job: string): string
	local lines = GREETINGS[job]
	return if lines then lines[math.random(1, #lines)] else "Got a moment, sailor?"
end

function QuestService.talk(player: Player, giver: string)
	local data = DataService.get(player)
	local npc = npcInfo[giver]
	if not data or not npc then
		return
	end
	local available, ready = offersFor(data, giver)
	local rep = data.reputation[npc.faction] or 0
	local tier = repTier(rep)
	local line = if npc.key
		then `Welcome to {npc.island}. The {npc.faction} remember those who help us.`
		else greeting(npc.job)
	if #available == 0 and #ready == 0 then
		line = if npc.key then "You've done all I could ask. The sea is wider than this island." else "Nothing today. Come back later."
	end
	local function pack(q: Quest)
		return { id = q.id, title = q.title, text = q.text, xp = q.xp, gold = q.gold, count = q.count }
	end
	local avail, rdy = {}, {}
	for _, q in available do
		table.insert(avail, pack(q))
	end
	for _, q in ready do
		table.insert(rdy, pack(q))
	end
	remote:FireClient(player, "Dialog", {
		npc = giver,
		at = npc.model:GetPivot().Position, -- the client closes the window if you walk away
		name = npc.name,
		faction = npc.faction,
		tier = tier,
		rep = rep,
		line = line,
		available = avail,
		ready = rdy,
		vendor = npc.key and rep >= 300,
		resource = if npc.key then (Islands.byName(npc.island) :: Islands.IslandInfo).resource else nil,
	})
end

----------------------------------------------------------------------------
-- progress

local function complete(player: Player, data: DataService.PlayerData, q: Quest)
	if q.kind == "gather" then
		local have = data.items[q.target] or 0
		if have < q.count then
			return
		end
		data.items[q.target] = have - q.count
	end
	data.quests.active[q.id] = nil
	data.quests.done[q.id] = true
	ProgressionService.addXp(player, q.xp)
	ProgressionService.addGold(player, q.gold)
	addRep(player, data, q.faction, q.rep)
	AnnounceService.toPlayer(player, { text = `Quest complete: {q.title}   +{q.xp} XP  +{q.gold} gold`, color = Color3.fromRGB(255, 220, 110), seconds = 4 })
	questDoneEvent:Fire(player, q)
	QuestService.sync(player)
end

local function onKill(enemyId: string, players: { Player })
	for _, player in players do
		local data = DataService.get(player)
		if data then
			local changed = false
			for id, progress in data.quests.active do
				local q = quests[id]
				if q and q.kind == "kill" and q.target == enemyId and progress < q.count then
					data.quests.active[id] = progress + 1
					changed = true
				end
			end
			if changed then
				QuestService.sync(player)
			end
		end
	end
end

function QuestService.discover(player: Player, key: string, spotName: string)
	local data = DataService.get(player)
	if not data or data.discovered[key] then
		return
	end
	data.discovered[key] = true
	local level = ProgressionService.level(player)
	ProgressionService.addXp(player, Enemies.xp(level) * 2)
	ProgressionService.addGold(player, Enemies.gold(level) * 3)
	AnnounceService.toPlayer(player, { text = `Discovered: {spotName}`, color = Color3.fromRGB(150, 230, 255), seconds = 4 })
	discoveredEvent:Fire(player, key)
	QuestService.sync(player)
end

----------------------------------------------------------------------------

local VENDOR_PRICE = 40 -- gold per unit, times the island's level band

-- Set by TerritoryService: crews holding a tower on the island get a discount.
QuestService.priceModifier = function(_player: Player, _island: string): number
	return 1
end

local handlers: { [string]: (Player, DataService.PlayerData, any) -> () } = {
	Talk = function(player, _data, payload)
		if type(payload) == "table" and type(payload.npc) == "string" then
			QuestService.talk(player, payload.npc)
		end
	end,

	Accept = function(player, data, payload)
		local q = type(payload) == "table" and quests[payload.quest]
		if not q or data.quests.active[q.id] ~= nil then
			return
		end
		if (q.requires and not data.quests.done[q.requires]) or (not q.repeatable and data.quests.done[q.id]) then
			return
		end
		data.quests.active[q.id] = 0
		QuestService.sync(player)
		QuestService.talk(player, q.giver)
	end,

	TurnIn = function(player, data, payload)
		local q = type(payload) == "table" and quests[payload.quest]
		if not q or data.quests.active[q.id] == nil then
			return
		end
		local _, ready = offersFor(data, q.giver)
		for _, r in ready do
			if r.id == q.id then
				complete(player, data, q)
				QuestService.talk(player, q.giver)
				return
			end
		end
	end,

	Buy = function(player, data, payload)
		local npc = type(payload) == "table" and npcInfo[payload.npc]
		local info = npc and Islands.byName(npc.island)
		if not npc or not info or not npc.key or (data.reputation[npc.faction] or 0) < 300 then
			return
		end
		local price = math.floor(VENDOR_PRICE * math.max(1, math.floor(islandLevel(info) / 10)) * QuestService.priceModifier(player, info.name))
		if ProgressionService.addGold(player, -price) then
			data.items[info.resource.id] = (data.items[info.resource.id] or 0) + 1
			AnnounceService.toPlayer(player, { text = `Bought 1 {info.resource.name} for {price} gold.`, seconds = 2 })
			QuestService.sync(player)
		else
			remote:FireClient(player, "Error", { message = `You need {price} gold.` })
		end
	end,

	SetTitle = function(player, data, payload)
		local title = type(payload) == "table" and payload.title
		if title == nil or title == false then
			data.title = nil
		elseif type(title) == "string" and data.titles[title] then
			data.title = title
		end
		player:SetAttribute("Title", data.title)
		QuestService.sync(player)
	end,
}

function QuestService.init()
	remote = Net.get("Quest")
end

function QuestService.start()
	for _, info in Islands.Islands do
		generate(info)
	end
	for _, spot in CollectionService:GetTagged("NpcSpot") do
		task.spawn(spawnNpc, spot)
	end

	for _, spot in CollectionService:GetTagged("HiddenSpot") do
		if spot:IsA("BasePart") then
			local key = `{spot:GetAttribute("Island")}/{spot:GetAttribute("SpotName")}`
			local name = tostring(spot:GetAttribute("SpotName"))
			spot.CanTouch = true
			spot.Touched:Connect(function(hit)
				local player = Players:GetPlayerFromCharacter(hit.Parent)
				if player then
					QuestService.discover(player, key, name)
				end
			end)
		end
	end

	EnemyService.Killed:Connect(onKill)

	remote.OnServerEvent:Connect(function(player, action, payload)
		if type(action) ~= "string" or not allow(player) then
			return
		end
		local handler = handlers[action]
		local data = DataService.get(player)
		if handler and data then
			handler(player, data, payload)
		end
	end)

	DataService.Loaded:Connect(function(player: Player, data: DataService.PlayerData)
		player:SetAttribute("Title", data.title)
		QuestService.sync(player)
	end)
end

return QuestService
