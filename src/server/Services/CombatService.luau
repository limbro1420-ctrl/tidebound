--!strict
--[[
	Combat (design doc, sections 7 and 11). The server decides every hit.

	Clients send intents only: ("Cast", { slot = 1..5 | "ult" | "basic", aim = Vector3 }).
	The server checks the slot is unlocked, the cooldown, Energy, stun and range, then resolves
	the ability with server-side hit tests (2.5 studs of slack stands in for full lag
	compensation for now). The caster plays the effect locally; everyone else hears about it via FxService.

	Combatants are player characters and NPC models tagged "Enemy" (EnemyService).
	Damage = base x level scale x (1 + attacker bonuses) x (1 + target vulnerability).
	Burdens are rules applied here, by name (see Abilities.luau).

	Also here: Energy, buffs, slows, burns, the 2.5 s stun-lock cap, fruit mastery 1–400 with the
	Resonance Point tree (respec at any Relic Shrine), and Sea Discipline levels.
]]

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local Lighting = game:GetService("Lighting")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local Abilities = require(Shared.Config.Abilities)
local Progression = require(Shared.Config.Progression)
local Waves = require(Shared.Ocean.Waves)

local DataService = require(script.Parent.DataService)
local ProgressionService = require(script.Parent.ProgressionService)
local FxService = require(script.Parent.FxService)
local AnnounceService = require(script.Parent.AnnounceService)
local NpcStyle = require(script.Parent.Parent.World.NpcStyle)

type Ability = Abilities.Ability
type Stats = Abilities.Stats

type Buff = { id: string, stats: Stats, expires: number, transform: boolean }
type Dot = { dps: number, expires: number, source: Humanoid? }
type Slow = { amount: number, expires: number }

type Info = {
	humanoid: Humanoid,
	player: Player?,
	npcLevel: number?,
	buffs: { Buff },
	slows: { Slow },
	dots: { Dot },
	stuns: { { at: number, length: number } },
	stunnedUntil: number,
	blindUntil: number,
	damageFrom: { [any]: number }, -- Player or "npc" -> damage dealt
	lastHitBy: { ability: Ability, at: number }?,
}

local CombatService = {}

local remote: RemoteEvent
local allowCast = Net.rateLimiter(12, 16)
local allowMisc = Net.rateLimiter(4, 8)

local infos: { [Humanoid]: Info } = {}
local energy: { [Player]: number } = {}
local cooldowns: { [Player]: { [string]: number } } = {}
local ultUsedThisLife: { [Player]: boolean } = {}
local history: { [Player]: { { t: number, cf: CFrame, hp: number } } } = {}

local SLACK = 2.5
local MIRROR_WINDOW = 10
local SHRINE_TAG = "RelicShrine"
local SHRINE_RADIUS = 25

----------------------------------------------------------------------------
-- combatants

local function infoOf(humanoid: Humanoid): Info
	local info = infos[humanoid]
	if not info then
		info = {
			humanoid = humanoid,
			player = Players:GetPlayerFromCharacter(humanoid.Parent),
			npcLevel = nil,
			buffs = {},
			slows = {},
			dots = {},
			stuns = {},
			stunnedUntil = 0,
			blindUntil = 0,
			damageFrom = {},
			lastHitBy = nil,
		}
		infos[humanoid] = info
		humanoid.AncestryChanged:Connect(function()
			if not humanoid:IsDescendantOf(game) then
				infos[humanoid] = nil
			end
		end)
	end
	return info :: Info
end

function CombatService.register(humanoid: Humanoid, npcLevel: number?)
	infoOf(humanoid).npcLevel = npcLevel
end

local function rootOf(humanoid: Humanoid): BasePart?
	return humanoid.RootPart
end

local function alive(humanoid: Humanoid?): boolean
	return humanoid ~= nil and humanoid.Health > 0 and humanoid:IsDescendantOf(workspace) and humanoid.RootPart ~= nil
end

local function levelOf(info: Info): number
	if workspace:GetAttribute("NormalizedStats") then
		return Progression.MaxLevel -- ranked: everyone at 250 (section 8)
	end
	if info.player then
		return ProgressionService.level(info.player)
	end
	return info.npcLevel or 1
end

local function allCombatants(): { Humanoid }
	local list = {}
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if humanoid and alive(humanoid) then
			table.insert(list, humanoid)
		end
	end
	for _, model in CollectionService:GetTagged("Enemy") do
		local humanoid = model:FindFirstChildOfClass("Humanoid")
		if humanoid and alive(humanoid) then
			table.insert(list, humanoid)
		end
	end
	return list
end

-- PvP rules are set by PvPService; by default players can't hurt each other unless both are flagged.
CombatService.pvpRule = function(a: Player, b: Player): boolean
	return a:GetAttribute("PvPFlag") == true and b:GetAttribute("PvPFlag") == true
end

function CombatService.hostile(a: Humanoid, b: Humanoid): boolean
	if a == b then
		return false
	end
	local pa, pb = infoOf(a).player, infoOf(b).player
	-- Siege objectives belong to a side: only the other side can damage them.
	local sideA = if pa then pa:GetAttribute("SiegeSide") else (a.Parent and a.Parent:GetAttribute("SiegeSide"))
	local sideB = if pb then pb:GetAttribute("SiegeSide") else (b.Parent and b.Parent:GetAttribute("SiegeSide"))
	if sideA ~= nil and sideB ~= nil then
		return sideA ~= sideB
	end
	if pa and pb then
		return CombatService.pvpRule(pa, pb)
	end
	return (pa ~= nil) ~= (pb ~= nil) -- player vs NPC
end

local function allied(a: Humanoid, b: Humanoid): boolean
	return a ~= b and not CombatService.hostile(a, b) and (infoOf(a).player ~= nil) == (infoOf(b).player ~= nil)
end

----------------------------------------------------------------------------
-- stats

