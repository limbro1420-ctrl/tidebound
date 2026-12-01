--!strict
--[[
	Player data (design doc, section 11): session-locked profiles via ProfileStore.

	Drop ProfileStore.luau (github.com/MadStudioRoblox/ProfileStore) into src/server/Vendor/.
	Without it, data is kept in memory only and a warning is printed. That's fine for
	Studio play-tests, never for a live server.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TableUtil = require(ReplicatedStorage:WaitForChild("Shared").Util.TableUtil)
local ShipParts = require(ReplicatedStorage:WaitForChild("Shared").Config.ShipParts)

export type StoredFruit = { id: string, rarity: string, boundUntil: number?, foundAt: number }
export type Mastery = { level: number, xp: number, nodes: { [string]: number }, awakened: boolean }
export type SkillLevel = { level: number, xp: number }
export type PlayerData = {
	schema: number,
	destiny: any, -- DestinyRoller.Destiny or nil before the first roll
	destinyPity: { sinceLegendary: number, sinceMythical: number },
	destinyPresets: { [string]: any }, -- keyed "1".."3": DataStores dislike sparse arrays
	fateShards: number,
	fruit: { eaten: string?, stored: { StoredFruit } },
	storageSlots: number,
	gamePasses: { [string]: boolean },
	compassRange: number,
	relicShards: number,
	level: number,
	xp: number,
	gold: number,
	mastery: { [string]: Mastery }, -- per fruit, kept when switching (section 7)
	discipline: string,
	disciplines: { [string]: SkillLevel },
	items: { [string]: number }, -- resources, materials and parts by id
	quests: { active: { [string]: number }, done: { [string]: boolean } }, -- active: id -> progress
	reputation: { [string]: number }, -- local faction -> points
	discovered: { [string]: boolean }, -- hidden spots, by "Island/Spot"
	titles: { [string]: boolean },
	title: string?, -- the one shown
	tutorial: number, -- first-hour step; 0 = finished
	visitedSeas: { [string]: boolean },
	ships: {
		slots: { [string]: ShipParts.ShipBuild }, -- "1".."5"
		active: string,
		cargo: { [string]: number },
		sunkUntil: number,
		builtFirstPart: boolean,
	},
	crewId: string?,
	tithe: number, -- percent of gold earned that goes to the crew treasury
	roles: { [string]: number }, -- Battle Stations actions
	cosmetics: { [string]: boolean },
	pvp: {
		bounty: number,
		commendation: number,
		flagOn: boolean,
		ratings: { [string]: { r: number, rd: number, vol: number, games: number } },
		peak: { [string]: number },
		lastRanked: number,
		season: number,
		marks: number,
		queueBanUntil: number,
		wins: number,
		losses: number,
	},
	doubloons: number,
	purchases: { string }, -- processed receipt ids (last 50)
	equipped: { [string]: string }, -- cosmetic slot -> cosmetic id
	professions: { chosen: { string }, levels: { [string]: { level: number, xp: number } }, respecAt: number },
	tidePass: { season: number, xp: number, premium: boolean, claimed: { [string]: boolean } },
	meal: { id: string, untilTime: number }?,
	marketIds: { string }, -- this player's open Bazaar listings, orders and auctions
	renown: { season: number, level: number, xp: number },
	gear: { [string]: string }, -- slot -> gear item id
	codex: { fruits: { [string]: boolean }, bosses: { [string]: boolean }, lore: { [string]: boolean }, fish: { [string]: boolean }, titlesGiven: { [string]: boolean } },
	raidLockouts: { [string]: string }, -- raid id -> week id
	depths: { day: string, attempts: number, best: number },
	dailies: { day: string, list: { any } },
	calendar: { day: number, lastClaim: string },
	logbook: { studs: number, sunk: number, storms: number, claimed: { [string]: boolean } },
	mentor: { mentorId: number?, tokens: number, menteesDone: number },
	lastLogin: number,
	comebackUntil: number,
	legacyStars: number,
	votes: { [string]: string },
}

local SCHEMA = 2
local AUTOSAVE_SECONDS = 75

local TEMPLATE: PlayerData = {
	schema = SCHEMA,
	destiny = nil,
	destinyPity = { sinceLegendary = 0, sinceMythical = 0 },
	destinyPresets = {},
	fateShards = 0,
	fruit = { eaten = nil, stored = {} },
	storageSlots = 3,
	compassRange = 300,
	relicShards = 0,
	level = 1,
	xp = 0,
	gold = 0,
	mastery = {},
	discipline = "blade",
	disciplines = {
		blade = { level = 1, xp = 0 },
		gun = { level = 1, xp = 0 },
		fist = { level = 1, xp = 0 },
		harpoon = { level = 1, xp = 0 },
		triple_blade = { level = 1, xp = 0 },
	},
	gamePasses = {}, -- passes whose one-time bonus was applied (and a cache of ownership)
	items = {},
	quests = { active = {}, done = {} },
	reputation = {},
	discovered = {},
	titles = {},
	title = nil,
	tutorial = 1,
	visitedSeas = {},
	ships = {
		slots = { ["1"] = ShipParts.defaultBuild() },
		active = "1",
		cargo = {},
		sunkUntil = 0,
		builtFirstPart = false,
	},
	crewId = nil,
	tithe = 0,
	roles = {},
	cosmetics = {},
	pvp = {
		bounty = 0,
		commendation = 0,
		flagOn = false,
		ratings = {},
		peak = {},
		lastRanked = 0,
		season = 0,
		marks = 0,
		queueBanUntil = 0,
		wins = 0,
		losses = 0,
	},
	doubloons = 0,
	purchases = {},
	equipped = {},
	professions = { chosen = {}, levels = {}, respecAt = 0 },
	tidePass = { season = 0, xp = 0, premium = false, claimed = {} },
	meal = nil,
	marketIds = {},
	renown = { season = 0, level = 0, xp = 0 },
	gear = {},
	codex = { fruits = {}, bosses = {}, lore = {}, fish = {}, titlesGiven = {} },
	raidLockouts = {},
	depths = { day = "", attempts = 0, best = 0 },
	dailies = { day = "", list = {} },
	calendar = { day = 0, lastClaim = "" },
	logbook = { studs = 0, sunk = 0, storms = 0, claimed = {} },
	mentor = { mentorId = nil, tokens = 0, menteesDone = 0 },
	lastLogin = 0,
	comebackUntil = 0,
	legacyStars = 0,
	votes = {},
}

local DataService = {}

local profiles: { [Player]: any } = {}
local loadedEvent = Instance.new("BindableEvent")
DataService.Loaded = loadedEvent.Event -- (player, data)

local store: any = nil

local function loadProfileStore()
	local vendor = script.Parent.Parent:FindFirstChild("Vendor")
	local module = vendor and vendor:FindFirstChild("ProfileStore")
	if module and module:IsA("ModuleScript") then
		local ProfileStore = require(module) :: any
		store = ProfileStore.New("PlayerData_v1", TEMPLATE)
	else
		warn("[DataService] ProfileStore not found in Server/Vendor: player data will NOT be saved.")
	end
end

local function memoryProfile(): any
	return {
		Data = TableUtil.deepCopy(TEMPLATE),
		Save = function() end,
		EndSession = function() end,
	}
end

local function migrate(data: PlayerData)
	-- Bump SCHEMA and add steps here when the data shape changes.
	-- New Sea Disciplines and fields added after a save was made get their defaults.
	data.disciplines = data.disciplines or {}
	for name, default in TEMPLATE.disciplines do
		if not data.disciplines[name] then
			data.disciplines[name] = table.clone(default)
		end
	end
	if not data.disciplines[data.discipline] then
		data.discipline = "blade"
	end
	data.gamePasses = data.gamePasses or {}
	data.schema = SCHEMA
end

local function onPlayerAdded(player: Player)
	local profile: any
	if store then
		profile = store:StartSessionAsync(`Player_{player.UserId}`, {
			Cancel = function()
				return player.Parent ~= Players
			end,
		})
		if not profile then
			player:Kick("Your save couldn't be loaded. Please rejoin.")
			return
		end
		profile:AddUserId(player.UserId)
		profile:Reconcile()
		profile.OnSessionEnd:Connect(function()
			profiles[player] = nil
			player:Kick("Your save was opened on another server. Please rejoin.")
		end)
	else
		profile = memoryProfile()
	end

	if player.Parent ~= Players then
		profile:EndSession()
		return
	end
	migrate(profile.Data)
	profiles[player] = profile
	loadedEvent:Fire(player, profile.Data)
end

function DataService.get(player: Player): PlayerData?
	local profile = profiles[player]
	return if profile then profile.Data else nil
end

-- Yields until the player's data is loaded, or returns nil if they leave first.
function DataService.waitFor(player: Player): PlayerData?
	while player.Parent == Players do
		local data = DataService.get(player)
		if data then
			return data
		end
		task.wait(0.1)
	end
	return nil
end

-- Forces a save now (after purchases).
function DataService.save(player: Player)
	local profile = profiles[player]
	if profile and typeof(profile.Save) == "function" then
		pcall(profile.Save, profile)
	end
end

function DataService.init()
	loadProfileStore()
end

function DataService.start()
	Players.PlayerAdded:Connect(onPlayerAdded)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end
	Players.PlayerRemoving:Connect(function(player)
		local profile = profiles[player]
		profiles[player] = nil
		if profile then
			profile:EndSession()
		end
	end)

	-- ProfileStore's own auto-save is slower than the doc's 60–90 s target.
	task.spawn(function()
		while true do
			task.wait(AUTOSAVE_SECONDS)
			for _, profile in profiles do
				if typeof(profile.Save) == "function" then
					task.spawn(profile.Save, profile)
				end
			end
		end
	end)

	if RunService:IsStudio() and not store then
		print("[DataService] Using in-memory data for this Studio session.")
	end
end

return DataService
