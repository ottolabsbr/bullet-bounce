--!strict
-- MatchService — o loop de rodadas, o placar e as condições de vitória do
-- Quick Play (FFA). É o "juiz da partida".
--
-- 🎓 Fases (como os tempos de uma partida de futebol):
--   Intermission (10s de aquecimento) -> Playing (até 6 min valendo) ->
--   Results (12s de resultado) -> ... e recomeça.
--
-- Condições de vitória (só durante Playing):
--   - Um jogador chega a SCORE_LIMIT abates -> vitória na hora.
--   - O tempo acaba -> vence quem tem mais Kills (empate -> "Empate",
--     0 abates -> "Sem vencedor").
--
-- 🎓 O K/D (abates/mortes) no leaderstats e no nosso placar só avança durante
-- Playing; tiros no aquecimento e depois da rodada até são simulados, mas nunca
-- pontuam (ninguém marca gol no fim de jogo já decidido).
--
-- Replicação (sem remotes por frame — isso seria caro):
--   - Atributos em ReplicatedStorage.BulletBounce: Phase, RoundNumber,
--     PhaseEndsAt (workspace:GetServerTimeNow()), ScoreLimit, WinnerUserId,
--     WinnerName. (Atributos replicados = etiquetas que chegam sozinhas ao cliente.)
--   - IntValues leaderstats Kills e Deaths em cada Player.
--   - Remote EliminationEvent (um EliminationPayload simples) para o kill feed
--     + a confirmação local de abate.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local bulletBounce = ReplicatedStorage:WaitForChild("BulletBounce")
local Types = require(bulletBounce:WaitForChild("Shared"):WaitForChild("Types"))
local MatchConfig = require(bulletBounce:WaitForChild("Modules"):WaitForChild("MatchConfig"))
local WeaponConfig = require(bulletBounce:WaitForChild("Modules"):WaitForChild("WeaponConfig"))

local LifecycleService = require(script.Parent:WaitForChild("LifecycleService"))

local MatchService = {}

type MatchPhase = "Intermission" | "Playing" | "Results"

type DamageRecord = {
	attacker: Player,
	time: number,
	weaponId: string,
	bounces: number,
}

local remotes = bulletBounce:WaitForChild("Remotes")
local eliminationEvent = remotes:WaitForChild("EliminationEvent") :: RemoteEvent

local attrNames = MatchConfig.Attributes

local currentPhase: MatchPhase = "Intermission"
local roundNumber = 1
local phaseEndsAt = 0
local winnerUserId = 0
local winnerName = ""
local scoreLimit = MatchConfig.SCORE_LIMIT

local intermissionDuration = MatchConfig.INTERMISSION_DURATION
local roundDuration = MatchConfig.ROUND_DURATION
local resultsDuration = MatchConfig.RESULTS_DURATION
local minPlayersToStart = MatchConfig.MIN_PLAYERS_TO_START

local lastDamage: { [Player]: DamageRecord } = {}
local initialized = false

local function ensureStatFolder(player: Player): Folder
	local existing = player:FindFirstChild("leaderstats")
	if existing ~= nil and existing:IsA("Folder") then
		return existing
	end
	if existing ~= nil then
		existing:Destroy()
	end
	local folder = Instance.new("Folder")
	folder.Name = "leaderstats"
	folder.Parent = player
	return folder
end

local function ensureIntValue(folder: Folder, name: string): IntValue
	local existing = folder:FindFirstChild(name)
	if existing ~= nil and existing:IsA("IntValue") then
		return existing
	end
	if existing ~= nil then
		existing:Destroy()
	end
	local value = Instance.new("IntValue")
	value.Name = name
	value.Value = 0
	value.Parent = folder
	return value
end

local function setupLeaderstats(player: Player): ()
	local folder = ensureStatFolder(player)
	ensureIntValue(folder, "Kills")
	ensureIntValue(folder, "Deaths")
end

local function getStat(player: Player, statName: string): IntValue?
	local folder = player:FindFirstChild("leaderstats")
	if folder == nil then
		return nil
	end
	local stat = folder:FindFirstChild(statName)
	if stat ~= nil and stat:IsA("IntValue") then
		return stat
	end
	return nil
