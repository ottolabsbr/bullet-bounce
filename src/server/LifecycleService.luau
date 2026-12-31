--!strict
-- LifecycleService — spawn, respawn e as regras de vida do TTK puro (Sprint 4).
-- É o "cartório de vidas": quem nasce, quem morre, quem respawna e onde.
--
-- 🎓 Regras (.docs/documentacao-inicial.md):
--   - SEM regeneração de vida, SEM escudo de spawn/ForceField ("sem escudo").
--     O StarterCharacterScripts/Health substitui o script de regen do Roblox;
--     aqui também TRAVAMOS (clampamos) toda mudança de Health para CIMA no
--     servidor. Curas autorizadas (cubos de vida) chamam authorizeHeal, que
--     carimba o valor exato permitido — assim o clamp deixa ESSA subida passar.
--   - Pentes cheios a cada spawn (todas as armas liberadas).
--   - Ciclo de vida manual: Players.CharacterAutoLoads = false, e nós chamamos
--     LoadCharacterAsync com Player.RespawnLocation apontando para o spawn da
--     arena MAIS SEGURO, longe dos inimigos vivos.
--   - Respawn após RESPAWN_DELAY na morte. Cada vida tem no máximo UMA
--     transição de endLife() (garantido por st.currentCharacter == character).
--
-- 🎓 Casos-limite (edge cases) do ciclo de vida do Roblox tratados de forma
-- explícita — são as "pegadinhas" que travam iniciantes:
--   1. CharacterAdded dispara ANTES de character.Parent ser definido no
--      Workspace, e às vezes antes de o Humanoid existir. Por isso
--      hookCharacter nunca "pausa" (yield) dentro do sinal nem exige
--      character.Parent na hora: ele reclama currentCharacter de uma vez e
--      termina a ligação na sua própria coroutine, revalidando a identidade
--      após cada pausa.
--   2. Matar um Humanoid antes de o personagem terminar de nascer pode deixar
--      Health < 0 (ex.: -9900) sem entrar no estado Dead nem disparar Died.
--      Por isso a detecção de morte escuta HealthChanged (newHealth <= 0),
--      Died, StateChanged (Dead) E confere a vida logo após ligar; endLife()
--      também força ChangeState(Dead) em humanoids com 0 de HP que não estão
--      marcados como mortos.
--   3. A "geração" só avança em respawnNow/saída explícitos, enquanto o
--      "respawnToken" invalida temporizadores de respawn agendados sempre que
--      uma vida, um timer ou um spawn manual mais novo assume. Matar um
--      personagem no meio do spawn nunca causa um loop de respawn sem atraso,
--      e um respawnNow manual nunca é atropelado por um timer de morte antigo
--      de 3 segundos.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local bulletBounce = ReplicatedStorage:WaitForChild("BulletBounce")
local MatchConfig = require(bulletBounce:WaitForChild("Modules"):WaitForChild("MatchConfig"))
local ArenaLayout = require(bulletBounce:WaitForChild("Modules"):WaitForChild("ArenaLayout"))

local AntiCheat = require(script.Parent:WaitForChild("AntiCheat"))

local LifecycleService = {}

type PlayerLifeState = {
	currentCharacter: Model?,
	spawning: boolean,
	spawnAgain: boolean,
	generation: number,
	respawnToken: number,
	pendingTimerToken: number?,
}

type DiedListener = (player: Player, character: Model) -> ()
type SpawnedListener = (player: Player, character: Model) -> ()

local states: { [Player]: PlayerLifeState } = {}
local lastClaims: { [SpawnLocation]: number } = {}
local diedListeners: { DiedListener } = {}
local spawnedListeners: { SpawnedListener } = {}
local hookedCharacters: { [Model]: boolean } = setmetatable({}, { __mode = "k" })
local initialized = false

local MAX_SPAWN_FAILURES = 3
local WIRE_TIMEOUT = 5

local spawnInternal: (player: Player, st: PlayerLifeState) -> ()
local scheduleRespawn: (player: Player, st: PlayerLifeState, delaySeconds: number) -> ()

local function notifySpawned(player: Player, character: Model): ()
	for _, listener in spawnedListeners do
		local ok, err = pcall(listener, player, character)
		if not ok then
			warn("[BulletBounce] LifecycleService spawned listener error:", err)
		end
	end
end

local function notifyDied(player: Player, character: Model): ()
	for _, listener in diedListeners do
		local ok, err = pcall(listener, player, character)
		if not ok then
			warn("[BulletBounce] LifecycleService died listener error:", err)
		end
	end
