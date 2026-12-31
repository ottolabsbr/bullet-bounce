--!strict
-- ProjectileService — o processamento de tiros com autoridade no SERVIDOR.
--
-- 🎓 Este é o "caixa registradora" dos tiros: cada tiro que um jogador pede
-- passa por aqui e o servidor decide se é válido, para onde a bala vai e quanto
-- dano ela dá. O cliente nunca decide nada — só pede.
--
-- Fluxo de cada tiro:
--   validar (AntiCheat) -> simular a trajetória (RicochetCalculator) ->
--   damageHook (creditar o abate) -> aplicar dano -> gastar munição ->
--   replicar a trajetória a todos os clientes para desenhar os traçantes.
--
-- Todos os raycasts acontecem no servidor: os clientes NUNCA decidem acertos.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

local bulletBounce = ReplicatedStorage:WaitForChild("BulletBounce")
local Types = require(bulletBounce:WaitForChild("Shared"):WaitForChild("Types"))
local RicochetCalculator = require(bulletBounce:WaitForChild("Modules"):WaitForChild("RicochetCalculator"))
local WeaponConfig = require(bulletBounce:WaitForChild("Modules"):WaitForChild("WeaponConfig"))

local AntiCheat = require(script.Parent:WaitForChild("AntiCheat"))

local ProjectileService = {}

export type DamageHook = (attacker: Player, hit: Types.TargetHit, damage: number, weaponId: string, bounces: number) -> ()

-- Conectado pelo ServerMain ao MatchService.recordDamage. Chamado ANTES do
-- TakeDamage, com a contagem de quiques do trecho, para que abates possam ser
-- creditados ao último impacto.
ProjectileService.damageHook = nil :: DamageHook?

export type StatusEffectHook = (attacker: Player, hit: Types.TargetHit, weaponId: string) -> ()

-- Conectado pelo ServerMain ao StatusEffectService.onWeaponHit. Chamado DEPOIS
-- do TakeDamage apenas quando a vítima sobreviveu e é outro jogador.
ProjectileService.statusEffectHook = nil :: StatusEffectHook?

-- Limita (throttle) os avisos de rejeição por jogador, para que spam de exploit
-- não inunde o console.
local WARN_THROTTLE_INTERVAL = 3
local lastRejectionWarn: { [Player]: number } = {}

Players.PlayerRemoving:Connect(function(player: Player)
	lastRejectionWarn[player] = nil
end)

local function warnRejectionThrottled(player: Player, failure: string?)
	-- Cadência/sem-munição/morto acontecem no jogo normal (clicar sem parar,
	-- jogador morto); nunca os registre no console, e limite os de geometria/arma.
	if failure == "cadence" or failure == "no-ammo" or failure == "dead" then
		return
	end

	local now = os.clock()
	local last = lastRejectionWarn[player] or -math.huge
	if now - last >= WARN_THROTTLE_INTERVAL then
		lastRejectionWarn[player] = now
		warn(`[BulletBounce] shot rejected from {player.Name}: {failure}`)
	end
end

local remotes = bulletBounce:WaitForChild("Remotes")
local fireEvent = remotes:WaitForChild("FireEvent")
local damageEvent = remotes:WaitForChild("DamageEvent")
local ammoSyncEvent = remotes:WaitForChild("AmmoSyncEvent")

-- Recarga automática quando o pente seca: lenta o bastante para manter a
-- tensão do TTK (docs: munição escassa), sem spam de recarga manual.
local AUTO_RELOAD_TIME = 1.5

--[[
	Devolve a contagem de quiques que valia para o trecho onde o acerto
	aconteceu (a bala perde dano a cada quique anterior).
]]
local function segmentBounceCount(hit: Types.TargetHit, trajectory: Types.Trajectory): number
	for _, segment in trajectory.segments do
		if segment.instance == hit.instance then
			return segment.bouncesBefore
		end
	end
	return trajectory.bounces
end

--[[
	Aplica um pequeno cone aleatório em volta de `direction` para as pelotas
	de escopeta (cada pellet sai num ângulo levemente diferente).
]]
local function applySpread(direction: Vector3, spreadDegrees: number): Vector3
	if spreadDegrees <= 0 then
		return direction
	end

	local spread = math.rad(spreadDegrees)
	local base = CFrame.lookAt(Vector3.zero, direction)
	local yaw = (math.random() - 0.5) * 2 * spread
	local pitch = (math.random() - 0.5) * 2 * spread

	return (base * CFrame.Angles(pitch, yaw, 0)).LookVector.Unit
