--!strict
--[[
	Ships (design doc, sections 5 and 11).

	* Each player keeps up to 3 ships (more with level) as saved builds. Summoning at any dock
	  ("ShipDock" lantern) brings out the active one; one ship per player at sea.
	* The helmsman's client owns the ship's physics while steering; the server checks speed
	  and takes the helm back when it's wrong. With nobody at the helm, the server coasts it.
	* Damage is tracked per section: Bow, Stern, Port, Starboard and Mast. A holed hull section
	  floods (slower, and it keeps losing health) until crew repair it with planks (H aboard).
	  A broken mast stops the sails: only the oars are left. Too much damage sinks the ship:
	  part of its cargo spills as lootable crates, and it's back at the docks after a 2-minute
	  repair timer with all its parts.
	* Ramming hurts both ships. Legendary components add the rest (Stormheart, Everfrost Ram,
	  and the G actives: Spine Keel dive, Wingsails glide, Sun-King's beam).
	* Cabins: Infirmary respawns you on board; Captain's Quarters (+5% damage) and the
	  Navigator's Room (+200 compass) apply to everyone aboard.
	* Wind: the server drifts workspace.WindAngle slowly.
]]

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local ShipConfig = require(Shared.Config.ShipConfig)
local ShipParts = require(Shared.Config.ShipParts)
local ShipPhysics = require(Shared.Ships.ShipPhysics)
local ShipBuilder = require(Shared.Ships.ShipBuilder)

local DataService = require(script.Parent.DataService)
local AnnounceService = require(script.Parent.AnnounceService)
local FxService = require(script.Parent.FxService)
local CombatService = require(script.Parent.CombatService)

type Ship = {
	model: Model,
	hull: BasePart,
	seat: VehicleSeat,
	owner: Player,
	build: ShipParts.ShipBuild,
	helmsman: Player?,
	state: ShipPhysics.State,
	lockedUntil: number,
	sections: { [string]: number },
	sectionMax: number,
	sinking: boolean,
	activeReady: number,
	burnUntil: number,
}

local ShipService = {}

local summonedEvent = Instance.new("BindableEvent")
ShipService.Summoned = summonedEvent.Event -- (player, model)
local helmEvent = Instance.new("BindableEvent")
ShipService.TookHelm = helmEvent.Event -- (player, model)
local roleEvent = Instance.new("BindableEvent")
ShipService.RoleAction = roleEvent.Event -- (player, "Helmsman" | "Master Gunner" | "Carpenter")
local sunkEvent = Instance.new("BindableEvent")
ShipService.Sunk = sunkEvent.Event -- (owner: Player, attacker: Player?)

local remote: RemoteEvent
local allow = Net.rateLimiter(3, 5)
local ships: { [Player]: Ship } = {}
local byModel: { [Model]: Ship } = {}
local shipFolder: Folder
local rng = Random.new()
local ramCooldown: { [string]: number } = {}

local HULL_SECTIONS = { "Bow", "Stern", "Port", "Starboard" }
local FLOOD_SLOW = 0.12 -- per holed section
local FLOOD_DAMAGE = 0.004 -- share of section max per second, per holed section
local SINK_HOLES = 3
local REPAIR_SHARE = 0.25
local PLANK_ITEM = "driftoak_planks"

----------------------------------------------------------------------------
-- helpers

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

function ShipService.activeBuild(data: DataService.PlayerData): ShipParts.ShipBuild
	local slots = data.ships.slots
	local build = slots[data.ships.active]
	if not build then
		build = ShipParts.defaultBuild()
		slots["1"] = build
		data.ships.active = "1"
	end
	return build
end

function ShipService.shipOf(player: Player): Model?
	local ship = ships[player]
	return ship and ship.model
end

-- The ship a player is standing or sitting on, if any.
function ShipService.aboard(player: Player): Ship?
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root then
		return nil
	end
	for _, ship in byModel do
		local cf, size = ship.model:GetBoundingBox()
		local p = cf:PointToObjectSpace(root.Position)
		if math.abs(p.X) <= size.X / 2 + 1 and math.abs(p.Z) <= size.Z / 2 + 1 and p.Y > -size.Y / 2 and p.Y < size.Y / 2 + 6 then
			return ship
		end
	end
	return nil
end

local function holes(ship: Ship): number
	local n = 0
	for _, name in HULL_SECTIONS do
		if ship.sections[name] <= 0 then
			n += 1
		end
	end
	return n
end

-- Recomputes the model attributes ShipPhysics and the HUD read.
local function refresh(ship: Ship)
	local b = ship.build
	local material = ShipParts.Materials[b.material] or ShipParts.Materials.driftoak
	local sail = ShipParts.Sails[b.sail.style] or ShipParts.Sails.square
	local speed = material.speed * (1 + ShipParts.Stats.Speed.perRank * ((b.ranks.Speed or 1) - 1))
	speed *= 1 - FLOOD_SLOW * holes(ship)
	local turn = 1 + ShipParts.Stats.Turn.perRank * ((b.ranks.Turn or 1) - 1) + sail.turn
	if b.legendary == "leviathan_spine_keel" then
		turn += 0.15
	end
	local m = ship.model
	m:SetAttribute("SpeedMult", speed)
	m:SetAttribute("TurnMult", turn)
	m:SetAttribute("SailDownwind", sail.downwind)
	m:SetAttribute("SailUpwind", sail.upwind)
	m:SetAttribute("MastBroken", ship.sections.Mast <= 0)
	m:SetAttribute("Sinking", ship.sinking)
	m:SetAttribute("SectionMax", ship.sectionMax)
	for name, hp in ship.sections do
		m:SetAttribute(`HP_{name}`, math.floor(hp))
	end
end

----------------------------------------------------------------------------
-- spawning

function ShipService.despawn(player: Player)
	local ship = ships[player]
	ships[player] = nil
	if ship then
		byModel[ship.model] = nil
		ship.model:Destroy()
	end
end

local function summon(player: Player, dock: BasePart, override: ShipParts.ShipBuild?)
	local spawn = dock:GetAttribute("SpawnCFrame")
	local data = DataService.get(player)
	if typeof(spawn) ~= "CFrame" or not data then
		return
	end
	local now = os.time()
	if not override and data.ships.sunkUntil > now then
		AnnounceService.toPlayer(player, { text = `Your ship is under repair: {data.ships.sunkUntil - now}s left.`, color = Color3.fromRGB(255, 160, 120) })
		return
	end
	ShipService.despawn(player)

	local build = override or ShipService.activeBuild(data)
	local cfg = ShipConfig.Hulls[build.hull] or ShipConfig.Hulls.Skiff
	-- Bigger hulls spawn further out so they clear the pier.
	local at = spawn * CFrame.new(0, cfg.floatHeight, -cfg.length / 2 + 8)
	local model = ShipBuilder.build(build, at, player.UserId)
	model.Name = `{player.Name}_{build.hull}`
	model.Parent = shipFolder

	local hull = model.PrimaryPart :: BasePart
	local seat = model:FindFirstChild("Helm") :: VehicleSeat
	local material = ShipParts.Materials[build.material] or ShipParts.Materials.driftoak
	local total = cfg.hp * material.hp * (1 + ShipParts.Stats.HullHP.perRank * ((build.ranks.HullHP or 1) - 1))
	local sectionMax = total / #ShipParts.Sections
	local sections = {}
	for _, name in ShipParts.Sections do
		sections[name] = sectionMax
	end

	local ship: Ship = {
		model = model,
		hull = hull,
		seat = seat,
		owner = player,
		build = build,
		helmsman = nil,
		state = { speed = 0 },
		lockedUntil = 0,
		sections = sections,
		sectionMax = sectionMax,
		sinking = false,
		activeReady = 0,
		burnUntil = 0,
	}
	ships[player] = ship
	byModel[model] = ship
	refresh(ship)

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

	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		task.defer(function()
			seat:Sit(humanoid)
		end)
	end
	summonedEvent:Fire(player, model)
	if override then
		model:SetAttribute("Loaner", true) -- Crucible ships: not the player's own
	end
	AnnounceService.toPlayer(player, { text = "W/S sails · A/D rudder · R row · G legendary · H repair · Jump to leave", seconds = 6 })
end

function ShipService.summon(player: Player, dock: BasePart, _legacyHull: string?)
	summon(player, dock, nil)
end

-- Summons a given build (Crucible Naval Skirmish ships at equal stats).
function ShipService.summonBuild(player: Player, dock: BasePart, build: ShipParts.ShipBuild)
	summon(player, dock, build)
end

----------------------------------------------------------------------------
-- damage

local function spillCargo(ship: Ship, data: DataService.PlayerData)
	local at = ship.hull.Position
	for item, count in data.ships.cargo do
		local spilled = math.floor(count * ShipParts.SpillShare)
		if spilled > 0 then
			data.ships.cargo[item] = count - spilled
			local crate = Instance.new("Part")
			crate.Name = "CargoCrate"
			crate.Anchored = true
			crate.Size = Vector3.new(3, 3, 3)
			crate.Material = Enum.Material.SmoothPlastic
			crate.Color = Color3.fromRGB(150, 110, 70)
			crate.CFrame = CFrame.new(at + Vector3.new(rng:NextNumber(-12, 12), 1.5, rng:NextNumber(-12, 12)))
			crate.Parent = workspace
			local prompt = Instance.new("ProximityPrompt")
			prompt.ActionText = "Loot"
			prompt.ObjectText = `{spilled} {(string.gsub(item, "_", " "))}`
			prompt.MaxActivationDistance = 14
			prompt.RequiresLineOfSight = false
			prompt.Parent = crate
			prompt.Triggered:Connect(function(looter)
				local d = DataService.get(looter)
				if d and crate.Parent then
					crate:Destroy()
					d.items[item] = (d.items[item] or 0) + spilled
					AnnounceService.toPlayer(looter, { text = `Looted {spilled} {(string.gsub(item, "_", " "))}`, seconds = 3 })
				end
			end)
			task.delay(180, function()
				if crate.Parent then
					crate:Destroy()
				end
			end)
		end
	end
end

local function sink(ship: Ship, attacker: Player?)
	if ship.sinking then
		return
	end
	ship.sinking = true
	refresh(ship)
	setOwner(ship, nil)
	local data = DataService.get(ship.owner)
	if data and ship.model:GetAttribute("Loaner") ~= true then
		data.ships.sunkUntil = os.time() + ShipParts.SinkRepairSeconds
		spillCargo(ship, data)
	end
	FxService.play("physical_Explosion", { from = ship.hull.Position, radius = ship.sectionMax > 1000 and 16 or 10 })
	AnnounceService.toPlayer(ship.owner, { text = "Your ship is sinking! It will be back at the docks in 2 minutes.", color = Color3.fromRGB(255, 120, 100), seconds = 6 })
	if attacker then
		AnnounceService.toPlayer(attacker, { text = `You sank {ship.owner.DisplayName}'s ship!`, color = Color3.fromRGB(255, 220, 110) })
	end
	sunkEvent:Fire(ship.owner, attacker)
	task.delay(8, function()
		if ships[ship.owner] == ship then
			ShipService.despawn(ship.owner)
		end
	end)
end

-- Damage one section. Used by cannons, ramming, burning and flooding.
function ShipService.damage(model: Model, section: string, amount: number, attacker: Player?)
	local ship = byModel[model]
	if not ship or ship.sinking or amount <= 0 then
		return
	end
	if ship.sections[section] == nil then
		section = HULL_SECTIONS[rng:NextInteger(1, #HULL_SECTIONS)]
	end
	local before = ship.sections[section]
	ship.sections[section] = math.max(0, before - amount)
	if before > 0 and ship.sections[section] <= 0 then
		local message = if section == "Mast" then "The mast is broken! Only the oars are left." else `The {section:lower()} is holed and taking water!`
		for _, player in Players:GetPlayers() do
			if ShipService.aboard(player) == ship or player == ship.owner then
				AnnounceService.toPlayer(player, { text = message, color = Color3.fromRGB(255, 140, 110), seconds = 3 })
			end
		end
	end
	local total = 0
	for _, hp in ship.sections do
		total += hp
	end
	refresh(ship)
	if total <= 0 or holes(ship) >= SINK_HOLES then
		sink(ship, attacker)
	end
end

function ShipService.fireRole(player: Player)
	roleEvent:Fire(player, "Master Gunner")
end

function ShipService.burn(model: Model, seconds: number)
	local ship = byModel[model]
	if ship then
		ship.burnUntil = math.max(ship.burnUntil, os.clock() + seconds)
	end
end

function ShipService.isDiving(model: Model): boolean
	local until_ = model:GetAttribute("DiveUntil")
	return type(until_) == "number" and until_ > workspace:GetServerTimeNow()
end

function ShipService.ownerOf(model: Model): Player?
	local ship = byModel[model]
	return ship and ship.owner
end

function ShipService.buildOf(model: Model): ShipParts.ShipBuild?
	local ship = byModel[model]
	return ship and ship.build
end

----------------------------------------------------------------------------
-- crew actions

local function repair(player: Player)
	local ship = ShipService.aboard(player)
	local data = DataService.get(player)
	if not ship or not data or ship.sinking then
		return
	end
	if (data.items[PLANK_ITEM] or 0) < 1 then
		AnnounceService.toPlayer(player, { text = "You need Driftoak planks to repair.", seconds = 2 })
		return
	end
	local worst, worstHp = nil, math.huge
	for name, hp in ship.sections do
		if hp < ship.sectionMax and hp < worstHp then
			worst, worstHp = name, hp
		end
	end
	if not worst then
		return
	end
	data.items[PLANK_ITEM] -= 1
	local perks = player:GetAttribute("CrewPerks")
	local share = REPAIR_SHARE * (if type(perks) == "string" and string.find(perks, "repair_speed") then 1.5 else 1)
	ship.sections[worst] = math.min(ship.sectionMax, worstHp + ship.sectionMax * share)
	refresh(ship)
	roleEvent:Fire(player, "Carpenter")
	AnnounceService.toPlayer(player, { text = `Patched the {worst:lower()}.`, seconds = 1.5 })
end

local function useActive(player: Player)
	local ship = ships[player]
	if not ship or ship.helmsman ~= player or ship.sinking then
		return
	end
	local legendary = ship.build.legendary
	local def = legendary and ShipParts.Legendary[legendary]
	if not def or not def.active then
		return
	end
	local now = os.clock()
	if now < ship.activeReady then
		AnnounceService.toPlayer(player, { text = `{def.name} recharging: {math.ceil(ship.activeReady - now)}s`, seconds = 1.5 })
		return
	end
	ship.activeReady = now + def.cooldown
	local serverNow = workspace:GetServerTimeNow()
	if def.active == "dive" then
		ship.model:SetAttribute("DiveUntil", serverNow + 3)
	elseif def.active == "glide" then
		ship.model:SetAttribute("GlideUntil", serverNow + 2.5)
	elseif def.active == "beam" then
		-- Sun-King's Figurehead: a solar beam straight ahead.
		local _, forward = ShipPhysics.headingOf(ship.hull.CFrame)
		local from = ship.hull.Position + Vector3.new(0, 3, 0)
		local to = from + forward * 220
		FxService.play("light_Beam", { from = from, to = to, width = 6 })
		for model, other in byModel do
			if other ~= ship then
				local p = other.hull.Position
				local along = (p - from):Dot(forward)
				local off = ((p - from) - forward * along).Magnitude
				if along > 0 and along < 220 and off < 14 then
					ShipService.damage(model, "Mast", ship.sectionMax * 0.5, player)
				end
			end
		end
	end
end

----------------------------------------------------------------------------
-- docks, wind, upkeep

local function setupDock(dock: Instance)
	if not dock:IsA("BasePart") or dock:FindFirstChildOfClass("ProximityPrompt") then
		return
	end
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Summon ship"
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

local function ram(a: Ship, b: Ship)
	local key = if a.owner.UserId < b.owner.UserId then `{a.owner.UserId}:{b.owner.UserId}` else `{b.owner.UserId}:{a.owner.UserId}`
	local now = os.clock()
	if (ramCooldown[key] or 0) > now then
		return
	end
	local relative = (a.hull.AssemblyLinearVelocity - b.hull.AssemblyLinearVelocity).Magnitude
	if relative < 18 then
		return
	end
	ramCooldown[key] = now + 2
	local force = relative * 6
	-- The faster ship is the rammer: its bow, the target's side.
	local rammer, target = a, b
	if b.hull.AssemblyLinearVelocity.Magnitude > a.hull.AssemblyLinearVelocity.Magnitude then
		rammer, target = b, a
	end
	ShipService.damage(target.model, if rng:NextNumber() < 0.5 then "Port" else "Starboard", force, rammer.owner)
	ShipService.damage(rammer.model, "Bow", force * 0.4, target.owner)
	if target.build.legendary == "stormheart_core" then
		ShipService.damage(rammer.model, "Bow", rammer.sectionMax * #ShipParts.Sections * 0.05, target.owner)
	end
	if rammer.build.legendary == "everfrost_ram" then
		target.model:SetAttribute("RudderFrozenUntil", workspace:GetServerTimeNow() + 3)
	end
	FxService.play("physical_Explosion", { from = (a.hull.Position + b.hull.Position) / 2, radius = 6 })
end

-- Bonuses for everyone aboard (CombatService reads these through its stat providers).
local function aboardStats(player: Player): { [string]: any }?
	local ship = ShipService.aboard(player)
	if not ship then
		return nil
	end
	local stats: { [string]: any } = {}
	for _, cabin in ship.build.cabins do
		if cabin == "captains_quarters" then
			stats.damage = (stats.damage or 0) + 0.05
		elseif cabin == "navigator" then
			stats.compass = (stats.compass or 0) + 200
		end
	end
	return stats
end

local function hasCabin(build: ShipParts.ShipBuild, cabin: string): boolean
	for _, c in build.cabins do
		if c == cabin then
			return true
		end
	end
	return false
end

function ShipService.hasCabin(model: Model, cabin: string): boolean
	local ship = byModel[model]
	return ship ~= nil and hasCabin(ship.build, cabin)
end

function ShipService.capacity(build: ShipParts.ShipBuild): number
	local base = ShipParts.BaseCargo[build.hull] or 20
	local mult = 1 + ShipParts.Stats.Cargo.perRank * ((build.ranks.Cargo or 1) - 1)
	if hasCabin(build, "cargo_hold") then
		mult *= 1.5
	end
	return math.floor(base * mult)
end

function ShipService.init()
	remote = Net.get("Ship")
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

	remote.OnServerEvent:Connect(function(player, action)
		if not allow(player) then
			return
		end
		if action == "Repair" then
			repair(player)
		elseif action == "Active" then
			useActive(player)
		end
	end)

	CombatService.addStatProvider(aboardStats)

	-- Infirmary: respawn on board.
	local function hookRespawn(player: Player)
		player.CharacterAdded:Connect(function(character)
			local ship = ships[player]
			if ship and not ship.sinking and hasCabin(ship.build, "infirmary") then
				task.wait(0.5)
				if character.Parent and ship.model.Parent then
					player:SetAttribute("ServerMovedAt", os.clock()) -- not a cheat (SecurityService)
					character:PivotTo(ship.hull.CFrame * CFrame.new(0, 4, 0))
				end
			end
		end)
	end
	Players.PlayerAdded:Connect(hookRespawn)
	for _, player in Players:GetPlayers() do
		hookRespawn(player)
	end

	driftWind()
	task.spawn(function()
		while true do
			task.wait(ShipConfig.WindShiftSeconds)
			driftWind()
		end
	end)

	local idle = { throttle = 0, steer = 0, rowing = false }
	local upkeep = 0
	RunService.Heartbeat:Connect(function(dt)
		local now = os.clock()
		upkeep += dt
		local tick = upkeep >= 0.5
		if tick then
			upkeep = 0
		end

		for player, ship in ships do
			if not ship.model.Parent then
				ships[player] = nil
				byModel[ship.model] = nil
				continue
			end
			local cfg = ShipConfig.Hulls[ship.build.hull] or ShipConfig.Hulls.Skiff

			if ship.helmsman and not ship.sinking then
				-- The helmsman simulates; the server only checks.
				local horizontal = ship.hull.AssemblyLinearVelocity * Vector3.new(1, 0, 1)
				local speedMult = ship.model:GetAttribute("SpeedMult") :: number? or 1
				local limit = cfg.speed * speedMult * (1 + ShipConfig.TailwindBonus + 0.1) * ShipConfig.SpeedTolerance + 10
				if horizontal.Magnitude > limit then
					warn(`[ShipService] {ship.helmsman.Name}'s ship exceeded its speed limit; taking the helm back`)
					ship.lockedUntil = now + 3
					setOwner(ship, nil)
				elseif now >= ship.lockedUntil and ship.hull:GetNetworkOwner() ~= ship.helmsman then
					setOwner(ship, ship.helmsman)
				end
				if tick then
					roleEvent:Fire(ship.helmsman, "Helmsman")
				end
			end
			if not ship.helmsman or now < ship.lockedUntil or ship.sinking then
				ShipPhysics.step(ship.model, dt, idle, ship.state)
			end

			if tick and not ship.sinking then
				-- Flooding and fire on deck.
				local h = holes(ship)
				if h > 0 then
					for _, name in HULL_SECTIONS do
						if ship.sections[name] > 0 then
							ShipService.damage(ship.model, name, ship.sectionMax * FLOOD_DAMAGE * h * 0.5, nil)
						end
					end
				end
				if ship.burnUntil > now then
					ShipService.damage(ship.model, HULL_SECTIONS[rng:NextInteger(1, 4)], ship.sectionMax * 0.02, nil)
				end
			end
		end

		-- Ramming.
		if tick then
			local list = {}
			for _, ship in ships do
				if not ship.sinking then
					table.insert(list, ship)
				end
			end
			for i = 1, #list do
				for j = i + 1, #list do
					local a, b = list[i], list[j]
					local ca = ShipConfig.Hulls[a.build.hull] or ShipConfig.Hulls.Skiff
					local cb = ShipConfig.Hulls[b.build.hull] or ShipConfig.Hulls.Skiff
					if (a.hull.Position - b.hull.Position).Magnitude < (ca.length + cb.length) * 0.4 then
						ram(a, b)
					end
				end
			end
		end
	end)
end

return ShipService