local function fruitOf(player: Player?): string?
	if not player then
		return nil
	end
	local data = DataService.get(player)
	return if data then data.fruit.eaten else nil
end

local function addStats(into: { [string]: any }, stats: Stats?, scale: number?)
	if not stats then
		return
	end
	local k = scale or 1
	for key, value in stats :: any do
		if type(value) == "number" then
			into[key] = (into[key] or 0) + value * k
		elseif value == true then
			into[key] = true
		end
	end
end

-- Other systems add situational stats for players (ship cabins, crew perks, meals, gear).
local providers: { (Player) -> { [string]: any }? } = {}
function CombatService.addStatProvider(provider: (Player) -> { [string]: any }?)
	table.insert(providers, provider)
end

-- Every stat source for a combatant: passive, mastery tree, buffs, transforms and providers.
function CombatService.statsOf(humanoid: Humanoid): { [string]: any }
	local info = infoOf(humanoid)
	local total: { [string]: any } = {}
	if info.player and not workspace:GetAttribute("NormalizedStats") then
		for _, provider in providers do
			local ok, extra = pcall(provider, info.player)
			if ok and extra then
				addStats(total, extra)
			end
		end
	end
	local fruit = fruitOf(info.player)
	if fruit then
		local resonance = Abilities.Fruits[fruit]
		local data = info.player and DataService.get(info.player)
		local mastery = data and data.mastery[fruit]
		if resonance then
			-- Awakening changes the passive: its stats grow by half.
			addStats(total, resonance.passive.stats, if mastery and mastery.awakened then 1.5 else 1)
		end
		if mastery and not workspace:GetAttribute("NormalizedStats") then
			for nodeId, rank in mastery.nodes do
				local node = Abilities.findNode(nodeId)
				if node then
					addStats(total, node.perRank, rank)
				end
			end
		end
	end
	local now = os.clock()
	for _, buff in info.buffs do
		if buff.expires > now then
			addStats(total, buff.stats)
		end
	end
	return total
end

local function isTransformed(info: Info): boolean
	local now = os.clock()
	for _, buff in info.buffs do
		if buff.transform and buff.expires > now then
			return true
		end
	end
	return false
end

local function isNight(): boolean
	return Lighting.ClockTime < 6 or Lighting.ClockTime >= 18
end

local function islandBiomeAt(position: Vector3): string?
	local islands = workspace:FindFirstChild("Islands")
	if not islands then
		return nil
	end
	for _, island in islands:GetChildren() do
		if island:IsA("Model") then
			local pivot = island:GetPivot().Position
			local radius = island:GetAttribute("Radius")
			if type(radius) == "number" and (Vector3.new(position.X, 0, position.Z) - Vector3.new(pivot.X, 0, pivot.Z)).Magnitude <= radius then
				local biome = island:GetAttribute("Biome")
				return if type(biome) == "string" then biome else nil
			end
		end
	end
	return nil
end

local HOT_BIOMES = { desert = true, volcanic = true }

local function enclosed(root: BasePart): boolean
	local params = RaycastParams.new()
	params.FilterDescendantsInstances = { root.Parent :: Instance }
	return workspace:Raycast(root.Position, Vector3.new(0, 40, 0), params) ~= nil
end

-- Burden and passive rules that depend on the moment (time of day, terrain, form).
local function situationalDamage(info: Info): number
	local fruit = fruitOf(info.player)
	local root = rootOf(info.humanoid)
	if not fruit or not root then
		return 0
	end
	local resonance = Abilities.Fruits[fruit]
	local rule = resonance and resonance.burden.rule
	local bonus = 0
	if fruit == "duskveil" and isNight() then
		bonus += 0.1
	end
	if rule == "daylightWeak" and Lighting.ClockTime >= 7 and Lighting.ClockTime < 17 then
		bonus -= resonance.burden.value or 0
	elseif rule == "moonbound" then
		if isNight() then
			bonus += resonance.burden.value or 0
		elseif Lighting.ClockTime >= 11 and Lighting.ClockTime < 13 then
			bonus -= resonance.burden.value or 0
		end
	elseif rule == "enclosedWeak" and enclosed(root) then
		bonus -= resonance.burden.value or 0
	end
	return bonus
end

local function moveMultiplier(info: Info, stats: { [string]: any }): number
	local mult = 1 + (stats.move or 0)
	local fruit = fruitOf(info.player)
	local root = rootOf(info.humanoid)
	if fruit and root then
		local resonance = Abilities.Fruits[fruit]
		local rule = resonance and resonance.burden.rule
		local biome = islandBiomeAt(root.Position)
		if rule == "sandSlow" and biome == "desert" then
			mult -= resonance.burden.value or 0
		elseif rule == "hotSlow" and biome and HOT_BIOMES[biome] then
			mult -= resonance.burden.value or 0
		end
	end
	local now = os.clock()
	local slow = 0
	for _, s in info.slows do
		if s.expires > now then
			slow = math.max(slow, s.amount)
		end
	end
	return math.max(0.1, mult * (1 - slow))
end

local function refreshBody(info: Info)
	local humanoid = info.humanoid
	if not alive(humanoid) then
		return
	end
	local stats = CombatService.statsOf(humanoid)
	local now = os.clock()
	local stunned = info.stunnedUntil > now

	if info.player then
		local maxHealth = Progression.maxHealth(levelOf(info)) * (1 + (stats.maxHealth or 0))
		if math.abs(humanoid.MaxHealth - maxHealth) > 0.5 then
			local ratio = humanoid.Health / math.max(humanoid.MaxHealth, 1)
			humanoid.MaxHealth = maxHealth
			humanoid.Health = math.min(maxHealth, ratio * maxHealth)
		end
		humanoid.WalkSpeed = if stunned then 0 else Progression.BaseWalkSpeed * moveMultiplier(info, stats)
		humanoid.UseJumpPower = false
		humanoid.JumpHeight = if stunned or stats.noJump then 0 else 7.2 * (1 + (stats.jump or 0))
		info.player:SetAttribute("NoCannons", stats.noCannons == true)
		local sailing = if info.player:GetAttribute("Pass_FastSailing") == true then 0.2 else 0
		info.player:SetAttribute("ShipSpeedBonus", (stats.shipSpeed or 0) + sailing)
		info.player:SetAttribute("CompassBonus", stats.compass or 0)
	else
		local base = humanoid:GetAttribute("BaseWalkSpeed")
		local speed = if type(base) == "number" then base else 14
		humanoid.WalkSpeed = if stunned then 0 else speed * moveMultiplier(info, stats)
	end
	humanoid:SetAttribute("Stunned", stunned)
