--!strict
-- WeaponConfig — as SEIS armas do Bullet Bounce (quatro de disparo + duas especiais).
--
-- 🎓 Esta é a "ficha técnica" de cada arma, num só lugar. Em vez de espalhar os
-- números pelo código, guardamos tudo aqui — como a tabela de um jogo de RPG que
-- diz o ataque e a defesa de cada personagem. Quer ajustar o dano de uma arma?
-- Muda UM número aqui, e o jogo inteiro obedece.
--
-- Os valores de lançamento vêm de .docs/documentacao-inicial.md (seção 2.2);
-- ShrinkRay (encolher) e FreezeGun (congelar) são armas de efeito especial.

export type ConfigTable = {
	name: string,
	baseDamage: number,
	fireRate: number, -- segundos entre um tiro e o próximo
	maxRicochets: number, -- quantas vezes a bala quica no total
	magazineSize: number, -- balas no pente
	projectileSpeed: number, -- studs por segundo (ritmo do traçante / balística futura)
	range: number, -- distância máxima (studs) que a bala percorre
	tracerColor: Color3, -- cor do rastro da bala
	pellets: number?, -- projéteis por tiro (padrão 1)
	spreadDegrees: number?, -- abertura do leque de dispersão (padrão 0)
	noSpeedLossOnFirstBounce: boolean?, -- Mirror: não perde velocidade no 1º quique
	-- Visual do projétil (Sprint 6): cada arma tem bala e rastro próprios.
	-- Forma "ball" (bolinha, padrão) ou "bolt" (cilindro alongado, estilo sniper).
	bulletSize: number?, -- diâmetro da bala em studs (padrão 0.16)
	bulletBolt: boolean?, -- "bolt" alongado em vez de bolinha (sniper)
	trailWidth0: number?, -- largura do rastro na CAUDA (lado da arma, padrão 0.03)
	trailWidth1: number?, -- largura do rastro na CABEÇA (lado da bala, padrão 0.13)
	trailBrightness: number?, -- brilho do feixe (padrão 2)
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
		-- Bala pequena e rápida com rastro fino (sensação de pistola).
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
		-- Bala padrão.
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
		-- Cinco pelotas miúdas com rastros curtos e largos.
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
		-- Bolt alongado e brilhante com rastro longo (sensação de sniper).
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
	FreezeGun = {
		name = "Freeze",
		baseDamage = 10,
		fireRate = 1.6,
		maxRicochets = 1,
		magazineSize = 3,
		projectileSpeed = 130,
		range = 260,
		tracerColor = Color3.fromRGB(120, 220, 255),
		bulletSize = 0.26,
		trailWidth0 = 0.05,
		trailWidth1 = 0.22,
		trailBrightness = 2,
	},
}

return WeaponConfig
