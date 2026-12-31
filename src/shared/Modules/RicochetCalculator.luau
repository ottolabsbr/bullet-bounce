--!strict
-- RicochetCalculator — o CORAÇÃO MATEMÁTICO do jogo: reflexão de vetores e
-- raycast iterativo para simular a bala quicando (ricocheteando).
--
-- 🎓 A grande ideia: um ricochete obedece à MESMA regra da luz batendo no
-- espelho — o ângulo de chegada é igual ao ângulo de saída. Quando a bolinha de
-- gude bate de lado na parede, ela "reflete" num ângulo espelhado. Esta função
-- faz essa conta vetorial.
--
-- 🎓 "Raycast" = atirar um raio invisível e perguntar ao mundo: "o que eu toco
-- primeiro?". É como acender uma lanterna num quarto escuro e ver onde o feixe
-- para. Usamos isso para saber onde a bala bate.
--
-- Na prática só o servidor usa (pois mexe no workspace com workspace:Raycast),
-- mas ele mora em ReplicatedStorage para que o CLIENTE possa refazer a MESMA
-- conta e prever o rastro da bala (deixando o jogo fluido).
--
-- Ordem dos eventos em cada trecho (do doc de design, seção 2.1):
--   andar (raycast) -> colidiu com superfície? -> colidiu com alvo? ->
--   soma +1 no contador de quiques -> para se estourar o limite máximo.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local bulletBounce = ReplicatedStorage:WaitForChild("BulletBounce")
local Types = require(bulletBounce:WaitForChild("Shared"):WaitForChild("Types"))
local SurfaceTags = require(bulletBounce:WaitForChild("Modules"):WaitForChild("SurfaceTags"))

local RicochetCalculator = {}

RicochetCalculator.MAX_RICOCHETS_DEFAULT = 3
RicochetCalculator.SPEED_LOSS_PER_BOUNCE = 0.25
RicochetCalculator.DAMAGE_LOSS_PER_BOUNCE = 0.20
RicochetCalculator.DEFAULT_RANGE = 500
-- Um passinho curto dado após cada quique, para o próximo raycast NÃO bater de
-- novo na MESMA superfície (senão ela ficaria quicando infinite loop no mesmo
-- lugar). É pequeno o bastante para continuar visualmente preciso.
RicochetCalculator.BOUNCE_EPSILON = 0.05

export type Trajectory = Types.Trajectory
export type TrajectorySegment = Types.TrajectorySegment
export type ComputeBounceOptions = Types.ComputeBounceOptions

-- 🎓 NUNCA confie no Vector3.Unit nem no Vector3.Magnitude com entrada "hostil":
-- no Luau, Vector3.zero.Unit vira (NaN, NaN, NaN) — "NaN" = "Not a Number", um
-- valor inválido que quebra comparações. Componentes minúsculos também podem "vazar"
-- (underflow) do float32 e virar (inf, nan, inf). E comparações com NaN
-- (< 1e-6) são SEMPRE falsas. Por isso validamos o vetor antes de usá-lo.
local function isFiniteVector(v: any): boolean
	if typeof(v) ~= "Vector3" then
		return false
	end
	local x, y, z = v.X, v.Y, v.Z
	return x == x and y == y and z == z
		and x ~= math.huge and x ~= -math.huge
		and y ~= math.huge and y ~= -math.huge
		and z ~= math.huge and z ~= -math.huge
end

local function safeUnitWithMinLen(v: any, minLen: number): Vector3?
	if not isFiniteVector(v) then
		return nil
	end
	-- Calcula o comprimento em float64 via math.sqrt para que quadrados
	-- minúsculos (subnormais) do float32 não vazem para zero.
	local len = math.sqrt(v.X * v.X + v.Y * v.Y + v.Z * v.Z)
	if len ~= len or len == math.huge or len < minLen then
		return nil
	end
	local inv = 1 / len
	return Vector3.new(v.X * inv, v.Y * inv, v.Z * inv)
end

--[[
	Reflete `direction` (a direção em que a bala ia) numa superfície cuja "normal"
	é `normal` (a direção para FORA da superfície, como uma seta apontando para o
	céu a partir do chão).

	🎓 A fórmula R = D - 2 * (D · N) * N é a regra do espelho: "D · N" (produto
	escalar) mede quão de frente a bala ia para a parede; essa medida é usada para
	inverter a componente do movimento que aponta para dentro da parede. O resultado
	`R` é a direção para onde a bala quica — exatamente como a luz rebate no espelho.

	Devolve nil para entradas não finitas/degeneradas (vetores zero, NaN/Inf, ou
	ângulos raspantes que gerariam um reflexo quase zero).
]]
function RicochetCalculator.reflect(direction: Vector3, normal: Vector3): Vector3?
	local unitDirection = safeUnitWithMinLen(direction, 1e-6)
	local unitNormal = safeUnitWithMinLen(normal, 1e-6)
	if unitDirection == nil or unitNormal == nil then
		return nil
	end

	local reflected = unitDirection - 2 * unitDirection:Dot(unitNormal) * unitNormal
	return safeUnitWithMinLen(reflected, 1e-4)
end

local function findCharacterFromInstance(instance: Instance): Model?
	local current: Instance? = instance
	while current ~= nil and current ~= workspace do
		if current:IsA("Model") then
			return current :: Model
		end
		current = current.Parent
	end
	return nil
end

