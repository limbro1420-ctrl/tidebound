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
-- Sail styles shift it: square sails gain downwind, lateen sails lose less upwind.
function ShipPhysics.windMultiplier(forward: Vector3, ship: Model?): number
	local alignment = forward:Dot(ShipPhysics.windDirection())
	local downwind = if ship then (ship:GetAttribute("SailDownwind") or 0) :: number else 0
	local upwind = if ship then (ship:GetAttribute("SailUpwind") or 0) :: number else 0
	if alignment >= 0 then
		return 1 + (ShipConfig.TailwindBonus + downwind) * alignment
	end
	return 1 - ShipConfig.HeadwindPenalty * (1 - upwind) * -alignment
end

-- Server-set modifiers on the ship model (ShipService): build stats, damage and effects.
local function num(ship: Model, name: string, default: number): number
	local v = ship:GetAttribute(name)
	return if type(v) == "number" then v else default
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
	local now = workspace:GetServerTimeNow()

	-- Speed: throttle x wind (or the flat rowing speed), eased by acceleration.
	-- A broken mast leaves only the oars.
	local rowing = input.rowing or ship:GetAttribute("MastBroken") == true
	local mult = if rowing then ShipConfig.RowingFactor else ShipPhysics.windMultiplier(forward, ship)
	local throttle = math.clamp(input.throttle, -ShipConfig.ReverseFactor, 1)
	if ship:GetAttribute("Sinking") == true then
		throttle = 0
	end
	local slow = if num(ship, "SlowUntil", 0) > now then num(ship, "SlowAmount", 0) else 0
	local target = throttle * cfg.speed * mult * (1 + (input.bonus or 0) + num(ship, "WakeBonus", 0)) * num(ship, "SpeedMult", 1) * (1 - slow)
	local maxDelta = cfg.accel * dt
	state.speed += math.clamp(target - state.speed, -maxDelta, maxDelta)

	-- Turning is weaker at low speed, like a real rudder.
	local speedShare = math.clamp(math.abs(state.speed) / cfg.speed, 0, 1)
	local turnFactor = ShipConfig.MinTurnFactor + (1 - ShipConfig.MinTurnFactor) * speedShare
	local rudder = if num(ship, "RudderFrozenUntil", 0) > now then 0 else 1
	yaw -= math.clamp(input.steer, -1, 1) * cfg.turnRate * turnFactor * num(ship, "TurnMult", 1) * rudder * dt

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
	-- Sinking ships go down; diving ships (Leviathan Spine Keel) dip under for a moment.
	local float = cfg.floatHeight
	if ship:GetAttribute("Sinking") == true then
		float = -cfg.length
	elseif num(ship, "DiveUntil", 0) > now then
		float = -2
	elseif num(ship, "GlideUntil", 0) > now then
		float = cfg.floatHeight + 8 -- Wingsails: skim over waves and reefs
	end
	local lift = math.clamp((surface + float - p.Y) * LIFT_GAIN, -LIFT_MAX, LIFT_MAX)

	local velocity = fwd * state.speed + Vector3.new(0, lift, 0)
	-- Harpooned: dragged toward the ship that fired.
	local pullTo = ship:GetAttribute("PullTo")
	if typeof(pullTo) == "Vector3" and num(ship, "PullUntil", 0) > now then
		local toward = (pullTo - p) * Vector3.new(1, 0, 1)
		if toward.Magnitude > 20 then
			velocity += toward.Unit * 18
		end
	end
	drive.VectorVelocity = velocity
	steer.CFrame = CFrame.Angles(0, yaw, 0) * CFrame.Angles(pitch, 0, roll)
end

return ShipPhysics
