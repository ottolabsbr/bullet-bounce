--!strict
-- SurfaceTags — classifica as superfícies para o quique (ricochete) da bala.
--
-- 🎓 A ideia é simples: nem toda parede reage igual à bala. Concreto/metal/
-- pedra são DURIOS e fazem a bala quicar (como bolinha de gude no azulejo).
-- Madeira/terra/corpos são MOLES e "engolem" a bala (como bolinha de gude na
-- areia). Este módulo é quem diz "esta superfície quica ou absorve?".
--
-- Como funciona: usamos o CollectionService do Roblox, que é tipo uma lista de
-- etiquetas. A gente "cola" uma etiqueta numa peça:
--   "RicochetSurface" — superfície dura (concreto, metal, pedra): a bala quica.
--   "AbsorbSurface"   — superfície macia (madeira, terra, corpos): a bala morre.
--
-- Peça sem etiqueta conta como "default" (por enquanto o servidor trata como
-- absorvente, para os testes ficarem previsíveis).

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
