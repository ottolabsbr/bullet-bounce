--!strict
-- ServerMain — bootstrap for the Bullet Bounce server side.
--
-- Creates the remote contract, wires player lifecycle to AntiCheat and
-- exposes the single trusted entry point for shooting: RequestFire.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Players = game:GetService("Players")

local bulletBounce = ReplicatedStorage:WaitForChild("BulletBounce")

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

local fireEvent = ensureRemote("FireEvent", "RemoteEvent") -- server -> clients: trajectory
local requestFire = ensureRemote("RequestFire", "RemoteEvent") -- client -> server: shot request

-- 2) Services.
local ProjectileService = require(ServerScriptService.BulletBounce:WaitForChild("ProjectileService"))
local AntiCheat = require(ServerScriptService.BulletBounce:WaitForChild("AntiCheat"))

-- 3) Player lifecycle.
Players.PlayerAdded:Connect(function(player: Player)
	AntiCheat.onPlayerAdded(player)
end)

Players.PlayerRemoving:Connect(function(player: Player)
	AntiCheat.onPlayerRemoving(player)
end)

-- Handle players that joined before this script ran.
for _, player in Players:GetPlayers() do
	AntiCheat.onPlayerAdded(player)
end

-- 4) The only shooting entry point. Everything is validated server-side;
--    the client merely asks.
requestFire.OnServerEvent:Connect(function(player: Player, weaponId: any, origin: any, direction: any)
	ProjectileService.processShot(player, weaponId, origin, direction)
end)

print("[BulletBounce] server ready")

-- Exported for tests via the Studio MCP (execute_luau in Edit mode).
_G.BulletBounce = {
	remotes = remotes,
	fireEvent = fireEvent,
	requestFire = requestFire,
	ProjectileService = ProjectileService,
	AntiCheat = AntiCheat,
}
