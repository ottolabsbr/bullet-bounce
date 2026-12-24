--!strict
-- RicochetCalculator — vector reflection and iterative raycast for ballistic
-- trajectories with ricochets.
--
-- Server-side only in practice (uses workspace:Raycast), but lives in
-- ReplicatedStorage so the client can reuse the math for tracer prediction.
--
-- Event order per segment (from the design doc, section 2.1):
--   move (raycast) -> surface collision -> target collision ->
--   increment bounce counter -> terminate if counter exceeds max.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local bulletBounce = ReplicatedStorage:WaitForChild("BulletBounce")
local Types = require(bulletBounce:WaitForChild("Shared"):WaitForChild("Types"))
local SurfaceTags = require(bulletBounce:WaitForChild("Modules"):WaitForChild("SurfaceTags"))

local RicochetCalculator = {}

RicochetCalculator.MAX_RICOCHETS_DEFAULT = 3
RicochetCalculator.SPEED_LOSS_PER_BOUNCE = 0.25
RicochetCalculator.DAMAGE_LOSS_PER_BOUNCE = 0.20
RicochetCalculator.DEFAULT_RANGE = 500
-- Offset applied after a bounce so the next raycast does not re-hit the
-- same surface. Small enough to stay visually precise.
RicochetCalculator.BOUNCE_EPSILON = 0.05

export type Trajectory = Types.Trajectory
export type TrajectorySegment = Types.TrajectorySegment
export type ComputeBounceOptions = Types.ComputeBounceOptions

--[[
	Reflects `direction` off a surface with normal `normal`.
	R = D - 2 * (D · N) * N

	Returns nil for degenerate inputs (zero vectors, grazing angles that
	produce a near-zero reflection).
]]
function RicochetCalculator.reflect(direction: Vector3, normal: Vector3): Vector3?
	if direction.Magnitude < 1e-6 or normal.Magnitude < 1e-6 then
		return nil
	end

	local unitDirection = direction.Unit
	local unitNormal = normal.Unit
	local reflected = unitDirection - 2 * unitDirection:Dot(unitNormal) * unitNormal

	if reflected.Magnitude < 1e-4 then
		-- Bullet is traveling (almost) parallel to the surface: no usable bounce.
		return nil
	end

	return reflected.Unit
end

local function findCharacterFromInstance(instance: Instance): Model?
	local current: Instance? = instance
	while current ~= nil and current ~= workspace do
		if current:IsA("Model") then
			return current :: Model
		end
		current = current.Parent
	end
	return nil
end

--[[
	Simulates a bullet trajectory with iterative raycasts.

	`origin`/`direction` describe the shot. The bullet travels up to
	`options.range` studs in total and may ricochet at most `maxBounces`
	times off surfaces tagged "RicochetSurface". Surfaces tagged
	"AbsorbSurface" (and untagged surfaces) stop the bullet. Hitting a
	living character stops the bullet and is reported in `trajectory.hit`.

	Returns a full trajectory: one segment per straight-line flight, in
	order, ready for tracer rendering and hit processing.
]]
function RicochetCalculator.computeBounce(
	origin: Vector3,
	direction: Vector3,
	maxBounces: number,
	options: ComputeBounceOptions?
): Trajectory
	options = options or {}

	local range = options.range or RicochetCalculator.DEFAULT_RANGE
	local ignoreDescendants = options.ignoreDescendants or {}

	local segments: { TrajectorySegment } = {}
	local cursor = origin
	local travelDirection = direction.Unit
	local remainingRange = range
	local bounces = 0
	local hit: Types.TargetHit? = nil
	local terminatedBy: Types.TrajectoryTermination = "range"

	if travelDirection.Magnitude < 1e-6 then
		return {
			segments = segments,
			bounces = 0,
			hit = nil,
			terminatedBy = "degenerate",
		}
	end

	while remainingRange > 0 do
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = ignoreDescendants
		params.RespectCanCollide = true

		local result = workspace:Raycast(cursor, travelDirection * remainingRange, params)

		if result == nil then
			-- Flew the whole remaining range without hitting anything.
			segments[#segments + 1] = {
				start = cursor,
				finish = cursor + travelDirection * remainingRange,
				bouncesBefore = bounces,
			}
			terminatedBy = "range"
			break
		end

		local segmentLength = (result.Position - cursor).Magnitude

		segments[#segments + 1] = {
			start = cursor,
			finish = result.Position,
			normal = result.Normal,
			instance = result.Instance,
			bouncesBefore = bounces,
		}

		remainingRange -= segmentLength

		-- 1) Target collision takes priority over surface bounce.
		local character = findCharacterFromInstance(result.Instance)
		if character ~= nil then
			local humanoid = character:FindFirstChildOfClass("Humanoid")
			if humanoid ~= nil and humanoid.Health > 0 then
				hit = {
					character = character,
					humanoid = humanoid,
					position = result.Position,
					instance = result.Instance :: BasePart,
				}
				terminatedBy = "target"
				break
			end
		end

		-- 2) Soft surfaces absorb the bullet.
		if SurfaceTags.isAbsorb(result.Instance) then
			terminatedBy = "absorb"
			break
		end

		-- 3) No bounces left: the bullet dies on this hard surface.
		if bounces >= maxBounces then
			terminatedBy = "max-bounces"
			break
		end

		-- 4) Ricochete.
		local reflected = RicochetCalculator.reflect(travelDirection, result.Normal)
		if reflected == nil then
			terminatedBy = "degenerate"
			break
		end

		bounces += 1
		travelDirection = reflected
		cursor = result.Position + result.Normal * RicochetCalculator.BOUNCE_EPSILON
		remainingRange -= RicochetCalculator.BOUNCE_EPSILON
	end

	return {
		segments = segments,
		bounces = bounces,
		hit = hit,
		terminatedBy = terminatedBy,
	}
end

--[[
	Applies the per-ricochet penalties:
	  -20% damage per bounce (cumulative, multiplicative)
	  -25% speed per bounce (cumulative, multiplicative)

	Mirror rifles pass `noSpeedLossOnFirstBounce = true`: the first surface
	does not slow the bullet down.
]]
function RicochetCalculator.applyBouncePenalties(
	baseDamage: number,
	baseSpeed: number,
	bounceCount: number,
	noSpeedLossOnFirstBounce: boolean?
): (number, number)
	local damageBounces = math.max(bounceCount, 0)
	local speedBounces = damageBounces

	if noSpeedLossOnFirstBounce and speedBounces >= 1 then
		speedBounces = speedBounces - 1
	end

	local damage = baseDamage * (1 - RicochetCalculator.DAMAGE_LOSS_PER_BOUNCE) ^ damageBounces
	local speed = baseSpeed * (1 - RicochetCalculator.SPEED_LOSS_PER_BOUNCE) ^ speedBounces

	return damage, speed
end

return RicochetCalculator
