--!strict
--[[
	Security and moderation (design doc, section 11).
	  * The client only sends intents; every outcome is decided on the server (see each service).
	  * Server-side speed and teleport checks. Characters that jump far without the server
	    moving them are put back; repeated anomalies go to the "ReviewQueue_v1" store.
	  * Player reports: the report, the last chat lines of both players and their recent trades
	    are saved together for review.
	Systems that move players on purpose set the "ServerMovedAt" attribute (os.clock()).
]]

local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local TextChatService = game:GetService("TextChatService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net = require(ReplicatedStorage:WaitForChild("Shared").Net)

local Store = require(script.Parent.Parent.Util.Store)
local AnnounceService = require(script.Parent.AnnounceService)

local SecurityService = {}

local remote: RemoteEvent
local allowReport = Net.rateLimiter(0.05, 2) -- a couple of reports, then one every 20 s

type Track = { pos: Vector3, at: number, strikes: number, firstStrike: number }
local tracks: { [Player]: Track } = {}
local chatLog: { [number]: { { t: number, text: string } } } = {}

local CHECK_EVERY = 0.5
local TELEPORT_STUDS = 250
local GRACE = 3 -- seconds after a server move
local STRIKES_TO_REVIEW = 5

function SecurityService.markMoved(player: Player)
	player:SetAttribute("ServerMovedAt", os.clock())
end

local function review(player: Player, kind: string, detail: { [string]: any })
	task.spawn(function()
		Store.update("ReviewQueue_v1", `{kind}:{player.UserId}:{os.time()}`, function()
			return { kind = kind, userId = player.UserId, name = player.Name, t = os.time(), detail = detail }
		end)
	end)
end

local function check(player: Player, track: Track, now: number)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = humanoid and humanoid.RootPart
	if not humanoid or not root or humanoid.Health <= 0 then
		return
	end
	local pos = root.Position
	local dt = now - track.at
	local previous = track.pos
	local moved = (pos - previous).Magnitude
	track.pos, track.at = pos, now

	-- Exempt: seated (ships move fast), recent server moves, falling.
	local servedAt = player:GetAttribute("ServerMovedAt")
	if humanoid.SeatPart or (type(servedAt) == "number" and now - servedAt < GRACE) then
		return
	end
	-- How far physics says they moved, against how far they actually moved.
	local physics = (root.AssemblyLinearVelocity * dt * Vector3.new(1, 0, 1)).Magnitude
	local allowed = math.max(humanoid.WalkSpeed * 2.5, 70) * dt + 20 -- dashes and knockbacks fit inside this
	if moved > TELEPORT_STUDS then
		-- A teleport the server didn't make: put them back.
		root.CFrame = CFrame.new(previous)
		track.pos = previous
		track.strikes += 1
	elseif moved > allowed and physics < moved * 0.5 then
		track.strikes += 1
	end
	if track.strikes == 1 then
		track.firstStrike = now
	end
	if track.strikes >= STRIKES_TO_REVIEW then
		if now - track.firstStrike < 60 then
			review(player, "movement", { strikes = track.strikes, last = tostring(pos) })
		end
		track.strikes = 0
	end
end

local function onReport(reporter: Player, payload: any)
	if type(payload) ~= "table" or type(payload.userId) ~= "number" or not allowReport(reporter) then
		return
	end
	local reason = if type(payload.reason) == "string" then string.sub(payload.reason, 1, 300) else ""
	local id = HttpService:GenerateGUID(false)
	local record = {
		t = os.time(),
		reporter = reporter.UserId,
		target = payload.userId,
		reason = reason,
		chatTarget = chatLog[payload.userId] or {},
		chatReporter = chatLog[reporter.UserId] or {},
		server = game.JobId,
	}
	task.spawn(function()
		Store.update("Reports_v1", id, function()
			return record
		end)
	end)
	AnnounceService.toPlayer(reporter, { text = "Thanks. Your report was sent to the moderators.", seconds = 4 })
end

function SecurityService.init()
	remote = Net.get("Report")
end

function SecurityService.start()
	remote.OnServerEvent:Connect(onReport)

	local function hook(player: Player)
		player.CharacterAdded:Connect(function(character)
			SecurityService.markMoved(player)
			local root = character:WaitForChild("HumanoidRootPart", 10) :: BasePart?
			if root then
				tracks[player] = { pos = root.Position, at = os.clock(), strikes = 0, firstStrike = 0 }
			end
		end)
	end
	Players.PlayerAdded:Connect(hook)
	for _, p in Players:GetPlayers() do
		hook(p)
	end
	Players.PlayerRemoving:Connect(function(player)
		tracks[player] = nil
		chatLog[player.UserId] = nil
	end)

	-- Keep the last 30 chat lines per player for reports (default chat channels).
	task.spawn(function()
		local channels = TextChatService:WaitForChild("TextChannels", 30)
		if not channels then
			return
		end
		local function watch(channel: Instance)
			if channel:IsA("TextChannel") then
				channel.ShouldDeliverCallback = function(message: TextChatMessage, _target: TextSource)
					local source = message.TextSource
					if source then
						local list = chatLog[source.UserId] or {}
						chatLog[source.UserId] = list
						if #list == 0 or list[#list].text ~= message.Text then
							table.insert(list, { t = os.time(), text = message.Text })
							while #list > 30 do
								table.remove(list, 1)
							end
						end
					end
					return true
				end
			end
		end
		for _, channel in channels:GetChildren() do
			watch(channel)
		end
		channels.ChildAdded:Connect(watch)
	end)

	task.spawn(function()
		while true do
			task.wait(CHECK_EVERY)
			local now = os.clock()
			for player, track in tracks do
				pcall(check, player, track, now)
			end
		end
	end)
end

return SecurityService
