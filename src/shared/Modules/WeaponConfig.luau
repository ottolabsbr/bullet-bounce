--!strict
-- WeaponConfig — the four launch weapons of Bullet Bounce.
-- Values come from .docs/documentacao-inicial.md (section 2.2).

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
	},
}

return WeaponConfig
