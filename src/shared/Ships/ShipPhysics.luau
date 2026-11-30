--!strict
--[[
	One sailing step, run by whoever owns the ship's physics: the helmsman's client while
	someone steers, the server otherwise (design doc, section 11).

	The hull is unanchored, so players standing on deck ride along. Two constraints drive it:
	  * LinearVelocity "Drive": forward speed + a vertical term that holds the deck on the wave
	  * AlignOrientation "Steer": heading, plus pitch and roll from the wave under bow/stern/sides
	The wave heights come from Shared/Ocean/Waves, the same function the ocean is drawn with.
]]

local ShipConfig = require(script.Parent.Parent.Config.ShipConfig)
local Waves = require(script.Parent.Parent.Ocean.Waves)

export type Input = { throttle: number, steer: number, rowing: boolean, bonus: number? }
export type State = { speed: number }

local ShipPhysics = {}

local TILT = 0.7 -- how much of the wave slope the hull follows
local LIFT_GAIN = 4
local LIFT_MAX = 25

function ShipPhysics.windDirection(): Vector3
	local angle = workspace:GetAttribute("WindAngle")
	local a = if type(angle) == "number" then angle else 0
	return Vector3.new(math.sin(a), 0, -math.cos(a))
end

-- Speed multiplier from the angle between the ship's heading and the wind.
function ShipPhysics.windMultiplier(forward: Vector3): number
	local alignment = forward:Dot(ShipPhysics.windDirection())
	if alignment >= 0 then
		return 1 + ShipConfig.TailwindBonus * alignment
	end
	return 1 - ShipConfig.HeadwindPenalty * -alignment
end

function ShipPhysics.headingOf(cf: CFrame): (number, Vector3)
	local look = cf.LookVector * Vector3.new(1, 0, 1)
	if look.Magnitude < 0.01 then
		look = -Vector3.zAxis
	end
	look = look.Unit
	return math.atan2(-look.X, -look.Z), look
end

function ShipPhysics.newState(hull: BasePart): State
	local _, forward = ShipPhysics.headingOf(hull.CFrame)
	return { speed = hull.AssemblyLinearVelocity:Dot(forward) }
end

function ShipPhysics.step(ship: Model, dt: number, input: Input, state: State)
	local hull = ship.PrimaryPart
	local hullType = ship:GetAttribute("Hull")
	local cfg = type(hullType) == "string" and ShipConfig.Hulls[hullType]
	if not hull or not cfg then
		return
	end
	local drive = hull:FindFirstChild("Drive") :: LinearVelocity?
	local steer = hull:FindFirstChild("Steer") :: AlignOrientation?
	if not drive or not steer then
		return
	end

	local yaw, forward = ShipPhysics.headingOf(hull.CFrame)

	-- Speed: throttle x wind (or the flat rowing speed), eased by acceleration.
	local mult = if input.rowing then ShipConfig.RowingFactor else ShipPhysics.windMultiplier(forward)
	local throttle = math.clamp(input.throttle, -ShipConfig.ReverseFactor, 1)
	local target = throttle * cfg.speed * mult * (1 + (input.bonus or 0)) -- helmsman's ship-speed perks
	local maxDelta = cfg.accel * dt
	state.speed += math.clamp(target - state.speed, -maxDelta, maxDelta)

	-- Turning is weaker at low speed, like a real rudder.
	local speedShare = math.clamp(math.abs(state.speed) / cfg.speed, 0, 1)
	local turnFactor = ShipConfig.MinTurnFactor + (1 - ShipConfig.MinTurnFactor) * speedShare
	yaw -= math.clamp(input.steer, -1, 1) * cfg.turnRate * turnFactor * dt

	local fwd = Vector3.new(-math.sin(yaw), 0, -math.cos(yaw))
	local right = Vector3.new(math.cos(yaw), 0, -math.sin(yaw))

	-- Buoyancy: sample the wave at bow, stern, port and starboard.
	local t = Waves.now()
	local p = hull.Position
	local half, side = cfg.length / 2, cfg.width / 2
	local bow = Waves.height(p.X + fwd.X * half, p.Z + fwd.Z * half, t)
	local stern = Waves.height(p.X - fwd.X * half, p.Z - fwd.Z * half, t)
	local port = Waves.height(p.X - right.X * side, p.Z - right.Z * side, t)
	local starboard = Waves.height(p.X + right.X * side, p.Z + right.Z * side, t)

	local surface = (bow + stern + port + starboard) / 4
	local pitch = math.atan2(bow - stern, cfg.length) * TILT -- bow up = positive
	local roll = math.atan2(starboard - port, cfg.width) * TILT -- starboard up = positive
	local lift = math.clamp((surface + cfg.floatHeight - p.Y) * LIFT_GAIN, -LIFT_MAX, LIFT_MAX)

	drive.VectorVelocity = fwd * state.speed + Vector3.new(0, lift, 0)
	steer.CFrame = CFrame.Angles(0, yaw, 0) * CFrame.Angles(pitch, 0, roll)
end

return ShipPhysics
