--!strict
--[[
	Open-world PvP (design doc, section 8).

	Flags: Freebooters, Ashen Dawn and Ledger Hunters are always flagged at sea. Everyone else
	can switch their flag on or off, with a 60-second delay. Every island's town (its inner
	part) is a safe harbour where nobody can fight. Crewmates never hurt each other.

	Bounty Ledger: defeating a flagged player raises your Bounty (Tidewardens earn Commendation
	instead). High Bounties go on the Ledger Hunter boards; Ledger Hunters who take one down
	are paid part of it. Losing costs a share of the gold you carry, never items.

	The Crucible gate stands in Port Saltmere.
]]

local Players = game:GetService("Players")
local TeleportService = game:GetService("TeleportService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local PvPConfig = require(Shared.Config.PvPConfig)
local Places = require(Shared.Config.Places)

local Store = require(script.Parent.Parent.Util.Store)
local DataService = require(script.Parent.DataService)
local ProgressionService = require(script.Parent.ProgressionService)
local CombatService = require(script.Parent.CombatService)
local AnnounceService = require(script.Parent.AnnounceService)
local CrewService = require(script.Parent.CrewService)

local PvPService = {}

local remote: RemoteEvent
local allow = Net.rateLimiter(1, 3)
local pendingToggle: { [Player]: number } = {}
local lastAttacker: { [Player]: { player: Player, at: number } } = {}

local function faction(data: DataService.PlayerData): string?
	local destiny = data.destiny
	return destiny and destiny.Faction and destiny.Faction.ids[1]
end

local function inHarbour(player: Player): boolean
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local islands = workspace:FindFirstChild("Islands")
	if not root or not islands then
		return false
	end
	for _, island in islands:GetChildren() do
		if island:IsA("Model") then
			local radius = island:GetAttribute("Radius")
			local center = island:GetPivot().Position
			if type(radius) == "number" then
				local flat = (root.Position - center) * Vector3.new(1, 0, 1)
				if flat.Magnitude <= radius / 1.15 * PvPConfig.HarbourShare then
					return true
				end
			end
		end
	end
	return false
end

-- Recomputes a player's flag state (attributes replicate to every client).
local function refresh(player: Player)
	local data = DataService.get(player)
	if not data then
		return
	end
	local f = faction(data)
	local wants = (f ~= nil and PvPConfig.AlwaysFlagged[f] == true) or data.pvp.flagOn
	-- The Crucible hub is a safe city: fighting happens in matches.
	local harbour = inHarbour(player) or Places.role() == "Crucible"
	-- Sieges and Crucible matches set their own flags.
	if player:GetAttribute("SiegeSide") or player:GetAttribute("MatchTeam") then
		return
	end
	player:SetAttribute("PvPFlag", wants and not harbour)
	player:SetAttribute("FlagWanted", wants)
	player:SetAttribute("InHarbour", harbour)
	player:SetAttribute("Bounty", data.pvp.bounty)
	player:SetAttribute("Commendation", data.pvp.commendation)
end

local function sendLedger(player: Player)
	local top = Store.top(`Bounty_S{Store.season()}`, 15)
	local list = {}
	for _, entry in top do
		table.insert(list, { userId = tonumber(entry.key), bounty = entry.value })
	end
	local data = DataService.get(player)
	remote:FireClient(player, "Ledger", {
		list = list,
		bounty = if data then data.pvp.bounty else 0,
		commendation = if data then data.pvp.commendation else 0,
		faction = if data then faction(data) else nil,
		flagOn = if data then data.pvp.flagOn else false,
	})
end

local function onKill(victim: Player, killer: Player)
	local vData, kData = DataService.get(victim), DataService.get(killer)
	if not vData or not kData or victim:GetAttribute("MatchTeam") then
		return
	end
	-- The loser drops a share of carried gold to the winner.
	local lost = math.floor(vData.gold * PvPConfig.GoldLossShare)
	if lost > 0 then
		ProgressionService.addGold(victim, -lost)
		ProgressionService.addGold(killer, lost, false, true) -- taken from the victim
	end
	local reward = PvPConfig.BountyPerKill + math.floor(vData.pvp.bounty * PvPConfig.BountySteal)
	local perks = killer:GetAttribute("CrewPerks")
	if type(perks) == "string" and string.find(perks, "bounty_hunters") then
		reward = math.floor(reward * 1.1)
	end
	local f = faction(kData)
	if f and PvPConfig.Commendation[f] then
		kData.pvp.commendation += reward
		AnnounceService.toPlayer(killer, { text = `+{reward} Commendation`, color = Color3.fromRGB(150, 200, 255), seconds = 3 })
	else
		kData.pvp.bounty += reward
		CrewService.addBounty(kData.crewId, reward)
		Store.setScore(`Bounty_S{Store.season()}`, tostring(killer.UserId), kData.pvp.bounty)
		AnnounceService.toPlayer(killer, { text = `+{reward} Bounty`, color = Color3.fromRGB(255, 200, 120), seconds = 3 })
	end
	-- Ledger Hunters cash in listed bounties.
	if f == "ledger_hunters" and vData.pvp.bounty >= PvPConfig.LedgerThreshold then
		local pay = math.floor(vData.pvp.bounty * PvPConfig.LedgerHunterReward)
		ProgressionService.addGold(killer, pay)
		AnnounceService.toAll({ text = `Ledger Hunter {killer.DisplayName} collected {victim.DisplayName}'s bounty!`, seconds = 5 })
		vData.pvp.bounty = math.floor(vData.pvp.bounty * 0.5)
		Store.setScore(`Bounty_S{Store.season()}`, tostring(victim.UserId), vData.pvp.bounty)
	end
	refresh(victim)
	refresh(killer)
end

function PvPService.init()
	remote = Net.get("PvP")
end

function PvPService.start()
	-- The rule CombatService and CannonService use for player-vs-player damage.
	CombatService.pvpRule = function(a: Player, b: Player): boolean
		local sideA, sideB = a:GetAttribute("SiegeSide"), b:GetAttribute("SiegeSide")
		if sideA ~= nil and sideB ~= nil then
			return sideA ~= sideB
		end
		local teamA, teamB = a:GetAttribute("MatchTeam"), b:GetAttribute("MatchTeam")
		if teamA ~= nil and teamB ~= nil then
			return teamA ~= teamB
		end
		if CrewService.sameCrew(a, b) then
			return false
		end
		return a:GetAttribute("PvPFlag") == true and b:GetAttribute("PvPFlag") == true
	end

	remote.OnServerEvent:Connect(function(player, action)
		if not allow(player) then
			return
		end
		local data = DataService.get(player)
		if not data then
			return
		end
		if action == "Toggle" then
			local f = faction(data)
			if f and PvPConfig.AlwaysFlagged[f] then
				AnnounceService.toPlayer(player, { text = "Your faction is always flagged at sea.", seconds = 3 })
				return
			end
			local target = not data.pvp.flagOn
			pendingToggle[player] = os.clock() + PvPConfig.ToggleDelay
			AnnounceService.toPlayer(player, { text = `Flag turns {if target then "ON" else "OFF"} in {PvPConfig.ToggleDelay} seconds.`, seconds = 4 })
			task.delay(PvPConfig.ToggleDelay, function()
				if pendingToggle[player] and os.clock() >= pendingToggle[player] - 0.1 then
					pendingToggle[player] = nil
					data.pvp.flagOn = target
					refresh(player)
					AnnounceService.toPlayer(player, { text = `PvP flag {if target then "ON" else "OFF"}.`, color = Color3.fromRGB(255, 180, 120), seconds = 3 })
				end
			end)
		elseif action == "Ledger" then
			sendLedger(player)
		end
	end)

	-- Who landed the last hit on each player, for kill credit.
	CombatService.Damaged:Connect(function(target: Humanoid, attacker: Humanoid?)
		local victim = Players:GetPlayerFromCharacter(target.Parent)
		local killer = attacker and Players:GetPlayerFromCharacter(attacker.Parent)
		if victim and killer and victim ~= killer then
			lastAttacker[victim] = { player = killer, at = os.clock() }
		end
	end)
	local function hook(player: Player)
		player.CharacterAdded:Connect(function(character)
			local humanoid = character:WaitForChild("Humanoid", 10) :: Humanoid?
			if humanoid then
				humanoid.Died:Connect(function()
					local last = lastAttacker[player]
					lastAttacker[player] = nil
					if last and os.clock() - last.at < 10 and last.player.Parent == Players then
						onKill(player, last.player)
					end
				end)
			end
		end)
	end
	Players.PlayerAdded:Connect(hook)
	for _, player in Players:GetPlayers() do
		hook(player)
	end
	Players.PlayerRemoving:Connect(function(player)
		pendingToggle[player] = nil
		lastAttacker[player] = nil
	end)

	task.spawn(function()
		while true do
			task.wait(1)
			for _, player in Players:GetPlayers() do
				refresh(player)
			end
		end
	end)

	-- The Crucible gate in Port Saltmere.
	task.defer(function()
		local islands = workspace:FindFirstChild("Islands")
		local saltmere = islands and islands:FindFirstChild("Port Saltmere")
		if not saltmere then
			return
		end
		local at = saltmere:GetPivot().Position + Vector3.new(-30, 5, 20)
		local gate = Instance.new("Part")
		gate.Name = "CrucibleGate"
		gate.Anchored = true
		gate.Size = Vector3.new(14, 18, 2)
		gate.CFrame = CFrame.new(at + Vector3.new(0, 9, 0))
		gate.Material = Enum.Material.Neon
		gate.Color = Color3.fromRGB(255, 120, 60)
		gate.Transparency = 0.4
		gate.CanCollide = false
		gate.Parent = saltmere
		local prompt = Instance.new("ProximityPrompt")
		prompt.ActionText = "Enter the Crucible"
		prompt.ObjectText = "Crucible Gate"
		prompt.HoldDuration = 1
		prompt.RequiresLineOfSight = false
		prompt.Parent = gate
		prompt.Triggered:Connect(function(player)
			if Places.Ids.Crucible == 0 then
				AnnounceService.toPlayer(player, { text = "The Crucible place isn't published yet (set its ID in Places.luau).", seconds = 4 })
				return
			end
			pcall(TeleportService.TeleportAsync, TeleportService, Places.Ids.Crucible, { player })
		end)
	end)
end

return PvPService
