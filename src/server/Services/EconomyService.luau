--!strict
--[[
	Economy watch (design doc, section 10). Every gold change is counted as made (a source) or
	removed (a sink), logged to Roblox's economy analytics, and rolled up per day in the
	"EconomyStats_v1" store: the live dashboard's data. If the gold in circulation grows more
	than 5% in a week, the day's record is flagged so the team adjusts drop rates and fees.
]]

local AnalyticsService = game:GetService("AnalyticsService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local EconomyConfig = require(ReplicatedStorage:WaitForChild("Shared").Config.EconomyConfig)

local Store = require(script.Parent.Parent.Util.Store)
local ProgressionService = require(script.Parent.ProgressionService)

local EconomyService = {}

local minted, burned = 0, 0

local function day(offset: number?): string
	return os.date("!%Y%m%d", os.time() - (offset or 0) * 86400) :: string
end

local function flush()
	if minted == 0 and burned == 0 then
		return
	end
	local m, b = minted, burned
	minted, burned = 0, 0
	local record = Store.update("EconomyStats_v1", day(), function(old)
		local t = if type(old) == "table" then old else { minted = 0, burned = 0 }
		t.minted += m
		t.burned += b
		return t
	end)
	-- Running total of gold in circulation, and the weekly growth check.
	local total = Store.update("EconomyStats_v1", "total", function(old)
		return (if type(old) == "number" then old else 0) + m - b
	end)
	local weekAgo = Store.get("EconomyStats_v1", `total_{day(7)}`)
	Store.update("EconomyStats_v1", `total_{day()}`, function()
		return total
	end)
	if type(total) == "number" and type(weekAgo) == "number" and weekAgo > 0 then
		local growth = (total - weekAgo) / weekAgo
		if growth > EconomyConfig.WeeklyGrowthAlert and record then
			Store.update("EconomyStats_v1", day(), function(old)
				if type(old) == "table" then
					old.alert = `Gold grew {math.floor(growth * 100)}% this week`
				end
				return old
			end)
			warn(`[EconomyService] Gold in circulation grew {math.floor(growth * 100)}% in a week: review drops and fees.`)
		end
	end
end

function EconomyService.init() end

function EconomyService.start()
	ProgressionService.GoldChanged:Connect(function(player: Player, delta: number, balance: number)
		if delta > 0 then
			minted += delta
		else
			burned -= delta
		end
		pcall(function()
			AnalyticsService:LogEconomyEvent(
				player,
				if delta > 0 then Enum.AnalyticsEconomyFlowType.Source else Enum.AnalyticsEconomyFlowType.Sink,
				"Gold",
				math.abs(delta),
				balance,
				Enum.AnalyticsEconomyTransactionType.Gameplay.Name
			)
		end)
	end)
	task.spawn(function()
		while true do
			task.wait(300)
			flush()
		end
	end)
	game:BindToClose(flush)
end

return EconomyService
