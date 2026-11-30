--!strict
--[[
	Photo mode (design doc, section 14): F2 (or the Photo button) hides all UI and frees the
	camera. WASD/QE fly, the mouse wheel zooms, H hides your character, Enter takes a screenshot
	with Roblox's capture system. Big moments (fruit pickups, ultimates, Mythical spawns) flash a
	small "photo moment" hint so players can grab a clean shot.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net = require(ReplicatedStorage:WaitForChild("Shared").Net)
local Ui = require(script.Parent.Parent.Ui)

local PhotoController = {}

local player = Players.LocalPlayer :: Player
local active = false
local flyConnection: RBXScriptConnection? = nil
local hideCharacter = false

local function setCharacterHidden(hidden: boolean)
	local character = player.Character
	if not character then
		return
	end
	for _, part in character:GetDescendants() do
		if part:IsA("BasePart") or part:IsA("Decal") then
			part.LocalTransparencyModifier = if hidden then 1 else 0
		end
	end
end

local function exit()
	active = false
	if flyConnection then
		flyConnection:Disconnect()
		flyConnection = nil
	end
	setCharacterHidden(false)
	-- Shared hide and camera systems: never fights a cutscene or the Shipwright.
	Ui.setHidden("photo", false)
	Ui.releaseCamera("photo")
end

local function enter()
	local camera = workspace.CurrentCamera
	if not camera or not Ui.claimCamera("photo") then
		return
	end
	active = true
	Ui.setHidden("photo", true)
	local cf = camera.CFrame
	flyConnection = RunService.RenderStepped:Connect(function(dt)
		local move = Vector3.zero
		local keys = {
			[Enum.KeyCode.W] = Vector3.new(0, 0, -1),
			[Enum.KeyCode.S] = Vector3.new(0, 0, 1),
			[Enum.KeyCode.A] = Vector3.new(-1, 0, 0),
			[Enum.KeyCode.D] = Vector3.new(1, 0, 0),
			[Enum.KeyCode.E] = Vector3.new(0, 1, 0),
			[Enum.KeyCode.Q] = Vector3.new(0, -1, 0),
		}
		for key, dir in keys do
			if UserInputService:IsKeyDown(key) then
				move += dir
			end
		end
		if UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton2) then
			local delta = UserInputService:GetMouseDelta()
			cf = CFrame.new(cf.Position) * CFrame.Angles(0, -delta.X * 0.004, 0) * cf.Rotation * CFrame.Angles(-delta.Y * 0.004, 0, 0)
		end
		cf = cf * CFrame.new(move * 40 * dt)
		camera.CFrame = cf
	end)
end

function PhotoController.start()
	-- On the system layer, so it stays visible (and tappable) while photo mode hides the UI.
	local button = Ui.button(Ui.system(), "Photo", UDim2.fromOffset(80, 30), UDim2.new(1, -96, 1, -46), function()
		if active then
			exit()
		else
			enter()
		end
	end)
	button.Name = "PhotoButton"

	UserInputService.InputBegan:Connect(function(input, processed)
		if input.KeyCode == Enum.KeyCode.F2 then
			if active then
				exit()
			else
				enter()
			end
		elseif active and not processed then
			if input.KeyCode == Enum.KeyCode.H then
				hideCharacter = not hideCharacter
				setCharacterHidden(hideCharacter)
			elseif input.KeyCode == Enum.KeyCode.Return then
				pcall(function()
					game:GetService("CaptureService"):CaptureScreenshot(function() end)
				end)
			end
		end
	end)
	UserInputService.InputChanged:Connect(function(input)
		local camera = workspace.CurrentCamera
		if active and camera and input.UserInputType == Enum.UserInputType.MouseWheel then
			camera.FieldOfView = math.clamp(camera.FieldOfView - input.Position.Z * 4, 20, 100)
		end
	end)

	-- Photo-moment hints on big events.
	local function hint()
		if not active then
			Ui.banner("Photo moment! (F2)", Color3.fromRGB(200, 220, 255), 2)
		end
	end
	Net.get("Fruit").OnClientEvent:Connect(function(action, payload)
		if action == "Spawned" and type(payload) == "table" and payload.rarity == "Mythical" then
			hint()
		end
	end)
	Net.get("Combat").OnClientEvent:Connect(function(action, payload)
		if action == "Cooldown" and type(payload) == "table" and type(payload.id) == "string" and payload.seconds >= 100 then
			hint() -- an ultimate just went off
		end
	end)
end

return PhotoController
