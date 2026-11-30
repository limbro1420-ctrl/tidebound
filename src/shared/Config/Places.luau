--!strict
-- The Roblox universe layout (design doc, section 11). Fill in the place IDs from the
-- Creator Dashboard after publishing each place. 0 = not published yet: travel to it
-- shows a message instead of teleporting.

local Places = {}

Places.Ids = {
	TideGate = 0, -- start place: Destiny Roll, character select, teleport hub
	VerdantReach = 0,
	SunscarSea = 0,
	GalewindExpanse = 0,
	TheFracture = 0,
	Crucible = 0, -- PvP hub
	CrucibleMatch = 0, -- reserved-server match place
	Raid = 0, -- raids, crew sieges, dungeons (reserved servers)
} :: { [string]: number }

-- Which role a running place plays. Matched by PlaceId; Studio uses workspace attributes.
function Places.role(): string
	for name, id in Places.Ids do
		if id ~= 0 and id == game.PlaceId then
			return name
		end
	end
	local role = workspace:GetAttribute("PlaceRole")
	if type(role) == "string" then
		return role
	end
	local sea = workspace:GetAttribute("Sea")
	return if type(sea) == "string" then sea else "VerdantReach"
end

-- Minimum level to sail into each sea.
Places.SeaLevels = {
	VerdantReach = 1,
	SunscarSea = 40,
	GalewindExpanse = 100,
	TheFracture = 170,
} :: { [string]: number }

return Places
