--!strict
--[[
	Feature flags (design doc, section 11): stored in a config DataStore so events and balance
	changes go out without a new publish. Every server reads them at start, re-reads every two
	minutes, and right away when an admin changes one (cross-server notice).
]]

local Store = require(script.Parent.Store)

local STORE = "Config_v1"
local KEY = "flags"
local TOPIC = "Tidebound_Flags"

local DEFAULTS: { [string]: any } = {
	xpMultiplier = 1, -- event weekends
	goldMultiplier = 1,
	fruitCycleScale = 1, -- < 1 spawns fruit more often
	oceanEvents = true,
	worldBosses = true,
	crucible = true,
	market = true,
	trading = true,
	closedTest = false, -- the Tide Gate only lets testGroup members in
	testGroup = 0,
	banner = "", -- a message shown to everyone on join
}

local FeatureFlags = {}

local flags: { [string]: any } = table.clone(DEFAULTS)
local changed = Instance.new("BindableEvent")
FeatureFlags.Changed = changed.Event

local function load()
	local stored = Store.get(STORE, KEY)
	local fresh = table.clone(DEFAULTS)
	if type(stored) == "table" then
		for k, v in stored do
			fresh[k] = v
		end
	end
	flags = fresh
	changed:Fire()
end

function FeatureFlags.get(name: string): any
	local v = flags[name]
	if v == nil then
		return DEFAULTS[name]
	end
	return v
end

function FeatureFlags.all(): { [string]: any }
	return table.clone(flags)
end

function FeatureFlags.set(name: string, value: any)
	if DEFAULTS[name] == nil or typeof(value) ~= typeof(DEFAULTS[name]) then
		return
	end
	Store.update(STORE, KEY, function(old)
		local t = if type(old) == "table" then old else {}
		t[name] = value
		return t
	end)
	flags[name] = value
	changed:Fire()
	Store.publish(TOPIC, { name = name })
end

function FeatureFlags.start()
	load()
	Store.subscribe(TOPIC, function()
		load()
	end)
	task.spawn(function()
		while true do
			task.wait(120)
			load()
		end
	end)
end

return FeatureFlags