end

local function getSpawnLocations(): { SpawnLocation }
	local result: { SpawnLocation } = {}
	local arena = workspace:FindFirstChild(ArenaLayout.NAME)
	local root: Instance = if arena ~= nil then arena else workspace

	for _, inst in root:GetDescendants() do
		if inst:IsA("SpawnLocation") and inst.Enabled and inst:IsDescendantOf(workspace) then
			result[#result + 1] = inst
		end
	end
	return result
end

local function chooseSpawnForPlayer(player: Player): SpawnLocation?
	local spawns = getSpawnLocations()
	if #spawns == 0 then
		return nil
	end

	local enemyPositions: { Vector3 } = {}
	for _, other in Players:GetPlayers() do
		if other ~= player then
			local character = other.Character
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			local rootPart = character and character:FindFirstChild("HumanoidRootPart")
			if character ~= nil and humanoid ~= nil and humanoid.Health > 0 and rootPart ~= nil and rootPart:IsA("BasePart") then
				enemyPositions[#enemyPositions + 1] = rootPart.Position
			end
		end
	end

	return MatchConfig.chooseSpawn(
		spawns,
		enemyPositions,
		MatchConfig.SPAWN_SAFE_RADIUS,
		os.clock(),
		lastClaims,
		MatchConfig.SPAWN_CLAIM_WINDOW
	)
end

-- Encerra uma vida no máximo uma vez. Limpa currentCharacter ANTES de rodar os
-- callbacks (alguns pausam ou disparam sinais), para que eventos reentrantes de
-- Died / StateChanged / HealthChanged / CharacterRemoving virem "no-op" (nada).
local function endLife(player: Player, character: Model): ()
	local st = states[player]
	if st == nil or st.currentCharacter ~= character then
		return
	end
	st.currentCharacter = nil
	st.respawnToken += 1
	st.pendingTimerToken = nil

	-- Se a morte aconteceu antes o Humanoid terminar a máquina de estados de
	-- spawn, ele pode ficar travado com HP negativo no estado Running (nunca
	-- entra em Dead / Died). Forçamos a morte certa para o cadáver não poder
	-- ser controlado enquanto se espera o respawn.
	pcall(function()
		local hum = character:FindFirstChildOfClass("Humanoid")
		if hum ~= nil and hum.Health <= 0 then
			if hum.Health ~= 0 then
				hum.Health = 0
			end
			if hum:GetState() ~= Enum.HumanoidStateType.Dead then
				hum:ChangeState(Enum.HumanoidStateType.Dead)
			end
		end
	end)

	if player.Parent ~= Players then
		return
	end

	notifyDied(player, character)
	scheduleRespawn(player, st, MatchConfig.RESPAWN_DELAY)
end

local function hookCharacter(player: Player, character: Model): ()
	local st = states[player]
	if st == nil or player.Parent ~= Players or hookedCharacters[character] then
		return
	end
	hookedCharacters[character] = true
	st.currentCharacter = character
	st.respawnToken += 1 -- um personagem vivo substitui qualquer timer de morte pendente
	st.pendingTimerToken = nil

	-- Pentes cheios imediatamente (todas as armas liberadas).
	AntiCheat.resetMagazines(player)

	-- Nunca pause (yield) dentro do CharacterAdded: termine a ligação de forma
	-- assíncrona e reconfira a identidade do personagem após cada ponto de pausa.
	task.spawn(function()
		local deadline = os.clock() + WIRE_TIMEOUT

		-- CharacterAdded pode disparar antes de character.Parent ser atribuído.
		while character.Parent == nil and os.clock() < deadline do
			if st.currentCharacter ~= character or player.Parent ~= Players then
				return
			end
			character:GetPropertyChangedSignal("Parent"):Wait()
		end

		local humanoid = character:FindFirstChildOfClass("Humanoid")
		while humanoid == nil and os.clock() < deadline do
			if st.currentCharacter ~= character or character.Parent == nil then
				return
			end
			character.ChildAdded:Wait()
			humanoid = character:FindFirstChildOfClass("Humanoid")
		end

		if humanoid == nil or st.currentCharacter ~= character or character.Parent == nil or player.Parent ~= Players then
			return
		end
		local hum = humanoid :: Humanoid

		local lastHealth = hum.Health
		local clamping = false
		local conns: { RBXScriptConnection } = {}

		local function cleanupConns(): ()
			for _, c in conns do
				c:Disconnect()
			end
			table.clear(conns)
		end

		conns[#conns + 1] = hum.HealthChanged:Connect(function(newHealth: number)
			if st.currentCharacter ~= character then
				return
			end
			if newHealth <= 0 or hum.Health <= 0 then
				endLife(player, character)
				return
			end
			if clamping then
				return
			end
			-- Defesa em camadas contra qualquer regeneração de vida.
			if newHealth > lastHealth + 0.01 then
				-- Cura autorizada (cubos de vida): aceita até o valor exato que
				-- o authorizeHeal carimbou. O teto fica até o próximo dano, para
				-- que várias curas no mesmo frame todas se ajustem.
				local ceiling = hum:GetAttribute("HealCeiling")
				if typeof(ceiling) == "number" and newHealth <= ceiling + 0.01 then
					lastHealth = newHealth
					return
				end
				clamping = true
				hum.Health = lastHealth
				clamping = false
			else
				if hum:GetAttribute("HealCeiling") ~= nil then
					hum:SetAttribute("HealCeiling", nil)
				end
				lastHealth = newHealth
			end
		end)

		conns[#conns + 1] = hum.Died:Once(function()
			cleanupConns()
			endLife(player, character)
		end)

		conns[#conns + 1] = hum.StateChanged:Connect(function(_, newState: Enum.HumanoidStateType)
			if newState == Enum.HumanoidStateType.Dead then
				endLife(player, character)
			end
		end)

		conns[#conns + 1] = character.Destroying:Once(function()
			cleanupConns()
			endLife(player, character)
		end)

		-- Capture qualquer morte que já tenha acontecido antes de nossos sinais conectarem.
		if st.currentCharacter ~= character then
			cleanupConns()
			return
		end
		if hum.Health <= 0 then
			cleanupConns()
			endLife(player, character)
			return
		end

		notifySpawned(player, character)
	end)
end

spawnInternal = function(player: Player, st: PlayerLifeState): ()
	if st.spawning then
		st.spawnAgain = true
		return
	end

	st.spawning = true
	local okRun, errRun = xpcall(function()
		local failures = 0
		repeat
			local passGen = st.generation
			st.spawnAgain = false
			st.currentCharacter = nil -- desgrava a vida anterior antes de substituir
			st.respawnToken += 1 -- spawnar agora cancela timers agendados mais antigos
			st.pendingTimerToken = nil

			local spawnLocation = chooseSpawnForPlayer(player)
			if spawnLocation ~= nil and spawnLocation:IsDescendantOf(workspace) then
				lastClaims[spawnLocation] = os.clock()
				local okSet = pcall(function()
					player.RespawnLocation = spawnLocation
				end)
				if not okSet then
					pcall(function()
						player.RespawnLocation = nil
					end)
				end
			end

			local okLoad, loadErr = pcall(function()
				player:LoadCharacterAsync()
			end)

			if player.Parent ~= Players then
				return
			end

			local character = player.Character
			if okLoad and character ~= nil then
				if not hookedCharacters[character] then
					hookCharacter(player, character)
				end

				local hum = character:FindFirstChildOfClass("Humanoid")
				local hasNewerExplicit = st.spawnAgain or (st.generation ~= passGen)
				local isAliveNow = hum ~= nil and hum.Health > 0 and st.currentCharacter == character

				if isAliveNow then
					-- Confirme que o personagem realmente caiu no pad seguro escolhido.
					if spawnLocation ~= nil then
						local rootPart = character:FindFirstChild("HumanoidRootPart")
						if rootPart ~= nil and rootPart:IsA("BasePart") then
							if (rootPart.Position - spawnLocation.Position).Magnitude > 10 then
								character:PivotTo(CFrame.new(spawnLocation.Position + Vector3.new(0, 4, 0)))
							end
						end
					end
				end

				-- Só repita imediatamente para pedidos explícitos de respawnNow
				-- feitos durante esta passada. Morte natural no meio do spawn
				-- cai no respawn atrasado agendado por endLife (nunca um loop fechado).
				st.spawnAgain = hasNewerExplicit
				failures = 0
			else
				failures += 1
				if not okLoad then
					warn(`[BulletBounce] LoadCharacterAsync failed for {player.Name} ({failures}): {tostring(loadErr)}`)
				end
				if failures <= MAX_SPAWN_FAILURES then
					st.spawnAgain = true
					task.wait(1)
				end
			end
		until not st.spawnAgain
	end, debug.traceback)

	st.spawning = false

	if not okRun then
		warn(`[BulletBounce] spawnInternal error for {player.Name}: {tostring(errRun)}`)
	end

	-- Rede de segurança: nunca deixe um jogador sem personagem atual E sem um
	-- timer de respawn pendente (ex.: ligação de hook substituída por remoção externa).
	if player.Parent == Players and st.currentCharacter == nil and st.pendingTimerToken == nil then
		scheduleRespawn(player, st, MatchConfig.RESPAWN_DELAY)
	end
end

scheduleRespawn = function(player: Player, st: PlayerLifeState, delaySeconds: number): ()
	st.respawnToken += 1
	local token = st.respawnToken
	st.pendingTimerToken = token

	task.delay(delaySeconds, function()
		local current = states[player]
		if current ~= st or current.respawnToken ~= token then
			return
		end
		current.pendingTimerToken = nil
		if current.currentCharacter ~= nil or player.Parent ~= Players then
			return
		end
		spawnInternal(player, st)
	end)
end

function LifecycleService._handleDied(player: Player, character: Model): ()
	endLife(player, character)
end

-- Respawn imediato (entrada / início de rodada). Nunca bloqueia quem chama.
function LifecycleService.respawnNow(player: Player): ()
	local st = states[player]
	if st == nil or player.Parent ~= Players then
		return
	end

	st.generation += 1
	st.respawnToken += 1
	st.pendingTimerToken = nil
	if st.spawning then
		st.spawnAgain = true
		return
	end

	task.spawn(spawnInternal, player, st)
end

function LifecycleService.forceRespawnAll(): ()
	for _, player in Players:GetPlayers() do
		LifecycleService.respawnNow(player)
	end
end

-- Autoriza um aumento de vida de um passo (cubos de vida, Sprint 8). O clamp
-- anti-regen no manipulador de HealthChanged rejeita subidas; este carimba o
-- teto autorizado exato para que a cura aconteça. Chame logo antes de escrever
-- o Humanoid.Health aumentado. O teto é "gasto" no próximo dano (ou sobrescrito
-- pela próxima cura).
function LifecycleService.authorizeHeal(humanoid: Humanoid, newHealth: number): ()
	humanoid:SetAttribute("HealCeiling", newHealth)
end

function LifecycleService.getDebugState(player: Player): { [string]: any }
	local st = states[player]
	if st == nil then
		return { exists = false }
	end
	return {
		exists = true,
		spawning = st.spawning,
		spawnAgain = st.spawnAgain,
		generation = st.generation,
		respawnToken = st.respawnToken,
		pendingTimerToken = st.pendingTimerToken,
		hasCurrentCharacter = st.currentCharacter ~= nil,
	}
end

local function setupPlayer(player: Player): ()
	if states[player] ~= nil then
		return
	end

	if #Players:GetPlayers() > MatchConfig.MAX_PLAYERS then
		player:Kick(`Servidor cheio: maximo de {MatchConfig.MAX_PLAYERS} jogadores.`)
		return
	end

	local st: PlayerLifeState = {
		currentCharacter = nil,
		spawning = false,
		spawnAgain = false,
		generation = 0,
		respawnToken = 0,
		pendingTimerToken = nil,
	}
	states[player] = st

	player.CharacterAdded:Connect(function(character: Model)
		hookCharacter(player, character)
	end)

	player.CharacterRemoving:Connect(function(character: Model)
		local current = states[player]
		if current == nil or current.currentCharacter ~= character then
			return
		end
		endLife(player, character)
	end)

	-- Se por algum motivo já existia um personagem antes de o CharacterAutoLoads
	-- ser desligado, adote-o em vez de spawnar duas vezes.
	local existingChar = player.Character
	if existingChar ~= nil and existingChar.Parent ~= nil then
		hookCharacter(player, existingChar)
	else
		LifecycleService.respawnNow(player)
	end
end

function LifecycleService.addDiedListener(listener: DiedListener): ()
	diedListeners[#diedListeners + 1] = listener
end

function LifecycleService.addCharacterSpawnedListener(listener: SpawnedListener): ()
	spawnedListeners[#spawnedListeners + 1] = listener
end

function LifecycleService.init(): ()
	if initialized then
		return
	end
	initialized = true

	Players.CharacterAutoLoads = false
	Players.RespawnTime = MatchConfig.RESPAWN_DELAY

	Players.PlayerAdded:Connect(setupPlayer)
	Players.PlayerRemoving:Connect(function(player: Player)
		local st = states[player]
		if st ~= nil then
			st.generation += 1
			st.respawnToken += 1
		end
		states[player] = nil
	end)

	for _, player in Players:GetPlayers() do
		task.spawn(setupPlayer, player)
	end
end

return LifecycleService
