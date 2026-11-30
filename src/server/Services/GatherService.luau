--!strict
-- Gathering nodes for each island's unique resource (design doc, sections 3 and 10).
-- Nodes respawn per player, so nobody is blocked by someone else's farming: the server keeps
-- a cooldown per player per node, and the client hides a node only for the player who took it.

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net = require(ReplicatedStorage:WaitForChild("Shared").Net)

local DataService = require(script.Parent.DataService)

local RESPAWN = 90
local MAX_DISTANCE = 14

local GatherService = {}

local gatheredEvent = Instance.new("BindableEvent")
GatherService.Gathered = gatheredEvent.Event -- (player, resourceId, amount)

local remote: RemoteEvent
local cooldowns: { [Player]: { [Instance]: number } } = {}
local rng = Random.new()

local function setup(node: Instance)
	if not node:IsA("BasePart") or node:FindFirstChildOfClass("ProximityPrompt") then
		return
	end
	local resource = node:GetAttribute("Resource")
	if type(resource) ~= "string" then
		return
	end
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Gather"
	prompt.ObjectText = tostring(node:GetAttribute("ResourceName") or resource)
	prompt.HoldDuration = 1.5
	prompt.MaxActivationDistance = 10
	prompt.RequiresLineOfSight = false
	prompt.Parent = node
	prompt.Triggered:Connect(function(player)
		local data = DataService.get(player)
		local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if not data or not root or (root.Position - node.Position).Magnitude > MAX_DISTANCE then
			return
		end
		local mine = cooldowns[player] or {}
		cooldowns[player] = mine
		local now = os.clock()
		if (mine[node] or 0) > now then
			return
		end
		mine[node] = now + RESPAWN
		local amount = rng:NextInteger(1, 2)
		data.items[resource] = (data.items[resource] or 0) + amount
		remote:FireClient(player, "Gathered", { node = node, seconds = RESPAWN, amount = amount, name = prompt.ObjectText })
		gatheredEvent:Fire(player, resource, amount)
	end)
end

function GatherService.init()
	remote = Net.get("Gather")
end

function GatherService.start()
	for _, node in CollectionService:GetTagged("GatherNode") do
		setup(node)
	end
	CollectionService:GetInstanceAddedSignal("GatherNode"):Connect(setup)
	Players.PlayerRemoving:Connect(function(player)
		cooldowns[player] = nil
	end)
end

return GatherService