end

----------------------------------------------------------------------------
-- damage and effects

local function push(humanoid: Humanoid, velocity: Vector3)
	local info = infoOf(humanoid)
	if info.player then
		remote:FireClient(info.player, "Push", { velocity = velocity })
	else
		local root = rootOf(humanoid)
		if root then
			root.AssemblyLinearVelocity += velocity
		end
	end
end

local function applyStun(info: Info, length: number)
	local now = os.clock()
	local recent = 0
	for i = #info.stuns, 1, -1 do
		local s = info.stuns[i]
		if now - s.at > Progression.StunWindowSeconds then
			table.remove(info.stuns, i)
		else
			recent += s.length
		end
	end
	local allowed = math.min(length, Progression.MaxStunWindow - recent)
	if allowed <= 0.05 then
		return
	end
	table.insert(info.stuns, { at = now, length = allowed })
	info.stunnedUntil = math.max(info.stunnedUntil, now + allowed)
	refreshBody(info)
end

local function applyEffects(source: Humanoid, target: Humanoid, effects: Abilities.Effects?, center: Vector3)
	if not effects then
		return
	end
	local info = infoOf(target)
	local now = os.clock()
	local root = rootOf(target)
	if effects.stun then
		applyStun(info, effects.stun)
	end
	if effects.slow then
		table.insert(info.slows, { amount = effects.slow, expires = now + (effects.slowTime or 1.5) })
	end
	if effects.burn then
		table.insert(info.dots, { dps = effects.burn, expires = now + (effects.burnTime or 2), source = source })
	end
	if effects.blind then
		info.blindUntil = math.max(info.blindUntil, now + effects.blind)
		if info.player then
			remote:FireClient(info.player, "Blind", { seconds = effects.blind })
		end
	end
	if root and effects.knockback then
		local away = (root.Position - center) * Vector3.new(1, 0, 1)
		local dir = if away.Magnitude > 0.1 then away.Unit else Vector3.xAxis
		push(target, dir * effects.knockback + Vector3.new(0, effects.knockback * 0.4, 0))
	end
	if root and effects.pull then
		local toward = (center - root.Position) * Vector3.new(1, 0, 1)
		if toward.Magnitude > 3 then
			push(target, toward.Unit * effects.pull)
		end
	end
	refreshBody(info)
end

local function addMasteryXp(player: Player, amount: number)
	local data = DataService.get(player)
	local fruit = data and data.fruit.eaten
	if not data or not fruit then
		return
	end
	local m = data.mastery[fruit]
	if not m then
		m = { level = 1, xp = 0, nodes = {}, awakened = false }
		data.mastery[fruit] = m
	end
	local cap = if m.awakened then Progression.MaxMastery else Progression.MasteryCapBeforeAwakening
	if m.level >= cap then
		return
	end
	local perks = player:GetAttribute("CrewPerks")
	if type(perks) == "string" and string.find(perks, "mastery_boost") then
		amount *= 1.05
	end
	if player:GetAttribute("Pass_DoubleMastery") == true then
		amount *= 2
	end
	m.xp += amount
	local before = m.level
	while m.level < cap and m.xp >= Progression.masteryXpToNext(m.level) do
		m.xp -= Progression.masteryXpToNext(m.level)
		m.level += 1
	end
	if m.level ~= before then
		for slot, unlock in Progression.AbilityUnlocks do
			if before < unlock and m.level >= unlock then
				local ability = Abilities.Fruits[fruit].abilities[slot]
				AnnounceService.toPlayer(player, { text = `New ability: {ability.name}`, color = Abilities.ElementColors[ability.element] })
			end
		end
		if before < Progression.UltimateUnlock and m.level >= Progression.UltimateUnlock then
			AnnounceService.toPlayer(player, { text = `Ultimate unlocked: {Abilities.Fruits[fruit].ultimate.name}`, color = Color3.fromRGB(255, 220, 110), seconds = 6 })
		end
		CombatService.sendProfile(player)
	end
end

local function addDisciplineXp(player: Player, amount: number)
	local data = DataService.get(player)
	if not data then
		return
	end
	local d = data.disciplines[data.discipline]
	if not d or d.level >= Progression.MaxDiscipline then
		return
	end
	if player:GetAttribute("Pass_DoubleMastery") == true then
		amount *= 2
	end
	d.xp += amount
	local before = d.level
	while d.level < Progression.MaxDiscipline and d.xp >= Progression.disciplineXpToNext(d.level) do
		d.xp -= Progression.disciplineXpToNext(d.level)
		d.level += 1
	end
	if d.level ~= before then
		CombatService.sendProfile(player)
	end
end

local damagedEvent = Instance.new("BindableEvent")
CombatService.Damaged = damagedEvent.Event -- (target: Humanoid, attacker: Humanoid?, amount, source: string)

