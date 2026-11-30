--!strict
-- Client bootstrap: one script, ModuleScript controllers (design doc, section 11).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net = require(ReplicatedStorage:WaitForChild("Shared").Net)
local Ui = require(script.Ui)

local Controllers = script.Controllers
for _, name in {
	"OceanController",
	"WeatherController",
	"UpdraftController",
	"DestinyController",
	"FruitController",
	"ShipController",
	"ShipwrightController",
	"CombatController",
	"QuestController",
	"CrewController",
	"PvPController",
	"EconomyController",
	"EndgameController",
	"PhotoController",
	"ToolsController",
} do
	local controller = require(Controllers:WaitForChild(name) :: ModuleScript) :: any
	controller.start()
end

Net.get("Announce").OnClientEvent:Connect(function(banner)
	if type(banner) == "table" and type(banner.text) == "string" then
		Ui.banner(banner.text, banner.color, banner.seconds)
	end
end)
