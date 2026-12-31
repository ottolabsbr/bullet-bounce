--!strict
-- ServerMain — o "tabuleiro de ligados" (bootstrap) do lado SERVIDOR do Bullet Bounce.
--
-- 🎓 "Bootstrap" = o script que liga tudo na ordem certa quando o jogo sobe,
-- como o painel de energia de uma casa: primeiro os disjuntores, depois as luzes.
-- Este é o PAINEL do servidor: ele cria os "interfones" (remotes), conecta a
-- vida do jogador ao AntiCheat/LifecycleService, faz o loop da partida FFA e
-- expõe as ÚNICAS portas de entrada confiáveis: RequestFire, InspectRequest.
--
-- 🎓 Lembrete de ouro: o servidor é o ÁRBITRO. O cliente (o jogador) só PIDE;
-- quem valida e decide é tudo aqui. Nunca confie no que o cliente manda.
--
-- Contrato dos remotes (os "interfones" cliente↔servidor):
--   RequestFire      cliente -> servidor   pedido de tiro (weaponId, origem, direção)
--   InspectRequest   cliente -> servidor   inspeção do pente (weaponId)
--   RequestGrenade   cliente -> servidor   arremesso da granada arco-íris (direção)
--   FireEvent        servidor -> clientes  trajetória replicada (traçantes)
--   AmmoSyncEvent    servidor -> atirador  munição autoritativa (weaponId, munição, isInspect)
--   DamageEvent      servidor -> vítima    feedback de dano (dano, nome do atacante)
--   EliminationEvent servidor -> clientes  pacote do kill feed (Types.EliminationPayload)

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Players = game:GetService("Players")

local bulletBounce = ReplicatedStorage:WaitForChild("BulletBounce")
local WeaponConfig = require(bulletBounce:WaitForChild("Modules"):WaitForChild("WeaponConfig"))

-- 1) Contrato de remotes (criado antes de qualquer outro script depender dele).
local remotes = bulletBounce:FindFirstChild("Remotes")
if remotes == nil then
	remotes = Instance.new("Folder")
	remotes.Name = "Remotes"
	remotes.Parent = bulletBounce
end

local function ensureRemote(name: string, className: string): RemoteEvent
	local existing = remotes:FindFirstChild(name)
	if existing ~= nil and existing:IsA(className) then
		return existing :: RemoteEvent
	end
	if existing ~= nil then
		existing:Destroy()
	end

	local remote = Instance.new(className)
	remote.Name = name
	remote.Parent = remotes
	return remote :: RemoteEvent
end

local fireEvent = ensureRemote("FireEvent", "RemoteEvent")
local requestFire = ensureRemote("RequestFire", "RemoteEvent")
local inspectRequest = ensureRemote("InspectRequest", "RemoteEvent")
local requestGrenade = ensureRemote("RequestGrenade", "RemoteEvent")
local ammoSyncEvent = ensureRemote("AmmoSyncEvent", "RemoteEvent")
local damageEvent = ensureRemote("DamageEvent", "RemoteEvent")
local eliminationEvent = ensureRemote("EliminationEvent", "RemoteEvent")

-- 2) Serviços (os "departamentos" do servidor, cada um num módulo).
local ProjectileService = require(ServerScriptService.BulletBounce:WaitForChild("ProjectileService"))
local AntiCheat = require(ServerScriptService.BulletBounce:WaitForChild("AntiCheat"))
local LifecycleService = require(ServerScriptService.BulletBounce:WaitForChild("LifecycleService"))
local MatchService = require(ServerScriptService.BulletBounce:WaitForChild("MatchService"))
local WeaponService = require(ServerScriptService.BulletBounce:WaitForChild("WeaponService"))
local GrenadeService = require(ServerScriptService.BulletBounce:WaitForChild("GrenadeService"))
local SpeedCubeService = require(ServerScriptService.BulletBounce:WaitForChild("SpeedCubeService"))
local StatusEffectService = require(ServerScriptService.BulletBounce:WaitForChild("StatusEffectService"))
local HealthCubeService = require(ServerScriptService.BulletBounce:WaitForChild("HealthCubeService"))