-- source: "ability" | "discipline" | "burn" | "cannon" | "npc" | other systems' tags
function CombatService.dealDamage(attacker: Humanoid?, target: Humanoid, base: number, source: string, ability: Ability?, element: string?): number
	if not alive(target) then
		return 0
	end
	-- Raid mechanics: shielded bosses take nothing; puzzle pylons only break to their element.
	local model = target.Parent
	if model and model:GetAttribute("Shielded") == true then
		return 0
	end
	local needs = model and model:GetAttribute("RequiresElement")
	if type(needs) == "string" and element ~= needs then
		return 0
	end
	local tInfo = infoOf(target)
	local tStats = CombatService.statsOf(target)
	local scale = 1
	local outgoing = 0
	if attacker then
		local aInfo = infoOf(attacker)
		scale = Progression.damageScale(levelOf(aInfo))
		local aStats = CombatService.statsOf(attacker)
		outgoing = (aStats.damage or 0) + situationalDamage(aInfo)
		if source == "discipline" and aInfo.player and not fruitOf(aInfo.player) then
			outgoing += Progression.UnboundBonus -- "Unbound" (section 7)
		end
	end
	local incoming = tStats.damageTaken or 0
	local tFruit = fruitOf(tInfo.player)
	if tFruit and element then
		local burden = Abilities.Fruits[tFruit] and Abilities.Fruits[tFruit].burden
		if burden and burden.rule == "weakTo" and (element == "ice" or element == "water") then
			incoming += burden.value or 0
		end
	end
	if source == "cannon" then
		incoming += tStats.cannonTaken or 0
	end

	local amount = base * scale * math.max(0.1, 1 + outgoing) * math.max(0.1, 1 + incoming)
	if source ~= "burn" then
		amount = math.max(1, math.floor(amount + 0.5)) -- burns tick in fractions
	end
	local wasAlive = target.Health > 0
	target:TakeDamage(amount)

	local key: any = if attacker and infoOf(attacker).player then infoOf(attacker).player else "npc"
	tInfo.damageFrom[key] = (tInfo.damageFrom[key] or 0) + amount
	if ability and tInfo.player then
		tInfo.lastHitBy = { ability = ability, at = os.clock() }
	end

	local aPlayer = attacker and infoOf(attacker).player
	if aPlayer and wasAlive and target.Health <= 0 then
		addMasteryXp(aPlayer, Progression.MasteryXpPerKill)
	end
	if aPlayer and source ~= "burn" then
		energy[aPlayer] = math.min(Progression.MaxEnergy, (energy[aPlayer] or 0) + Progression.EnergyOnHit)
		if source == "discipline" then
			addDisciplineXp(aPlayer, Progression.MasteryXpPerHit)
		elseif source == "ability" then
			addMasteryXp(aPlayer, Progression.MasteryXpPerHit)
		end
		-- Passive on-hit effects (Kindled, Frostbite...).
		local fruit = fruitOf(aPlayer)
		local passive = fruit and Abilities.Fruits[fruit] and Abilities.Fruits[fruit].passive
		if passive and passive.onHit and source ~= "burn" then
			applyEffects(attacker :: Humanoid, target, passive.onHit, (rootOf(attacker :: Humanoid) :: BasePart).Position)
		end
	end
	local tRoot = rootOf(target)
	if tRoot and source ~= "burn" then
		FxService.play(`{element or "physical"}_Hit`, { from = tRoot.Position, amount = amount, crit = amount >= target.MaxHealth * 0.15 })
	end
	damagedEvent:Fire(target, attacker, amount, source)
	return amount
end

CombatService.applyEffects = applyEffects

function CombatService.elementOf(player: Player): string
	local fruit = fruitOf(player)
	local resonance = fruit and Abilities.Fruits[fruit]
	return if resonance then resonance.element else "physical"
end

function CombatService.contributions(target: Humanoid): { [any]: number }
	return infoOf(target).damageFrom
end

function CombatService.heal(target: Humanoid, share: number)
	if alive(target) then
		target.Health = math.min(target.MaxHealth, target.Health + target.MaxHealth * share)
	end
end

function CombatService.isStunned(humanoid: Humanoid): boolean
	return infoOf(humanoid).stunnedUntil > os.clock()
end

function CombatService.isBlind(humanoid: Humanoid): boolean
	return infoOf(humanoid).blindUntil > os.clock()
end

----------------------------------------------------------------------------
-- hit tests

local function distanceToSegment(p: Vector3, a: Vector3, b: Vector3): number
	local ab = b - a
	local len2 = ab:Dot(ab)
	if len2 < 1e-6 then
		return (p - a).Magnitude
	end
	local t = math.clamp((p - a):Dot(ab) / len2, 0, 1)
	return (p - (a + ab * t)).Magnitude
end

local function worldParams(): RaycastParams
	local params = RaycastParams.new()
	local ignore: { Instance } = {}
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(ignore, player.Character)
		end
	end
	for _, name in { "Enemies", "Fx", "RelicFruits", "Ships", "Ocean" } do
		local f = workspace:FindFirstChild(name)
		if f then
			table.insert(ignore, f)
		end
	end
	params.FilterDescendantsInstances = ignore
	return params
end

-- Stops a path at the first wall.
local function clipPath(from: Vector3, to: Vector3): Vector3
	local hit = workspace:Raycast(from, to - from, worldParams())
	return if hit then hit.Position - (to - from).Unit * 2 else to
end

local function targetsWhere(caster: Humanoid, test: (Vector3) -> boolean): { Humanoid }
	local found = {}
	for _, humanoid in allCombatants() do
		if CombatService.hostile(caster, humanoid) then
			local root = rootOf(humanoid)
			if root and test(root.Position) then
				table.insert(found, humanoid)
			end
		end
	end
	return found
end

----------------------------------------------------------------------------
-- ability kinds

type Cast = {
	caster: Humanoid,
	root: BasePart,
	ability: Ability,
	aim: Vector3,
	dir: Vector3,
	strength: number,
	source: string,
}

local function hitAll(cast: Cast, targets: { Humanoid }, center: Vector3, damage: number?)
	for _, target in targets do
		local d = damage or cast.ability.damage
		if d and d > 0 then
			CombatService.dealDamage(cast.caster, target, d * cast.strength, cast.source, cast.ability, cast.ability.element)
		end
		applyEffects(cast.caster, target, cast.ability.effects, center)
	end
