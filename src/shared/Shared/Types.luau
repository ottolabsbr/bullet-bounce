--!strict
-- Bullet Bounce — definições de TIPOS compartilhadas.
--
-- 🎓 O que é um "tipo" aqui? É um rascunho que descreve o FORMATO dos dados —
-- como um formulário em branco que diz "aqui vai um nome, aqui vai uma idade".
-- O Luau usa esses rascunhos para te pegar quando você preenche errado (ex.:
-- mandar uma idade onde deveria ir um nome).
--
-- ⚠️ Este módulo só tem tipos: em tempo de execução ele devolve uma tabela
-- vazia (`return {}`). Ele existe apenas para o `--!strict` conferir o código
-- de OUTROS arquivos. Por isso nunca é "require"ado por lógica de jogo.
--
-- 📦 Fica em `shared/` porque servidor e cliente precisam concordar com o mesmo
-- formato de dados (igual os dois lados de um negócio usam a mesma planilha).

-- Quais armas existem no jogo. É uma "união": só vale um destes nomes exatos.
-- Se você digitar "BancShot" (com erro), o strict reclama na hora.
export type WeaponId = "Corner" | "BankShot" | "Skipper" | "Mirror" | "ShrinkRay" | "FreezeGun"

-- O "receituário" de cada arma: tudo que ela precisa saber para existir.
-- Pense numa ficha técnica de arma de brinquedo: dano, cadência, pente...
export type WeaponConfigType = {
	name: string,
	baseDamage: number,
	fireRate: number, -- segundos ENTRE um tiro e o próximo (cadência)
	maxRicochets: number, -- quantas vezes a bala pode quicar no total
	magazineSize: number, -- balas no pente antes de recarregar
	projectileSpeed: number, -- studs por segundo (ritmo do traçante / balística futura)
	range: number, -- distância máxima (em studs) que a bala percorre no total
	tracerColor: Color3, -- cor do rastro brilhante da bala
	pellets: number?, -- quantidade de projéteis por tiro (padrão 1; Skipper tem 5)
	spreadDegrees: number?, -- abertura do "leque" de dispersão (padrão 0)
	noSpeedLossOnFirstBounce: boolean?, -- Mirror: não perde velocidade no 1º quique
	-- Visual do projétil (Sprint 6): tamanho, formato e rastro
	bulletSize: number?,
	bulletBolt: boolean?,
	trailWidth0: number?,
	trailWidth1: number?,
	trailBrightness: number?,
}

-- Como uma superfície reage à bala: quica, absorve, ou é neutra.
-- Analogia: parede de concreto quica a bolinha; almofada absorve.
export type SurfaceKind = "ricochet" | "absorb" | "default"

-- "Alguém foi atingido": o pacote com quem foi, onde e com o que.
export type TargetHit = {
	character: Model,
	humanoid: Humanoid,
	position: Vector3,
	instance: BasePart,
}

-- Um "pedaço de reta" da trajetória da bala (entre dois pontos).
-- A trajetória inteira é uma sequência desses pedaços, um após o quique.
export type TrajectorySegment = {
	start: Vector3,
	finish: Vector3,
	normal: Vector3?, -- a "direção para fora" da superfície batida
	instance: Instance?,
	-- Quantos quiques já tinham acontecido ANTES deste trecho.
	bouncesBefore: number,
}

-- Por que a trajetória parou? (alvo, absorção, limite de quiques, alcance...)
export type TrajectoryTermination = "target" | "absorb" | "max-bounces" | "range" | "degenerate"

-- A trajetória completa de um tiro: os pedaços + quantos quiques + se acertou algo.
export type Trajectory = {
	segments: { TrajectorySegment },
	bounces: number,
	hit: TargetHit?,
	terminatedBy: TrajectoryTermination,
}

-- Opções extras para o cálculo de quique (ex.: ignorar certas partes).
export type ComputeBounceOptions = {
	range: number?,
	ignoreDescendants: { Instance }?,
}

-- O "tiro" como viaja do cliente para o servidor (o pacote que o interfone leva).
export type ShotPayload = {
	shooter: Player,
	weaponId: WeaponId,
	segments: { TrajectorySegment },
	bounces: number,
	hitCharacter: Model?,
}

-- O "abate" como o servidor conta para o placar e para o kill feed.
export type EliminationPayload = {
	victimUserId: number,
	victimName: string,
	killerUserId: number, -- 0 quando foi suicídio / ambiente
	killerName: string,
	weaponId: string, -- "" quando desconhecido / suicídio
	bounces: number,
	isSuicide: boolean,
	counted: boolean, -- conta para o K/D da rodada (false durante aquecimento/resultados)
}

return {}
