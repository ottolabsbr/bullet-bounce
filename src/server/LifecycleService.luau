--!strict
-- LifecycleService — spawn, respawn and pure-TTK life rules (Sprint 4).
--
-- Rules (.docs/documentacao-inicial.md):
--   - No health regeneration, no spawn shield/ForceField ("sem escudo").
--     StarterCharacterScripts/Health overrides Roblox's regen script; here we
--     also clamp upward HealthChanged changes on the server. Authorized heals
--     (health cubes) call LifecycleService.authorizeHeal, which stamps the
--     exact allowed value so the clamp lets that one increase through.
--   - Full magazines on every spawn (all weapons unlocked).
--   - Manual lifecycle: Players.CharacterAutoLoads = false, we call
--     LoadCharacterAsync with Player.RespawnLocation pointing to the safest
--     arena spawn away from living enemies.
--   - Respawn after RESPAWN_DELAY on death. Every character life has at most
--     one endLife() transition (gated by st.currentCharacter == character).
--
-- Roblox lifecycle edge cases handled explicitly:
--   1. CharacterAdded fires BEFORE character.Parent is set to Workspace and
--      sometimes before Humanoid exists. hookCharacter therefore never yields
--      inside the signal and never requires character.Parent synchronously:
--      it claims currentCharacter synchronously, then finishes wiring in its
--      own coroutine and re-validates identity after every yield.
--   2. Killing a Humanoid before its character finishes spawning can leave
--      Health < 0 (e.g. -9900) without entering Dead state or firing Died.
--      Death detection therefore listens to HealthChanged (newHealth <= 0),
--      Died, StateChanged (Dead) AND checks health immediately after wiring;
--      endLife() also forces ChangeState(Dead) on non-dead 0-HP humanoids.
--   3. Generation only advances on explicit respawnNow/leave, while
--      respawnToken invalidates scheduled respawn timers on any superseding
--      life, timer or manual spawn. Killing a character mid-spawn never
--      causes a zero-delay respawn loop, and a manual respawnNow never gets
--      clobbered later by an older 3-second death timer.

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

-- Ends a life at most once. Clears currentCharacter BEFORE running callbacks
-- (some of which yield or fire signals) so re-entrant Died / StateChanged /
-- HealthChanged / CharacterRemoving events become no-ops.
local function endLife(player: Player, character: Model): ()
	local st = states[player]
	if st == nil or st.currentCharacter ~= character then
		return
	end
	st.currentCharacter = nil
	st.respawnToken += 1
	st.pendingTimerToken = nil

	-- If death happened before Humanoid completed its spawn state machine, it
	-- can be stuck at negative HP in Running state (never enters Dead / Died).
	-- Force proper death so the corpse cannot be controlled while waiting.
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
	st.respawnToken += 1 -- a live character supersedes any pending death timer
	st.pendingTimerToken = nil

	-- Full magazines immediately (all weapons unlocked).
	AntiCheat.resetMagazines(player)

	-- Never yield inside CharacterAdded: finish wiring asynchronously and
	-- re-check character identity after every yield point.
	task.spawn(function()
		local deadline = os.clock() + WIRE_TIMEOUT

		-- CharacterAdded can fire before character.Parent is assigned.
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
			-- Defense in depth against any health regeneration.
			if newHealth > lastHealth + 0.01 then
				-- Authorized heal (health cubes): accept up to the exact value
				-- authorizeHeal stamped. The ceiling stays until the next damage
				-- so multiple heals in the same frame all settle.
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

		-- Catch any death that already happened before our signals connected.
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
			st.currentCharacter = nil -- detach previous life before replacing
			st.respawnToken += 1 -- spawning now cancels older scheduled timers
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
					-- Make sure the character actually landed on the chosen safe pad.
					if spawnLocation ~= nil then
						local rootPart = character:FindFirstChild("HumanoidRootPart")
						if rootPart ~= nil and rootPart:IsA("BasePart") then
							if (rootPart.Position - spawnLocation.Position).Magnitude > 10 then
								character:PivotTo(CFrame.new(spawnLocation.Position + Vector3.new(0, 4, 0)))
							end
						end
					end
				end

				-- Only repeat immediately for explicit respawnNow requests made
				-- during this pass. Natural death mid-spawn falls through to the
				-- delayed respawn scheduled by endLife (never a tight loop).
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

	-- Safety net: never strand a player with neither a current character nor a
	-- pending respawn timer (e.g. hook wiring superseded by external removal).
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

-- Immediate respawn (join / round start). Never blocks the caller.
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

-- Authorize a one-step health increase (health cubes, Sprint 8). The
-- anti-regen clamp in the HealthChanged handler rejects upward changes; this
-- stamps the exact authorized ceiling so the heal lands. Call right before
-- writing the increased Humanoid.Health. The ceiling is spent on the next
-- damage (or overwritten by the next heal).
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

	-- If a character somehow existed before CharacterAutoLoads was disabled,
	-- adopt it instead of spawning twice.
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
