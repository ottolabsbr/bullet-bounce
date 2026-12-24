--!strict
-- SurfaceAudioConfig — free Creator Store audio assets and timbre mapping.
--
-- Design doc section 5.2: each surface has a distinct sound so experienced
-- players can identify what a bullet hit by ear:
--   metal    = sharp ping / ricochet
--   concrete = dry mid-frequency thwack
--   wood     = muffled low thud
--   body     = flesh impact
--   gunshot  = heavy tactical report
--
-- Assets are free-to-use Creator Store Audio (legacy Sound class IDs;
-- verified via Studio insert_asset — no paid/licensed uploads).

export type SoundProfile = {
	assetId: string,
	volume: number,
	playbackSpeed: number,
	maxDistance: number,
}

local SurfaceAudioConfig = {}

SurfaceAudioConfig.profiles = {
	metal = {
		assetId = "rbxassetid://9118168612", -- Ricochet Metal 1 (ProSoundEffects)
		volume = 0.75,
		playbackSpeed = 1.0,
		maxDistance = 90,
	},
	concrete = {
		assetId = "rbxassetid://131554175554758", -- concrete_impact_bullet3 (daon2000)
		volume = 0.70,
		playbackSpeed = 1.0,
		maxDistance = 80,
	},
	wood = {
		assetId = "rbxassetid://131036980739699", -- wood_solid_impact_bullet5 (daon2000)
		volume = 0.70,
		playbackSpeed = 0.9,
		maxDistance = 60,
	},
	body = {
		assetId = "rbxassetid://111824338056647", -- bullet-body-hit1 (ChipTheTrainer2)
		volume = 0.80,
		playbackSpeed = 1.0,
		maxDistance = 80,
	},
	gunshot = {
		assetId = "rbxassetid://3102797479", -- Heavy Pistol Gunshot (ArcticPhantom99)
		volume = 0.55,
		playbackSpeed = 1.0,
		maxDistance = 120,
	},
} :: { [string]: SoundProfile }

local METAL_MATERIALS = {
	[Enum.Material.Metal] = true,
	[Enum.Material.CorrodedMetal] = true,
	[Enum.Material.DiamondPlate] = true,
	[Enum.Material.Foil] = true,
}

local WOOD_MATERIALS = {
	[Enum.Material.Wood] = true,
	[Enum.Material.WoodPlanks] = true,
	[Enum.Material.Cardboard] = true,
}

local SOFT_MATERIALS = {
	[Enum.Material.Mud] = true,
	[Enum.Material.Ground] = true,
	[Enum.Material.Sand] = true,
	[Enum.Material.Grass] = true,
}

--[[
	Maps a hit BasePart to one of the four impact timbres. Character hits take
	priority over material; otherwise material decides the timbre, with a
	concrete fallback for unknown surfaces.
]]
function SurfaceAudioConfig.timbreFor(instance: Instance?): string
	if instance == nil or not instance:IsA("BasePart") then
		return "concrete"
	end

	local part = instance :: BasePart
	local model = part:FindFirstAncestorOfClass("Model")
	if model ~= nil and model:FindFirstChildOfClass("Humanoid") ~= nil then
		return "body"
	end

	local material = part.Material
	if METAL_MATERIALS[material] then
		return "metal"
	end
	if WOOD_MATERIALS[material] or SOFT_MATERIALS[material] then
		return "wood"
	end
	return "concrete"
end

return SurfaceAudioConfig
