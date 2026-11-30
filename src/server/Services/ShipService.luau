--!strict
--[[
	Ships (design doc, sections 5 and 11).

	* Docks are parts tagged "ShipDock" (IslandBuilder puts one at the end of every pier) with a
	  "SpawnCFrame" attribute. Each gets a "Summon Skiff" prompt.
	* One ship per player at a time for now; summoning again moves it to the new dock.
	* The helmsman's client owns the ship's physics while steering; with nobody at the helm the
	  server runs the same ShipPhysics step and lets the ship coast to a stop.
	* Each tick the server checks ship speed, and takes ownership back from a helmsman
	  whose ship goes faster than its hull allows.
	* Wind: the server drifts workspace.WindAngle slowly.
]]

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ShipConfig = require(Shared.Config.ShipConfig)
local ShipPhysics = require(Shared.Ships.ShipPhysics)

local ShipBuilder = require(script.Parent.Parent.World.ShipBuilder)
local AnnounceService = require(script.Parent.AnnounceService)

type Ship = {
	model: Model,
	hull: BasePart,
	seat: VehicleSeat,
	owner: Player,
	helmsman: Player?,
	state: ShipPhysics.State,
	lockedUntil: number, -- server keeps ownership until then (after a speed violation)
}

local ShipService = {}

local summonedEvent = Instance.new("BindableEvent")
ShipService.Summoned = summonedEvent.Event -- (player, model)
local helmEvent = Instance.new("BindableEvent")
ShipService.TookHelm = helmEvent.Event -- (player, model)

local ships: { [Player]: Ship } = {}
local shipFolder: Folder
local rng = Random.new()

local function helmsmanOf(seat: VehicleSeat): Player?
	local humanoid = seat.Occupant
	return if humanoid then Players:GetPlayerFromCharacter(humanoid.Parent) else nil
end

local function setOwner(ship: Ship, player: Player?)
	if not ship.hull:IsDescendantOf(workspace) then
		return
	end
	local ok = pcall(function()
		ship.hull:SetNetworkOwner(player)
	end)
	if ok and player == nil then
		ship.state = ShipPhysics.newState(ship.hull)
	end
end

function ShipService.despawn(player: Player)
	local ship = ships[player]
	ships[player] = nil
	if ship then
		ship.model:Destroy()
	end
end

function ShipService.summon(player: Player, dock: BasePart, hullType: string?)
	local spawn = dock:GetAttribute("SpawnCFrame")
	if typeof(spawn) ~= "CFrame" then
		return
	end
	ShipService.despawn(player)

	local hullName = hullType or "Skiff"
	local cfg = ShipConfig.Hulls[hullName]
	local at = spawn + Vector3.new(0, cfg.floatHeight, 0)
	local model = ShipBuilder.build(hullName, at, player.UserId)
	model.Name = `{player.Name}_{hullName}`
	model.Parent = shipFolder

	local hull = model.PrimaryPart :: BasePart
	local seat = model:FindFirstChild("Helm") :: VehicleSeat
	local ship: Ship = {
		model = model,
		hull = hull,
		seat = seat,
		owner = player,
		helmsman = nil,
		state = { speed = 0 },
		lockedUntil = 0,
	}
	ships[player] = ship

	seat:GetPropertyChangedSignal("Occupant"):Connect(function()
		local helmsman = helmsmanOf(seat)
		ship.helmsman = helmsman
		if helmsman then
			helmEvent:Fire(helmsman, model)
		end
		if helmsman and os.clock() >= ship.lockedUntil then
			setOwner(ship, helmsman)
		else
			setOwner(ship, nil)
		end
	end)

	-- Put the summoner straight at the helm.
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		task.defer(function()
			seat:Sit(humanoid)
		end)
	end
	summonedEvent:Fire(player, model)
	AnnounceService.toPlayer(player, { text = "W/S: sails   A/D: rudder   R: row   Jump: leave the helm", seconds = 6 })
end

local function setupDock(dock: Instance)
	if not dock:IsA("BasePart") or dock:FindFirstChildOfClass("ProximityPrompt") then
		return
	end
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Summon Skiff"
	prompt.ObjectText = "Dock"
	prompt.HoldDuration = 0.5
	prompt.MaxActivationDistance = 12
	prompt.RequiresLineOfSight = false
	prompt.Parent = dock
	prompt.Triggered:Connect(function(player)
		ShipService.summon(player, dock)
	end)
end

local function driftWind()
	local angle = workspace:GetAttribute("WindAngle")
	local a = if type(angle) == "number" then angle else rng:NextNumber() * math.pi * 2
	a += (rng:NextNumber() * 2 - 1) * ShipConfig.WindShiftMax
	workspace:SetAttribute("WindAngle", a % (math.pi * 2))
end

function ShipService.init()
	shipFolder = Instance.new("Folder")
	shipFolder.Name = "Ships"
	shipFolder.Parent = workspace
end

function ShipService.start()
	for _, dock in CollectionService:GetTagged(ShipConfig.DockTag) do
		setupDock(dock)
	end
	CollectionService:GetInstanceAddedSignal(ShipConfig.DockTag):Connect(setupDock)

	Players.PlayerRemoving:Connect(ShipService.despawn)

	driftWind()
	task.spawn(function()
		while true do
			task.wait(ShipConfig.WindShiftSeconds)
			driftWind()
		end
	end)

	local idle = { throttle = 0, steer = 0, rowing = false }
	RunService.Heartbeat:Connect(function(dt)
		local now = os.clock()
		for player, ship in ships do
			if not ship.model.Parent then
				ships[player] = nil
				continue
			end
			local cfg = ShipConfig.Hulls[ship.model:GetAttribute("Hull") :: string]

			if ship.helmsman then
				-- The helmsman simulates; the server only checks.
				local horizontal = ship.hull.AssemblyLinearVelocity * Vector3.new(1, 0, 1)
				local limit = cfg.speed * (1 + ShipConfig.TailwindBonus) * ShipConfig.SpeedTolerance
				if horizontal.Magnitude > limit then
					warn(`[ShipService] {ship.helmsman.Name}'s ship exceeded its speed limit; taking the helm back`)
					ship.lockedUntil = now + 3
					setOwner(ship, nil)
				elseif now >= ship.lockedUntil and ship.hull:GetNetworkOwner() ~= ship.helmsman then
					setOwner(ship, ship.helmsman)
				end
			end

			if not ship.helmsman or now < ship.lockedUntil then
				ShipPhysics.step(ship.model, dt, idle, ship.state)
			end
		end
	end)
end

return ShipService
