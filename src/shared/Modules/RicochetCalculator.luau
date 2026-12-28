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

-- Never trust Vector3.Unit or Vector3.Magnitude on hostile input: in Luau
-- Vector3.zero.Unit is (NaN, NaN, NaN) and tiny components underflow float32
-- ((inf, nan, inf)), and NaN comparisons (< 1e-6) are always false.
local function isFiniteVector(v: any): boolean
	if typeof(v) ~= "Vector3" then
		return false
	end
	local x, y, z = v.X, v.Y, v.Z
	return x == x and y == y and z == z
		and x ~= math.huge and x ~= -math.huge
		and y ~= math.huge and y ~= -math.huge
		and z ~= math.huge and z ~= -math.huge
end

local function safeUnitWithMinLen(v: any, minLen: number): Vector3?
	if not isFiniteVector(v) then
		return nil
	end
	-- Compute length in float64 via math.sqrt so float32 subnormal squares do
	-- not underflow to zero.
	local len = math.sqrt(v.X * v.X + v.Y * v.Y + v.Z * v.Z)
	if len ~= len or len == math.huge or len < minLen then
		return nil
	end
	local inv = 1 / len
	return Vector3.new(v.X * inv, v.Y * inv, v.Z * inv)
end

--[[
	Reflects `direction` off a surface with normal `normal`.
	R = D - 2 * (D · N) * N

	Returns nil for non-finite/degenerate inputs (zero vectors, NaN/Inf, or
	grazing angles that produce a near-zero reflection).
]]
function RicochetCalculator.reflect(direction: Vector3, normal: Vector3): Vector3?
	local unitDirection = safeUnitWithMinLen(direction, 1e-6)
	local unitNormal = safeUnitWithMinLen(normal, 1e-6)
	if unitDirection == nil or unitNormal == nil then
		return nil
	end

	local reflected = unitDirection - 2 * unitDirection:Dot(unitNormal) * unitNormal
	return safeUnitWithMinLen(reflected, 1e-4)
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
	if typeof(range) ~= "number" or range ~= range or range == math.huge or range == -math.huge then
		range = RicochetCalculator.DEFAULT_RANGE
	elseif range < 0 then
		range = 0
	end

	local safeMaxBounces = maxBounces
	if typeof(safeMaxBounces) ~= "number" or safeMaxBounces ~= safeMaxBounces or safeMaxBounces < 0 then
		safeMaxBounces = 0
	elseif safeMaxBounces ~= math.huge then
		safeMaxBounces = math.floor(safeMaxBounces)
	end

	local ignoreDescendants = options.ignoreDescendants or {}

	local segments: { TrajectorySegment } = {}
	local cursor = origin
	local unitDirection = safeUnitWithMinLen(direction, 1e-6)
	local remainingRange = range
	local bounces = 0
	local hit: Types.TargetHit? = nil
	local terminatedBy: Types.TrajectoryTermination = "range"

	if unitDirection == nil or not isFiniteVector(origin) then
		return {
			segments = segments,
			bounces = 0,
			hit = nil,
			terminatedBy = "degenerate",
		}
	end
	local travelDirection = unitDirection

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
		if bounces >= safeMaxBounces then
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
