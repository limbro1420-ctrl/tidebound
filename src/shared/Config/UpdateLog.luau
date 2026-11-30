--!strict
-- In-game update log and community votes (design doc, section 14). Edit these each patch.

local UpdateLog = {}

UpdateLog.Discord = "discord.gg/your-invite" -- shown in the news panel

UpdateLog.Entries = {
	{
		version = "0.1.0",
		date = "Soft launch",
		notes = {
			"Four seas, 18 islands and the Vagrant Isles.",
			"18 Relic Fruits, four Sea Disciplines and the mastery tree.",
			"Ships from Skiff to Dreadnought, crews, the Crucible and the Grand Bazaar.",
		},
	},
}

-- The current community vote. Change the id to start a new poll.
UpdateLog.Poll = {
	id = "season2_theme",
	question = "Next season's theme?",
	options = { "Festival of Lanterns", "Frostmoon Tide", "Embertide Carnival", "Deepsong Regatta" },
}

return UpdateLog