end

local function resetAllScores(): ()
	for _, player in Players:GetPlayers() do
		setupLeaderstats(player)
		local kills = getStat(player, "Kills")
		local deaths = getStat(player, "Deaths")
		if kills ~= nil then
			kills.Value = 0
		end
		if deaths ~= nil then
			deaths.Value = 0
		end
	end
end

local function replicateState(): ()
	-- Escreva a Phase POR ÚLTIMO, para que qualquer ouvinte que reagir à mudança
	-- de fase sempre veja RoundNumber / PhaseEndsAt / vencedor coerentes.
	bulletBounce:SetAttribute(attrNames.RoundNumber, roundNumber)
	bulletBounce:SetAttribute(attrNames.PhaseEndsAt, phaseEndsAt)
	bulletBounce:SetAttribute(attrNames.ScoreLimit, scoreLimit)
	bulletBounce:SetAttribute(attrNames.WinnerUserId, winnerUserId)
	bulletBounce:SetAttribute(attrNames.WinnerName, winnerName)
	bulletBounce:SetAttribute(attrNames.Phase, currentPhase)
end

local function setPhase(phase: MatchPhase, duration: number): ()
	currentPhase = phase
	phaseEndsAt = workspace:GetServerTimeNow() + math.max(0.5, duration)
	replicateState()
end

local function resolveScoreWinner(): (number, string)
	local topScore = -1
	local countAtTop = 0
	local leader: Player? = nil

	for _, player in Players:GetPlayers() do
		local kills = getStat(player, "Kills")
		local score = if kills ~= nil then kills.Value else 0
		if score > topScore then
			topScore = score
			countAtTop = 1
			leader = player
		elseif score == topScore then
			countAtTop += 1
		end
	end

	if topScore <= 0 then
		return 0, "Sem vencedor"
	end
	if countAtTop ~= 1 or leader == nil then
		return 0, "Empate"
	end

	local winner = leader :: Player
	return winner.UserId, winner.DisplayName
end

local function enterIntermission(advanceRound: boolean): ()
	if advanceRound then
		roundNumber += 1
	end
	winnerUserId = 0
	winnerName = ""
	setPhase("Intermission", intermissionDuration)
end

local function enterResults(explicitWinnerUserId: number?, explicitWinnerName: string?): ()
	if currentPhase == "Results" then
		return
	end

	if explicitWinnerUserId ~= nil and explicitWinnerName ~= nil then
		winnerUserId = explicitWinnerUserId
		winnerName = explicitWinnerName
	else
		local uid, wname = resolveScoreWinner()
		winnerUserId = uid
		winnerName = wname
	end

	setPhase("Results", resultsDuration)
end

local function enterPlaying(): ()
	if currentPhase == "Playing" then
		return
	end

	-- Placar em branco e vida nova para a rodada que vale: HP cheio, pentes
	-- cheios, sem regeneração de vida, placar zerado.
	table.clear(lastDamage)
	resetAllScores()
	winnerUserId = 0
	winnerName = ""
	setPhase("Playing", roundDuration)

	LifecycleService.forceRespawnAll()
	print(`[BulletBounce] round {roundNumber} started (limit {scoreLimit} eliminations, {roundDuration}s)`)
end

function MatchService.recordDamage(
	attacker: Player,
	hit: Types.TargetHit,
	_damage: number,
	weaponId: string,
	bounces: number
): ()
	if typeof(attacker) ~= "Instance" or not attacker:IsA("Player") or attacker.Parent ~= Players then
		return
	end
	-- "Grenade" e "Stomp" são pseudo-armas: não estão no WeaponConfig (sem
	-- pente/ricochete), mas são permitidas aqui para que abates por granada e
	-- por pisão-encolhido sejam creditados no kill feed.
	if
		typeof(weaponId) ~= "string"
		or (WeaponConfig[weaponId] == nil and weaponId ~= "Grenade" and weaponId ~= "Stomp")
	then
		return
	end
	if typeof(hit) ~= "table" or typeof(hit.character) ~= "Instance" then
		return
	end

	local victim = Players:GetPlayerFromCharacter(hit.character)
	if victim == nil or victim == attacker then
		return
	end

	lastDamage[victim] = {
		attacker = attacker,
		time = os.clock(),
		weaponId = weaponId,
		bounces = bounces,
	}
