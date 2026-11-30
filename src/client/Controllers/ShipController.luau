--!strict
-- Steering, on the helmsman's client (which owns the ship's physics while seated).
-- W/S set the sails, A/D the rudder (from the VehicleSeat), R toggles rowing.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local ShipConfig = require(Shared.Config.ShipConfig)
local ShipParts = require(Shared.Config.ShipParts)
local ShipPhysics = require(Shared.Ships.ShipPhysics)
local Ui = require(script.Parent.Parent.Ui)

local ShipController = {}

local player = Players.LocalPlayer :: Player
local rowing = false
local state: ShipPhysics.State? = nil
local currentShip: Model? = nil
local hud: TextLabel? = nil

local DIRECTIONS = { "N", "NE", "E", "SE", "S", "SW", "W", "NW" }

local function compass(v: Vector3): string
	local degrees = math.deg(math.atan2(v.X, -v.Z)) % 360
	return DIRECTIONS[math.floor((degrees + 22.5) / 45) % 8 + 1]
end

local function helmShip(): (Model?, VehicleSeat?)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local seat = humanoid and humanoid.SeatPart
	if seat and seat:IsA("VehicleSeat") and seat.Name == "Helm" then
		local model = seat.Parent
		if model and model:IsA("Model") and model:GetAttribute("Hull") then
			return model, seat
		end
	end
	return nil, nil
end

local function showHud(visible: boolean)
	if visible and not hud then
		local label = Ui.label(Ui.root(), "", UDim2.fromScale(0.4, 0.04), UDim2.fromScale(0.3, 0.9), Color3.fromRGB(236, 230, 210))
		label.Name = "ShipHud"
		hud = label
	elseif not visible and hud then
		hud:Destroy()
		hud = nil
	end
end

-- The ship model the player is on (any seat or standing on deck), for H repairs.
local function shipUnder(): Model?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local ships = workspace:FindFirstChild("Ships")
	if not root or not ships then
		return nil
	end
	for _, model in ships:GetChildren() do
		if model:IsA("Model") then
			local cf, size = model:GetBoundingBox()
			local p = cf:PointToObjectSpace(root.Position)
			if math.abs(p.X) <= size.X / 2 + 1 and math.abs(p.Z) <= size.Z / 2 + 1 and p.Y < size.Y / 2 + 6 then
				return model
			end
		end
	end
	return nil
end

local function cannonSeat(): Seat?
	local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
	local seat = humanoid and humanoid.SeatPart
	return if seat and seat:IsA("Seat") and seat.Name == "CannonSeat" then seat else nil
end

local function aimPoint(): Vector3?
	local camera = workspace.CurrentCamera
	if not camera then
		return nil
	end
	local m = UserInputService:GetMouseLocation()
	local ray = camera:ViewportPointToRay(m.X, m.Y)
	local params = RaycastParams.new()
	local ignore: { Instance } = {}
	for _, name in { "Ocean", "Fx" } do
		local f = workspace:FindFirstChild(name)
		if f then
			table.insert(ignore, f)
		end
	end
	if player.Character then
		table.insert(ignore, player.Character)
	end
	params.FilterDescendantsInstances = ignore
	local hit = workspace:Raycast(ray.Origin, ray.Direction * 800, params)
	if hit then
		return hit.Position
	end
	if ray.Direction.Y < -0.01 then
		return ray.Origin + ray.Direction * (-ray.Origin.Y / ray.Direction.Y)
	end
	return ray.Origin + ray.Direction * 300
end

local function sectionText(ship: Model): string
	local max = ship:GetAttribute("SectionMax")
	if type(max) ~= "number" or max <= 0 then
		return ""
	end
	local parts = {}
	for _, name in ShipParts.Sections do
		local hp = ship:GetAttribute(`HP_{name}`)
		local pct = if type(hp) == "number" then math.floor(hp / max * 100) else 100
		table.insert(parts, `{string.sub(name, 1, 1)} {pct}%`)
	end
	return table.concat(parts, "  ")
