--!strict
-- Server bootstrap: one script, ModuleScript services (design doc, section 11).
-- Every service gets init() (set up, no yielding on other services) and then start().

local Services = script.Services

-- Islands are normally saved in the place. Build them if this place has none (fresh test place).
if not workspace:FindFirstChild("Islands") then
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
}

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