end

local function onPlayerDied(victim: Player, _character: Model): ()
	local scored = currentPhase == "Playing"
	local rec = lastDamage[victim]
	lastDamage[victim] = nil

	local killer: Player? = nil
	if
		rec ~= nil
		and (os.clock() - rec.time) <= MatchConfig.KILL_ATTRIBUTION_WINDOW
		and rec.attacker ~= victim
		and rec.attacker.Parent == Players
	then
		killer = rec.attacker
	end

	if scored then
		local deaths = getStat(victim, "Deaths")
		if deaths ~= nil then
			deaths.Value += 1
		end
		if killer ~= nil then
			local kills = getStat(killer :: Player, "Kills")
			if kills ~= nil then
				kills.Value += 1
			end
		end
	end

	local isSuicide = killer == nil
	local payload: Types.EliminationPayload = {
		victimUserId = victim.UserId,
		victimName = victim.DisplayName,
		killerUserId = if killer ~= nil then killer.UserId else 0,
		killerName = if killer ~= nil then killer.DisplayName else "",
		weaponId = if killer ~= nil and rec ~= nil then rec.weaponId else "",
		bounces = if killer ~= nil and rec ~= nil then rec.bounces else 0,
		isSuicide = isSuicide,
		counted = scored,
	}
	eliminationEvent:FireAllClients(payload)

	if scored and killer ~= nil then
		local kills = getStat(killer, "Kills")
		if kills ~= nil and kills.Value >= scoreLimit then
			enterResults(killer.UserId, killer.DisplayName)
		end
	end
end

function MatchService.getPhase(): MatchPhase
	return currentPhase
end

function MatchService.getScoreLimit(): number
	return scoreLimit
end

function MatchService.setScoreLimit(limit: number): ()
	if typeof(limit) ~= "number" or limit ~= limit or limit < 1 or limit == math.huge then
		return
	end
	scoreLimit = math.floor(limit)
	replicateState()
end

function MatchService.getSnapshot(): {
	phase: MatchPhase,
	roundNumber: number,
	phaseEndsAt: number,
	scoreLimit: number,
	winnerUserId: number,
	winnerName: string,
}
	return {
		phase = currentPhase,
		roundNumber = roundNumber,
		phaseEndsAt = phaseEndsAt,
		scoreLimit = scoreLimit,
		winnerUserId = winnerUserId,
		winnerName = winnerName,
	}
end

-- Ajudante de teste: encurta o prazo da fase atual para que o próximo tick do
-- loop a transicione naturalmente (nunca transiciona Playing duas vezes).
function MatchService.forceExpirePhase(): ()
	phaseEndsAt = workspace:GetServerTimeNow() - 0.05
	replicateState()
end

local function startLoop(): ()
	task.spawn(function()
		while true do
			local now = workspace:GetServerTimeNow()
			local remaining = phaseEndsAt - now

			if remaining <= 0 then
				if currentPhase == "Intermission" then
					if #Players:GetPlayers() >= minPlayersToStart then
						enterPlaying()
					else
						setPhase("Intermission", intermissionDuration)
					end
				elseif currentPhase == "Playing" then
					enterResults(nil, nil)
				else
					enterIntermission(true)
				end
			else
				task.wait(math.min(0.25, remaining))
			end
		end
	end)
end

function MatchService.init(): ()
	if initialized then
		return
	end
	initialized = true

	Players.PlayerAdded:Connect(setupLeaderstats)
	Players.PlayerRemoving:Connect(function(player: Player)
		lastDamage[player] = nil
	end)
	for _, player in Players:GetPlayers() do
		setupLeaderstats(player)
	end

	LifecycleService.addDiedListener(onPlayerDied)
	LifecycleService.addCharacterSpawnedListener(function(player: Player, _character: Model)
		-- Vida nova: o atacante da vida anterior não pode reclamar a morte desta vida.
		lastDamage[player] = nil
	end)

	enterIntermission(false)
	startLoop()
end

return MatchService
