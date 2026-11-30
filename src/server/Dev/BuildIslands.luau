--!strict
--[[
	Builds the islands of this place's sea (workspace attribute "Sea", default VerdantReach).
	Command bar (works in edit mode):

		require(game.ServerScriptService.Server.Dev.BuildIslands)()               -- this sea
		require(game.ServerScriptService.Server.Dev.BuildIslands)("KeshAmmar")    -- one island, any sea

	Replaces islands with the same name in workspace.Islands, applies the house lighting,
	and adds a flat preview sea for edit mode (the real ocean replaces it at runtime).
]]

local World = script.Parent.Parent.World
local IslandBuilder = require(World.IslandBuilder)
local Islands = require(World.Islands)
local IslandStyle = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared").Config.IslandStyle)

local function previewSea(specs: { Islands.IslandInfo })
	local old = workspace:FindFirstChild("PreviewSea")
	if old then
		old:Destroy()
	end
	local folder = Instance.new("Folder")
	folder.Name = "PreviewSea"
	for _, spec in specs do
		local sea = Instance.new("Part")
		sea.Anchored = true
		sea.CanCollide = false
		sea.Material = Enum.Material.SmoothPlastic
		sea.Color = Color3.fromRGB(40, 150, 220)
		sea.Transparency = 0.25
		sea.Size = Vector3.new(spec.radius * 4, 1, spec.radius * 4)
		sea.CFrame = CFrame.new(spec.center.X, -0.5, spec.center.Z)
		sea.CastShadow = false
		sea.Parent = folder
	end
	folder.Parent = workspace
end

return function(key: string?)
	local container = workspace:FindFirstChild("Islands")
	if not container then
		container = Instance.new("Folder")
		container.Name = "Islands"
		container.Parent = workspace
	end

	local specs = if key and Islands.Islands[key] then { Islands.Islands[key] } else Islands.forCurrentSea()
	local failures = {}
	for _, spec in specs do
		local old = (container :: Instance):FindFirstChild(spec.name)
		if old then
			old:Destroy()
		end
		-- One broken island shouldn't stop the others.
		local ok, err = pcall(function()
			IslandBuilder.build(spec).Parent = container
		end)
		if ok then
			print(`Built {spec.name}`)
		else
			table.insert(failures, `{spec.name}: {err}`)
		end
	end

	pcall(IslandStyle.applyLighting)
	pcall(previewSea, specs)
	if #failures > 0 then
		error("islands failed to build:\n" .. table.concat(failures, "\n"), 0)
	end
end
