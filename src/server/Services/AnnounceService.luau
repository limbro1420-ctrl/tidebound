--!strict
-- Banners for every player in this server, or in every server through MessagingService
-- (Mythical fruit spawns, Mythical destinies). Clients render them in BannerUi.

local MessagingService = game:GetService("MessagingService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

local Net = require(ReplicatedStorage:WaitForChild("Shared").Net)

local TOPIC = "Tidebound_Announce"

export type Banner = { text: string, color: Color3?, seconds: number? }

local AnnounceService = {}

local remote: RemoteEvent

function AnnounceService.init()
	remote = Net.get("Announce")
end

function AnnounceService.toAll(banner: Banner)
	remote:FireAllClients(banner)
end

function AnnounceService.toPlayer(player: Player, banner: Banner)
	remote:FireClient(player, banner)
end

function AnnounceService.toPlayers(players: { Player }, banner: Banner)
	for _, player in players do
		remote:FireClient(player, banner)
	end
end

-- Shows here at once, and asks every other server to show it too.
function AnnounceService.crossServer(banner: Banner)
	AnnounceService.toAll(banner)
	task.spawn(function()
		local color = banner.color or Color3.new(1, 1, 1)
		local ok, err = pcall(MessagingService.PublishAsync, MessagingService, TOPIC, {
			text = banner.text,
			rgb = { color.R, color.G, color.B },
			seconds = banner.seconds,
			jobId = game.JobId,
		})
		if not ok then
			warn("[AnnounceService] publish failed:", err)
		end
	end)
end

function AnnounceService.start()
	task.spawn(function()
		local ok, err = pcall(MessagingService.SubscribeAsync, MessagingService, TOPIC, function(message)
			local data = message.Data
			if type(data) ~= "table" or data.jobId == game.JobId or type(data.text) ~= "string" then
				return
			end
			local rgb = data.rgb
			local color = if type(rgb) == "table" then Color3.new(rgb[1] or 1, rgb[2] or 1, rgb[3] or 1) else nil
			if #Players:GetPlayers() > 0 then
				AnnounceService.toAll({ text = data.text, color = color, seconds = data.seconds })
			end
		end)
		if not ok then
			warn("[AnnounceService] subscribe failed (normal in some Studio sessions):", err)
		end
	end)
end

return AnnounceService
