--!strict
-- MatchConfig — as REGRAS do Quick Play (FFA), compartilhadas por servidor e cliente.
--
-- 🎓 "FFA" = Free-For-All = "todos contra todos". São as regras da partida, como
-- a folha de regras de um jogo de tabuleiro: quantos jogadores, quanto tempo,
-- como vence. Ficam aqui (e não espalhadas) para servidor e cliente jogarem
-- segundo o MESMO caderno de regras — senão um acha que venceu e o outro não.
--
-- Design (.docs/documentacao-inicial.md):
--   FFA até 12 jogadores, rodadas de 5 a 8 minutos, todas as armas liberadas,
--   SEM regeneração de vida e SEM escudo. A rodada acaba quando alguém chega a
--   SCORE_LIMIT abates ou quando o tempo acaba (quem tem mais pontos vence).

-- As três fases da rodada, nesta ordem (como os tempos de uma partida):
-- Intermission (espera) -> Playing (valendo) -> Results (resultado).
export type MatchPhase = "Intermission" | "Playing" | "Results"

local MatchConfig = {
	MAX_PLAYERS = 12,
	MIN_PLAYERS_TO_START = 1, -- 1 mantém o playtest solo no Studio jogável
	INTERMISSION_DURATION = 10,
	ROUND_DURATION = 360, -- 6 minutos (dentro da janela de design de 5-8 min)
	RESULTS_DURATION = 12,
	RESPAWN_DELAY = 3,
	SCORE_LIMIT = 25,
	KILL_ATTRIBUTION_WINDOW = 8, -- segundos entre o último tiro e a morte (para creditar o abate)
	SPAWN_SAFE_RADIUS = 22, -- distância mínima preferida de inimigos vivos ao nascer
	SPAWN_CLAIM_WINDOW = 2, -- evita nascerem dois jogadores na MESMA plataforma
}

-- Nomes dos atributos replicados em ReplicatedStorage.BulletBounce.
-- 🎓 "Atributo replicado" = uma etiqueta que o servidor grava e que chega
-- sozinha ao cliente, como um placar na parede que todos podem ler.
MatchConfig.Attributes = {
	Phase = "Phase",
	RoundNumber = "RoundNumber",
	PhaseEndsAt = "PhaseEndsAt",
	ScoreLimit = "ScoreLimit",
	WinnerUserId = "WinnerUserId",
	WinnerName = "WinnerName",
}

--[[
	Seletor de spawn "puro": dadas as plataformas de spawn candidatas, as posições
	dos inimigos vivos e quais plataformas foram reclamadas recentemente, devolve
	o spawn MAIS SEGURO (o mais distante dos inimigos, de preferência >= safeRadius,
	e que não foi acabado de reclamado por outro spawn).

	🎓 "Puro" significa: a mesma entrada sempre gera a mesma saída, sem efeitos
	colaterais — fácil de testar. É como uma calculadora: 2+2 sempre dá 4.

	`randomIndex` (opcional) devolve um índice 1..n entre os melhores candidatos
	empatados; é injetável para que os testes unitários fiquem determinísticos
	(sempre escolhem o mesmo, em vez de sortear).
]]
function MatchConfig.chooseSpawn(
	spawns: { SpawnLocation },
	enemyPositions: { Vector3 },
	safeRadius: number,
	now: number,
	lastClaims: { [SpawnLocation]: number }?,
	claimWindow: number?,
	randomIndex: ((number) -> number)?
): SpawnLocation?
	local count = #spawns
	if count == 0 then
		return nil
	end

	local window = claimWindow or 0
	local bestScore = -math.huge
	local best: { SpawnLocation } = {}

	for _, spawn in spawns do
		local spawnPos = spawn.Position
		local nearestEnemy = math.huge
		for _, enemyPos in enemyPositions do
			local dist = (Vector3.new(enemyPos.X, 0, enemyPos.Z) - Vector3.new(spawnPos.X, 0, spawnPos.Z)).Magnitude
			if dist < nearestEnemy then
				nearestEnemy = dist
			end
		end

		local cappedDist = math.min(nearestEnemy, safeRadius * 3)
		local score = cappedDist

		local claimedAt = lastClaims and lastClaims[spawn]
		local recentlyClaimed = claimedAt ~= nil and (now - claimedAt) < window
		if recentlyClaimed then
			score -= safeRadius * 4
		end
		if nearestEnemy < safeRadius then
			score -= (safeRadius - nearestEnemy) * 2
		end

		if score > bestScore + 0.001 then
			bestScore = score
			table.clear(best)
			best[1] = spawn
		elseif math.abs(score - bestScore) <= 0.001 then
			best[#best + 1] = spawn
		end
	end

	if #best == 1 then
		return best[1]
	end

	local index = 1
	if randomIndex ~= nil then
		index = math.clamp(randomIndex(#best), 1, #best)
	else
		index = math.random(1, #best)
	end
	return best[index]
end

return MatchConfig
