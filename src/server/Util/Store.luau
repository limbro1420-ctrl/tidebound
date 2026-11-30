--!strict
--[[
	Small wrapper over DataStores for shared records (crews, towers, wars, market) with
	safe UpdateAsync writes. If DataStores aren't available (a Studio place without API
	access), it falls back to an in-memory store and warns once, so systems still run in
	play-tests (but nothing persists).
]]

local DataStoreService = game:GetService("DataStoreService")
local MessagingService = game:GetService("MessagingService")

local Store = {}

local memory: { [string]: { [string]: any } } = {}
local ordered: { [string]: { [string]: number } } = {}
local available: boolean? = nil

local function check(): boolean
	if available ~= nil then
		return available
	end
	local ok = pcall(function()
		DataStoreService:GetDataStore("Tidebound_Probe"):GetAsync("probe")
	end)
	available = ok
	if not ok then
		warn("[Store] DataStores unavailable: using in-memory storage (enable Studio API access to persist).")
	end
	return ok
end

local function deepCopy(v: any): any
	if type(v) ~= "table" then
		return v
	end
	local c = {}
	for k, x in v do
		c[k] = deepCopy(x)
	end
	return c
end

function Store.get(storeName: string, key: string): any
	if check() then
		local ok, value = pcall(function()
			return DataStoreService:GetDataStore(storeName):GetAsync(key)
		end)
		if ok then
			return value
		end
		warn(`[Store] get {storeName}/{key} failed:`, value)
		return nil
	end
	local bucket = memory[storeName]
	return bucket and deepCopy(bucket[key])
end

-- fn receives the current value (or nil) and returns the new value, or nil to cancel.
-- Returns the stored value (or nil if cancelled / failed).
function Store.update(storeName: string, key: string, fn: (any) -> any): any
	if check() then
		local result = nil
		local ok, err = pcall(function()
			DataStoreService:GetDataStore(storeName):UpdateAsync(key, function(old)
				local new = fn(old)
				result = new
				return new
			end)
		end)
		if not ok then
			warn(`[Store] update {storeName}/{key} failed:`, err)
			return nil
		end
		return result
	end
	memory[storeName] = memory[storeName] or {}
	local new = fn(deepCopy(memory[storeName][key]))
	if new ~= nil then
		memory[storeName][key] = deepCopy(new)
	end
	return new
end

function Store.remove(storeName: string, key: string)
	if check() then
		pcall(function()
			DataStoreService:GetDataStore(storeName):RemoveAsync(key)
		end)
		return
	end
	if memory[storeName] then
		memory[storeName][key] = nil
	end
end

-- Leaderboards.
function Store.setScore(storeName: string, key: string, value: number)
	if check() then
		pcall(function()
			DataStoreService:GetOrderedDataStore(storeName):SetAsync(key, math.floor(value))
		end)
		return
	end
	ordered[storeName] = ordered[storeName] or {}
	ordered[storeName][key] = math.floor(value)
end

function Store.top(storeName: string, count: number): { { key: string, value: number } }
	local list = {}
	if check() then
		local ok, pages = pcall(function()
			return DataStoreService:GetOrderedDataStore(storeName):GetSortedAsync(false, count)
		end)
		if ok and pages then
			for _, entry in (pages :: DataStorePages):GetCurrentPage() do
				table.insert(list, { key = entry.key, value = entry.value })
			end
		end
		return list
	end
	for key, value in ordered[storeName] or {} do
		table.insert(list, { key = key, value = value })
	end
	table.sort(list, function(a, b)
		return a.value > b.value
	end)
	while #list > count do
		table.remove(list)
	end
	return list
end

-- Cross-server notices (best effort).
function Store.publish(topic: string, data: any)
	task.spawn(function()
		pcall(MessagingService.PublishAsync, MessagingService, topic, data)
	end)
end

function Store.subscribe(topic: string, handler: (any) -> ())
	task.spawn(function()
		pcall(MessagingService.SubscribeAsync, MessagingService, topic, function(message)
			handler(message.Data)
		end)
	end)
end

-- Season number for leaderboards: 10-week seasons (sections 6, 8 and 14).
function Store.season(): number
	return math.floor(os.time() / (70 * 24 * 3600))
end

return Store
