--!strict
--[[
	What villagers do between conversations, all on the server so every player sees the same:
	  * each has a temperament: lively ones cheer, laugh and dance; calm ones point and wave;
	    busy ones stroll their patch of town
	  * strollers walk short, safe loops near their spot (ground-checked, never into walls)
	  * they turn and wave at a player who walks up, at most once a minute per player
	  * when talked to, they face the player and gesture
	The client turns their heads toward nearby players (AmbientController).
]]

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")

local NpcStyle = require(script.Parent.NpcStyle)

local VillagerLife = {}

type Villager = {
	model: Model,
	humanoid: Humanoid,
	root: BasePart,
	home: Vector3, -- root position at its spot
	groundY: number,
	walker: boolean,
	emotes: { string },
	nextAct: number,
	busyUntil: number,
	greeted: { [Player]: number },
	rng: Random,
}

local TEMPERAMENTS = {
	lively = { "cheer", "laugh", "dance", "wave" },
	calm = { "point", "wave", "laugh" },
	busy = { "point" },
}

local villagers: { [Model]: Villager } = {}
local GREET_RANGE = 14
local WANDER = 10

local function flat(v: Vector3, y: number): Vector3
	return Vector3.new(v.X, y, v.Z)
end

local function face(v: Villager, at: Vector3)
	local pos = v.root.Position
	local look = flat(at, pos.Y)
	if (look - pos).Magnitude < 0.5 then
		return
	end
	if v.root.Anchored then
		local pivot = v.model:GetPivot().Position
		v.model:PivotTo(CFrame.lookAt(pivot, flat(at, pivot.Y)))
	else
		v.humanoid:MoveTo(pos) -- stop walking first
		v.root.CFrame = CFrame.lookAt(pos, look)
	end
end

-- A stroll target on open ground near home, or nil if the spot it tried was unsafe.
local function strollTarget(v: Villager): Vector3?
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { v.model }
	params.RespectCanCollide = true
	local a = v.rng:NextNumber(0, math.pi * 2)
	local r = v.rng:NextNumber(3, WANDER)
	local target = v.home + Vector3.new(math.cos(a) * r, 0, math.sin(a) * r)
	-- Solid ground at the same height (no cliffs, no water)...
	local down = workspace:Raycast(target + Vector3.new(0, 6, 0), Vector3.new(0, -16, 0), params)
	if not down or math.abs(down.Position.Y - v.groundY) > 1.5 then
		return nil
	end
	-- ...and nothing in the way at waist height.
	local from = v.root.Position
	local across = flat(target, from.Y) - from
	if workspace:Raycast(from, across, params) then
		return nil
	end
	return target
end

local function nearestPlayer(v: Villager, range: number): (Player?, Vector3?)
	local best, bestPos, bestDist = nil, nil, range
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") then
			local d = (root.Position - v.root.Position).Magnitude
			if d < bestDist then
				best, bestPos, bestDist = player, root.Position, d
			end
		end
	end
	return best, bestPos
end

local function tick(v: Villager, now: number)
	if not v.model:IsDescendantOf(workspace) or v.humanoid.Health <= 0 then
		return
	end
	-- A stroller that got knocked somewhere odd goes home.
	if v.walker and ((v.root.Position - v.home).Magnitude > WANDER * 3 or v.root.Position.Y < v.groundY - 6) then
		v.root.AssemblyLinearVelocity = Vector3.zero
		v.model:PivotTo(CFrame.new(v.home))
		return
	end
	local player, pos = nearestPlayer(v, GREET_RANGE)
	if player and pos and (v.greeted[player] or 0) < now - 60 then
		v.greeted[player] = now
		face(v, pos)
		NpcStyle.emote(v.humanoid, "wave")
		v.busyUntil = now + 4
		return
	end
	if now < v.nextAct or now < v.busyUntil then
		return
	end
	v.nextAct = now + v.rng:NextNumber(7, 18)
	if v.walker and v.rng:NextNumber() < 0.65 then
		local target = strollTarget(v)
		if target then
			v.humanoid:MoveTo(target)
			return
		end
	end
	if player then
		return -- someone is nearby: stay put rather than dance at them mid-chat
	end
	local emote = v.emotes[v.rng:NextInteger(1, #v.emotes)]
	NpcStyle.emote(v.humanoid, emote, if emote == "dance" then 4 else nil)
end

-- Registers a villager after its model is parented. groundY: the ground under its spot.
function VillagerLife.add(model: Model, seed: number, opts: { key: boolean, groundY: number })
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local root = model:FindFirstChild("HumanoidRootPart")
	if not humanoid or not root or not root:IsA("BasePart") then
		return
	end
	local rng = Random.new(seed)
	local roll = rng:NextNumber()
	local temperament = if opts.key then "calm" elseif roll < 0.35 then "busy" elseif roll < 0.7 then "lively" else "calm"
	local v: Villager = {
		model = model,
		humanoid = humanoid,
		root = root,
		home = root.Position,
		groundY = opts.groundY,
		walker = temperament == "busy",
		emotes = TEMPERAMENTS[temperament],
		nextAct = os.clock() + rng:NextNumber(2, 12),
		busyUntil = 0,
		greeted = setmetatable({}, { __mode = "k" }) :: any,
		rng = rng,
	}
	if v.walker then
		humanoid.WalkSpeed = rng:NextNumber(5, 7)
		root.Anchored = false
		pcall(function()
			root:SetNetworkOwner(nil) -- the server walks them; no client can drag them off
		end)
	end
	model:SetAttribute("Temperament", temperament)
	CollectionService:AddTag(model, "Villager")
	villagers[model] = v
	model.Destroying:Connect(function()
		villagers[model] = nil
	end)
end

-- Turn to the player and gesture when they start a conversation.
function VillagerLife.talk(model: Model, player: Player)
	local v = villagers[model]
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not v or not root or not root:IsA("BasePart") then
		return
	end
	local now = os.clock()
	v.greeted[player] = now
	v.busyUntil = now + 8
	face(v, root.Position)
	NpcStyle.emote(v.humanoid, if v.rng:NextNumber() < 0.5 then "wave" else "point")
end

task.spawn(function()
	while true do
		task.wait(0.5)
		local now = os.clock()
		for _, v in villagers do
			local ok, err = pcall(tick, v, now)
			if not ok then
				warn("[VillagerLife]", err)
			end
		end
	end
end)

return VillagerLife
