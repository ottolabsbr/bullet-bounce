--!strict
-- WeaponService — entrega as seis Tools visuais de arma no Backpack de cada
-- jogador a cada spawn (Sprint 5).
--
-- 🎓 Pense numa arma de jogo: ela é só um "adorno na mão". Este serviço só
-- garante que a arma VISUAL exista na mochila do jogador. Ela NUNCA atira sozinha
-- (não tem manipulador de Activated); o combate de verdade continua sendo
-- autoritativo no servidor (ProjectileService + AntiCheat via remoto RequestFire).
--
-- Equipar é decisão do cliente (WeaponVisualService), e equipar replica — então
-- todo mundo vê a arma na mão dos outros.
--
-- Idempotente por spawn: uma Tool que já está no Backpack OU já está equipada no
-- personagem é mantida (equipar tira a Tool do Backpack, então checar só o
-- Backpack criaria Tools duplicadas); só as que faltam são construídas.

local Players = game:GetService("Players")

local bulletBounce = game:GetService("ReplicatedStorage"):WaitForChild("BulletBounce")
local WeaponConfig = require(bulletBounce:WaitForChild("Modules"):WaitForChild("WeaponConfig"))
local WeaponVisuals = require(bulletBounce:WaitForChild("Modules"):WaitForChild("WeaponVisuals"))

local LifecycleService = require(script.Parent:WaitForChild("LifecycleService"))

local WeaponService = {}

local initialized = false

local function ensureTools(player: Player): ()
	local backpack = player:FindFirstChildOfClass("Backpack")
	if backpack == nil then
		backpack = player:WaitForChild("Backpack", 5)
	end
	if backpack == nil or player.Parent == nil then
		return
	end

	for weaponId in WeaponConfig do
		if player.Parent == nil then
			return
		end
		local character = player.Character
		local inBackpack = backpack:FindFirstChild(weaponId :: string)
		local inCharacter = if character ~= nil
			then character:FindFirstChild(weaponId :: string)
			else nil
		local hasTool = (inBackpack ~= nil and inBackpack:IsA("Tool"))
			or (inCharacter ~= nil and inCharacter:IsA("Tool"))
		if not hasTool then
			local ok, tool = pcall(WeaponVisuals.build, weaponId :: string)
			if ok and tool ~= nil then
				(tool :: Tool).Parent = backpack
			elseif not ok then
				warn(`[BulletBounce] failed to build weapon tool {weaponId}: {tool}`)
			end
		end
	end
end

function WeaponService.init(): ()
	if initialized then
		return
	end
	initialized = true

	LifecycleService.addCharacterSpawnedListener(function(player: Player, _character: Model)
		task.spawn(ensureTools, player)
	end)

	-- Jogadores que entraram antes deste serviço ter sido inicializado.
	for _, player in Players:GetPlayers() do
		task.spawn(ensureTools, player)
	end
end

-- Exposto para a suíte de testes do Sprint 5 (dev/sprint5-test.luau).
WeaponService._ensureTools = ensureTools

return WeaponService