--!strict
-- Levels, XP and gold. Level-ups grant Fate Shards (section 10) and raise max health.
-- Leaderstats show level and gold on the player list.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Progression = require(Shared.Config.Progression)

local DataService = require(script.Parent.DataService)
local AnnounceService = require(script.Parent.AnnounceService)

local ProgressionService = {}

local levelUpEvent = Instance.new("BindableEvent")
ProgressionService.LevelUp = levelUpEvent.Event -- (player, newLevel)

-- Other services read these to stay in sync with the player's level.
local function publish(player: Player, data: DataService.PlayerData)
	player:SetAttribute("Level", data.level)
	player:SetAttribute("Xp", data.xp)
	player:SetAttribute("XpToNext", Progression.xpToNext(data.level))
	player:SetAttribute("Gold", data.gold)
	local stats = player:FindFirstChild("leaderstats")
	if stats then
		(stats:FindFirstChild("Level") :: IntValue).Value = data.level;
		(stats:FindFirstChild("Gold") :: IntValue).Value = data.gold
	end
end

-- Other systems add XP bonuses (crew perks, Shared Wake, Comeback Tide...).
local xpProviders: { (Player) -> number } = {}
function ProgressionService.addXpProvider(provider: (Player) -> number)
	table.insert(xpProviders, provider)
end

-- Gold hooks see every gold gain and return how much the player keeps (crew tithe).
local goldHooks: { (Player, number) -> number } = {}
function ProgressionService.addGoldHook(hook: (Player, number) -> number)
	table.insert(goldHooks, hook)
end

-- Multipliers on gold a player earns (not on transfers or refunds). Return 1 for no change.
local goldMultipliers: { (Player) -> number } = {}
function ProgressionService.addGoldMultiplier(multiplier: (Player) -> number)
	table.insert(goldMultipliers, multiplier)
end

local overflowEvent = Instance.new("BindableEvent")
ProgressionService.XpAtCap = overflowEvent.Event -- (player, amount): XP earned at the level cap (Renown)

function ProgressionService.addXp(player: Player, amount: number)
	local data = DataService.get(player)
	if not data or amount <= 0 then
		return
	end
	if data.level >= Progression.MaxLevel then
		overflowEvent:Fire(player, amount)
		return
	end
	local bonus = 0
	for _, provider in xpProviders do
		local ok, value = pcall(provider, player)
		if ok and type(value) == "number" then
			bonus += value
		end
	end
	data.xp += math.floor(amount * (1 + bonus))
	local gained = 0
	while data.level < Progression.MaxLevel and data.xp >= Progression.xpToNext(data.level) do
		data.xp -= Progression.xpToNext(data.level)
		data.level += 1
		gained += 1
		if data.level % Progression.FateShardEvery == 0 then
			data.fateShards += 1
		end
		levelUpEvent:Fire(player, data.level)
	end
	if data.level >= Progression.MaxLevel then
		data.xp = 0
	end
	if gained > 0 then
		AnnounceService.toPlayer(player, {
			text = `Level {data.level}!`,
			color = Color3.fromRGB(255, 220, 110),
			seconds = 3,
		})
	end
	publish(player, data)
end

local goldChanged = Instance.new("BindableEvent")
ProgressionService.GoldChanged = goldChanged.Event -- (player, delta, balance)

-- raw = true skips the gold hooks (refunds and escrow returns aren't new earnings).
-- raw: refunds and admin grants; no hooks at all.
-- transfer: gold that moved from another player (market sales, PvP loot). Crew tithe still
-- applies, but earn multipliers (2x Gold) don't, so players can't multiply gold between them.
function ProgressionService.addGold(player: Player, amount: number, raw: boolean?, transfer: boolean?): boolean
	local data = DataService.get(player)
	if not data then
		return false
	end
	if amount < 0 and data.gold < -amount then
		return false
	end
	if amount > 0 and not raw then
		if not transfer then
			for _, multiplier in goldMultipliers do
				local ok, factor = pcall(multiplier, player)
				if ok and type(factor) == "number" and factor > 0 then
					amount *= factor
				end
			end
		end
		for _, hook in goldHooks do
			local ok, kept = pcall(hook, player, amount)
			if ok and type(kept) == "number" then
				amount = kept
			end
		end
	end
	data.gold += math.floor(amount)
	publish(player, data)
	if amount ~= 0 then
		goldChanged:Fire(player, math.floor(amount), data.gold)
	end
	return true
end

function ProgressionService.level(player: Player): number
	local data = DataService.get(player)
	return if data then data.level else 1
end

function ProgressionService.init() end

function ProgressionService.start()
	DataService.Loaded:Connect(function(player: Player, data: DataService.PlayerData)
		local stats = Instance.new("Folder")
		stats.Name = "leaderstats"
		local level = Instance.new("IntValue")
		level.Name = "Level"
		level.Parent = stats
		local gold = Instance.new("IntValue")
		gold.Name = "Gold"
		gold.Parent = stats
		stats.Parent = player
		publish(player, data)
	end)
end

return ProgressionService
