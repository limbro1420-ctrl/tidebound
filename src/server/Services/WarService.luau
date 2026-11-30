--!strict
--[[
	Crew wars (design doc, section 6).

	Declaration: costs treasury gold and opens a 24-hour preparation window (3 minutes in
	Studio). The defender can accept, or pay tribute to decline, which isn't allowed if the
	attacker holds fewer towers than the defender. An unanswered war is accepted.
	Siege: when the window ends, members of both crews get a call to arms and teleport into
	a reserved server of the Raid place, where SiegeService runs the 45-minute battle.

	Wars live in the "Wars_v1" store; each crew record lists its wars.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local TeleportService = game:GetService("TeleportService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local CrewConfig = require(Shared.Config.CrewConfig)
local Places = require(Shared.Config.Places)

local Store = require(script.Parent.Parent.Util.Store)
local Islands = require(script.Parent.Parent.World.Islands)
local DataService = require(script.Parent.DataService)
local CrewService = require(script.Parent.CrewService)
local AnnounceService = require(script.Parent.AnnounceService)

local STORE = "Wars_v1"

export type War = {
	id: string,
	attacker: string,
	defender: string,
	attackerName: string,
	defenderName: string,
	tower: string?,
	declared: number,
	siegeAt: number,
	state: string, -- prep | accepted | declined | done
	reserve: string?,
	result: string?,
	score: { attacker: number, defender: number }?,
}

local WarService = {}

local remote: RemoteEvent
local allow = Net.rateLimiter(2, 4)
local wars: { [string]: War } = {}

local function prepSeconds(): number
	return if RunService:IsStudio() then 180 else CrewConfig.WarPrepHours * 3600
end

local function load(id: string): War?
	local war = Store.get(STORE, id)
	if type(war) == "table" then
		wars[id] = war
		return war
	end
	return nil
end

local function crewWars(crewId: string): { War }
	local crew = CrewService.get(crewId) :: any
	local list = {}
	for _, id in (crew and crew.wars) or {} do
		local war = wars[id] or load(id)
		if war then
			table.insert(list, war)
		end
	end
	return list
end

local function active(crewId: string): War?
	for _, war in crewWars(crewId) do
		if war.state == "prep" or war.state == "accepted" then
			return war
		end
	end
	return nil
end

local function rank(player: Player, crewId: string): string?
	local crew = CrewService.get(crewId)
	local m = crew and crew.members[tostring(player.UserId)]
	return m and m.rank
end

local function canWar(player: Player, crewId: string): boolean
	local crew = CrewService.get(crewId)
	local m = crew and crew.members[tostring(player.UserId)]
	if not crew or not m then
		return false
	end
	return m.rank == "Captain" or (crew.ranks[m.rank] and crew.ranks[m.rank].perms.war == true)
end

local function send(player: Player)
	local crewId = player:GetAttribute("CrewId")
	local list = {}
	if type(crewId) == "string" then
		for _, war in crewWars(crewId) do
			table.insert(list, {
				id = war.id,
				vs = if war.attacker == crewId then war.defenderName else war.attackerName,
				attacking = war.attacker == crewId,
				state = war.state,
				siegeIn = war.siegeAt - os.time(),
				result = war.result,
				tower = war.tower,
			})
		end
	end
	remote:FireClient(player, "Wars", { list = list })
end

local function notifyCrews(war: War)
	for _, player in Players:GetPlayers() do
		local crewId = player:GetAttribute("CrewId")
		if crewId == war.attacker or crewId == war.defender then
			send(player)
		end
	end
end

local handlers: { [string]: (Player, any) -> () } = {}

handlers.List = function(player)
	send(player)
end

handlers.Declare = function(player, p)
	local crewId = player:GetAttribute("CrewId")
	if type(crewId) ~= "string" or not canWar(player, crewId) or type(p.name) ~= "string" then
		return
	end
	local targetId = Store.get("CrewNames_v1", string.lower(p.name))
	local attacker, defender = CrewService.get(crewId), type(targetId) == "string" and CrewService.get(targetId)
	if not attacker or not defender or targetId == crewId then
		remote:FireClient(player, "Error", { message = "No crew by that name." })
		return
	end
	if active(crewId) or active(defender.id) then
		remote:FireClient(player, "Error", { message = "One of the crews is already at war." })
		return
	end
	local cost = CrewConfig.WarCostPerLevel * attacker.level
	local id = HttpService:GenerateGUID(false)
	local paid = CrewService.mutate(crewId, function(c)
		if c.treasury < cost then
			return false
		end
		c.treasury -= cost
		local any = c :: any
		any.wars = any.wars or {}
		table.insert(any.wars, id)
		table.insert(c.ledger, { t = os.time(), who = player.Name, what = `War on {defender.name}`, amount = -cost })
		return true
	end)
	if not paid then
		remote:FireClient(player, "Error", { message = `Declaring war costs {cost} gold from the treasury.` })
		return
	end
	local war: War = {
		id = id,
		attacker = crewId,
		defender = defender.id,
		attackerName = attacker.name,
		defenderName = defender.name,
		tower = defender.towers[1],
		declared = os.time(),
		siegeAt = os.time() + prepSeconds(),
		state = "prep",
	}
	Store.update(STORE, id, function()
		return war
	end)
	wars[id] = war
	CrewService.mutate(defender.id, function(c)
		local any = c :: any
		any.wars = any.wars or {}
		table.insert(any.wars, id)
		return true
	end)
	AnnounceService.crossServer({ text = `[{attacker.tag}] {attacker.name} has declared war on [{defender.tag}] {defender.name}!`, color = Color3.fromRGB(255, 120, 100), seconds = 7 })
	notifyCrews(war)
end

handlers.Respond = function(player, p)
	local war = type(p.war) == "string" and (wars[p.war] or load(p.war))
	if not war or war.state ~= "prep" or not canWar(player, war.defender) then
		return
	end
	if p.accept then
		Store.update(STORE, war.id, function(old)
			if type(old) ~= "table" or old.state ~= "prep" then
				return nil
			end
			old.state = "accepted"
			return old
		end)
		war.state = "accepted"
	else
		local attacker, defender = CrewService.get(war.attacker), CrewService.get(war.defender)
		if not attacker or not defender then
			return
		end
		if #attacker.towers < #defender.towers then
			remote:FireClient(player, "Error", { message = "You can't pay tribute to a crew holding fewer towers than you." })
			return
		end
		local tribute = math.floor(defender.treasury * CrewConfig.TributeShare)
		CrewService.mutate(war.defender, function(c)
			c.treasury -= tribute
			table.insert(c.ledger, { t = os.time(), who = player.Name, what = `Tribute to {attacker.name}`, amount = -tribute })
			return true
		end)
		CrewService.mutate(war.attacker, function(c)
			c.treasury += tribute
			table.insert(c.ledger, { t = os.time(), who = "War", what = `Tribute from {defender.name}`, amount = tribute })
			return true
		end)
		Store.update(STORE, war.id, function(old)
			if type(old) ~= "table" then
				return nil
			end
			old.state = "declined"
			return old
		end)
		war.state = "declined"
	end
	notifyCrews(war)
end

-- Reserves the siege server once (first writer wins) and returns its access code.
local function reserve(war: War): string?
	if war.reserve then
		return war.reserve
	end
	local placeId = Places.Ids.Raid
	if placeId == 0 then
		return nil
	end
	local ok, code = pcall(TeleportService.ReserveServer, TeleportService, placeId)
	if not ok then
		return nil
	end
	local stored = Store.update(STORE, war.id, function(old)
		if type(old) ~= "table" then
			return nil
		end
		old.reserve = old.reserve or code
		return old
	end)
	if stored then
		wars[war.id] = stored
		return stored.reserve
	end
	return nil
end

handlers.Join = function(player, p)
	local war = type(p.war) == "string" and (wars[p.war] or load(p.war))
	local crewId = player:GetAttribute("CrewId")
	if not war or (crewId ~= war.attacker and crewId ~= war.defender) then
		return
	end
	if war.state ~= "accepted" or os.time() < war.siegeAt or os.time() > war.siegeAt + CrewConfig.SiegeMinutes * 60 then
		remote:FireClient(player, "Error", { message = "The siege isn't open." })
		return
	end
	local code = reserve(war)
	if not code then
		remote:FireClient(player, "Error", { message = "The Raid place isn't published yet (set its ID in Places.luau)." })
		return
	end
	local options = Instance.new("TeleportOptions")
	options.ReservedServerAccessCode = code
	options:SetTeleportData({
		war = war.id,
		side = if crewId == war.attacker then "attacker" else "defender",
		returnSea = Islands.currentSea(),
	})
	pcall(TeleportService.TeleportAsync, TeleportService, Places.Ids.Raid, { player }, options)
end

function WarService.init()
	remote = Net.get("War")
end

function WarService.start()
	remote.OnServerEvent:Connect(function(player, action, payload)
		if type(action) == "string" and allow(player) and handlers[action] then
			handlers[action](player, if type(payload) == "table" then payload else {})
		end
	end)

	-- Unanswered wars are accepted when the window closes; then the call to arms goes out.
	local called: { [string]: boolean } = {}
	task.spawn(function()
		while true do
			task.wait(15)
			local now = os.time()
			for _, player in Players:GetPlayers() do
				local crewId = player:GetAttribute("CrewId")
				local war = type(crewId) == "string" and active(crewId)
				if war and now >= war.siegeAt and now <= war.siegeAt + CrewConfig.SiegeMinutes * 60 then
					if war.state == "prep" then
						Store.update(STORE, war.id, function(old)
							if type(old) == "table" and old.state == "prep" then
								old.state = "accepted"
							end
							return old
						end)
						war.state = "accepted"
					end
					local key = `{war.id}:{player.UserId}`
					if not called[key] then
						called[key] = true
						remote:FireClient(player, "SiegeReady", { war = war.id, vs = if crewId == war.attacker then war.defenderName else war.attackerName })
					end
				end
			end
		end
	end)

	DataService.Loaded:Connect(function(player: Player)
		task.wait(2)
		send(player)
	end)
end

function WarService.get(id: string): War?
	return wars[id] or load(id)
end

function WarService.finish(id: string, winner: string, score: { attacker: number, defender: number })
	Store.update(STORE, id, function(old)
		if type(old) ~= "table" then
			return nil
		end
		old.state = "done"
		old.result = winner
		old.score = score
		return old
	end)
	local war = wars[id]
	if war then
		war.state = "done"
		war.result = winner
	end
end

return WarService