end

local function buffTargets(cast: Cast, includeSelf: boolean): { Humanoid }
	local list = {}
	if includeSelf then
		table.insert(list, cast.caster)
	end
	if cast.ability.allies or cast.ability.kind == "Heal" or cast.ability.kind == "Rewind" then
		for _, humanoid in allCombatants() do
			local root = rootOf(humanoid)
			if root and allied(cast.caster, humanoid) and (root.Position - cast.root.Position).Magnitude <= (cast.ability.radius or 20) then
				table.insert(list, humanoid)
			end
		end
	end
	return list
end

local function selfHealBlocked(caster: Humanoid): boolean
	local fruit = fruitOf(infoOf(caster).player)
	return fruit ~= nil and Abilities.Fruits[fruit] ~= nil and Abilities.Fruits[fruit].burden.rule == "noSelfHeal"
end

local Executors: { [string]: (Cast) -> () } = {}

Executors.Strike = function(cast)
	local a = cast.ability
	local center = cast.root.Position + cast.dir * (a.range or 8) * 0.5
	local radius = (a.radius or 8) + SLACK
	local targets = targetsWhere(cast.caster, function(pos)
		local offset = (pos - cast.root.Position) * Vector3.new(1, 0, 1)
		if offset.Magnitude < 4 then
			return true
		end
		return (pos - center).Magnitude <= radius and offset.Unit:Dot(cast.dir) > 0.25
	end)
	hitAll(cast, targets, cast.root.Position)
end

Executors.Nova = function(cast)
	local radius = (cast.ability.radius or 12) + SLACK
	local origin = cast.root.Position
	hitAll(cast, targetsWhere(cast.caster, function(pos)
		return (pos - origin).Magnitude <= radius
	end), origin)
end

Executors.Beam = function(cast)
	local a = cast.ability
	local from = cast.root.Position + Vector3.new(0, 1.5, 0)
	local to = clipPath(from, from + (cast.aim - from).Unit * (a.range or 80))
	local half = (a.width or 2) / 2 + SLACK
	hitAll(cast, targetsWhere(cast.caster, function(pos)
		return distanceToSegment(pos, from, to) <= half
	end), cast.root.Position)
end

Executors.Projectile = function(cast)
	local a = cast.ability
	local from = cast.root.Position + Vector3.new(0, 1.5, 0)
	local dir = (cast.aim - from).Unit
	local speed = a.speed or 150
	local maxDist = a.range or 120
	local half = (a.width or 2) / 2 + SLACK
	task.spawn(function()
		local travelled = 0
		local pos = from
		local params = worldParams()
		while travelled < maxDist do
			local step = math.min(speed * (1 / 30), maxDist - travelled)
			local nextPos = pos + dir * step
			local wall = workspace:Raycast(pos, dir * step, params)
			local stopAt = if wall then wall.Position else nextPos
			local direct = targetsWhere(cast.caster, function(p)
				return distanceToSegment(p, pos, stopAt) <= half
			end)
			if #direct > 0 or wall then
				local impact = if #direct > 0 then (rootOf(direct[1]) :: BasePart).Position else stopAt
				if a.radius then
					local r = a.radius + SLACK
					hitAll(cast, targetsWhere(cast.caster, function(p)
						return (p - impact).Magnitude <= r
					end), impact)
				elseif #direct > 0 then
					hitAll(cast, { direct[1] }, impact)
				end
				return
			end
			pos = nextPos
			travelled += step
			task.wait(1 / 30)
			if not cast.caster:IsDescendantOf(workspace) then
				return
			end
		end
	end)
end

Executors.Zone = function(cast)
	local a = cast.ability
	local center = cast.aim
	local radius = (a.radius or 12) + SLACK
	local ticks = math.max(1, math.floor((a.duration or 1) / (a.tick or 0.5)))
	task.spawn(function()
		for i = 1, ticks do
			hitAll(cast, targetsWhere(cast.caster, function(pos)
				return (pos * Vector3.new(1, 0, 1) - center * Vector3.new(1, 0, 1)).Magnitude <= radius and math.abs(pos.Y - center.Y) < radius
			end), center)
			if i < ticks then
				task.wait(a.tick or 0.5)
			end
		end
	end)
end

Executors.Dash = function(cast)
	local a = cast.ability
	local from = cast.root.Position
	local to = clipPath(from, from + cast.dir * (a.range or 30))
	local half = (a.width or 5) / 2 + SLACK
	local targets = targetsWhere(cast.caster, function(pos)
		return distanceToSegment(pos, from, to) <= half
	end)
	local mover = infoOf(cast.caster).player
	if mover then
		mover:SetAttribute("ServerMovedAt", os.clock()) -- not a cheat (SecurityService)
	end
	cast.root.CFrame = CFrame.lookAt(to, to + cast.dir)
	hitAll(cast, targets, to)
end

local function addBuff(target: Humanoid, ability: Ability, transform: boolean, strength: number)
	local info = infoOf(target)
	local stats: { [string]: any } = {}
	addStats(stats, ability.stats, strength)
	table.insert(info.buffs, {
		id = ability.id,
		stats = stats,
		expires = os.clock() + (ability.duration or 5),
		transform = transform,
	})
	if transform and target.Parent then
		local highlight = Instance.new("Highlight")
		highlight.Name = "FormGlow"
		highlight.FillColor = Abilities.ElementColors[ability.element] or Color3.new(1, 1, 1)
		highlight.FillTransparency = 0.6
		highlight.OutlineColor = highlight.FillColor
		highlight.DepthMode = Enum.HighlightDepthMode.Occluded
		-- Abyssal Leviathan's burden: visible from far away (always on top).
		local fruit = fruitOf(info.player)
		if fruit and Abilities.Fruits[fruit] and Abilities.Fruits[fruit].burden.rule == "longCooldown" then
			highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
		end
		highlight.Parent = target.Parent
		task.delay(ability.duration or 5, function()
			highlight:Destroy()
		end)
	end
	refreshBody(info)
