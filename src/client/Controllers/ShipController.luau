--!strict
-- Steering, on the helmsman's client (which owns the ship's physics while seated).
-- W/S set the sails, A/D the rudder (from the VehicleSeat), R toggles rowing.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ShipConfig = require(Shared.Config.ShipConfig)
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

function ShipController.start()
	UserInputService.InputBegan:Connect(function(input, processed)
		if not processed and input.KeyCode == Enum.KeyCode.R and currentShip then
			rowing = not rowing
			Ui.banner(if rowing then "Oars out: slow, but the wind doesn't matter." else "Sails set.", nil, 2)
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
			local _, forward = ShipPhysics.headingOf(hull.CFrame)
			local wind = ShipPhysics.windDirection()
			local mult = if rowing then ShipConfig.RowingFactor else ShipPhysics.windMultiplier(forward)
			hud.Text = string.format(
				"%d studs/s   ·   heading %s   ·   wind to %s (%s%d%%)%s",
				math.floor(math.abs(state.speed)),
				compass(forward),
				compass(wind),
				if mult >= 1 then "+" else "",
				math.floor((mult - 1) * 100 + 0.5),
				if rowing then "   ·   rowing" else ""
			)
		end
	end)
end

return ShipController
