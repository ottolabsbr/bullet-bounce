--!strict
-- ServerMain — bootstrap for the Bullet Bounce server side.
--
-- Creates the remote contract, wires player lifecycle to AntiCheat and
-- exposes the trusted entry points: RequestFire, InspectRequest.
--
-- Remote contract:
--   RequestFire     client -> server   shot request (weaponId, origin, direction)
--   InspectRequest  client -> server   magazine inspection (weaponId)
--   FireEvent       server -> clients  replicated trajectory (tracers)
--   AmmoSyncEvent   server -> shooter  authoritative ammo (weaponId, ammo, isInspect)
--   DamageEvent     server -> victim   damage feedback (damage, attackerName)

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
local ammoSyncEvent = ensureRemote("AmmoSyncEvent", "RemoteEvent")
local damageEvent = ensureRemote("DamageEvent", "RemoteEvent")

-- 2) Services.
local ProjectileService = require(ServerScriptService.BulletBounce:WaitForChild("ProjectileService"))
local AntiCheat = require(ServerScriptService.BulletBounce:WaitForChild("AntiCheat"))

-- 3) Player lifecycle: full magazines on join, cleanup on leave.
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

-- 4) The only shooting entry point. Everything is validated server-side;
--    the client merely asks.
requestFire.OnServerEvent:Connect(function(player: Player, weaponId: any, origin: any, direction: any)
	ProjectileService.processShot(player, weaponId, origin, direction)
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

print("[BulletBounce] server ready")

-- Exported for tests via the Studio MCP (execute_luau in Edit mode).
_G.BulletBounce = {
	remotes = remotes,
	fireEvent = fireEvent,
	requestFire = requestFire,
	inspectRequest = inspectRequest,
	ammoSyncEvent = ammoSyncEvent,
	damageEvent = damageEvent,
	ProjectileService = ProjectileService,
	AntiCheat = AntiCheat,
}
