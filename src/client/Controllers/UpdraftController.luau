--!strict
-- Updrafts carry players from the sea up to the sky islands (Highmere Isles, section 3).
-- The column is a part tagged "Updraft" with a "Top" attribute; inside it, the local
-- character is lifted until it reaches the top.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")

local LIFT = 85
local RADIUS = 10

local UpdraftController = {}

function UpdraftController.start()
	local player = Players.LocalPlayer
	RunService.Heartbeat:Connect(function()
		local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if not root then
			return
		end
		for _, column in CollectionService:GetTagged("Updraft") do
			if column:IsA("BasePart") then
				local top = column:GetAttribute("Top")
				local flat = (root.Position - column.Position) * Vector3.new(1, 0, 1)
				if type(top) == "number" and flat.Magnitude <= RADIUS and root.Position.Y < top then
					local v = root.AssemblyLinearVelocity
					root.AssemblyLinearVelocity = Vector3.new(v.X, LIFT, v.Z)
				end
			end
		end
	end)
end

return UpdraftController