-- Ciclo de vida PRIMEIRO: desliga o CharacterAutoLoads antes de alguém entrar/nascer.
LifecycleService.init()
ProjectileService.damageHook = MatchService.recordDamage
ProjectileService.statusEffectHook = function(attacker: Player, hit: any, weaponId: string)
	if weaponId == "ShrinkRay" or weaponId == "FreezeGun" then
		StatusEffectService.onWeaponHit(attacker, hit, weaponId)
	end
end
GrenadeService.damageHook = MatchService.recordDamage
StatusEffectService.damageHook = MatchService.recordDamage
MatchService.init()
-- Tools visuais de arma no Backpack a cada spawn (Sprint 5).
WeaponService.init()
-- Cubos azuis de velocidade no chão: boost de 10s + rastro azul, reaparecem em outro lugar (Sprint 6).
SpeedCubeService.init()
-- Efeitos de status das armas especiais: ShrinkRay (encolhe, pode ser pisado) e FreezeGun (congela).
StatusEffectService.init()
-- Cubos vermelhos de vida no chão: restauram 25% de vida, reaparecem em outro lugar (Sprint 8).
HealthCubeService.init()

-- 3) Ciclo de vida do jogador: pente cheio ao entrar e a cada spawn, limpeza ao sair.
local function onPlayerJoined(player: Player): ()
	AntiCheat.onPlayerAdded(player)

	for weaponId, config in WeaponConfig do
		ammoSyncEvent:FireClient(player, weaponId, config.magazineSize, false)
	end
end

Players.PlayerAdded:Connect(onPlayerJoined)
Players.PlayerRemoving:Connect(function(player: Player)
	AntiCheat.onPlayerRemoving(player)
end)

-- Trata jogadores que entraram ANTES deste script ter rodado.
for _, player in Players:GetPlayers() do
	onPlayerJoined(player)
end

LifecycleService.addCharacterSpawnedListener(function(player: Player, _character: Model)
	for weaponId, config in WeaponConfig do
		ammoSyncEvent:FireClient(player, weaponId, config.magazineSize, false)
	end
end)

-- 4) A ÚNICA porta de entrada de tiro. Tudo é validado no servidor; o cliente
--    apenas pede.
requestFire.OnServerEvent:Connect(function(player: Player, weaponId: any, origin: any, direction: any)
	ProjectileService.processShot(player, weaponId, origin, direction)
end)

-- 4b) Granadas arco-íris (Sprint 6): cooldown/vivo/geometria tudo validado no
--    servidor dentro de GrenadeService.handleRequest.
requestGrenade.OnServerEvent:Connect(function(player: Player, direction: any)
	GrenadeService.handleRequest(player, direction)
end)

-- 5) Inspeção do pente (R): o servidor é a fonte da verdade da munição.
inspectRequest.OnServerEvent:Connect(function(player: Player, weaponId: any)
	if typeof(weaponId) ~= "string" or WeaponConfig[weaponId :: string] == nil then
		return
	end

	local ammo = AntiCheat.getAmmo(player, weaponId :: string)
	if ammo ~= nil then
		ammoSyncEvent:FireClient(player, weaponId :: string, ammo, true)
	end
end)

print("[BulletBounce] server ready (FFA Sprint 4)")

-- Exportado para Scripts do servidor na VM principal do jogo (nota: o
-- execute_luau do Studio MCP roda numa VM de comando isolada, com seu próprio
-- _G/cache de módulos).
_G.BulletBounce = {
	remotes = remotes,
	fireEvent = fireEvent,
	requestFire = requestFire,
	inspectRequest = inspectRequest,
	requestGrenade = requestGrenade,
	ammoSyncEvent = ammoSyncEvent,
	damageEvent = damageEvent,
	eliminationEvent = eliminationEvent,
	ProjectileService = ProjectileService,
	AntiCheat = AntiCheat,
	LifecycleService = LifecycleService,
	MatchService = MatchService,
	WeaponService = WeaponService,
	GrenadeService = GrenadeService,
	SpeedCubeService = SpeedCubeService,
	StatusEffectService = StatusEffectService,
	HealthCubeService = HealthCubeService,
}
