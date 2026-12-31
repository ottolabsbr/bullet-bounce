--!strict
-- BulletBounceClient — combate + cliente FFA (Sprint 4).
--
-- Conexões:
--   HudService      HUD de combate + cronômetro de rodada, feed de abates, placar, resultados
--   InputService    controles do Input Action System (atirar/recarregar/armas/Tab)
--   TracerService   predição local + traçadores confirmados pelo servidor
--   SurfaceAudioService timbres distintos por superfície + feedback de tiro
--   Remotes         RequestFire / InspectRequest / FireEvent / AmmoSyncEvent /
--                   DamageEvent / EliminationEvent
--
-- A PlayerList padrão do Roblox é substituída pelo nosso placar FFA K/D (Tab).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")

local bulletBounce = ReplicatedStorage:WaitForChild("BulletBounce")
local remotes = bulletBounce:WaitForChild("Remotes")
local Types = require(bulletBounce:WaitForChild("Shared"):WaitForChild("Types"))
local WeaponConfig = require(bulletBounce:WaitForChild("Modules"):WaitForChild("WeaponConfig"))
local MatchConfig = require(bulletBounce:WaitForChild("Modules"):WaitForChild("MatchConfig"))

local TracerService = require(script.Parent:WaitForChild("Modules"):WaitForChild("TracerService"))
local HudService = require(script.Parent:WaitForChild("Modules"):WaitForChild("HudService"))
local InputService = require(script.Parent:WaitForChild("Modules"):WaitForChild("InputService"))
local SurfaceAudioService = require(script.Parent:WaitForChild("Modules"):WaitForChild("SurfaceAudioService"))
local WeaponVisualService = require(script.Parent:WaitForChild("Modules"):WaitForChild("WeaponVisualService"))

local player = Players.LocalPlayer
local camera = workspace.CurrentCamera

local requestFire = remotes:WaitForChild("RequestFire")
local inspectRequest = remotes:WaitForChild("InspectRequest")
local requestGrenade = remotes:WaitForChild("RequestGrenade")
local fireEvent = remotes:WaitForChild("FireEvent")
local ammoSyncEvent = remotes:WaitForChild("AmmoSyncEvent")
local damageEvent = remotes:WaitForChild("DamageEvent")
local eliminationEvent = remotes:WaitForChild("EliminationEvent")

-- Weapon order matches HUD 1-6 keys (the grenade is a separate button).
local WEAPON_ORDER = { "Corner", "BankShot", "Skipper", "Mirror", "ShrinkRay", "FreezeGun" }
local currentWeaponIndex = 1

local function currentWeaponId(): string
	return WEAPON_ORDER[currentWeaponIndex]
end

-- Helmet camera (TTK heritage): first person with mouse lock.
player.CameraMode = Enum.CameraMode.LockFirstPerson

-- Custom FFA scoreboard replaces Roblox's default leaderboard on Tab.
pcall(function()
	StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList, false)
end)

-- HUD first: it creates the touch buttons the input bindings need.
SurfaceAudioService.init()
local touchButtons = HudService.init()
HudService.setWeapon(currentWeaponId())

-- Is the local player currently alive and able to shoot?
local function isLocalAlive(): boolean
	local character = player.Character
	if character == nil or character.Parent == nil then
		return false
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid == nil or humanoid.Health <= 0 then
		return false
	end
	local rootPart = character:FindFirstChild("HumanoidRootPart")
	return rootPart ~= nil and rootPart:IsA("BasePart")
end

-- Fire: predict locally (instant tracer), then ask the server to validate.
local function fireCurrentWeapon(): ()
	if not isLocalAlive() then
		return
	end

	local character = player.Character
	local rootPart = character and character:FindFirstChild("HumanoidRootPart")
	if rootPart == nil or not rootPart:IsA("BasePart") then
		return
	end
	if camera == nil then
		return
	end

	-- The bullet leaves the gun: the muzzle is the shot origin (server
	-- validates it stays within 10 studs of the player root; the muzzle is
	-- ~1-2 studs away). Falls back to the camera while the weapon Tool has
	-- not replicated/equipped yet.
	local origin = WeaponVisualService.getMuzzlePosition() or camera.CFrame.Position
	-- Converge on the reticle: raycast where the camera looks and aim the
	-- muzzle at that point, so the bullet hits where the crosshair points
	-- instead of travelling parallel to it (which landed shots right of it).
	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	if player.Character ~= nil then
		rayParams.FilterDescendantsInstances = { player.Character }
	end
	local camPos = camera.CFrame.Position
	local camLook = camera.CFrame.LookVector
	local aimHit = workspace:Raycast(camPos, camLook * 1000, rayParams)
	local aimPoint = if aimHit ~= nil then aimHit.Position else camPos + camLook * 1000
	local direction = (aimPoint - origin).Unit

	TracerService.predict(currentWeaponId(), origin, direction)
	WeaponVisualService.playMuzzleFlash()
	SurfaceAudioService.playGunshot(origin, true)
	requestFire:FireServer(currentWeaponId(), origin, direction)