end

function ShipController.start()
	local shipRemote = Net.get("Ship")
	local cannonRemote = Net.get("Cannon")
	local reloadUntil: { [number]: number } = {}

	cannonRemote.OnClientEvent:Connect(function(action, payload)
		if action == "Reload" and type(payload) == "table" then
			reloadUntil[payload.slot] = os.clock() + payload.seconds
		end
	end)

	UserInputService.InputBegan:Connect(function(input, processed)
		if processed then
			return
		end
		if input.KeyCode == Enum.KeyCode.R and currentShip then
			rowing = not rowing
			Ui.banner(if rowing then "Oars out: slow, but the wind doesn't matter." else "Sails set.", nil, 2)
		elseif input.KeyCode == Enum.KeyCode.G and currentShip then
			shipRemote:FireServer("Active")
		elseif input.KeyCode == Enum.KeyCode.H and shipUnder() then
			shipRemote:FireServer("Repair")
		elseif input.UserInputType == Enum.UserInputType.MouseButton1 or input.KeyCode == Enum.KeyCode.ButtonR2 then
			local seat = cannonSeat()
			if seat then
				local slot = seat:GetAttribute("Slot")
				if type(slot) == "number" and (reloadUntil[slot] or 0) <= os.clock() then
					local aim = aimPoint()
					if aim then
						cannonRemote:FireServer("Fire", { aim = aim })
					end
				else
					Ui.banner("Reloading...", nil, 0.8)
				end
			end
		end
	end)

	-- Gunner's hint while seated at a cannon.
	local gunnerHint: TextLabel? = nil
	RunService.RenderStepped:Connect(function()
		local seat = cannonSeat()
		if seat and not gunnerHint then
			local kind = seat:GetAttribute("CannonType")
			local def = type(kind) == "string" and ShipParts.Cannons[kind]
			gunnerHint = Ui.label(Ui.root(), `{if def then def.name else "Cannon"}: aim and click to fire`, UDim2.fromScale(0.4, 0.035), UDim2.fromScale(0.3, 0.84), Color3.fromRGB(236, 200, 120))
		elseif not seat and gunnerHint then
			gunnerHint:Destroy()
			gunnerHint = nil
		end
	end)

	RunService.Heartbeat:Connect(function(dt)
		local ship, seat = helmShip()
		if ship ~= currentShip then
			currentShip = ship
			state = if ship and ship.PrimaryPart then ShipPhysics.newState(ship.PrimaryPart) else nil
			rowing = false
			showHud(ship ~= nil)
		end
		if not ship or not seat or not state then
			return
		end

		-- Only drive while this client actually owns the physics; the server may have taken it back.
		local hull = ship.PrimaryPart :: BasePart
		if hull.ReceiveAge == 0 then
			local bonus = player:GetAttribute("ShipSpeedBonus")
			ShipPhysics.step(ship, dt, {
				throttle = seat.ThrottleFloat,
				steer = seat.SteerFloat,
				rowing = rowing,
				bonus = if type(bonus) == "number" then bonus else 0,
			}, state)
		end

		if hud then
			local damage = sectionText(ship)
			local _, forward = ShipPhysics.headingOf(hull.CFrame)
			local wind = ShipPhysics.windDirection()
			local mult = if rowing then ShipConfig.RowingFactor else ShipPhysics.windMultiplier(forward, ship)
			hud.Text = string.format(
				"%d studs/s   ·   heading %s   ·   wind to %s (%s%d%%)%s",
				math.floor(math.abs(state.speed)),
				compass(forward),
				compass(wind),
				if mult >= 1 then "+" else "",
				math.floor((mult - 1) * 100 + 0.5),
				if rowing then "   ·   rowing" else ""
			) .. (if damage ~= "" then "\n" .. damage else "")
		end
	end)
end

return ShipController
