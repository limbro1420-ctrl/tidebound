--!strict
--[[
	Analytics (design doc, sections 11 and 14) through Roblox's AnalyticsService, for the
	Creator Dashboard: the first-hour onboarding funnel, retention day markers and the key
	moments the team balances around (fruit finds, level-ups, matches, raids, purchases).

	Retention targets to check against after soft launch: Day 1 ≥ 35%, Day 7 ≥ 15%,
	Day 30 ≥ 6%; average session ≥ 25 minutes; 30% of daily players in a crew by week 4.
]]

local AnalyticsService = game:GetService("AnalyticsService")
local Players = game:GetService("Players")

local DataService = require(script.Parent.DataService)
local ProgressionService = require(script.Parent.ProgressionService)
local FruitSpawnService = require(script.Parent.FruitSpawnService)
local EnemyService = require(script.Parent.EnemyService)
local QuestService = require(script.Parent.QuestService)

local TelemetryService = {}

local FUNNEL = {
	"Joined",
	"Rolled destiny",
	"First fight won",
	"First ship",
	"First sail",
	"First fruit",
	"First boss",
	"First ship part",
	"Joined the Rare hunt",
	"Finished first hour",
}

local sessionStart: { [Player]: number } = {}

local function event(player: Player, name: string, value: number?, fields: { [string]: any }?)
	pcall(function()
		AnalyticsService:LogCustomEvent(player, name, value or 1, fields or {})
	end)
end

function TelemetryService.event(player: Player, name: string, value: number?)
	event(player, name, value)
end

local function funnelStep(player: Player, step: number)
	pcall(function()
		AnalyticsService:LogOnboardingFunnelStepEvent(player, step, FUNNEL[step] or `Step {step}`)
	end)
end

function TelemetryService.init() end

function TelemetryService.start()
	DataService.Loaded:Connect(function(player: Player, data: DataService.PlayerData)
		sessionStart[player] = os.clock()
		local any = data :: any
		any.firstLogin = any.firstLogin or os.time()
		local days = math.floor((os.time() - any.firstLogin) / 86400)
		for _, mark in { 1, 7, 30 } do
			if days == mark then
				event(player, `Returned day {mark}`)
			end
		end
		if data.tutorial == 1 then
			funnelStep(player, 1)
		end
		event(player, "In crew", if data.crewId then 1 else 0)
	end)
	Players.PlayerRemoving:Connect(function(player)
		local start = sessionStart[player]
		sessionStart[player] = nil
		if start then
			event(player, "Session minutes", math.floor((os.clock() - start) / 60))
		end
	end)

	-- The tutorial reports its own steps (TutorialService.Step).
	local tutorial = require(script.Parent.TutorialService) :: any
	if tutorial.Step then
		tutorial.Step:Connect(function(player: Player, step: number)
			funnelStep(player, step + 1)
		end)
	end

	ProgressionService.LevelUp:Connect(function(player: Player, level: number)
		if level % 10 == 0 then
			event(player, "Level reached", level)
		end
	end)
	FruitSpawnService.Claimed:Connect(function(player: Player, fruitId: string, rarity: string)
		event(player, "Fruit claimed", 1, { [Enum.AnalyticsCustomFieldKeys.CustomField01.Name] = rarity, [Enum.AnalyticsCustomFieldKeys.CustomField02.Name] = fruitId })
	end)
	EnemyService.Killed:Connect(function(enemyId: string, players: { Player })
		if string.sub(enemyId, 1, 3) == "wb_" then
			for _, p in players do
				event(p, "World boss defeated")
			end
		end
	end)
	QuestService.QuestDone:Connect(function(player: Player)
		event(player, "Quest done")
	end)
end

return TelemetryService
