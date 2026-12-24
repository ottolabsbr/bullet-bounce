--!strict
-- SurfaceAudioService — distinct 3D impact timbres and gunshot feedback.
--
-- Uses the classic `Sound` API with a shared SoundGroup: Creator Store free
-- "Audio" assets are legacy Sound assets (Asset type does not match AudioPlayer
-- when fed to AudioPlayer.Asset). 2D for the local trigger pull, 3D positioned
-- on a temporary anchor Part for surface impacts and other players' shots.
--
-- Sounds are started locally on the client (RespectFilteringEnabled keeps them
-- from replicating), giving low-latency feedback and per-client volume.

local ContentProvider = game:GetService("ContentProvider")
local SoundService = game:GetService("SoundService")

local bulletBounce = game:GetService("ReplicatedStorage"):WaitForChild("BulletBounce")
local SurfaceAudioConfig = require(bulletBounce:WaitForChild("Modules"):WaitForChild("SurfaceAudioConfig"))

local SurfaceAudioService = {}

local GROUP_NAME = "BulletBounceSFX"
local FOLDER_NAME = "BulletBounceAudio"
local CLEANUP_FALLBACK = 5

local group: SoundGroup? = nil
local folder: Folder? = nil

local function getGroup(): SoundGroup
	local existing = group
	if existing ~= nil and existing.Parent ~= nil then
		return existing
	end

	local created = Instance.new("SoundGroup")
	created.Name = GROUP_NAME
	created.Volume = 1
	created.Parent = SoundService
	group = created
	return created
end

local function getFolder(): Folder
	local existing = folder
	if existing ~= nil and existing.Parent ~= nil then
		return existing
	end

	local created = Instance.new("Folder")
	created.Name = FOLDER_NAME
	created.Parent = SoundService
	folder = created
	return created
end

local function makeAnchor(position: Vector3): Part
	local part = Instance.new("Part")
	part.Name = "SoundAnchor"
	part.Size = Vector3.one * 0.1
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Transparency = 1
	part.CFrame = CFrame.new(position)
	part.Parent = getFolder()
	return part
end

local function playProfile(profileName: string, position: Vector3?, is2D: boolean?): ()
	local profile = SurfaceAudioConfig.profiles[profileName]
	if profile == nil then
		return
	end

	local sound = Instance.new("Sound")
	sound.Name = "SFX_" .. profileName
	sound.SoundId = profile.assetId
	sound.Volume = profile.volume
	sound.PlaybackSpeed = profile.playbackSpeed
	sound.SoundGroup = getGroup()

	local anchor: Part? = nil
	if is2D or position == nil then
		sound.RollOffMode = Enum.RollOffMode.Linear
		sound.RollOffMaxDistance = 0 -- 2D
		sound.Parent = getFolder()
	else
		anchor = makeAnchor(position :: Vector3)
		sound.RollOffMode = Enum.RollOffMode.Linear
		sound.RollOffMinDistance = 12
		sound.RollOffMaxDistance = profile.maxDistance
		sound.Parent = anchor
	end

	local cleaned = false
	local function cleanup(): ()
		if cleaned then
			return
		end
		cleaned = true
		sound:Destroy()
		if anchor ~= nil then
			anchor:Destroy()
		end
	end

	sound.Ended:Once(cleanup)
	task.delay(CLEANUP_FALLBACK, cleanup)
	sound:Play()
end

--[[
	Initializes the SFX group and preloads the short sound set in the
	background (never blocks character load).
]]
function SurfaceAudioService.init(): ()
	local _ = getGroup()
	local _ = getFolder()

	task.spawn(function()
		local sounds = {}
		for name, profile in SurfaceAudioConfig.profiles do
			local sound = Instance.new("Sound")
			sound.Name = "Preload_" .. name
			sound.SoundId = profile.assetId
			sound.Parent = getFolder()
			sounds[#sounds + 1] = sound
		end
		pcall(ContentProvider.PreloadAsync, ContentProvider, sounds, true)
		for _, sound in sounds do
			sound:Destroy()
		end
	end)
end

--[[
	Gunshot: 2D for the local shooter (instant trigger feedback), 3D at the
	muzzle for other players' confirmed shots.
]]
function SurfaceAudioService.playGunshot(position: Vector3?, isLocal: boolean?): ()
	playProfile("gunshot", position, isLocal == true)
end

--[[
	Impact sound at the end of a trajectory segment. Timbre comes from the
	hit surface's material (metal ping / concrete thwack / wood thud / body).
]]
function SurfaceAudioService.playImpact(position: Vector3, instance: Instance?): ()
	playProfile(SurfaceAudioConfig.timbreFor(instance), position, false)
end

return SurfaceAudioService
