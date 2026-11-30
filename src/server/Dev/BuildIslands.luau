--!strict
--[[
	Studio helper. Paste into the command bar (works in edit mode):

		require(game.ServerScriptService.Server.Dev.BuildIslands)("KeshAmmar")
		require(game.ServerScriptService.Server.Dev.BuildIslands)() -- all islands

	Replaces any island with the same name in workspace.Islands, applies the
	house lighting, and adds a flat preview sea if the place has none.
]]

local World = script.Parent.Parent.World
local IslandBuilder = require(World.IslandBuilder)
local Islands = require(World.Islands)
local IslandStyle = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared").Config.IslandStyle)

local function ensurePreviewSea()
	if workspace:FindFirstChild("PreviewSea") then
		return
	end
	local sea = Instance.new("Part")
	sea.Name = "PreviewSea"
	sea.Anchored = true
	sea.CanCollide = false
	sea.Material = Enum.Material.SmoothPlastic
	sea.Color = Color3.fromRGB(40, 150, 220)
	sea.Transparency = 0.25
	sea.Size = Vector3.new(2048, 1, 2048)
	sea.CFrame = CFrame.new(350, -0.5, 0)
	sea.CastShadow = false
	sea.Parent = workspace
end

return function(key: string?)
	local container = workspace:FindFirstChild("Islands")
	if not container then
		container = Instance.new("Folder")
		container.Name = "Islands"
		container.Parent = workspace
	end

	for name, spec in Islands do
		if key == nil or key == name then
			local old = (container :: Instance):FindFirstChild(spec.name)
			if old then
				old:Destroy()
			end
			IslandBuilder.build(spec).Parent = container
			print(`Built {spec.name}`)
		end
	end

	IslandStyle.applyLighting()
	ensurePreviewSea()
end
