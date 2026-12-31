--!strict
-- SurfaceAudioConfig — sons gratuitos do Creator Store e o "mapa de timbres".
--
-- 🎓 A ideia (doc de design, seção 5.2): cada superfície tem um SOM próprio,
-- para que um jogador experiente reconheça de ONDE a bala bateu só de ESCUTAR —
-- igual você identifica o material batendo nele com os dedos:
--   metal    = "tin" agudo / ricochete
--   concreto = "tac" seco de média frequência
--   madeira  = "tuc" abafado e grave
--   corpo    = impacto de carne
--   tiro     = estouro tático pesado
--
-- Os assets são áudio gratuito do Creator Store (IDs da classe Sound legada;
-- verificados via insert_asset do Studio — nada pago ou com licença).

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
	Converte uma BasePart atingida em um dos quatro timbres de impacto. Acertos
	em PERSONAGEM têm prioridade sobre o material; fora isso, o material decide o
	timbre, com "concreto" como padrão para superfícies desconhecidas.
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
