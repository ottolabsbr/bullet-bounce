--!strict
-- ProjectileService — server-authoritative shot processing.
--
-- Flow per shot:
--   validate (AntiCheat) -> simulate trajectory (RicochetCalculator) ->
--   apply damage to first living target -> consume ammo ->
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

local remotes = bulletBounce:WaitForChild("Remotes")
local fireEvent = remotes:WaitForChild("FireEvent")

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
		warn(`[BulletBounce] shot rejected from {player.Name}: {failure}`)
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

		-- First pellet that hits a living target lands damage; further
		-- pellets can still hit other targets.
		local hit = trajectory.hit
		if hit ~= nil and hit.humanoid.Health > 0 and hit.character ~= player.Character then
			local damage = RicochetCalculator.applyBouncePenalties(
				config.baseDamage,
				config.projectileSpeed,
				segmentBounceCount(hit, trajectory),
				config.noSpeedLossOnFirstBounce
			)

			hit.humanoid:TakeDamage(damage)

			if finalHit == nil then
				finalHit = hit
			end
		end
	end

	AntiCheat.consumeShot(player, id)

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