end

-- R = magazine inspection (TTK heritage): ask the server for the true
-- count and reveal it for 2s. Reloading is automatic when the magazine
-- runs dry (server-side, with a delay — no spam).
local function inspectCurrentWeapon(): ()
	inspectRequest:FireServer(currentWeaponId())
end

-- G = rainbow grenade (Sprint 6): the server validates cooldown/alive and
-- spawns the physical grenade; the client only asks with the look direction.
local function throwGrenade(): ()
	if not isLocalAlive() then
		return
	end
	if camera == nil then
		return
	end
	requestGrenade:FireServer(camera.CFrame.LookVector)
end

local function selectWeapon(index: number): ()
	if index < 1 or index > #WEAPON_ORDER then
		return
	end
	currentWeaponIndex = index
	WeaponVisualService.selectWeapon(currentWeaponId())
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
	onGrenade = throwGrenade,
	getFireRate = function(): number
		local config = WeaponConfig[currentWeaponId()]
		if config ~= nil then
			return config.fireRate
		end
		return 1
	end,
	onScoreboard = function(pressed: boolean)
		HudService.setScoreboardHeld(pressed)
	end,
	touchButtons = touchButtons,
})

-- Visual weapons (Sprint 5): equip on spawn/switch; the HUD weapon bar and
-- right mouse button also select/cycle weapons.
WeaponVisualService.init()
HudService.setWeaponSelectCallback(function(weaponId: string)
	local index = table.find(WEAPON_ORDER, weaponId)
	if index ~= nil then
		selectWeapon(index)
	end
end)
HudService.setGrenadeCallback(throwGrenade)

-- Match state replication via attributes on ReplicatedStorage.BulletBounce.
local attrNames = MatchConfig.Attributes

local function syncMatchAttributes(): ()
	local phase = bulletBounce:GetAttribute(attrNames.Phase)
	local roundNumber = bulletBounce:GetAttribute(attrNames.RoundNumber)
	local phaseEndsAt = bulletBounce:GetAttribute(attrNames.PhaseEndsAt)
	local scoreLimit = bulletBounce:GetAttribute(attrNames.ScoreLimit)
	local winnerUserId = bulletBounce:GetAttribute(attrNames.WinnerUserId)
	local winnerName = bulletBounce:GetAttribute(attrNames.WinnerName)

	HudService.setMatchState({
		phase = if type(phase) == "string" then phase else "Intermission",
		roundNumber = if type(roundNumber) == "number" then roundNumber else 1,
		phaseEndsAt = if type(phaseEndsAt) == "number" then phaseEndsAt else 0,
		scoreLimit = if type(scoreLimit) == "number" then scoreLimit else MatchConfig.SCORE_LIMIT,
		winnerUserId = if type(winnerUserId) == "number" then winnerUserId else 0,
		winnerName = if type(winnerName) == "string" then winnerName else "",
	})
end

for _, name in attrNames do
	bulletBounce:GetAttributeChangedSignal(name):Connect(syncMatchAttributes)
end
syncMatchAttributes()

eliminationEvent.OnClientEvent:Connect(function(payload: any)
	if typeof(payload) ~= "table" then
		return
	end
	local p = payload :: Types.EliminationPayload
	if type(p.victimUserId) ~= "number" or type(p.killerUserId) ~= "number" then
		return
	end
	HudService.pushElimination(p)
end)

--[[
	Server-confirmed trajectories:
	  - Tracers and gunshot only for OTHER players (our own were predicted).
	  - Surface impact sounds for EVERY shot, including our own: the timbre
	    tells the shooter which surface their ricochet hit.
]]
local MAX_IMPACT_SOUNDS = 4

fireEvent.OnClientEvent:Connect(function(payload: any)
	if typeof(payload) ~= "table" then
		return
	end
	local shot = payload :: Types.ShotPayload
	if typeof(shot.segments) ~= "table" then
		return
	end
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
ammoSyncEvent.OnClientEvent:Connect(function(weaponId: string, _ammo: number, isInspect: boolean)
	if WeaponConfig[weaponId] == nil then
		return
	end

	if isInspect and type(_ammo) == "number" then
		HudService.showAmmo(_ammo, weaponId, 2)
	end

	-- Reload warning: the current weapon's magazine is empty -> show; refilled -> hide.
	if type(_ammo) == "number" and weaponId == currentWeaponId() then
		HudService.setReloading(_ammo == 0)
	end
end)

-- Damage feedback: red edges flash when this player is hit.
damageEvent.OnClientEvent:Connect(function(_damage: number, _attacker: string)
	HudService.flashDamage()
end)

print("[BulletBounce] client ready — M1 fire, R magazine, G/bar grenade, 1-6/RMB/bar weapons, Tab placar")
