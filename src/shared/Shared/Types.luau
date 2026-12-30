--!strict
-- Bullet Bounce — shared type definitions.
-- This module is type-only: it returns an empty table at runtime.

export type WeaponId = "Corner" | "BankShot" | "Skipper" | "Mirror" | "ShrinkRay" | "BalloonGun"

export type WeaponConfigType = {
	name: string,
	baseDamage: number,
	fireRate: number, -- seconds between shots
	maxRicochets: number,
	magazineSize: number,
	projectileSpeed: number, -- studs per second (used for tracer pacing / future ballistics)
	range: number, -- max studs a bullet can travel in total
	tracerColor: Color3,
	pellets: number?, -- default 1
	spreadDegrees: number?, -- default 0
	noSpeedLossOnFirstBounce: boolean?, -- default false
	-- Visual projectile (Sprint 6)
	bulletSize: number?,
	bulletBolt: boolean?,
	trailWidth0: number?,
	trailWidth1: number?,
	trailBrightness: number?,
}

export type SurfaceKind = "ricochet" | "absorb" | "default"

export type TargetHit = {
	character: Model,
	humanoid: Humanoid,
	position: Vector3,
	instance: BasePart,
}

export type TrajectorySegment = {
	start: Vector3,
	finish: Vector3,
	normal: Vector3?,
	instance: Instance?,
	-- Number of ricochets that happened BEFORE this segment.
	bouncesBefore: number,
}

export type TrajectoryTermination = "target" | "absorb" | "max-bounces" | "range" | "degenerate"

export type Trajectory = {
	segments: { TrajectorySegment },
	bounces: number,
	hit: TargetHit?,
	terminatedBy: TrajectoryTermination,
}

export type ComputeBounceOptions = {
	range: number?,
	ignoreDescendants: { Instance }?,
}

export type ShotPayload = {
	shooter: Player,
	weaponId: WeaponId,
	segments: { TrajectorySegment },
	bounces: number,
	hitCharacter: Model?,
}

export type EliminationPayload = {
	victimUserId: number,
	victimName: string,
	killerUserId: number, -- 0 when suicide / environment
	killerName: string,
	weaponId: string, -- "" when unknown / suicide
	bounces: number,
	isSuicide: boolean,
	counted: boolean, -- counted toward round K/D (false during warmup/results)
}

return {}
