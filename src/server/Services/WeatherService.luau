--!strict
--[[
	Day and night, weather and eclipses (design doc, sections 4.2, 9 and 12).

	* A full day lasts 20 minutes (Lighting.ClockTime replicates to clients).
	* Weather changes every 6–12 minutes: Clear, Rain, Fog or Storm. workspace.Weather and
	  workspace.WaveScale tell every system (fruit odds, waves, client visuals).
	* Eclipses come from the clock, so every server agrees: one hour each week.
	  During an eclipse, Hollowmoon rises out of the sea and Mythical fruit can spawn anywhere.
	  Set workspace.ForceEclipse = true in Studio to test.
]]

local Lighting = game:GetService("Lighting")
local ServerStorage = game:GetService("ServerStorage")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local AnnounceService = require(script.Parent.AnnounceService)

local changedEvent = Instance.new("BindableEvent")

local DAY_SECONDS = 20 * 60
local WEATHER = {
	{ name = "Clear", weight = 50, waves = 1 },
	{ name = "Rain", weight = 25, waves = 1.3 },
	{ name = "Fog", weight = 15, waves = 0.8 },
	{ name = "Storm", weight = 10, waves = 2.2 },
}
local ECLIPSE_WAVES = 1.5
local WEEK_HOURS = 168
local ECLIPSE_HOUR = 100 -- which hour of the week (UTC) is the eclipse

local WeatherService = {}
WeatherService.IslandToggled = changedEvent.Event -- (island: Model, visible: boolean)

local rng = Random.new()
local current = "Clear"
local hidden: Folder

local function isEclipseTime(): boolean
	if workspace:GetAttribute("ForceEclipse") == true then
		return true
	end
	return math.floor(os.time() / 3600) % WEEK_HOURS == ECLIPSE_HOUR
end

local function setHollowmoon(visible: boolean)
	local islands = workspace:FindFirstChild("Islands")
	if not islands then
		return
	end
	-- Move eclipse-only islands between the world and storage.
	for _, island in islands:GetChildren() do
		if island:GetAttribute("EclipseOnly") == true and not visible then
			island.Parent = hidden
			changedEvent:Fire(island, false)
		end
	end
	if visible then
		for _, island in hidden:GetChildren() do
			island.Parent = islands
			changedEvent:Fire(island, true)
		end
	end
end

local function apply(name: string, waves: number)
	current = name
	workspace:SetAttribute("Weather", name)
	workspace:SetAttribute("WaveScale", waves)
end

local function pickWeather()
	local total = 0
	for _, w in WEATHER do
		total += w.weight
	end
	local roll = rng:NextNumber() * total
	for _, w in WEATHER do
		roll -= w.weight
		if roll <= 0 then
			apply(w.name, w.waves)
			return
		end
	end
end

function WeatherService.current(): string
	return current
end

function WeatherService.set(name: string)
	for _, w in WEATHER do
		if w.name == name then
			apply(w.name, w.waves)
		end
	end
end

function WeatherService.init()
	hidden = Instance.new("Folder")
	hidden.Name = "HiddenIslands"
	hidden.Parent = ServerStorage
end

function WeatherService.start()
	Lighting.ClockTime = 9
	pickWeather()
	setHollowmoon(false)

	RunService.Heartbeat:Connect(function(dt)
		Lighting.ClockTime = (Lighting.ClockTime + dt * 24 / DAY_SECONDS) % 24
	end)

	task.spawn(function()
		local nextChange = os.clock() + rng:NextNumber(360, 720)
		local wasEclipse = false
		while true do
			task.wait(5)
			local eclipse = isEclipseTime()
			if eclipse and not wasEclipse then
				apply("Eclipse", ECLIPSE_WAVES)
				setHollowmoon(true)
				AnnounceService.crossServer({ text = "The sky darkens. An eclipse has begun: Hollowmoon rises.", color = Color3.fromRGB(190, 160, 255), seconds = 8 })
			elseif not eclipse and wasEclipse then
				setHollowmoon(false)
				pickWeather()
				nextChange = os.clock() + rng:NextNumber(360, 720)
			elseif not eclipse and os.clock() >= nextChange then
				pickWeather()
				nextChange = os.clock() + rng:NextNumber(360, 720)
			end
			wasEclipse = eclipse
		end
	end)
end

return WeatherService