--[[
	Simula a trajetória de uma bala com raycasts iterativos (um após o outro).

	🎓 Pense num besouro andando numa sala: ele vai em frente até bater na parede,
	reflete, segue até a próxima parede... Este laço faz isso pela bala. A cada
	"passo", atiramos um raio (raycast) para ver onde a bala bate.

	`origin`/`direction` descrevem o tiro. A bala viaja até `options.range` studs
	no total e pode quicar no máximo `maxBounces` vezes em superfícies etiquetadas
	"RicochetSurface". Superfícies "AbsorbSurface" (e as sem etiqueta) param a
	bala. Acertar um personagem vivo para a bala e é reportado em `trajectory.hit`.

	Devolve a trajetória completa: um trecho por voo em linha reta, em ordem,
	pronta para desenhar o traçante e processar o acerto.
]]
function RicochetCalculator.computeBounce(
	origin: Vector3,
	direction: Vector3,
	maxBounces: number,
	options: ComputeBounceOptions?
): Trajectory
	options = options or {}

	local range = options.range or RicochetCalculator.DEFAULT_RANGE
	if typeof(range) ~= "number" or range ~= range or range == math.huge or range == -math.huge then
		range = RicochetCalculator.DEFAULT_RANGE
	elseif range < 0 then
		range = 0
	end

	local safeMaxBounces = maxBounces
	if typeof(safeMaxBounces) ~= "number" or safeMaxBounces ~= safeMaxBounces or safeMaxBounces < 0 then
		safeMaxBounces = 0
	elseif safeMaxBounces ~= math.huge then
		safeMaxBounces = math.floor(safeMaxBounces)
	end

	local ignoreDescendants = options.ignoreDescendants or {}

	local segments: { TrajectorySegment } = {}
	local cursor = origin
	local unitDirection = safeUnitWithMinLen(direction, 1e-6)
	local remainingRange = range
	local bounces = 0
	local hit: Types.TargetHit? = nil
	local terminatedBy: Types.TrajectoryTermination = "range"

	if unitDirection == nil or not isFiniteVector(origin) then
		return {
			segments = segments,
			bounces = 0,
			hit = nil,
			terminatedBy = "degenerate",
		}
	end
	local travelDirection = unitDirection

	while remainingRange > 0 do
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = ignoreDescendants
		params.RespectCanCollide = true

		local result = workspace:Raycast(cursor, travelDirection * remainingRange, params)

		if result == nil then
			-- Voou até o fim do alcance sem bater em nada.
			segments[#segments + 1] = {
				start = cursor,
				finish = cursor + travelDirection * remainingRange,
				bouncesBefore = bounces,
			}
			terminatedBy = "range"
			break
		end

		local segmentLength = (result.Position - cursor).Magnitude

		segments[#segments + 1] = {
			start = cursor,
			finish = result.Position,
			normal = result.Normal,
			instance = result.Instance,
			bouncesBefore = bounces,
		}

		remainingRange -= segmentLength

		-- 1) Colidir com um ALVO tem prioridade sobre quicar na superfície.
		local character = findCharacterFromInstance(result.Instance)
		if character ~= nil then
			local humanoid = character:FindFirstChildOfClass("Humanoid")
			if humanoid ~= nil and humanoid.Health > 0 then
				hit = {
					character = character,
					humanoid = humanoid,
					position = result.Position,
					instance = result.Instance :: BasePart,
				}
				terminatedBy = "target"
				break
			end
		end

		-- 2) Superfícies macias ABSORVEM a bala (ela morre aqui).
		if SurfaceTags.isAbsorb(result.Instance) then
			terminatedBy = "absorb"
			break
		end

		-- 3) Sem quiques restantes: a bala morre nesta superfície dura.
		if bounces >= safeMaxBounces then
			terminatedBy = "max-bounces"
			break
		end

		-- 4) Ricochete: calcula a nova direção (reflexão no espelho) e segue.
		local reflected = RicochetCalculator.reflect(travelDirection, result.Normal)
		if reflected == nil then
			terminatedBy = "degenerate"
			break
		end

		bounces += 1
		travelDirection = reflected
		cursor = result.Position + result.Normal * RicochetCalculator.BOUNCE_EPSILON
		remainingRange -= RicochetCalculator.BOUNCE_EPSILON
	end

	return {
		segments = segments,
		bounces = bounces,
		hit = hit,
		terminatedBy = terminatedBy,
	}
end

--[[
	Aplica as "taxas" cobradas a cada quique — a bala cansa e enfraquece:
	  -20% de DANO por quique (acumulativo, multiplicativo)
	  -25% de VELOCIDADE por quique (acumulativo, multiplicativo)

	🎓 "Multiplicativo" quer dizer: cada quique multiplica o valor restante por
	0,8 (dano) ou 0,75 (velocidade). Então 2 quiques NÃO são -40%, são menos:
	100 → 80 → 64 de dano. Quanto mais quica, mais fraca fica — por isso miros
	diretos são mais fortes que tiro cheio de quique.

	Os rifles Mirror passam `noSpeedLossOnFirstBounce = true`: a PRIMEIRA
	superfície não deixa a bala mais lenta (o trunfo do Mirror).
]]
function RicochetCalculator.applyBouncePenalties(
	baseDamage: number,
	baseSpeed: number,
	bounceCount: number,
	noSpeedLossOnFirstBounce: boolean?
): (number, number)
	local damageBounces = math.max(bounceCount, 0)
	local speedBounces = damageBounces

	if noSpeedLossOnFirstBounce and speedBounces >= 1 then
		speedBounces = speedBounces - 1
	end

	local damage = baseDamage * (1 - RicochetCalculator.DAMAGE_LOSS_PER_BOUNCE) ^ damageBounces
	local speed = baseSpeed * (1 - RicochetCalculator.SPEED_LOSS_PER_BOUNCE) ^ speedBounces

	return damage, speed
end

return RicochetCalculator
