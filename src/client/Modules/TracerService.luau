--!strict
-- TracerService — renders bullet trajectories in the world.
--
-- Two sources of truth:
--   1. Prediction (local, instant): the client raycasts the SAME shared
--      RicochetCalculator the server uses, so the tracer appears the moment
--      the trigger is pulled (< 1 frame of intent, no round trip).
--   2. Server confirmation: trajectories replicated via FireEvent for OTHER
--      players' shots. Our own shots are not re-rendered from the server to
--      avoid double tracers (the prediction already showed them).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

local bulletBounce = ReplicatedStorage:WaitForChild("BulletBounce")
local Types = require(bulletBounce:WaitForChild("Shared"):WaitForChild("Types"))
local RicochetCalculator = require(bulletBounce:WaitForChild("Modules"):WaitForChild("RicochetCalculator"))
local WeaponConfig = require(bulletBounce:WaitForChild("Modules"):WaitForChild("WeaponConfig"))

local TracerService = {}

local TRACER_LIFETIME = 1.5

local tracerFolder: Folder? = nil

local function getFolder(): Folder
	local existing = tracerFolder
	if existing ~= nil and existing.Parent ~= nil then
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = "BulletBounceTracers"
	folder.Parent = workspace
	tracerFolder = folder
	return folder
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
	part.Parent = getFolder()
	return part
end

local function renderSegments(segments: { Types.TrajectorySegment }, color: Color3): ()
	local folder = getFolder()

	for _, segment in segments do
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
		beam.Parent = folder

		task.delay(TRACER_LIFETIME, function()
			startPart:Destroy()
			endPart:Destroy()
		end)
	end
end

--[[
	Renders a trajectory replicated by the server (other players' shots).
]]
function TracerService.renderServerPayload(payload: Types.ShotPayload): ()
	local color = WeaponConfig[payload.weaponId].tracerColor
	renderSegments(payload.segments, color)
end

--[[
	Local prediction for the local player's shot: runs the same simulation
	the server runs and renders immediately. Returns the predicted bounce
	count so the HUD can show it.
]]
function TracerService.predict(weaponId: string, origin: Vector3, direction: Vector3): number
	local config = WeaponConfig[weaponId]
	local localPlayer = Players.LocalPlayer

	local trajectory = RicochetCalculator.computeBounce(origin, direction, config.maxRicochets, {
		range = config.range,
		ignoreDescendants = { localPlayer.Character },
	})

	renderSegments(trajectory.segments, config.tracerColor)

	return trajectory.bounces
end

return TracerService