end

Executors.Buff = function(cast)
	for _, target in buffTargets(cast, true) do
		addBuff(target, cast.ability, false, cast.strength)
	end
end

Executors.Transform = function(cast)
	addBuff(cast.caster, cast.ability, true, cast.strength)
end

Executors.Heal = function(cast)
	local blocked = selfHealBlocked(cast.caster)
	for _, target in buffTargets(cast, not blocked) do
		CombatService.heal(target, (cast.ability.heal or 0.1) * cast.strength)
	end
end

Executors.Reveal = function(cast)
	local player = infoOf(cast.caster).player
	if player then
		remote:FireClient(player, "Reveal", { radius = cast.ability.radius or 600, seconds = cast.ability.duration or 10 })
	end
end

Executors.Rewind = function(cast)
	-- Rewinds the nearest ally (never yourself: Chronotide's burden) to 3 s ago.
	local best: Player? = nil
	local bestDist = cast.ability.radius or 40
	for _, humanoid in buffTargets(cast, false) do
		local p = infoOf(humanoid).player
		local root = rootOf(humanoid)
		if p and root then
			local d = (root.Position - cast.root.Position).Magnitude
			if d <= bestDist then
				best, bestDist = p, d
			end
		end
	end
	local snaps = best and history[best]
	if not best or not snaps then
		return
	end
	local target = os.clock() - 3
	for i = #snaps, 1, -1 do
		local snap = snaps[i]
		if snap.t <= target then
			local character = best.Character
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			if humanoid and alive(humanoid) then
				best:SetAttribute("ServerMovedAt", os.clock()) -- not a cheat (SecurityService)
				local rewindRoot = humanoid.RootPart :: BasePart
				rewindRoot.CFrame = snap.cf
				humanoid.Health = math.max(humanoid.Health, math.min(humanoid.MaxHealth, snap.hp))
				FxService.play("arcane_Buff", { from = snap.cf.Position, radius = 6 })
			end
			return
		end
	end
end

local executeAbility: (Humanoid, Ability, Vector3, number, string) -> ()

Executors.Mirror = function(cast)
	local info = infoOf(cast.caster)
	local last = info.lastHitBy
	if not last or os.clock() - last.at > MIRROR_WINDOW or last.ability.kind == "Mirror" then
		return
	end
	local fruit = fruitOf(info.player)
	local strength = 0.7
	if fruit and Abilities.Fruits[fruit] then
		strength = Abilities.Fruits[fruit].burden.value or 0.7
	end
	executeAbility(cast.caster, last.ability, cast.aim, strength, "ability")
end

executeAbility = function(caster: Humanoid, ability: Ability, aim: Vector3, strength: number, source: string)
	local root = rootOf(caster)
	if not root then
		return
	end
	-- Keep the aim inside the ability's range.
	local reach = ability.range or ability.radius or 20
	local offset = aim - root.Position
	if offset.Magnitude > reach then
		aim = root.Position + offset.Unit * reach
	end
	local flat = (aim - root.Position) * Vector3.new(1, 0, 1)
	local dir = if flat.Magnitude > 0.1 then flat.Unit else root.CFrame.LookVector * Vector3.new(1, 0, 1)
	if dir.Magnitude < 0.1 then
		dir = -Vector3.zAxis
	end
	local cast: Cast = {
		caster = caster,
		root = root,
		ability = ability,
		aim = aim,
		dir = dir.Unit,
		strength = strength,
		source = source,
	}
	local executor = Executors[ability.kind]
	if executor then
		executor(cast)
	end

	-- Everyone but a predicting caster sees the effect.
	local player = infoOf(caster).player
	local fxTo = if ability.kind == "Dash" then root.Position else aim
	FxService.play(ability.fx or `{ability.element}_{ability.kind}`, {
		from = if ability.kind == "Dash" then root.Position - dir * (ability.range or 20) else root.Position,
		to = fxTo,
		radius = ability.radius,
		width = ability.width,
		duration = ability.duration,
		speed = ability.speed,
		hostile = player == nil,
		tint = if player then player:GetAttribute("VfxTint") else nil, -- cosmetic VFX tints
	}, ability.kind, player)
end

-- NPCs and bosses use the same abilities (EnemyService).
function CombatService.npcCast(caster: Humanoid, ability: Ability, aim: Vector3)
	if alive(caster) and not CombatService.isStunned(caster) then
		executeAbility(caster, ability, aim, 1, "npc")
	end
end

----------------------------------------------------------------------------
-- player casting

-- The player's Sea Discipline, falling back to Blade if it needs a game pass they don't own.
local function disciplineOf(player: Player, data: DataService.PlayerData)
	local def = Abilities.Disciplines[data.discipline]
	if not def or (def.pass and player:GetAttribute(`Pass_{def.pass}`) ~= true) then
		data.discipline = "blade"
		def = Abilities.Disciplines.blade
	end
	return def
end

local function abilityFor(player: Player, slot: any): (Ability?, string?, string?)
	local data = DataService.get(player)
	if not data then
		return nil, nil, "No data."
	end
	local discipline = disciplineOf(player, data)
	if slot == "basic" then
		return discipline.basic, "discipline", nil
	end
	local fruit = data.fruit.eaten
	if slot == "ult2" then
		-- The Awakening's second ultimate.
		local m = fruit and data.mastery[fruit]
		if not fruit or not m or not m.awakened or m.level < 350 then
			return nil, nil, "Awaken this fruit and reach mastery 350 for a second ultimate."
		end
		local base = Abilities.Fruits[fruit].ultimate
		local awakened = table.clone(base) :: any
		awakened.id = base.id .. "_awakened"
		awakened.name = base.name .. " (Awakened)"
		awakened.damage = (base.damage or 0) * 1.3
		awakened.fx = `{base.element}_AwakenedUlt`
		return awakened, "ability", nil
	end
	if slot == "ult" then
		if not fruit then
			return nil, nil, "Eat a Relic Fruit to unlock an ultimate."
		end
		local m = data.mastery[fruit]
		if not m or m.level < Progression.UltimateUnlock then
			return nil, nil, `Ultimate unlocks at mastery {Progression.UltimateUnlock}.`
		end
		return Abilities.Fruits[fruit].ultimate, "ability", nil
	end
	if type(slot) ~= "number" or slot % 1 ~= 0 or slot < 1 or slot > 5 then
		return nil, nil, nil
	end
	if fruit then
		local m = data.mastery[fruit]
		local level = if m then m.level else 1
		if level < Progression.AbilityUnlocks[slot] then
			return nil, nil, `Unlocks at mastery {Progression.AbilityUnlocks[slot]}.`
		end
		return Abilities.Fruits[fruit].abilities[slot], "ability", nil
	end
	local d = data.disciplines[data.discipline] or { level = 1, xp = 0 }
	if d.level < Progression.DisciplineUnlocks[slot] then
		return nil, nil, `Unlocks at {data.discipline} level {Progression.DisciplineUnlocks[slot]}.`
	end
	return discipline.abilities[slot], "discipline", nil
end

local function onCast(player: Player, payload: any)
	if type(payload) ~= "table" or typeof(payload.aim) ~= "Vector3" then
		return
	end
	local aim: Vector3 = payload.aim
	if aim.X ~= aim.X or aim.Magnitude > 1e6 then -- NaN or absurd
		return
	end
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid or not alive(humanoid) then
		return
	end
	local info = infoOf(humanoid)
	if info.stunnedUntil > os.clock() then
		return
	end
	local ability, source, err = abilityFor(player, payload.slot)
	if not ability or not source then
		if err then
			remote:FireClient(player, "Error", { message = err })
		end
		return
	end

	local data = DataService.get(player) :: DataService.PlayerData
	local fruit = data.fruit.eaten
	local resonance = fruit and Abilities.Fruits[fruit]
	local rule = resonance and resonance.burden.rule
	local isUlt = payload.slot == "ult" or payload.slot == "ult2"

	if isUlt and rule == "ultOncePerLife" and ultUsedThisLife[player] then
		remote:FireClient(player, "Error", { message = "Once per life." })
		return
	end
	if ability.kind == "Transform" and rule == "formNoCannons" then
		local seat = humanoid.SeatPart
		if seat and seat.Name == "Cannon" then
			return
		end
	end

	local now = os.clock()
	local cds = cooldowns[player] or {}
	cooldowns[player] = cds
	if (cds[ability.id] or 0) > now + 0.1 then
		return
	end

	local cost = ability.energy
	if rule == "landTransformCost" and ability.kind == "Transform" and (humanoid.RootPart :: BasePart).Position.Y > Waves.SeaLevel + 3 then
		cost *= 1 + (resonance.burden.value or 0.5)
	end
	if (energy[player] or 0) < cost then
		remote:FireClient(player, "Error", { message = "Not enough Energy." })
		return
	end

	local stats = CombatService.statsOf(humanoid)
	local cooldown = ability.cooldown * math.max(0.5, 1 + (stats.cooldown or 0))
	if rule == "longCooldown" and (isUlt or ability.kind == "Transform") then
		cooldown *= 1 + (resonance.burden.value or 0.5)
	end

	energy[player] = (energy[player] or 0) - cost
	cds[ability.id] = now + cooldown
	if isUlt then
		ultUsedThisLife[player] = true
	end
	remote:FireClient(player, "Cooldown", { id = ability.id, seconds = cooldown })

	executeAbility(humanoid, ability, aim, 1, source)
end

----------------------------------------------------------------------------
-- mastery tree and disciplines

local function pointsFor(m: DataService.Mastery): (number, number)
	local earned = math.min(80, math.floor(m.level / Progression.MasteryPerPoint))
	local spent = 0
	for _, rank in m.nodes do
		spent += rank
	end
	return earned, spent
end

local function nearShrine(player: Player): boolean
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root then
		return false
	end
	for _, shrine in CollectionService:GetTagged(SHRINE_TAG) do
		if shrine:IsA("BasePart") and (shrine.Position - root.Position).Magnitude <= SHRINE_RADIUS then
			return true
		end
	end
	-- The Destiny shrine is a Relic Shrine too.
	for _, shrine in CollectionService:GetTagged("DestinyShrine") do
		if shrine:IsA("BasePart") and (shrine.Position - root.Position).Magnitude <= SHRINE_RADIUS then
			return true
		end
	end
	return false
end

function CombatService.sendProfile(player: Player)
	local data = DataService.get(player)
	if not data then
		return
	end
	local fruit = data.fruit.eaten
	local mastery = nil
	if fruit then
		local m = data.mastery[fruit] or { level = 1, xp = 0, nodes = {}, awakened = false }
		local earned, spent = pointsFor(m)
		mastery = {
			level = m.level,
			xp = m.xp,
			next = Progression.masteryXpToNext(m.level),
			points = earned - spent,
			nodes = m.nodes,
			awakened = m.awakened,
		}
	end
	remote:FireClient(player, "Profile", {
		fruit = fruit,
		mastery = mastery,
		discipline = data.discipline,
		disciplines = data.disciplines,
		maxEnergy = Progression.MaxEnergy,
	})
end

local miscHandlers: { [string]: (Player, DataService.PlayerData, any) -> () } = {
	Profile = function(player)
		CombatService.sendProfile(player)
	end,

	SetDiscipline = function(player, data, payload)
		local name = type(payload) == "table" and payload.name
		local def = type(name) == "string" and Abilities.Disciplines[name]
		if not def then
			return
		end
		if def.pass and player:GetAttribute(`Pass_{def.pass}`) ~= true then
			AnnounceService.toPlayer(player, { text = `{Abilities.DisciplineNames[name] or name} needs its game pass (Shop).`, color = Color3.fromRGB(255, 200, 120), seconds = 3 })
			return
		end
		data.discipline = name
		if not data.disciplines[name] then
			data.disciplines[name] = { level = 1, xp = 0 }
		end
		NpcStyle.equipWeapon(player.Character, name)
		CombatService.sendProfile(player)
	end,

	Spend = function(player, data, payload)
		local nodeId = type(payload) == "table" and payload.node
		local fruit = data.fruit.eaten
		if type(nodeId) ~= "string" or not fruit then
			return
		end
		local node, _, index = Abilities.findNode(nodeId)
		local m = data.mastery[fruit]
		if not node or not index or not m then
			return
		end
		local need = 100 + (index - 1) * 25
		if m.level < need then
			remote:FireClient(player, "Error", { message = `Needs mastery {need}.` })
			return
		end
		local earned, spent = pointsFor(m)
		local rank = m.nodes[nodeId] or 0
		if earned - spent < 1 or rank >= node.maxRank then
			return
		end
		m.nodes[nodeId] = rank + 1
		CombatService.sendProfile(player)
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if humanoid then
			refreshBody(infoOf(humanoid))
		end
	end,

	Respec = function(player, data)
		local fruit = data.fruit.eaten
		if not fruit or not data.mastery[fruit] then
			return
		end
		if not nearShrine(player) then
			remote:FireClient(player, "Error", { message = "Respec at a Relic Shrine." })
			return
		end
		data.mastery[fruit].nodes = {}
		CombatService.sendProfile(player)
	end,
}

----------------------------------------------------------------------------
-- lifecycle

local function onCharacter(player: Player, character: Model)
	local humanoid = character:WaitForChild("Humanoid", 10) :: Humanoid?
	if not humanoid then
		return
	end
	energy[player] = Progression.MaxEnergy
	ultUsedThisLife[player] = false
	history[player] = {}
	local info = infoOf(humanoid)
	info.player = player
	task.defer(refreshBody, info)
	humanoid.Health = humanoid.MaxHealth
	-- The Sea Discipline's weapon in hand (once the save has loaded).
	task.spawn(function()
		local data = DataService.waitFor(player)
		if data and character.Parent then
			NpcStyle.equipWeapon(character, disciplineOf(player, data) and data.discipline)
		end
	end)
end

function CombatService.init()
	remote = Net.get("Combat")
end

function CombatService.start()
	remote.OnServerEvent:Connect(function(player, action, payload)
		if action == "Cast" then
			if allowCast(player) then
				onCast(player, payload)
			end
		elseif type(action) == "string" and allowMisc(player) then
			local handler = miscHandlers[action]
			local data = DataService.get(player)
			if handler and data then
				handler(player, data, payload)
			end
		end
	end)

	local function hook(player: Player)
		player.CharacterAdded:Connect(function(character)
			onCharacter(player, character)
		end)
		if player.Character then
			task.spawn(onCharacter, player, player.Character)
		end
	end
	Players.PlayerAdded:Connect(hook)
	for _, player in Players:GetPlayers() do
		hook(player)
	end
	Players.PlayerRemoving:Connect(function(player)
		energy[player] = nil
		cooldowns[player] = nil
		ultUsedThisLife[player] = nil
		history[player] = nil
	end)
	DataService.Loaded:Connect(function(player: Player)
		CombatService.sendProfile(player)
	end)

	-- 10 Hz upkeep: energy, regen, burns, expiries, body stats, rewind history.
	local acc, historyAcc = 0, 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		historyAcc += dt
		if acc < 0.1 then
			return
		end
		local step = acc
		acc = 0
		local now = os.clock()

		for player, value in energy do
			local character = player.Character
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			if humanoid then
				local stats = CombatService.statsOf(humanoid)
				local regen = Progression.EnergyRegen * (1 + (stats.energyRegen or 0)) - (stats.energyDrain or 0)
				energy[player] = math.clamp(value + regen * step, 0, Progression.MaxEnergy)
				-- Sun-King: when the drain empties Energy, the form ends.
				if (stats.energyDrain or 0) > 0 and energy[player] <= 0 then
					local info = infoOf(humanoid)
					for _, buff in info.buffs do
						if buff.transform then
							buff.expires = now
						end
					end
					local glow = character and character:FindFirstChild("FormGlow")
					if glow then
						glow:Destroy()
					end
				end
				if (stats.regen or 0) > 0 then
					CombatService.heal(humanoid, (stats.regen :: number) * step)
				end
			end
			player:SetAttribute("Energy", math.floor(energy[player]))
		end

		for humanoid, info in infos do
			if not alive(humanoid) then
				continue
			end
			for i = #info.dots, 1, -1 do
				local dot = info.dots[i]
				if dot.expires <= now then
					table.remove(info.dots, i)
				else
					CombatService.dealDamage(dot.source, humanoid, dot.dps * step, "burn", nil, "fire")
				end
			end
			for i = #info.buffs, 1, -1 do
				if info.buffs[i].expires <= now then
					table.remove(info.buffs, i)
				end
			end
			for i = #info.slows, 1, -1 do
				if info.slows[i].expires <= now then
					table.remove(info.slows, i)
				end
			end
			refreshBody(info)
		end

		if historyAcc >= 0.25 then
			historyAcc = 0
			for player, snaps in history do
				local character = player.Character
				local humanoid = character and character:FindFirstChildOfClass("Humanoid")
				local root = humanoid and humanoid.RootPart
				if humanoid and root then
					table.insert(snaps, { t = now, cf = root.CFrame, hp = humanoid.Health })
					while #snaps > 20 do
						table.remove(snaps, 1)
					end
				end
			end
		end
	end)
end

return CombatService
