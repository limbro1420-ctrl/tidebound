--!strict
--[[
	Territory control (design doc, section 6). The 18 fixed islands hold 32 Beacon Towers
	(Verdant Reach has none: starter islands can't be claimed). A crew claims a tower by
	holding its capture zone for 60 seconds with no rival crew inside; rivals inside pause it.
	Each crew can hold up to 4 towers.

	A claimed tower:
	  * pays its crew's treasury every hour (written once across all servers via UpdateAsync)
	  * takes a 3% tax on market sales on that island (MarketService asks taxFor)
	  * flies the crew's banner colours, and gives members 10% off local vendors

	Ownership lives in the "Towers_v1" store and is shared between servers by notices.
	The Crew Ladder's top three crews also get statues in Port Saltmere (season rankings).
]]

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CrewConfig = require(Shared.Config.CrewConfig)

local Store = require(script.Parent.Parent.Util.Store)
local Islands = require(script.Parent.Parent.World.Islands)
local CrewService = require(script.Parent.CrewService)
local AnnounceService = require(script.Parent.AnnounceService)
local QuestService = require(script.Parent.QuestService)

local STORE = "Towers_v1"
local TOPIC = "Tidebound_Tower"

type TowerRecord = { crewId: string?, crewName: string?, tag: string?, colorA: number?, colorB: number?, since: number, lastPaid: number }

local TerritoryService = {}

local owners: { [string]: TowerRecord } = {}
local towers: { [string]: Model } = {}
local capture: { [string]: { crewId: string?, progress: number } } = {}

----------------------------------------------------------------------------

local function paint(towerId: string)
	local model = towers[towerId]
	local record = owners[towerId]
	if not model then
		return
	end
	local flag = model:FindFirstChild("Flag") :: BasePart?
	local beacon = model:FindFirstChild("Beacon") :: BasePart?
	local a = record and record.colorA and CrewConfig.BannerColors[record.colorA] or Color3.fromRGB(200, 200, 200)
	local b = record and record.colorB and CrewConfig.BannerColors[record.colorB] or Color3.fromRGB(240, 240, 240)
	if flag then
		flag.Color = a
	end
	if beacon then
		beacon.Color = b
	end
	model:SetAttribute("Owner", if record and record.crewName then `[{record.tag}] {record.crewName}` else nil)
	model:SetAttribute("OwnerId", if record then record.crewId else nil)
end

local function load(towerId: string)
	local record = Store.get(STORE, towerId)
	owners[towerId] = if type(record) == "table" then record else nil
	paint(towerId)
end

function TerritoryService.ownerOf(towerId: string): string?
	local record = owners[towerId]
	return record and record.crewId
end

local function crewOwnsOnIsland(crewId: string?, island: string): boolean
	if not crewId then
		return false
	end
	for towerId, record in owners do
		if record.crewId == crewId and string.sub(towerId, 1, #island + 1) == island .. ":" then
			return true
		end
	end
	return false
end

-- Vendor discount on an island where the player's crew holds a tower.
function TerritoryService.discountFor(player: Player, island: string): number
	local crewId = player:GetAttribute("CrewId")
	return if type(crewId) == "string" and crewOwnsOnIsland(crewId, island) then CrewConfig.TowerDiscount else 0
end

-- Market tax for an island's towers: returns the crew that collects it and the share.
function TerritoryService.taxFor(island: string): (string?, number)
	for towerId, record in owners do
		if record.crewId and string.sub(towerId, 1, #island + 1) == island .. ":" then
			return record.crewId, CrewConfig.TowerTax
		end
	end
	return nil, 0
end

-- Hands a tower to a crew (capture or war). Enforces the 4-tower limit.
function TerritoryService.claim(towerId: string, crewId: string): boolean
	local crew = CrewService.get(crewId)
	if not crew then
		return false
	end
	if #crew.towers >= CrewConfig.MaxTowers and not table.find(crew.towers, towerId) then
		return false
	end
	local previous = owners[towerId] and owners[towerId].crewId
	local record = Store.update(STORE, towerId, function(_old)
		return {
			crewId = crewId,
			crewName = crew.name,
			tag = crew.tag,
			colorA = crew.banner.colorA,
			colorB = crew.banner.colorB,
			since = os.time(),
			lastPaid = os.time(),
		}
	end)
	if not record then
		return false
	end
	owners[towerId] = record
	paint(towerId)
	CrewService.mutate(crewId, function(c)
		if not table.find(c.towers, towerId) then
			table.insert(c.towers, towerId)
		end
		return true
	end)
	if previous and previous ~= crewId then
		CrewService.mutate(previous, function(c)
			local i = table.find(c.towers, towerId)
			if i then
				table.remove(c.towers, i)
			end
			return true
		end)
	end
	Store.publish(TOPIC, { id = towerId })
	AnnounceService.toAll({ text = `[{crew.tag}] {crew.name} has claimed a Beacon Tower on {string.match(towerId, "^(.-):") or "an island"}!`, color = Color3.fromRGB(255, 220, 110), seconds = 5 })
	return true
end

local function seaTier(): number
	return table.find(Islands.SeaOrder, Islands.currentSea()) or 1
end

local function payIncome(towerId: string)
	local record = owners[towerId]
	if not record or not record.crewId then
		return
	end
	local crewId = record.crewId :: string
	local paid = false
	local updated = Store.update(STORE, towerId, function(old)
		if type(old) ~= "table" or old.crewId ~= crewId or os.time() - (old.lastPaid or 0) < 3600 then
			return nil
		end
		old.lastPaid = os.time()
		paid = true
		return old
	end)
	if paid and updated then
		owners[towerId] = updated
		local amount = CrewConfig.TowerIncome * seaTier()
		CrewService.mutate(crewId, function(c)
			-- A lost crew invasion stops tower income for 24 hours.
			if ((c :: any).incomeBlockedUntil or 0) > os.time() then
				return false
			end
			c.treasury += amount
			c.weeklyIncome += amount
			c.xp += 25
			table.insert(c.ledger, { t = os.time(), who = "Territory", what = towerId, amount = amount })
			return true
		end)
	end
end

----------------------------------------------------------------------------
-- statues for the top 3 crews on the Crew Ladder

local function buildStatues()
	local islands = workspace:FindFirstChild("Islands")
	local saltmere = islands and islands:FindFirstChild("Port Saltmere")
	if not saltmere then
		return
	end
	local top = Store.top(`CrewLadder_S{Store.season()}`, 3)
	local base = saltmere:GetPivot().Position
	for i, entry in top do
		local crew = CrewService.get(entry.key)
		if crew then
			local at = base + Vector3.new(-12 + (i - 1) * 12, 5, 30)
			local model = Instance.new("Model")
			model.Name = `Statue {i}`
			local stone = Color3.fromRGB(200, 196, 188)
			for _, spec in {
				{ Vector3.new(6, 3, 6), Vector3.new(0, 1.5, 0) },
				{ Vector3.new(2.4, 4, 1.6), Vector3.new(0, 5, 0) },
				{ Vector3.new(1.6, 1.6, 1.6), Vector3.new(0, 7.8, 0) },
			} do
				local p = Instance.new("Part")
				p.Anchored = true
				p.Material = Enum.Material.SmoothPlastic
				p.Color = stone
				p.Size = spec[1]
				p.CFrame = CFrame.new(at + spec[2])
				p.Parent = model
			end
			local banner = Instance.new("Part")
			banner.Anchored = true
			banner.Material = Enum.Material.SmoothPlastic
			banner.Color = CrewConfig.BannerColors[crew.banner.colorA]
			banner.Size = Vector3.new(0.2, 3, 2)
			banner.CFrame = CFrame.new(at + Vector3.new(1.8, 6.5, 0))
			banner.Parent = model
			local gui = Instance.new("BillboardGui")
			gui.Size = UDim2.fromOffset(220, 40)
			gui.StudsOffset = Vector3.new(0, 10, 0)
			gui.Parent = banner
			local label = Instance.new("TextLabel")
			label.Size = UDim2.fromScale(1, 1)
			label.BackgroundTransparency = 1
			label.TextScaled = true
			label.Font = Enum.Font.GothamBold
			label.TextColor3 = Color3.fromRGB(255, 220, 110)
			label.Text = `#{i} [{crew.tag}] {crew.name}`
			label.Parent = gui
			model.Parent = saltmere
		end
	end
end

----------------------------------------------------------------------------

function TerritoryService.init() end

function TerritoryService.start()
	QuestService.priceModifier = function(player: Player, island: string): number
		return 1 - TerritoryService.discountFor(player, island)
	end
	for _, model in CollectionService:GetTagged("BeaconTower") do
		local id = model:GetAttribute("TowerId")
		if model:IsA("Model") and type(id) == "string" then
			towers[id] = model
			task.spawn(load, id)
		end
	end
	Store.subscribe(TOPIC, function(msg)
		if type(msg) == "table" and type(msg.id) == "string" and towers[msg.id] then
			load(msg.id)
		end
	end)

	-- Capture zones, once a second.
	task.spawn(function()
		while true do
			task.wait(1)
			for towerId, model in towers do
				if not model:IsDescendantOf(workspace) then
					continue
				end
				local center = (model.PrimaryPart :: BasePart).Position
				local present: { [string]: boolean } = {}
				local count = 0
				for _, player in Players:GetPlayers() do
					local crewId = player:GetAttribute("CrewId")
					local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
					local root = humanoid and humanoid.RootPart
					if type(crewId) == "string" and humanoid and root and humanoid.Health > 0 then
						local flat = (root.Position - center) * Vector3.new(1, 0, 1)
						if flat.Magnitude <= CrewConfig.CaptureRadius then
							if not present[crewId] then
								count += 1
							end
							present[crewId] = true
						end
					end
				end
				local state = capture[towerId] or { crewId = nil, progress = 0 }
				capture[towerId] = state
				local owner = TerritoryService.ownerOf(towerId)
				if count == 1 then
					local crewId = next(present) :: string
					if crewId ~= owner then
						if state.crewId ~= crewId then
							state.crewId, state.progress = crewId, 0
						end
						state.progress += 1
						if state.progress >= CrewConfig.CaptureSeconds then
							state.progress = 0
							if not TerritoryService.claim(towerId, crewId) then
								for _, player in Players:GetPlayers() do
									if player:GetAttribute("CrewId") == crewId then
										AnnounceService.toPlayer(player, { text = "Your crew already holds 4 towers.", seconds = 3 })
									end
								end
							end
						end
					end
				elseif count == 0 then
					state.progress = math.max(0, state.progress - 2)
				end
				-- count >= 2: contested, progress pauses.
				model:SetAttribute("Capture", state.progress / CrewConfig.CaptureSeconds)
				model:SetAttribute("Contested", count >= 2)
			end
		end
	end)

	-- Hourly income.
	task.spawn(function()
		while true do
			task.wait(60)
			for towerId in towers do
				payIncome(towerId)
			end
		end
	end)

	task.spawn(buildStatues)
end

return TerritoryService
