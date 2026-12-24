--!strict
-- BulletBounceClient — Sprint 1 test client.
--
-- Scope of this sprint (from .docs roadmap): prove the ricochet loop in a
-- greybox. Left click fires the selected weapon; the server simulates the
-- trajectory and replicates it; this client renders tracers.
--
-- Sprint 2 will replace UserInputService with the Input Action System and
-- add client-side tracer prediction, HUD and magazine inspection.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Users = game:GetService("UserInputService")
local Players = game:GetService("Players")

local bulletBounce = ReplicatedStorage:WaitForChild("BulletBounce")
local remotes = bulletBounce:WaitForChild("Remotes")
local requestFire = remotes:WaitForChild("RequestFire")
local fireEvent = remotes:WaitForChild("FireEvent")

local WeaponConfig = require(bulletBounce:WaitForChild("Modules"):WaitForChild("WeaponConfig"))
local Types = require(bulletBounce:WaitForChild("Shared"):WaitForChild("Types"))

local player = Players.LocalPlayer
local camera = workspace.CurrentCamera

local TRACER_LIFETIME = 1.5
local WEAPON_ORDER = { "Corner", "BankShot", "Skipper", "Mirror" }

local currentWeaponIndex = 1

-- Tracer container, created once.
local tracerFolder = Instance.new("Folder")
tracerFolder.Name = "BulletBounceTracers"
tracerFolder.Parent = workspace

local function currentWeaponId(): string
	return WEAPON_ORDER[currentWeaponIndex]
end

local function makeAttachment(parent: BasePart, name: string): Attachment
	local attachment = Instance.new("Attachment")
	attachment.Name = name
	attachment.Parent = parent
	return attachment
end

local function makeAnchorPart(position: Vector3): BasePart
	local part = Instance.new("Part")
	part.Size = Vector3.one * 0.1
	part.Transparency = 1
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Anchored = true
	part.CFrame = CFrame.lookAt(position, position + Vector3.yAxis)
	part.Parent = tracerFolder
	return part
end

local function renderTracer(payload: Types.ShotPayload): ()
	local color = WeaponConfig[payload.weaponId].tracerColor

	for _, segment in payload.segments do
		local startPart = makeAnchorPart(segment.start)
		local endPart = makeAnchorPart(segment.finish)

		local beam = Instance.new("Beam")
		beam.Attachment0 = makeAttachment(startPart, "Start")
		beam.Attachment1 = makeAttachment(endPart, "End")
		beam.Color = ColorSequence.new(color)
		beam.Width0 = 0.15
		beam.Width1 = 0.15
		beam.FaceCamera = true
		beam.LightEmission = 1
		beam.LightInfluence = 0
		beam.Brightness = 2
		beam.Parent = tracerFolder

		task.delay(TRACER_LIFETIME, function()
			startPart:Destroy()
			endPart:Destroy()
		end)
	end
end

fireEvent.OnClientEvent:Connect(function(payload: any)
	local ok, err = pcall(renderTracer, payload :: Types.ShotPayload)
	if not ok then
		warn("[BulletBounce] tracer render failed:", err)
	end
end)

local function fireCurrentWeapon(): ()
	local character = player.Character
	local rootPart = character and character:FindFirstChild("HumanoidRootPart")
	if rootPart == nil or not rootPart:IsA("BasePart") then
		return
	end

	-- Fire from the camera: direction is what the player sees.
	local origin = camera.CFrame.Position
	local direction = camera.CFrame.LookVector

	requestFire:FireServer(currentWeaponId(), origin, direction)
end

Users.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	if gameProcessed then
		return
	end

	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		fireCurrentWeapon()
	elseif input.UserInputType == Enum.UserInputType.Keyboard then
		local key = input.KeyCode
		if key == Enum.KeyCode.One then
			currentWeaponIndex = 1
		elseif key == Enum.KeyCode.Two then
			currentWeaponIndex = 2
		elseif key == Enum.KeyCode.Three then
			currentWeaponIndex = 3
		elseif key == Enum.KeyCode.Four then
			currentWeaponIndex = 4
		end
	end
end)

print("[BulletBounce] client ready — LMB fire, 1-4 weapons")
