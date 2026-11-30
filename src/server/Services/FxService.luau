--!strict
-- Tells nearby clients to play an effect. The caster already played it locally (prediction),
-- so they can be excluded. Clients farther than RANGE never hear about it.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net = require(ReplicatedStorage:WaitForChild("Shared").Net)

local RANGE = 500

local FxService = {}

local remote: RemoteEvent

function FxService.init()
	remote = Net.get("Fx")
end

function FxService.start() end

function FxService.play(name: string, params: { [string]: any }, kind: string?, except: Player?)
	local origin: Vector3 = params.to or params.from
	for _, player in Players:GetPlayers() do
		if player ~= except then
			local character = player.Character
			local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
			if root and (root.Position - origin).Magnitude <= RANGE then
				remote:FireClient(player, name, params, kind)
			end
		end
	end
end

return FxService
