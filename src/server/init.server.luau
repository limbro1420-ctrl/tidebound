--!strict
-- Server bootstrap: one script, ModuleScript services (design doc, section 11).
-- Every service gets init() (set up, no yielding on other services) and then start().

local Services = script.Services

-- Islands are normally saved in the place. Build them if this place has none (fresh test place).
local Places = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared").Config.Places)
local role = Places.role()
if not workspace:FindFirstChild("Islands") and Places.SeaLevels[role] ~= nil then
	require(script.Dev.BuildIslands)()
end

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
require(script.Util.FeatureFlags).start()

local loaded = {}
for _, name in order do
	local service = require(Services:FindFirstChild(name) :: ModuleScript) :: any
	service.init()
	table.insert(loaded, service)
end
for _, service in loaded do
	service.start()
end

print("[Tidebound] server started")
