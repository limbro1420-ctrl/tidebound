--!strict
--[[
	Cannons (design doc, section 5). Sit in a gunner's seat beside a cannon, aim with the mouse
	and click to fire. The server checks the seat, the reload, the firing arc (no shooting
	through your own deck) and the range, then flies the shot itself.

	Hits damage the struck ship's section, and players or enemies caught in the blast.
	  Light Culverin  fast reload                   Heavy Carronade   close range, heavy
	  Chain Shot      slows the target's sails      Harpoon Launcher  drags the target closer
	  Mortar          long arcing shot with splash  Relic Cannon      uses your fruit's element
	Shooting another player's ship needs the same PvP rules as hitting the player.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local ShipParts = require(Shared.Config.ShipParts)
local Abilities = require(Shared.Config.Abilities)
local Waves = require(Shared.Ocean.Waves)

local DataService = require(script.Parent.DataService)
local ShipService = require(script.Parent.ShipService)
local CombatService = require(script.Parent.CombatService)
local FxService = require(script.Parent.FxService)
local ProgressionService = require(script.Parent.ProgressionService)

local CannonService = {}

local remote: RemoteEvent
local allow = Net.rateLimiter(4, 6)
local reloads: { [Player]: { [number]: number } } = {}

local GRAVITY = 30
local MORTAR_GRAVITY = 70
local HUMAN_SHARE = 0.5 -- cannon damage to people, as a share of ship damage

local function seatOf(player: Player): Seat?
	local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
	local seat = humanoid and humanoid.SeatPart
	return if seat and seat:IsA("Seat") and seat.Name == "CannonSeat" then seat else nil
end

local function shipModelOf(inst: Instance): Model?
	local ships = workspace:FindFirstChild("Ships")
	local current: Instance? = inst
	while current and current.Parent do
		if current.Parent == ships and current:IsA("Model") then
			return current
		end
		current = current.Parent
	end
	return nil
end

local function mayHitShip(gunner: Player, target: Model): boolean
	local owner = ShipService.ownerOf(target)
	if not owner then
		return true -- NPC ships
	end
	return owner ~= gunner and CombatService.pvpRule(gunner, owner)
end

local function blast(gunner: Player, ownShip: Model, at: Vector3, radius: number, damage: number, element: string?)
	local character = gunner.Character
	local attacker = character and character:FindFirstChildOfClass("Humanoid")
	-- People and enemies in the blast.
	local params = OverlapParams.new()
	params.FilterDescendantsInstances = { ownShip }
	params.FilterType = Enum.RaycastFilterType.Exclude
	local hitHumanoids: { [Humanoid]: boolean } = {}
	for _, part in workspace:GetPartBoundsInRadius(at, radius, params) do
		local model = part:FindFirstAncestorOfClass("Model")
		local humanoid = model and model:FindFirstChildOfClass("Humanoid")
		if humanoid and attacker and not hitHumanoids[humanoid] and humanoid ~= attacker and CombatService.hostile(attacker, humanoid) then
			hitHumanoids[humanoid] = true
			CombatService.dealDamage(attacker, humanoid, damage * HUMAN_SHARE, "cannon", nil, element)
		end
	end
end

local function fly(gunner: Player, ownShip: Model, from: Vector3, velocity: Vector3, def: any, damage: number, element: string?)
	local gravity = if def.arc then MORTAR_GRAVITY else GRAVITY
	local params = RaycastParams.new()
	local ignore: { Instance } = { ownShip }
	if gunner.Character then
		table.insert(ignore, gunner.Character)
	end
	for _, name in { "Fx", "Ocean" } do
		local f = workspace:FindFirstChild(name)
		if f then
			table.insert(ignore, f)
		end
	end
	params.FilterDescendantsInstances = ignore

	local pos, v = from, velocity
	local travelled = 0
	local dt = 1 / 30
	while travelled < def.range * 1.6 do
		local nextV = v - Vector3.new(0, gravity * dt, 0)
		local step = (v + nextV) / 2 * dt
		local hit = workspace:Raycast(pos, step, params)
		if hit then
			local ship = shipModelOf(hit.Instance)
			if ship and not ShipService.isDiving(ship) and mayHitShip(gunner, ship) then
				local section = hit.Instance:GetAttribute("Section")
				ShipService.damage(ship, if type(section) == "string" then section else "Port", damage, gunner)
				if def.slowSails then
					ship:SetAttribute("SlowAmount", def.slowSails)
					ship:SetAttribute("SlowUntil", workspace:GetServerTimeNow() + def.slowTime)
				end
				if def.grapple then
					ship:SetAttribute("PullTo", ownShip:GetPivot().Position)
					ship:SetAttribute("PullUntil", workspace:GetServerTimeNow() + 4)
				end
				if element == "fire" then
					ShipService.burn(ship, 6)
				elseif element == "ice" then
					ship:SetAttribute("SlowAmount", 0.3)
					ship:SetAttribute("SlowUntil", workspace:GetServerTimeNow() + 4)
				end
			end
			blast(gunner, ownShip, hit.Position, def.splash or 6, damage, element)
			FxService.play("physical_Explosion", { from = hit.Position, radius = def.splash or 6 })
			return
		end
		local nextPos = pos + step
		if nextPos.Y < Waves.height(nextPos.X, nextPos.Z) then
			FxService.play("physical_Splash", { from = Vector3.new(nextPos.X, Waves.SeaLevel, nextPos.Z), radius = 3 + damage / 10 })
			if def.splash then
				blast(gunner, ownShip, nextPos, def.splash, damage * 0.5, element)
			end
			return
		end
		travelled += step.Magnitude
		pos, v = nextPos, nextV
		task.wait(dt)
	end
end

local function fire(player: Player, aim: Vector3)
	local seat = seatOf(player)
	if not seat or player:GetAttribute("NoCannons") == true then
		return
	end
	local ship = shipModelOf(seat)
	local slot = seat:GetAttribute("Slot")
	local cannonId = seat:GetAttribute("CannonType")
	local side = seat:GetAttribute("Side")
	local def = type(cannonId) == "string" and ShipParts.Cannons[cannonId]
	local build = ship and ShipService.buildOf(ship)
	if not ship or not def or type(slot) ~= "number" or type(side) ~= "number" or not build then
		return
	end
	if ship:GetAttribute("Sinking") == true or ShipService.isDiving(ship) then
		return
	end
	-- The seat must still match the saved build (exploit-safe slots).
	if build.cannons[tostring(slot)] ~= cannonId then
		return
	end

	local now = os.clock()
	local mine = reloads[player] or {}
	reloads[player] = mine
	if (mine[slot] or 0) > now then
		return
	end
	local perks = player:GetAttribute("CrewPerks")
	local reload = def.reload * (if ShipService.hasCabin(ship, "armoury") then 0.85 else 1)
		* (if type(perks) == "string" and string.find(perks, "cannon_drill") then 0.95 else 1)
	mine[slot] = now + reload

	-- Firing arc: the shot must leave over the cannon's own side.
	local hull = ship.PrimaryPart :: BasePart
	local sideDir = hull.CFrame.RightVector * side
	local barrel = hull.Position + sideDir * (hull.Size.X / 2 + 1.5) + Vector3.new(0, 2, 0)
	local barrelPos = seat.Position + sideDir * 3 + Vector3.new(0, 1.2, 0)
	local origin = if (barrelPos - barrel).Magnitude < 40 then barrelPos else barrel
	local flat = (aim - origin) * Vector3.new(1, 0, 1)
	if flat.Magnitude < 1 or flat.Unit:Dot(sideDir) < 0.2 then
		return
	end
	local distance = math.min(flat.Magnitude, def.range)
	local dir = flat.Unit

	-- Launch velocity that lands near the aim point.
	local gravity = if def.arc then MORTAR_GRAVITY else GRAVITY
	local speed = def.speed
	local flight = distance / speed
	local rise = gravity * flight / 2 + ((aim.Y - origin.Y) / math.max(flight, 0.1))
	if def.arc then
		flight = distance / (speed * 0.7)
		rise = gravity * flight / 2
		speed *= 0.7
	end
	local velocity = dir * speed + Vector3.new(0, math.clamp(rise, -20, 120), 0)

	local data = DataService.get(player)
	local firepower = 1 + ShipParts.Stats.Firepower.perRank * ((build.ranks.Firepower or 1) - 1)
	local levelScale = 1 + ProgressionService.level(player) / 100
	local damage = def.damage * firepower * levelScale * 10
	local element: string? = nil
	if def.relic and data and data.fruit.eaten then
		element = Abilities.Fruits[data.fruit.eaten] and Abilities.Fruits[data.fruit.eaten].element
		if element ~= "fire" and element ~= "ice" then
			damage *= 1.2
		end
		-- Alchemist's elemental ammo: one per shot, +20%.
		if (data.items.elemental_ammo or 0) > 0 then
			data.items.elemental_ammo -= 1
			damage *= 1.2
		end
	end

	FxService.play(`{element or "physical"}_Projectile`, { from = origin, to = origin + dir * distance, speed = speed, width = 1.6 })
	FxService.play("physical_Hit", { from = origin })
	ShipService.fireRole(player)
	task.spawn(fly, player, ship, origin, velocity, def, damage, element)
	remote:FireClient(player, "Reload", { slot = slot, seconds = reload })
end

function CannonService.init()
	remote = Net.get("Cannon")
end

function CannonService.start()
	remote.OnServerEvent:Connect(function(player, action, payload)
		if action == "Fire" and allow(player) and type(payload) == "table" and typeof(payload.aim) == "Vector3" then
			fire(player, payload.aim)
		end
	end)
	Players.PlayerRemoving:Connect(function(player)
		reloads[player] = nil
	end)
end

return CannonService
