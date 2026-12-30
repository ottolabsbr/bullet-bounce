--!strict
-- WeaponConfig — the six weapons of Bullet Bounce (four launch + two special).
-- Launch values come from .docs/documentacao-inicial.md (section 2.2);
-- ShrinkRay and BalloonGun are special effect weapons (Sprint 7).

export type ConfigTable = {
	name: string,
	baseDamage: number,
	fireRate: number, -- seconds between shots
	maxRicochets: number,
	magazineSize: number,
	projectileSpeed: number, -- studs per second (tracer pacing / future ballistics)
	range: number, -- max studs a bullet can travel in total
	tracerColor: Color3,
	pellets: number?, -- default 1
	spreadDegrees: number?, -- default 0
	noSpeedLossOnFirstBounce: boolean?, -- default false
	-- Visual projectile (Sprint 6): each weapon's bullet has its own size and
	-- trail. ball (default) or bolt (elongated cylinder) shape.
	bulletSize: number?, -- projectile diameter in studs (default 0.16)
	bulletBolt: boolean?, -- elongated "bolt" instead of a ball (sniper)
	trailWidth0: number?, -- trail width at the tail/weapon side (default 0.03)
	trailWidth1: number?, -- trail width at the head/bullet side (default 0.13)
	trailBrightness: number?, -- beam brightness (default 2)
}

local WeaponConfig: { [string]: ConfigTable } = {
	Corner = {
		name = "Pistola .45 Corner",
		baseDamage = 80,
		fireRate = 1.2,
		maxRicochets = 2,
		magazineSize = 6,
		projectileSpeed = 200,
		range = 300,
		tracerColor = Color3.fromRGB(255, 200, 100),
		-- Small fast round with a thin trail (pistol feel).
		bulletSize = 0.12,
		trailWidth0 = 0.02,
		trailWidth1 = 0.10,
		trailBrightness = 2,
	},
	BankShot = {
		name = "Rifle Bank Shot",
		baseDamage = 100,
		fireRate = 0.8,
		maxRicochets = 3,
		magazineSize = 4,
		projectileSpeed = 180,
		range = 400,
		tracerColor = Color3.fromRGB(100, 255, 150),
		-- Standard round.
		bulletSize = 0.18,
		trailWidth0 = 0.03,
		trailWidth1 = 0.14,
		trailBrightness = 2,
	},
	Skipper = {
		name = "Escopeta Skipper",
		baseDamage = 40,
		pellets = 5,
		spreadDegrees = 8,
		fireRate = 1.5,
		maxRicochets = 1,
		magazineSize = 2,
		projectileSpeed = 150,
		range = 150,
		tracerColor = Color3.fromRGB(255, 100, 100),
		-- Five tiny pellets with short wide trails.
		bulletSize = 0.09,
		trailWidth0 = 0.025,
		trailWidth1 = 0.10,
		trailBrightness = 2,
	},
	Mirror = {
		name = "Precision Mirror",
		baseDamage = 120,
		fireRate = 2.0,
		maxRicochets = 1,
		noSpeedLossOnFirstBounce = true,
		magazineSize = 3,
		projectileSpeed = 250,
		range = 600,
		tracerColor = Color3.fromRGB(200, 200, 255),
		-- Elongated bright bolt with a long trail (sniper feel).
		bulletSize = 0.14,
		bulletBolt = true,
		trailWidth0 = 0.04,
		trailWidth1 = 0.18,
		trailBrightness = 3,
	},
	ShrinkRay = {
		name = "Raio Encolhedor",
		baseDamage = 15,
		fireRate = 1.4,
		maxRicochets = 2,
		magazineSize = 4,
		projectileSpeed = 170,
		range = 320,
		tracerColor = Color3.fromRGB(120, 255, 120),
		bulletSize = 0.14,
		trailWidth0 = 0.03,
		trailWidth1 = 0.14,
		trailBrightness = 2,
	},
	BalloonGun = {
		name = "Canhão Balão",
		baseDamage = 10,
		fireRate = 1.6,
		maxRicochets = 1,
		magazineSize = 3,
		projectileSpeed = 130,
		range = 260,
		tracerColor = Color3.fromRGB(255, 150, 255),
		bulletSize = 0.26,
		trailWidth0 = 0.05,
		trailWidth1 = 0.22,
		trailBrightness = 2,
	},
}

return WeaponConfig
