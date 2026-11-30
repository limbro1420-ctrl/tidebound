--!strict
--[[
	Sea travel (design doc, section 11). Each sea is its own place. At the east and west ends of
	every sea floats a Fracture Crossing gate: sail up to it and hold E to cross. Everyone aboard
	the same ship travels together, and the ship comes along as teleport data. The client plays a
	short crossing cutscene that hides the teleport.

	Place IDs live in Shared/Config/Places. Until a place is published (ID 0), crossing shows a
	message instead.
]]

local Players = game:GetService("Players")
local TeleportService = game:GetService("TeleportService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local Places = require(Shared.Config.Places)

local Islands = require(script.Parent.Parent.World.Islands)
local DataService = require(script.Parent.DataService)
local ProgressionService = require(script.Parent.ProgressionService)
local AnnounceService = require(script.Parent.AnnounceService)
local ShipService = require(script.Parent.ShipService)
local CollectionService = game:GetService("CollectionService")

local TravelService = {}

local remote: RemoteEvent

local function shipOf(player: Player): Model?
	local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
	local seat = humanoid and humanoid.SeatPart
	local model = seat and seat.Parent
	return if model and model:IsA("Model") and model:GetAttribute("Hull") then model else nil
end

-- Everyone standing or sitting on the ship.
local function crewOf(ship: Model): { Player }
	local list = {}
	local cf, size = ship:GetBoundingBox()
	for _, player in Players:GetPlayers() do
		local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if root then
			local localPos = cf:PointToObjectSpace(root.Position)
			if math.abs(localPos.X) <= size.X / 2 + 2 and math.abs(localPos.Z) <= size.Z / 2 + 2 and math.abs(localPos.Y) <= size.Y / 2 + 8 then
				table.insert(list, player)
			end
		end
	end
	return list
end

local function cross(player: Player, toSea: string)
	local ship = shipOf(player)
	if not ship then
		AnnounceService.toPlayer(player, { text = "Take the helm of your ship to cross.", seconds = 3 })
		return
	end
	local party = crewOf(ship)
	local need = Places.SeaLevels[toSea] or 1
	for _, member in party do
		if ProgressionService.level(member) < need then
			AnnounceService.toPlayers(party, { text = `{Islands.Seas[toSea].name} needs level {need}. {member.DisplayName} isn't ready.`, color = Color3.fromRGB(255, 160, 120), seconds = 4 })
			return
		end
	end
	local placeId = Places.Ids[toSea] or 0
	if placeId == 0 then
		AnnounceService.toPlayers(party, { text = `{Islands.Seas[toSea].name} isn't published yet (set its place ID in Places.luau).`, seconds = 5 })
		return
	end

	for _, member in party do
		remote:FireClient(member, "Crossing", { to = Islands.Seas[toSea].name })
	end
	task.wait(2.5) -- the cutscene covers the load
	local options = Instance.new("TeleportOptions")
	options:SetTeleportData({ hull = ship:GetAttribute("Hull"), from = Islands.currentSea() })
	local ok, err = pcall(TeleportService.TeleportAsync, TeleportService, placeId, party, options)
	if not ok then
		warn("[TravelService] teleport failed:", err)
		AnnounceService.toPlayers(party, { text = "The crossing failed. Try again in a moment.", seconds = 4 })
	end
end

local function gate(at: Vector3, toSea: string)
	local model = Instance.new("Model")
	model.Name = `Crossing to {Islands.Seas[toSea].name}`
	local glow = Color3.fromRGB(150, 230, 255)
	for _, x in { -18, 18 } do
		local pillar = Instance.new("Part")
		pillar.Anchored = true
		pillar.Size = Vector3.new(5, 50, 5)
		pillar.CFrame = CFrame.new(at + Vector3.new(x, 22, 0))
		pillar.Material = Enum.Material.SmoothPlastic
		pillar.Color = Color3.fromRGB(90, 96, 110)
		pillar.Parent = model
	end
	local arch = Instance.new("Part")
	arch.Anchored = true
	arch.Size = Vector3.new(44, 5, 5)
	arch.CFrame = CFrame.new(at + Vector3.new(0, 48, 0))
	arch.Material = Enum.Material.SmoothPlastic
	arch.Color = Color3.fromRGB(90, 96, 110)
	arch.Parent = model
	local veil = Instance.new("Part")
	veil.Anchored = true
	veil.CanCollide = false
	veil.Size = Vector3.new(31, 44, 1)
	veil.CFrame = CFrame.new(at + Vector3.new(0, 22, 0))
	veil.Material = Enum.Material.Neon
	veil.Color = glow
	veil.Transparency = 0.6
	veil.Parent = model

	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = `Cross to {Islands.Seas[toSea].name}`
	prompt.ObjectText = `Fracture Crossing (level {Places.SeaLevels[toSea] or 1}+)`
	prompt.HoldDuration = 1
	prompt.MaxActivationDistance = 60
	prompt.RequiresLineOfSight = false
	prompt.Parent = veil
	prompt.Triggered:Connect(function(player)
		cross(player, toSea)
	end)
	model.Parent = workspace
end

function TravelService.init()
	remote = Net.get("Travel")
end

function TravelService.start()
	local sea = Islands.currentSea()
	local index = table.find(Islands.SeaOrder, sea) or 1
	local specs = Islands.forCurrentSea()
	local minX, maxX = math.huge, -math.huge
	for _, spec in specs do
		minX = math.min(minX, spec.center.X - spec.radius)
		maxX = math.max(maxX, spec.center.X + spec.radius)
	end
	if index < #Islands.SeaOrder then
		gate(Vector3.new(maxX + 500, 0, 0), Islands.SeaOrder[index + 1])
	end
	if index > 1 then
		gate(Vector3.new(minX - 500, 0, 0), Islands.SeaOrder[index - 1])
	end

	DataService.Loaded:Connect(function(_player: Player, data: DataService.PlayerData)
		data.visitedSeas[sea] = true
	end)

	-- Arriving from another sea: the ship comes along and waits at the nearest dock.
	local function arrive(player: Player)
		local joinData = player:GetJoinData()
		local teleportData = joinData and joinData.TeleportData
		if type(teleportData) ~= "table" or type(teleportData.hull) ~= "string" then
			return
		end
		local fromIndex = table.find(Islands.SeaOrder, teleportData.from) or index
		local entryX = if fromIndex > index then maxX + 500 else minX - 500
		local character = player.Character or player.CharacterAdded:Wait()
		task.wait(2)
		local best: BasePart? = nil
		local bestDist = math.huge
		for _, dock in CollectionService:GetTagged("ShipDock") do
			if dock:IsA("BasePart") and dock:IsDescendantOf(workspace) then
				local d = math.abs(dock.Position.X - entryX)
				if d < bestDist then
					best, bestDist = dock, d
				end
			end
		end
		if best and character.Parent then
			ShipService.summon(player, best, teleportData.hull)
		end
	end
	Players.PlayerAdded:Connect(arrive)
end

return TravelService
