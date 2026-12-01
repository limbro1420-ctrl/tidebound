--!strict
-- Server bootstrap: one script, ModuleScript services (design doc, section 11).
-- Every service gets init() (set up, no yielding on other services) and then start().
--
-- Each step is protected: if one service fails, the rest still start, and the error is
-- written to ReplicatedStorage.StartupErrors so the client can show it on screen.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Services = script.Services

local errors: { string } = {}
local errorValue = Instance.new("StringValue")
errorValue.Name = "StartupErrors"
errorValue.Parent = ReplicatedStorage

local function report(step: string, err: any)
	local message = `[{step}] {tostring(err)}`
	table.insert(errors, message)
	warn("[Tidebound] " .. message)
	errorValue.Value = table.concat(errors, "\n")
end

local function try(step: string, fn: () -> ())
	local ok, err = xpcall(fn, function(e)
		return tostring(e) .. "\n" .. debug.traceback(nil, 2)
	end)
	if not ok then
		report(step, err)
	end
end

-- The Baseplate template's floor and spawn pad sit in the middle of the ocean: remove them.
try("CleanTemplate", function()
	for _, name in { "Baseplate", "SpawnLocation" } do
		local item = workspace:FindFirstChild(name)
		if item and item:IsA("BasePart") and item.Parent == workspace then
			item:Destroy()
		end
	end
end)

-- Islands are normally saved in the place. Build them if this place has none (fresh test place).
try("BuildIslands", function()
	local Places = require(ReplicatedStorage:WaitForChild("Shared").Config.Places)
	local role = Places.role()
	if not workspace:FindFirstChild("Islands") and Places.SeaLevels[role] ~= nil then
		require(script.Dev.BuildIslands)()
	end
end)

local order = {
	"DataService",
	"AnnounceService",
	"WeatherService",
	"FxService",
	"ProgressionService",
	"CombatService",
	"EnemyService",
	"DestinyService",
	"FruitSpawnService",
	"ShipService",
	"CannonService",
	"ShipwrightService",
	"OverboardService",
	"RespawnService",
	"QuestService",
	"GatherService",
	"VagrantService",
	"TutorialService",
	"TravelService",
	"CrewService",
	"TerritoryService",
	"WarService",
	"SiegeService",
	"PvPService",
	"MatchService",
	"CrucibleService",
	"EconomyService",
	"TradeService",
	"MarketService",
	"ProfessionService",
	"MonetizationService",
	"EndgameService",
	"WorldEventsService",
	"InstanceService",
	"RetentionService",
	"SecurityService",
	"TelemetryService",
	"AdminService",
	"TideGateService",
}

-- Feature flags load first: services read them.
try("FeatureFlags", function()
	require(script.Util.FeatureFlags).start()
end)

local loaded: { { name: string, service: any } } = {}
for _, name in order do
	try(`{name}.init`, function()
		local module = Services:FindFirstChild(name)
		assert(module and module:IsA("ModuleScript"), `missing service module {name}`)
		local service = require(module) :: any
		service.init()
		table.insert(loaded, { name = name, service = service })
	end)
end
for _, entry in loaded do
	-- start() may run long setup; give each its own thread so one can't block the rest.
	task.spawn(function()
		try(`{entry.name}.start`, function()
			entry.service.start()
		end)
	end)
end

print(`[Tidebound] server started ({#loaded}/{#order} services, {#errors} errors)`)

-- In Studio, check the game's data on every Play. Failures show in the on-screen error box.
if game:GetService("RunService"):IsStudio() then
	task.spawn(function()
		try("SelfTest", function()
			for _, failure in require(script.Dev.SelfTest)() do
				report("SelfTest", failure)
			end
		end)
	end)
end
