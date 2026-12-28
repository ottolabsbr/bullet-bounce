--!strict
-- MatchConfig — Quick Play (FFA) rules shared by server and client.
--
-- Design (.docs/documentacao-inicial.md):
--   FFA with up to 12 players, rounds of 5-8 minutes, every weapon unlocked,
--   no health regeneration and no shields. A round ends when someone reaches
--   SCORE_LIMIT eliminations or when the timer runs out (top score wins).

export type MatchPhase = "Intermission" | "Playing" | "Results"

local MatchConfig = {
	MAX_PLAYERS = 12,
	MIN_PLAYERS_TO_START = 1, -- 1 keeps solo Studio playtests playable
	INTERMISSION_DURATION = 10,
	ROUND_DURATION = 360, -- 6 minutes (inside the 5-8 min design window)
	RESULTS_DURATION = 12,
	RESPAWN_DELAY = 3,
	SCORE_LIMIT = 25,
	KILL_ATTRIBUTION_WINDOW = 8, -- seconds between last hit and death
	SPAWN_SAFE_RADIUS = 22, -- preferred minimum distance from living enemies
	SPAWN_CLAIM_WINDOW = 2, -- avoid spawning two players on the exact same pad
}

-- Replicated attribute names on ReplicatedStorage.BulletBounce.
MatchConfig.Attributes = {
	Phase = "Phase",
	RoundNumber = "RoundNumber",
	PhaseEndsAt = "PhaseEndsAt",
	ScoreLimit = "ScoreLimit",
	WinnerUserId = "WinnerUserId",
	WinnerName = "WinnerName",
}

--[[
	Pure spawn selector: given candidate SpawnLocations, positions of living
	enemies and recent pad claims, returns the safest spawn (furthest from
	enemies, ideally >= safeRadius, not just claimed by another spawn).

	`randomIndex` (optional) returns a 1..n index among tied best candidates;
	injectable so unit tests can be deterministic.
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
