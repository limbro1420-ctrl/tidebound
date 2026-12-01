--!strict
--[[
	Data self-test. Runs by itself when you press Play in Studio (init.server), and from the
	command bar:
		require(game.ServerScriptService.Server.Dev.SelfTest)()

	Checks that the game's data hangs together: every Sea Discipline and fruit has its five
	abilities, levels always need positive XP, enemies and islands point at things that exist,
	game passes and shop items are well formed, and thousands of Destiny and fruit rolls run
	without an error. Returns the failures (empty when everything passes) and prints a summary.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Abilities = require(Shared.Config.Abilities)
local Progression = require(Shared.Config.Progression)
local Enemies = require(Shared.Config.Enemies)
local EconomyConfig = require(Shared.Config.EconomyConfig)
local FruitConfig = require(Shared.Config.FruitConfig)
local IslandStyle = require(Shared.Config.IslandStyle)
local DestinyRoller = require(Shared.Rolls.DestinyRoller)
local FruitRoller = require(Shared.Rolls.FruitRoller)
local Islands = require(script.Parent.Parent.World.Islands)

return function(): { string }
	local failures: { string } = {}
	local passed = 0
	local function check(ok: any, message: string)
		if ok then
			passed += 1
		else
			table.insert(failures, message)
		end
	end

	-- Abilities: every slot filled, numbers sane, ids unique.
	local seen: { [string]: string } = {}
	local function ability(a: any, where: string, needsEnergy: boolean)
		check(type(a) == "table", `{where}: missing ability`)
		if type(a) ~= "table" then
			return
		end
		check(type(a.id) == "string" and a.id ~= "", `{where}: ability without an id`)
		check(type(a.name) == "string" and a.name ~= "", `{where} ({a.id}): no name`)
		check(type(a.cooldown) == "number" and a.cooldown > 0, `{where} ({a.id}): cooldown must be above 0`)
		if needsEnergy then
			check(type(a.energy) == "number" and a.energy >= 0, `{where} ({a.id}): energy must be a number`)
		end
		if a.id then
			check(seen[a.id] == nil or seen[a.id] == where, `ability id {a.id} is used twice ({seen[a.id]} and {where})`)
			seen[a.id] = where
		end
	end
	for _, name in Abilities.DisciplineOrder do
		local d = Abilities.Disciplines[name]
		check(d ~= nil, `Sea Discipline {name} is listed but not defined`)
		check(Abilities.DisciplineNames[name] ~= nil, `Sea Discipline {name} has no display name`)
		if d then
			ability(d.basic, `discipline {name} basic`, false)
			check(#d.abilities == 5, `discipline {name} has {#d.abilities} abilities (needs 5)`)
			for i, a in d.abilities do
				ability(a, `discipline {name} slot {i}`, true)
			end
			if d.pass then
				check(EconomyConfig.gamePass(d.pass) ~= nil, `discipline {name} needs pass {d.pass}, which isn't in EconomyConfig.GamePasses`)
			end
		end
	end
	for id, fruit in Abilities.Fruits do
		check(FruitConfig.Fruits[id] ~= nil, `Abilities has fruit {id} but FruitConfig doesn't`)
		check(#fruit.abilities == 5, `fruit {id} has {#fruit.abilities} abilities (needs 5)`)
		for i, a in fruit.abilities do
			ability(a, `fruit {id} slot {i}`, true)
		end
		ability(fruit.ultimate, `fruit {id} ultimate`, true)
	end
	for id in FruitConfig.Fruits do
		check(Abilities.Fruits[id] ~= nil, `FruitConfig has fruit {id} but Abilities doesn't`)
	end

	-- Progression curves: every level needs a positive amount of XP.
	for level = 1, Progression.MaxLevel - 1 do
		local need = Progression.xpToNext(level)
		if not (type(need) == "number" and need > 0) then
			check(false, `xpToNext({level}) = {need}`)
			break
		end
	end
	for level = 1, Progression.MaxMastery - 1 do
		local need = Progression.masteryXpToNext(level)
		if not (type(need) == "number" and need > 0) then
			check(false, `masteryXpToNext({level}) = {need}`)
			break
		end
	end
	for level = 1, Progression.MaxDiscipline - 1 do
		local need = Progression.disciplineXpToNext(level)
		if not (type(need) == "number" and need > 0) then
			check(false, `disciplineXpToNext({level}) = {need}`)
			break
		end
	end
	passed += 3

	-- Enemies.
	for id, def in Enemies.List do
		check(type(def.level) == "number" and def.level >= 1, `enemy {id}: bad level`)
		check(type(def.scale) == "number" and def.scale > 0, `enemy {id}: bad scale`)
		check(def.basic ~= nil, `enemy {id}: no basic attack`)
		for _, drop in def.drops or {} do
			check(type(drop.item) == "string" and type(drop.chance) == "number" and drop.chance > 0 and drop.chance <= 1, `enemy {id}: bad drop {drop.item}`)
		end
	end

	-- Islands: biomes, enemies and bosses that exist; every sea's islands defined.
	for key, spec in Islands.Islands do
		check(IslandStyle.Biomes[spec.biome] ~= nil, `island {key}: unknown biome {spec.biome}`)
		for _, enemyId in spec.enemies or {} do
			check(Enemies.List[enemyId] ~= nil, `island {key}: unknown enemy {enemyId}`)
		end
		if spec.boss then
			check(Enemies.List[spec.boss] ~= nil, `island {key}: unknown boss {spec.boss}`)
		end
	end
	for seaKey, sea in Islands.Seas do
		for _, key in sea.islands do
			check(Islands.Islands[key] ~= nil, `sea {seaKey}: island {key} isn't defined`)
		end
	end

	-- Shop, game passes and recipes.
	local passKeys: { [string]: boolean } = {}
	for _, pass in EconomyConfig.GamePasses do
		check(not passKeys[pass.key], `game pass {pass.key} is listed twice`)
		passKeys[pass.key] = true
		check(type(pass.id) == "number" and pass.id >= 0 and pass.id % 1 == 0, `game pass {pass.key}: id must be a whole number (0 until created)`)
		check(type(pass.robux) == "number" and pass.robux > 0, `game pass {pass.key}: price missing`)
		check(type(pass.name) == "string" and type(pass.text) == "string", `game pass {pass.key}: name or text missing`)
	end
	local shopIds: { [string]: boolean } = {}
	for _, item in EconomyConfig.Shop do
		check(not shopIds[item.id], `shop item {item.id} is listed twice`)
		shopIds[item.id] = true
		check(item.price > 0, `shop item {item.id}: price must be above 0`)
	end
	for _, recipe in EconomyConfig.Recipes do
		for item, n in recipe.inputs do
			check(type(n) == "number" and n > 0, `recipe {recipe.id}: input {item} needs a count above 0`)
		end
	end

	-- Rolls: thousands of Destiny and fruit rolls without an error.
	local ok, err = pcall(function()
		local rng = Random.new(7)
		local pity = DestinyRoller.newPity()
		for _ = 1, 2000 do
			DestinyRoller.rollAll(rng, pity)
		end
		for _ = 1, 2000 do
			local rarity = FruitRoller.rollRarity(rng, "Temple", false, false, false)
			FruitRoller.pickFruit(rng, rarity)
		end
	end)
	check(ok, `rolls failed: {err}`)

	if #failures == 0 then
		print(`[Tidebound] Self-test: all {passed} checks passed.`)
	else
		warn(`[Tidebound] Self-test: {#failures} failed, {passed} passed.`)
		for _, f in failures do
			warn("  " .. f)
		end
	end
	return failures
end
