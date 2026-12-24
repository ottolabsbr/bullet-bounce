-- Teste de balanceamento (Sprint 3): valida a regra "1-2 acertos = morte"
-- para cada arma e cada numero de quiques permitido.
-- Uso: colar o conteudo em execute_luau (datamodel_type = Edit).
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local bb = ReplicatedStorage.BulletBounce
local WeaponConfig = require(bb.Modules.WeaponConfig)
local RicochetCalculator = require(bb.Modules.RicochetCalculator)

local HEALTH = 100
local failures = {}
local lines = {}

for weaponId, config in WeaponConfig do
	local pellets = config.pellets or 1
	for bounces = 0, config.maxRicochets do
		local damage, speed = RicochetCalculator.applyBouncePenalties(
			config.baseDamage,
			config.projectileSpeed,
			bounces,
			config.noSpeedLossOnFirstBounce
		)
		local shotDamage = damage * pellets
		local shotsToKill = math.ceil(HEALTH / shotDamage)
		local ok = shotsToKill <= 2
		lines[#lines + 1] = string.format(
			"%-9s q=%d dano=%.1f x%d = %.1f -> TTK=%d %s",
			weaponId, bounces, damage, pellets, shotDamage, shotsToKill,
			if ok then "OK" else "FALHA"
		)
		if not ok then
			failures[#failures + 1] = weaponId .. " q=" .. bounces
		end
		-- Velocidade sempre positiva e decrescente (exceto Mirror no 1o quique).
		assert(speed > 0, "velocidade invalida para " .. weaponId)
	end
end

return table.concat(lines, "\n") .. "\nFALHAS: " .. (#failures == 0 and "nenhuma" or table.concat(failures, ", "))
