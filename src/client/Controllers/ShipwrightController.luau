--!strict
--[[
	Shipwright build mode (design doc, section 5): the camera orbits a holographic frame of the
	ship over the preview berth while the player picks parts. Every choice goes to the server,
	which checks and charges it, then sends back the new state; the hologram rebuilds from it.
]]

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local ShipConfig = require(Shared.Config.ShipConfig)
local ShipParts = require(Shared.Config.ShipParts)
local ShipBuilder = require(Shared.Ships.ShipBuilder)
local Ui = require(script.Parent.Parent.Ui)

local ShipwrightController = {}

local remote: RemoteEvent
local state: { [string]: any } = {}
local hologram: Model? = nil
local orbit: RBXScriptConnection? = nil
local tab = "Hull"

local GOLD = Color3.fromRGB(236, 200, 120)
local TABS = { "Hull", "Material", "Sails", "Figurehead", "Cannons", "Cabins", "Decor", "Upgrades", "Legendary", "Cargo" }

local function costText(cost: ShipParts.Cost?): string
	if not cost then
		return ""
	end
	local parts = {}
	if cost.gold > 0 then
		table.insert(parts, `{cost.gold}g`)
	end
	for item, n in cost.items or {} do
		table.insert(parts, `{n} {(string.gsub(item, "_", " "))}`)
	end
	return if #parts > 0 then "  (" .. table.concat(parts, ", ") .. ")" else "  (free)"
end

local function build(): ShipParts.ShipBuild?
	return state.ships and state.ships[state.active]
end

local function clearHologram()
	if hologram then
		hologram:Destroy()
		hologram = nil
	end
end

local function showHologram()
	clearHologram()
	local b = build()
	local at = state.preview
	if not b or typeof(at) ~= "CFrame" then
		return
	end
	hologram = ShipBuilder.build(b, at, 0, true)
	;(hologram :: Model).Parent = workspace
end

local function stopOrbit()
	if orbit then
		orbit:Disconnect()
		orbit = nil
	end
	local camera = workspace.CurrentCamera
	if camera then
		camera.CameraType = Enum.CameraType.Custom
	end
end

local function startOrbit()
	stopOrbit()
	local camera = workspace.CurrentCamera
	local at = state.preview
	if not camera or typeof(at) ~= "CFrame" then
		return
	end
	camera.CameraType = Enum.CameraType.Scriptable
	local angle = 0
	orbit = RunService.RenderStepped:Connect(function(dt)
		angle += dt * 0.25
		local b = build()
		local cfg = b and ShipConfig.Hulls[b.hull] or ShipConfig.Hulls.Skiff
		local distance = cfg.length * 1.3 + 20
		local center = at.Position + Vector3.new(0, cfg.length * 0.2, 0)
		local eye = center + Vector3.new(math.cos(angle) * distance, cfg.length * 0.45, math.sin(angle) * distance)
		camera.CFrame = CFrame.lookAt(eye, center)
	end)
end

local function close()
	local panel = Ui.root():FindFirstChild("Shipwright")
	if panel then
		panel:Destroy()
	end
	clearHologram()
	stopOrbit()
end

local function send(action: string, payload: { [string]: any })
	remote:FireServer(action, payload)
end

-- One row: a label and a button.
local function row(panel: Frame, y: number, text: string, button: string?, onClick: (() -> ())?, color: Color3?)
	local l = Ui.label(panel, text, UDim2.fromScale(0.6, 0.055), UDim2.fromScale(0.25, y), color)
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.Font = Enum.Font.Gotham
	if button and onClick then
		Ui.button(panel, button, UDim2.fromScale(0.13, 0.055), UDim2.fromScale(0.85, y), onClick)
	end
end

