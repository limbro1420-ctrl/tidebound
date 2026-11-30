--!strict
-- The ocean is visual only until swimming and ships exist, so anyone who falls in
-- is put back at the last place they stood on solid ground.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Waves = require(ReplicatedStorage:WaitForChild("Shared").Ocean.Waves)

local SINK_DEPTH = 6 -- studs below sea level

local OverboardService = {}

local lastSafe: { [Player]: CFrame } = {}

function OverboardService.init() end

function OverboardService.start()
	Players.PlayerRemoving:Connect(function(player)
		lastSafe[player] = nil
	end)

	task.spawn(function()
		while true do
			task.wait(0.5)
			for _, player in Players:GetPlayers() do
				local character = player.Character
				local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
				local humanoid = character and character:FindFirstChildOfClass("Humanoid")
				if root and humanoid and humanoid.Health > 0 then
					if root.Position.Y < Waves.SeaLevel - SINK_DEPTH then
						local safe = lastSafe[player]
						if safe then
							root.AssemblyLinearVelocity = Vector3.zero
							player:SetAttribute("ServerMovedAt", os.clock()) -- not a cheat (SecurityService)
							root.CFrame = safe + Vector3.new(0, 3, 0)
						else
							player:LoadCharacter()
						end
					elseif humanoid.FloorMaterial ~= Enum.Material.Air and root.Position.Y > Waves.SeaLevel + 1 then
						-- Only remember solid ground, never a moving ship deck.
						local params = RaycastParams.new()
						params.FilterDescendantsInstances = { character :: Model }
						local hit = workspace:Raycast(root.Position, Vector3.new(0, -8, 0), params)
						local ships = workspace:FindFirstChild("Ships")
						if hit and not (ships and hit.Instance:IsDescendantOf(ships)) then
							lastSafe[player] = root.CFrame
						end
					end
				end
			end
		end
	end)
end

return OverboardService