end

--[[
	Processa um pedido de tiro de `player`.

	Devolve (true, payload) em caso de sucesso, ou (false, motivo) quando
	rejeitado. O payload também é replicado a todos os clientes via FireEvent.
]]
function ProjectileService.processShot(
	player: Player,
	weaponId: any,
	origin: any,
	direction: any
): (boolean, any)
	local ok, failure = AntiCheat.validateShot(player, weaponId, origin, direction)
	if not ok then
		warnRejectionThrottled(player, failure)
		return false, failure
	end

	local id = weaponId :: string
	local config = WeaponConfig[id]
	local originVec = origin :: Vector3
	local baseDirection = (direction :: Vector3).Unit

	local pellets = config.pellets or 1
	local spread = config.spreadDegrees or 0

	local ignoreList = { player.Character } :: { Instance }

	local allSegments: { Types.TrajectorySegment } = {}
	local finalHit: Types.TargetHit? = nil
	local finalBounces = 0

	for pelletIndex = 1, pellets do
		local pelletDirection =
			if pellets > 1 then applySpread(baseDirection, spread) else baseDirection

		local trajectory = RicochetCalculator.computeBounce(originVec, pelletDirection, config.maxRicochets, {
			range = config.range,
			ignoreDescendants = ignoreList,
		})

		for _, segment in trajectory.segments do
			allSegments[#allSegments + 1] = segment
		end

		if trajectory.bounces > finalBounces then
			finalBounces = trajectory.bounces
		end

		-- Cada pellet que acerta um alvo vivo causa dano (reduzido pelos quiques
		-- que já levou); pellets seguintes podem acertar outros alvos.
		local hit = trajectory.hit
		if hit ~= nil and hit.humanoid.Health > 0 and hit.character ~= player.Character then
			local bounces = segmentBounceCount(hit, trajectory)
			local damage = RicochetCalculator.applyBouncePenalties(
				config.baseDamage,
				config.projectileSpeed,
				bounces,
				config.noSpeedLossOnFirstBounce
			)

			local hook = ProjectileService.damageHook
			if hook ~= nil then
				local hookOk, hookErr = pcall(hook, player, hit, damage, id, bounces)
				if not hookOk then
					warn("[BulletBounce] damageHook failed:", hookErr)
				end
			end

			hit.humanoid:TakeDamage(damage)

			local victim = Players:GetPlayerFromCharacter(hit.character)
			if hit.humanoid.Health > 0 and victim ~= nil and victim ~= player then
				local statusHook = ProjectileService.statusEffectHook
				if statusHook ~= nil then
					local statusOk, statusErr = pcall(statusHook, player, hit, id)
					if not statusOk then
						warn("[BulletBounce] statusEffectHook failed:", statusErr)
					end
				end
			end

			if finalHit == nil then
				finalHit = hit
			end

			-- Feedback de dano para o cliente da vítima (bordas vermelhas + som).
			if victim ~= nil then
				damageEvent:FireClient(victim, damage, player.Name)
			end
		end
	end

	AntiCheat.consumeShot(player, id)

	-- Sync de munição autoritativa para o atirador + recarga automática quando seca.
	local ammoNow = AntiCheat.getAmmo(player, id)
	if ammoNow ~= nil then
		ammoSyncEvent:FireClient(player, id, ammoNow, false)

		if ammoNow == 0 then
			task.delay(AUTO_RELOAD_TIME, function()
				if player.Parent == nil then
					return
				end

				-- Só reabastece se ainda estiver vazio: evita sobrescrever um
				-- pente novo concedido por respawn/reinício de rodada.
				local current = AntiCheat.getAmmo(player, id)
				if current == 0 then
					AntiCheat.reload(player, id)
					local refilled = AntiCheat.getAmmo(player, id)
					if refilled ~= nil then
						ammoSyncEvent:FireClient(player, id, refilled, false)
					end
				end
			end)
		end
	end

	local payload: Types.ShotPayload = {
		shooter = player,
		weaponId = id :: any,
		segments = allSegments,
		bounces = finalBounces,
		hitCharacter = if finalHit ~= nil then finalHit.character else nil,
	}

	fireEvent:FireAllClients(payload)

	return true, payload
end

return ProjectileService