local function render()
	local panel = Ui.panel("Shipwright", UDim2.fromScale(0.62, 0.7))
	panel.AnchorPoint = Vector2.new(0, 0.5)
	panel.Position = UDim2.fromScale(0.02, 0.5)
	local b = build()
	if not b then
		return
	end
	local cfg = ShipConfig.Hulls[b.hull]
	Ui.label(panel, `{b.name}  ·  {b.hull}  ·  {state.gold} gold`, UDim2.fromScale(0.7, 0.06), UDim2.fromScale(0.25, 0.02), GOLD)

	-- Ship slots.
	for i = 1, state.slotCount or 3 do
		local key = tostring(i)
		local has = state.ships[key] ~= nil
		local text = if has then `{i}: {state.ships[key].hull}` else `{i}: empty`
		local button = Ui.button(panel, text, UDim2.fromScale(0.21, 0.05), UDim2.fromScale(0.02, 0.02 + (i - 1) * 0.055), function()
			if has then
				send("SetActive", { slot = key })
			else
				tab = "Hull"
				state.newSlot = key
				render()
			end
		end)
		if key == state.active then
			button.BackgroundColor3 = Color3.fromRGB(180, 130, 50)
		end
	end
	-- Tabs.
	for i, name in TABS do
		local button = Ui.button(panel, name, UDim2.fromScale(0.21, 0.05), UDim2.fromScale(0.02, 0.32 + (i - 1) * 0.055), function()
			tab = name
			render()
		end)
		if name == tab then
			button.BackgroundColor3 = Color3.fromRGB(70, 130, 90)
		end
	end
	Ui.button(panel, "Close", UDim2.fromScale(0.21, 0.05), UDim2.fromScale(0.02, 0.93), close)

	local y = 0.1
	if tab == "Hull" then
		local slot = state.newSlot or state.active
		row(panel, y, `Buy a new hull for slot {slot} (replaces what's there):`, nil, nil, GOLD)
		for _, hull in ShipConfig.HullOrder do
			y += 0.065
			local h = ShipConfig.Hulls[hull]
			local locked = (state.level or 1) < h.unlockLevel
			row(panel, y, `{hull}  ·  lvl {h.unlockLevel}  ·  cannons {h.slots.cannon} / cabins {h.slots.cabin} / deco {h.slots.deco}`, if locked then nil else "Buy", function()
				send("NewShip", { slot = slot, hull = hull })
				state.newSlot = nil
			end, if locked then Color3.fromRGB(140, 140, 140) else nil)
		end
		y += 0.1
		row(panel, y, "Rename this ship:", "Rename", function()
			local box = panel:FindFirstChild("NameBox") :: TextBox?
			if box then
				send("Rename", { name = box.Text })
			end
		end)
		local box = Instance.new("TextBox")
		box.Name = "NameBox"
		box.Size = UDim2.fromScale(0.3, 0.05)
		box.Position = UDim2.fromScale(0.5, y)
		box.Text = b.name
		box.Parent = panel
	elseif tab == "Material" then
		for _, id in ShipParts.MaterialOrder do
			local m = ShipParts.Materials[id]
			row(panel, y, `{m.name}  ·  HP x{m.hp}, speed x{m.speed}{costText(m.cost)}`, if b.material == id then nil else "Use", function()
				send("SetMaterial", { material = id })
			end, if b.material == id then GOLD else nil)
			y += 0.065
		end
	elseif tab == "Sails" then
		for _, id in ShipParts.SailOrder do
			local sdef = ShipParts.Sails[id]
			row(panel, y, `{sdef.name}{costText(sdef.cost)}`, if b.sail.style == id then nil else "Use", function()
				send("SetSail", { style = id, colorA = b.sail.colorA, colorB = b.sail.colorB })
			end, if b.sail.style == id then GOLD else nil)
			y += 0.065
		end
		y += 0.03
		for which, label in { colorA = "Main colour", colorB = "Trim colour" } do
			row(panel, y, label, nil, nil, GOLD)
			for i, color in ShipParts.Colors do
				local swatch = Ui.button(panel, if (b.sail :: any)[which] == i then "•" else "", UDim2.fromScale(0.05, 0.05), UDim2.fromScale(0.42 + (i - 1) * 0.06, y), function()
					local payload: { [string]: any } = { style = b.sail.style, colorA = b.sail.colorA, colorB = b.sail.colorB }
					payload[which] = i
					send("SetSail", payload)
				end)
				swatch.BackgroundColor3 = color
			end
			y += 0.07
		end
	elseif tab == "Figurehead" then
		for id, f in ShipParts.Figureheads do
			row(panel, y, `{f.name}{costText(f.cost)}`, if b.figurehead == id then nil else "Use", function()
				send("SetFigurehead", { id = id })
			end, if b.figurehead == id then GOLD else nil)
			y += 0.065
		end
	elseif tab == "Cannons" or tab == "Cabins" or tab == "Decor" then
		local kind = if tab == "Cannons" then "cannons" elseif tab == "Cabins" then "cabins" else "decor"
		local catalog = if tab == "Cannons" then ShipParts.Cannons elseif tab == "Cabins" then ShipParts.Cabins else ShipParts.Decor
		local order = if tab == "Cannons" then ShipParts.CannonOrder elseif tab == "Cabins" then ShipParts.CabinOrder else ShipParts.DecorOrder
		local limit = if tab == "Cannons" then cfg.slots.cannon elseif tab == "Cabins" then cfg.slots.cabin else cfg.slots.deco
		local action = if tab == "Cannons" then "SetCannon" elseif tab == "Cabins" then "SetCabin" else "SetDecor"
		state.partSlot = math.clamp(state.partSlot or 1, 1, math.max(limit, 1))
		if limit == 0 then
			row(panel, y, `A {b.hull} has no {tab:lower()} slots.`)
			return
		end
		for i = 1, limit do
			local current = (b :: any)[kind][tostring(i)]
			local label = if current then string.sub(catalog[current].name, 1, 3) else "—"
			local sb = Ui.button(panel, `{i}:{label}`, UDim2.fromScale(0.07, 0.045), UDim2.fromScale(0.25 + ((i - 1) % 9) * 0.075, y + math.floor((i - 1) / 9) * 0.05), function()
				state.partSlot = i
				render()
			end)
			if i == state.partSlot then
				sb.BackgroundColor3 = Color3.fromRGB(180, 130, 50)
			end
		end
		y += 0.05 * math.ceil(limit / 9) + 0.03
		local slot = state.partSlot
		row(panel, y, `Slot {slot}: {(b :: any)[kind][tostring(slot)] or "empty"}`, "Remove", function()
			send(action, { slot = slot, id = false })
		end, GOLD)
		for _, id in order do
			y += 0.06
			local def = catalog[id]
			row(panel, y, `{def.name}{costText(def.cost)}{if def.text then "  · " .. def.text else ""}`, "Fit", function()
				send(action, { slot = slot, id = id })
			end)
		end
	elseif tab == "Upgrades" then
		for _, stat in ShipParts.StatOrder do
			local rank = b.ranks[stat] or 1
			local cost = if rank < ShipParts.MaxRank then ShipParts.rankCost(stat, rank + 1) else nil
			row(panel, y, `{ShipParts.Stats[stat].name}  rank {rank}/{ShipParts.MaxRank}{costText(cost)}`, if cost then "Upgrade" else nil, function()
				send("Upgrade", { stat = stat })
			end)
			y += 0.07
		end
	elseif tab == "Legendary" then
		row(panel, y, `Fitted: {if b.legendary then ShipParts.Legendary[b.legendary].name else "none"}`, if b.legendary then "Remove" else nil, function()
			send("Equip", { id = false })
		end, GOLD)
		for id, def in ShipParts.Legendary do
			y += 0.075
			local owned = (state.items[id] or 0) > 0
			row(panel, y, `{def.name} ({if owned then "owned" else "not found"})  · {def.text}`, if owned then "Fit" else nil, function()
				send("Equip", { id = id })
			end, if owned then nil else Color3.fromRGB(140, 140, 140))
		end
	elseif tab == "Cargo" then
		local used = 0
		for _, n in state.cargo or {} do
			used += n
		end
		row(panel, y, `Hold: {used}/{state.capacity}`, nil, nil, GOLD)
		for item, n in state.cargo or {} do
			y += 0.06
			row(panel, y, `{(string.gsub(item, "_", " "))} x{n} (aboard)`, "Unload", function()
				send("UnloadCargo", { item = item, count = n })
			end)
		end
		for item, n in state.items or {} do
			if n > 0 and string.sub(item, 1, 7) ~= "trophy_" and not ShipParts.Legendary[item] and y < 0.85 then
				y += 0.06
				row(panel, y, `{(string.gsub(item, "_", " "))} x{n}`, "Load 5", function()
					send("LoadCargo", { item = item, count = math.min(5, n) })
				end)
			end
		end
	end

	if (state.sunkUntil or 0) > os.time() then
		row(panel, 0.93, `Under repair: {state.sunkUntil - os.time()}s`, "Rush", function()
			send("Repair", {})
		end, Color3.fromRGB(255, 160, 120))
	end
end

function ShipwrightController.start()
	remote = Net.get("Shipwright")
	remote.OnClientEvent:Connect(function(action, payload)
		if type(payload) ~= "table" then
			return
		end
		if action == "State" then
			state = payload
			if Ui.root():FindFirstChild("Shipwright") then
				render()
				showHologram()
			end
		elseif action == "Open" then
			render()
			showHologram()
			startOrbit()
		elseif action == "Error" then
			Ui.banner(tostring(payload.message), Color3.fromRGB(255, 160, 120), 2.5)
		end
	end)
end

return ShipwrightController
