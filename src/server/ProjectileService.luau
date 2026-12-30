--!strict
-- ProjectileService — server-authoritative shot processing.
--
-- Flow per shot:
--   validate (AntiCheat) -> simulate trajectory (RicochetCalculator) ->
--   damageHook (kill attribution) -> apply damage -> consume ammo ->
--   replicate trajectory to all clients for tracer rendering.
--
-- All raycasts happen on the server: clients never decide hits.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

local bulletBounce = ReplicatedStorage:WaitForChild("BulletBounce")
local Types = require(bulletBounce:WaitForChild("Shared"):WaitForChild("Types"))
local RicochetCalculator = require(bulletBounce:WaitForChild("Modules"):WaitForChild("RicochetCalculator"))
local WeaponConfig = require(bulletBounce:WaitForChild("Modules"):WaitForChild("WeaponConfig"))

local AntiCheat = require(script.Parent:WaitForChild("AntiCheat"))

local ProjectileService = {}

export type DamageHook = (attacker: Player, hit: Types.TargetHit, damage: number, weaponId: string, bounces: number) -> ()

-- Wired by ServerMain to MatchService.recordDamage. Invoked BEFORE TakeDamage
-- with the segment's bounce count so kills can be attributed to the last hit.
ProjectileService.damageHook = nil :: DamageHook?

export type StatusEffectHook = (attacker: Player, hit: Types.TargetHit, weaponId: string) -> ()

-- Wired by ServerMain to StatusEffectService.onWeaponHit. Invoked AFTER
-- TakeDamage only when the victim survived and is another player.
ProjectileService.statusEffectHook = nil :: StatusEffectHook?

-- Throttle rejection warnings per player so exploit spam cannot flood output.
local WARN_THROTTLE_INTERVAL = 3
local lastRejectionWarn: { [Player]: number } = {}

Players.PlayerRemoving:Connect(function(player: Player)
	lastRejectionWarn[player] = nil
end)

local function warnRejectionThrottled(player: Player, failure: string?)
	-- Cadence/no-ammo/dead happen in normal play (spam click, dead player);
	-- never log them to console, and throttle geometry/weapon rejections.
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

-- Automatic reload when the magazine runs dry: slow enough to keep the
-- TTK tension (docs: scarce ammo), no manual reload spam.
local AUTO_RELOAD_TIME = 1.5

--[[
	Returns the bounce count that applied to the segment where a hit happened
	(the bullet loses damage per previous bounce).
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
	Applies a small random cone around `direction` for shotgun pellets.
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
	Processes one shot request from `player`.

	Returns (true, payload) on success or (false, reason) when rejected.
	The payload is also replicated to all clients via FireEvent.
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

		-- Every pellet that hits a living target lands damage (reduced by
		-- the bounces it already took); further pellets can hit others.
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

			-- Damage feedback to the victim's client (red edges + sound hook).
			if victim ~= nil then
				damageEvent:FireClient(victim, damage, player.Name)
			end
		end
	end

	AntiCheat.consumeShot(player, id)

	-- Authoritative ammo sync to the shooter + automatic reload when dry.
	local ammoNow = AntiCheat.getAmmo(player, id)
	if ammoNow ~= nil then
		ammoSyncEvent:FireClient(player, id, ammoNow, false)

		if ammoNow == 0 then
			task.delay(AUTO_RELOAD_TIME, function()
				if player.Parent == nil then
					return
				end

				-- Only refill if still empty: avoids overwriting a fresh
				-- magazine granted by respawn/round reset.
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
