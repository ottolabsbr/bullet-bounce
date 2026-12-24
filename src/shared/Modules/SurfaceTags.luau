--!strict
-- SurfaceTags — classification of surfaces for ballistic ricochets.
--
-- Surfaces are tagged via CollectionService:
--   "RicochetSurface" — hard surfaces (concrete, metal, stone): bullets reflect.
--   "AbsorbSurface"   — soft surfaces (wood, dirt, bodies): bullets die.
--
-- Untagged surfaces fall back to "default" (configurable per weapon later;
-- for now the server treats them as absorb to keep tests deterministic).

local CollectionService = game:GetService("CollectionService")

local SurfaceTags = {}

SurfaceTags.RICOCHET_TAG = "RicochetSurface"
SurfaceTags.ABSORB_TAG = "AbsorbSurface"

local function hasTagInHierarchy(instance: Instance, tag: string): boolean
	local current: Instance? = instance
	while current ~= nil and current ~= workspace do
		if CollectionService:HasTag(current, tag) then
			return true
		end
		current = current.Parent
	end
	return false
end

function SurfaceTags.isRicochet(instance: Instance): boolean
	return hasTagInHierarchy(instance, SurfaceTags.RICOCHET_TAG)
end

function SurfaceTags.isAbsorb(instance: Instance): boolean
	return hasTagInHierarchy(instance, SurfaceTags.ABSORB_TAG)
end

function SurfaceTags.classify(instance: Instance): "ricochet" | "absorb" | "default"
	if SurfaceTags.isRicochet(instance) then
		return "ricochet"
	elseif SurfaceTags.isAbsorb(instance) then
		return "absorb"
	end
	return "default"
end

return SurfaceTags
