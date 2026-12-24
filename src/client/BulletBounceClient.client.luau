--!strict
-- BulletBounceClient — Sprint 2 combat client.
--
-- Wiring:
--   HudService      minimalist HUD (crosshair, hidden ammo, damage edges)
--   InputService    Input Action System controls (fire/reload/weapons)
--   TracerService       local prediction + server-confirmed tracers
--   SurfaceAudioService distinct surface timbres + gunshot feedback
--   Remotes             RequestFire / InspectRequest / FireEvent / AmmoSyncEvent / DamageEvent
--
-- Sprint 2 scope: combat feel. Movement/lean stay on default Roblox controls.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local bulletBounce = ReplicatedStorage:WaitForChild("BulletBounce")
local remotes = bulletBounce:WaitForChild("Remotes")
local Types = require(bulletBounce:WaitForChild("Shared"):WaitForChild("Types"))
local WeaponConfig = require(bulletBounce:WaitForChild("Modules"):WaitForChild("WeaponConfig"))

local TracerService = require(script.Parent:WaitForChild("Modules"):WaitForChild("TracerService"))
local HudService = require(script.Parent:WaitForChild("Modules"):WaitForChild("HudService"))
local InputService = require(script.Parent:WaitForChild("Modules"):WaitForChild("InputService"))
local SurfaceAudioService = require(script.Parent:WaitForChild("Modules"):WaitForChild("SurfaceAudioService"))

local player = Players.LocalPlayer
local camera = workspace.CurrentCamera

local requestFire = remotes:WaitForChild("RequestFire")
local inspectRequest = remotes:WaitForChild("InspectRequest")
local fireEvent = remotes:WaitForChild("FireEvent")
local ammoSyncEvent = remotes:WaitForChild("AmmoSyncEvent")
local damageEvent = remotes:WaitForChild("DamageEvent")

-- Weapon order matches HUD 1-4 keys.
local WEAPON_ORDER = { "Corner", "BankShot", "Skipper", "Mirror" }
local currentWeaponIndex = 1

local function currentWeaponId(): string
	return WEAPON_ORDER[currentWeaponIndex]
end

-- Helmet camera (TTK heritage): first person with mouse lock.
player.CameraMode = Enum.CameraMode.LockFirstPerson

-- HUD first: it creates the touch buttons the input bindings need.
SurfaceAudioService.init()
local touchButtons = HudService.init()
HudService.setWeapon(currentWeaponId())

-- Fire: predict locally (instant tracer), then ask the server to validate.
local function fireCurrentWeapon(): ()
	local character = player.Character
	local rootPart = character and character:FindFirstChild("HumanoidRootPart")
	if rootPart == nil or not rootPart:IsA("BasePart") then
		return
	end
	if camera == nil then
		return
	end

	local origin = camera.CFrame.Position
	local direction = camera.CFrame.LookVector

	TracerService.predict(currentWeaponId(), origin, direction)
	SurfaceAudioService.playGunshot(origin, true)
	requestFire:FireServer(currentWeaponId(), origin, direction)
end

-- R = magazine inspection (TTK heritage): ask the server for the true
-- count and reveal it for 2s. Reloading is automatic when the magazine
-- runs dry (server-side, with a delay — no spam).
local function inspectCurrentWeapon(): ()
	inspectRequest:FireServer(currentWeaponId())
end

local function selectWeapon(index: number): ()
	if index < 1 or index > #WEAPON_ORDER then
		return
	end
	currentWeaponIndex = index
	HudService.setWeapon(currentWeaponId())
end

local function cycleWeapon(delta: number): ()
	local count = #WEAPON_ORDER
	selectWeapon((currentWeaponIndex - 1 + delta) % count + 1)
end

InputService.init({
	onFire = fireCurrentWeapon,
	onReload = inspectCurrentWeapon,
	onWeaponSelected = selectWeapon,
	onWeaponCycle = cycleWeapon,
	touchButtons = touchButtons,
})

--[[
	Server-confirmed trajectories:
	  - Tracers and gunshot only for OTHER players (our own were predicted).
	  - Surface impact sounds for EVERY shot, including our own: the timbre
	    tells the shooter which surface their ricochet hit.
]]
local MAX_IMPACT_SOUNDS = 4

fireEvent.OnClientEvent:Connect(function(payload: any)
	local shot = payload :: Types.ShotPayload
	local isLocal = shot.shooter == player

	if not isLocal then
		local first = shot.segments[1]
		if first ~= nil then
			SurfaceAudioService.playGunshot(first.start, false)
		end

		local ok, err = pcall(TracerService.renderServerPayload, shot)
		if not ok then
			warn("[BulletBounce] tracer render failed:", err)
		end
	end

	local playedPositions: { Vector3 } = {}
	for _, segment in shot.segments do
		if segment.instance == nil or #playedPositions >= MAX_IMPACT_SOUNDS then
			continue
		end

		-- Multi-pellet weapons can land several segments on the same spot.
		local duplicate = false
		for _, previous in playedPositions do
			if (previous - segment.finish).Magnitude < 1 then
				duplicate = true
				break
			end
		end
		if duplicate then
			continue
		end

		playedPositions[#playedPositions + 1] = segment.finish
		SurfaceAudioService.playImpact(segment.finish, segment.instance)
	end
end)

-- Ammo sync from the server (authoritative magazine state).
-- Silent by default: the HUD only reveals the magazine on inspection (R).
local ammoCache: { [string]: number } = {}

ammoSyncEvent.OnClientEvent:Connect(function(weaponId: string, ammo: number, isInspect: boolean)
	if WeaponConfig[weaponId] == nil then
		return
	end

	ammoCache[weaponId] = ammo

	if isInspect then
		HudService.showAmmo(ammo, weaponId, 2)
	end
end)

-- Damage feedback: red edges flash when this player is hit.
damageEvent.OnClientEvent:Connect(function(_damage: number, _attacker: string)
	HudService.flashDamage()
end)

print("[BulletBounce] client ready — M1 fire, R magazine, 1-4 weapons")
