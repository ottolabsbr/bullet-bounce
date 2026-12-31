--!strict
-- AntiCheat — a validação de tiros no SERVIDOR (o "guarda de trânsito").
--
-- 🎓 A regra de ouro da segurança em jogos: o cliente SÓ PIDE atirar; todas as
-- decisões (cadência, munição, sanidade da geometria, estado de vivo, validade
-- da arma) moram AQUI, no servidor. Um trapaceiro pode mandar o que quiser pelo
-- "interfone", mas o servidor confere tudo antes de deixar passar — como um
-- guarda que não deixa carro entrar sem documento.
--
-- Checagens da seção 3.5 do doc de design, mais a sanitização de NaN/Inf vinda
-- das práticas de segurança do Roblox (roblox-security).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local bulletBounce = ReplicatedStorage:WaitForChild("BulletBounce")
local WeaponConfig = require(bulletBounce:WaitForChild("Modules"):WaitForChild("WeaponConfig"))

local AntiCheat = {}

-- Carimbo de hora do último tiro POR ARMA: trocar de arma nunca dribla a
-- cadência da arma que você atirou (nem herda o cooldown de outra arma).
local lastShotTime: { [Player]: { [string]: number } } = {}
local ammoRemaining: { [Player]: { [string]: number } } = {}

export type ValidationFailure =
	"invalid-weapon"
	| "dead"
	| "invalid-origin"
	| "invalid-direction"
	| "origin-far-from-player"
	| "cadence"
	| "no-ammo"

local function isFiniteVector(v: any): boolean
	if typeof(v) ~= "Vector3" then
		return false
	end
	local vec = v :: Vector3
	return vec.X == vec.X -- truque de detecção de NaN (NaN ~= NaN)
		and vec.Y == vec.Y
		and vec.Z == vec.Z
		and vec.Magnitude < math.huge
end

function AntiCheat.resetMagazines(player: Player): ()
	local magazines: { [string]: number } = {}
	local lastByWeapon: { [string]: number } = {}
	for weaponId, config in WeaponConfig do
		magazines[weaponId] = config.magazineSize
		-- -inf permite que um jogador que acabou de nascer atire imediatamente,
		-- não importa há quanto tempo o servidor está ligado (os.clock() mede o tempo de funcionamento).
		lastByWeapon[weaponId] = -math.huge
	end
	ammoRemaining[player] = magazines
	lastShotTime[player] = lastByWeapon
end

function AntiCheat.onPlayerAdded(player: Player): ()
	AntiCheat.resetMagazines(player)
end

function AntiCheat.onPlayerRemoving(player: Player): ()
	lastShotTime[player] = nil
	ammoRemaining[player] = nil
end

function AntiCheat.getAmmo(player: Player, weaponId: string): number?
	local magazines = ammoRemaining[player]
	if magazines == nil then
		return nil
	end
	return magazines[weaponId]
end

function AntiCheat.reload(player: Player, weaponId: string): ()
	local magazines = ammoRemaining[player]
	local config = WeaponConfig[weaponId]
	if magazines ~= nil and config ~= nil then
		magazines[weaponId] = config.magazineSize
	end
end

--[[
	Valida um pedido de tiro. Devolve (true) quando o tiro pode seguir, ou
	(false, motivo) quando deve ser rejeitado.

	O servidor NUNCA confia na geometria que vem do cliente: `origin` (a origem
	do tiro) precisa estar perto do HumanoidRootPart do jogador, e `direction`
	(a direção) precisa ser um vetor sensato, finito e normalizado. O jogador
	precisa estar vivo, com um Humanoid vivo.
]]
function AntiCheat.validateShot(
	player: Player,
	weaponId: any,
	origin: any,
	direction: any
): (boolean, ValidationFailure?)
	if typeof(weaponId) ~= "string" or WeaponConfig[weaponId :: string] == nil then
		return false, "invalid-weapon"
	end

	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if character == nil or character.Parent == nil or humanoid == nil or humanoid.Health <= 0 then
		return false, "dead"
	end

	if not isFiniteVector(origin) or not isFiniteVector(direction) then
		return false, "invalid-origin"
	end

	local originVec = origin :: Vector3
	local directionVec = direction :: Vector3

	-- A direção precisa chegar normalizada (com folga pequena para o float).
	local directionMagnitude = directionVec.Magnitude
	if directionMagnitude < 0.9 or directionMagnitude > 1.1 then
		return false, "invalid-direction"
	end

	-- A origem precisa estar perto do tronco do jogador: nada de arma dos outros.
	local rootPart = character:FindFirstChild("HumanoidRootPart")
	if rootPart == nil or not rootPart:IsA("BasePart") then
		return false, "origin-far-from-player"
	end

	local distance = (originVec - rootPart.Position).Magnitude
	if distance > 10 then
		return false, "origin-far-from-player"
	end

	-- A cadência é controlada por id de arma.
	local config = WeaponConfig[weaponId :: string]
	local now = os.clock()
	local lastByWeapon = lastShotTime[player]
	local last = (lastByWeapon and lastByWeapon[weaponId :: string]) or -math.huge
	if now - last < config.fireRate * 0.9 then
		return false, "cadence"
	end

	-- Munição: o contador no servidor é a única fonte da verdade.
	local magazines = ammoRemaining[player]
	if magazines == nil or (magazines[weaponId :: string] or 0) <= 0 then
		return false, "no-ammo"
	end

	return true, nil
end

--[[
	Consome uma bala e carimba a cadência DESTA arma.
	Chame DEPOIS de o tiro ter sido validado e simulado.
]]
function AntiCheat.consumeShot(player: Player, weaponId: string): ()
	local lastByWeapon = lastShotTime[player]
	if lastByWeapon == nil then
		lastByWeapon = {}
		lastShotTime[player] = lastByWeapon
	end
	lastByWeapon[weaponId] = os.clock()

	local magazines = ammoRemaining[player]
	if magazines ~= nil and (magazines[weaponId] or 0) > 0 then
		magazines[weaponId] -= 1
	end
end

return AntiCheat
