--!strict
-- ServerMain — bootstrap for the Bullet Bounce server side.
--
-- Creates the remote contract, wires player lifecycle to AntiCheat and
-- LifecycleService, runs the FFA MatchService loop and exposes the trusted
-- entry points: RequestFire, InspectRequest.
--
-- Remote contract:
--   RequestFire      client -> server   shot request (weaponId, origin, direction)
--   InspectRequest   client -> server   magazine inspection (weaponId)
--   RequestGrenade   client -> server   rainbow grenade throw (direction)
--   FireEvent        server -> clients  replicated trajectory (tracers)
--   AmmoSyncEvent    server -> shooter  authoritative ammo (weaponId, ammo, isInspect)
--   DamageEvent      server -> victim   damage feedback (damage, attackerName)
--   EliminationEvent server -> clients  kill feed payload (Types.EliminationPayload)

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Players = game:GetService("Players")

local bulletBounce = ReplicatedStorage:WaitForChild("BulletBounce")
local WeaponConfig = require(bulletBounce:WaitForChild("Modules"):WaitForChild("WeaponConfig"))

-- 1) Remote contract (created before anything else requires it).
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

-- 2) Services.
local ProjectileService = require(ServerScriptService.BulletBounce:WaitForChild("ProjectileService"))
local AntiCheat = require(ServerScriptService.BulletBounce:WaitForChild("AntiCheat"))
local LifecycleService = require(ServerScriptService.BulletBounce:WaitForChild("LifecycleService"))
local MatchService = require(ServerScriptService.BulletBounce:WaitForChild("MatchService"))
local WeaponService = require(ServerScriptService.BulletBounce:WaitForChild("WeaponService"))
local GrenadeService = require(ServerScriptService.BulletBounce:WaitForChild("GrenadeService"))
local SpeedCubeService = require(ServerScriptService.BulletBounce:WaitForChild("SpeedCubeService"))
local StatusEffectService = require(ServerScriptService.BulletBounce:WaitForChild("StatusEffectService"))
local HealthCubeService = require(ServerScriptService.BulletBounce:WaitForChild("HealthCubeService"))

-- Lifecycle first: disables CharacterAutoLoads before anyone joins/spawns.
LifecycleService.init()
ProjectileService.damageHook = MatchService.recordDamage
ProjectileService.statusEffectHook = function(attacker: Player, hit: any, weaponId: string)
	if weaponId == "ShrinkRay" or weaponId == "BalloonGun" then
		StatusEffectService.onWeaponHit(attacker, hit, weaponId)
	end
end
GrenadeService.damageHook = MatchService.recordDamage
StatusEffectService.damageHook = MatchService.recordDamage
MatchService.init()
-- Visual weapon Tools in the Backpack on every spawn (Sprint 5).
WeaponService.init()
-- Blue floor speed cubes: 10s speed boost + blue trail, respawn elsewhere (Sprint 6).
SpeedCubeService.init()
-- Special weapon status effects: ShrinkRay (stompable) & BalloonGun (Sprint 7).
StatusEffectService.init()
-- Red floor health cubes: restore 25% health, respawn elsewhere (Sprint 8).
HealthCubeService.init()

-- 3) Player lifecycle: full magazines on join and on every spawn, cleanup on leave.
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

-- Handle players that joined before this script ran.
for _, player in Players:GetPlayers() do
	onPlayerJoined(player)
end

LifecycleService.addCharacterSpawnedListener(function(player: Player, _character: Model)
	for weaponId, config in WeaponConfig do
		ammoSyncEvent:FireClient(player, weaponId, config.magazineSize, false)
	end
end)

-- 4) The only shooting entry point. Everything is validated server-side;
--    the client merely asks.
requestFire.OnServerEvent:Connect(function(player: Player, weaponId: any, origin: any, direction: any)
	ProjectileService.processShot(player, weaponId, origin, direction)
end)

-- 4b) Rainbow grenades (Sprint 6): cooldown/alive/geometry all validated
--    server-side in GrenadeService.handleRequest.
requestGrenade.OnServerEvent:Connect(function(player: Player, direction: any)
	GrenadeService.handleRequest(player, direction)
end)

-- 5) Magazine inspection (R): the server is the source of truth for ammo.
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

-- Exported for server Scripts in the main game VM (note: Studio MCP
-- execute_luau runs in an isolated command VM with its own _G/module cache).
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
