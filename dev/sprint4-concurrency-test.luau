-- Sprint 4 concurrency, lifecycle race, anti-cheat stress & fuzz test.
-- Must run as a real server Script (shares the server Luau VM and module cache
-- with ServerMain — execute_luau's Server context is an isolated command VM).
--
-- Wrapper usage (from MCP execute_luau datamodel_type = "Server" in Play):
--   create Script named "_Sprint4StressRunner" in ServerScriptService with this
--   Source, poll ReplicatedStorage["_Sprint4StressReport"] (StringValue, JSON),
--   then Destroy both the StringValue and the runner Script.

local HttpService = game:GetService("HttpService")
local LogService = game:GetService("LogService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local REPORT_NAME = "_Sprint4StressReport"

local function publish(report)
	local existing = ReplicatedStorage:FindFirstChild(REPORT_NAME)
	if existing then
		existing:Destroy()
	end
	local value = Instance.new("StringValue")
	value.Name = REPORT_NAME
	value.Value = HttpService:JSONEncode(report)
	value.Parent = ReplicatedStorage
end

local function runSuite()
	local bb = ReplicatedStorage:WaitForChild("BulletBounce")
	local serverFolder = ServerScriptService:WaitForChild("BulletBounce")

	local MatchConfig = require(bb.Modules:WaitForChild("MatchConfig"))
	local WeaponConfig = require(bb.Modules:WaitForChild("WeaponConfig"))
	local RicochetCalculator = require(bb.Modules:WaitForChild("RicochetCalculator"))
	local AntiCheat = require(serverFolder:WaitForChild("AntiCheat"))
	local ProjectileService = require(serverFolder:WaitForChild("ProjectileService"))
	local LifecycleService = require(serverFolder:WaitForChild("LifecycleService"))
	local MatchService = require(serverFolder:WaitForChild("MatchService"))

	local results = {}
	local passed = 0
	local failed = 0

	local function check(name, cond, detail)
		local ok = cond == true
		results[#results + 1] = { name = name, pass = ok, detail = detail }
		if ok then
			passed += 1
		else
			failed += 1
		end
		return ok
	end

	local function getStats(p)
		local ls = p:FindFirstChild("leaderstats")
		local k = ls and ls:FindFirstChild("Kills")
		local d = ls and ls:FindFirstChild("Deaths")
		return (k and k:IsA("IntValue")) and k.Value or -1, (d and d:IsA("IntValue")) and d.Value or -1
	end

	local function findAlive(p, previousChar)
		local char = p.Character
		if char == nil or char.Parent == nil or char == previousChar then
			return nil, nil
		end
		local hum = char:FindFirstChildOfClass("Humanoid")
		if hum and hum.Health > 0 then
			return char, hum
		end
		return nil, nil
	end

	local function waitForAliveCharacter(p, previousChar, timeoutSec)
		local deadline = os.clock() + timeoutSec
		while os.clock() < deadline do
			local char, hum = findAlive(p, previousChar)
			if char ~= nil then
				return char, hum
			end
			task.wait(0.05)
		end
		return findAlive(p, previousChar)
	end

	local function magsAreFull(p)
		for wid, cfg in WeaponConfig do
			if AntiCheat.getAmmo(p, wid) ~= cfg.magazineSize then
				return false
			end
		end
		return true
	end

	-- Global error listener for unexpected ScriptRuntime errors during tests.
	local unexpectedErrors = {}
	local logConn = LogService.MessageOut:Connect(function(message, messageType)
		if messageType == Enum.MessageType.MessageError then
			unexpectedErrors[#unexpectedErrors + 1] = message
		end
	end)

	check("_G.BulletBounce shared with ServerMain", _G.BulletBounce ~= nil and _G.BulletBounce.LifecycleService == LifecycleService)
	check("MaxPlayers == 12 and CharacterAutoLoads disabled", Players.MaxPlayers == 12 and Players.CharacterAutoLoads == false)

	local player = Players:GetPlayers()[1]
	check("local player exists", player ~= nil)
	if player == nil then
		logConn:Disconnect()
		return { passed = passed, failed = failed, results = results }
	end

	-- Ensure clean Playing baseline -----------------------------------------
	if MatchService.getPhase() ~= "Playing" then
		local prevBefore = player.Character
		MatchService.forceExpirePhase()
		local deadline = os.clock() + 15
		while os.clock() < deadline and MatchService.getPhase() ~= "Playing" do
			task.wait(0.05)
		end
		waitForAliveCharacter(player, prevBefore, 10)
	end
	local startChar, startHum = waitForAliveCharacter(player, nil, 10)
	check("baseline Playing with alive character", MatchService.getPhase() == "Playing" and startChar ~= nil and startHum ~= nil)

	-- 1) Kill DURING spawn (CharacterAdded) -> counted death, delayed respawn,
	--    and no timer/character clobber afterwards ---------------------------
	local _, dBefore1 = getStats(player)
	local charEvents1 = {}
	local trackConn1 = player.CharacterAdded:Connect(function(c)
		charEvents1[#charEvents1 + 1] = { char = c, t = os.clock() }
	end)
	local killerConn
	killerConn = player.CharacterAdded:Connect(function(c)
		local h = c:WaitForChild("Humanoid", 2)
		if h then
			h:TakeDamage(10000)
		end
	end)

	local prev1 = player.Character
	local tKillTrigger = os.clock()
	LifecycleService.respawnNow(player)

	-- Wait until at least one new character spawned and death registered
	local waitDeathDeadline = os.clock() + 8
	while os.clock() < waitDeathDeadline do
		local _, dNow = getStats(player)
		if #charEvents1 >= 1 and dNow >= dBefore1 + 1 then
			break
		end
		task.wait(0.05)
	end
	local _, dAfterInstantDeath = getStats(player)
	check("death during LoadCharacterAsync counts Deaths +1 (not swallowed)", dAfterInstantDeath == dBefore1 + 1, {
		before = dBefore1,
		after = dAfterInstantDeath,
		spawnedChars = #charEvents1,
	})

	-- Disconnect killer BEFORE the delayed respawn so the next spawn lives.
	killerConn:Disconnect()

	-- Measure time from last spawned char (the one that died) to the next respawn.
	local lastDyingChar = charEvents1[#charEvents1].char
	local nextRespawnDeadline = os.clock() + 12
	local respawnedChar, respawnedHum = nil, nil
	while os.clock() < nextRespawnDeadline do
		local c, h = findAlive(player, lastDyingChar)
		if c ~= nil then
			respawnedChar, respawnedHum = c, h
			break
		end
		task.wait(0.02)
	end

	local timeFromDyingSpawnToRespawn = respawnedChar and (os.clock() - tKillTrigger) or -1
	-- At least RESPAWN_DELAY after the dying spawn appeared; measure exact gap
	-- from when that character spawned to avoid LoadCharacterAsync overhead noise.
	local dyingSpawnTime = charEvents1[#charEvents1].t
	local gapFromDyingSpawn = respawnedChar and (os.clock() - dyingSpawnTime) or -1
	-- Compute exact delta between first new char spawn and next char spawn from events:
	local gapBetweenSpawnEvents = nil
	if #charEvents1 >= 2 then
		gapBetweenSpawnEvents = charEvents1[2].t - charEvents1[1].t
	end
	local actualGap = gapBetweenSpawnEvents or gapFromDyingSpawn
	check("respawn after death-during-spawn respects RESPAWN_DELAY (no instant loop)", respawnedChar ~= nil and actualGap >= MatchConfig.RESPAWN_DELAY * 0.7, {
		actualGap = actualGap,
		expectedMin = MatchConfig.RESPAWN_DELAY * 0.7,
		triggerElapsed = timeFromDyingSpawnToRespawn,
		charsSpawnedDuringWindow = #charEvents1,
	})

	-- Watch 4s: living character must NEVER be replaced by a stale timer.
	local stableRef1 = player.Character
	local spawnCountBeforeWatch1 = #charEvents1
	task.wait(4.0)
	local _, humAfterWatch1 = findAlive(player, nil)
	check(
		"no phantom respawn replaces survivor after death-during-spawn",
		player.Character == stableRef1 and player.Character == respawnedChar and #charEvents1 == spawnCountBeforeWatch1 and humAfterWatch1 ~= nil and humAfterWatch1.Health == 100,
		{
			sameChar = player.Character == respawnedChar,
			newCharsInWatch = #charEvents1 - spawnCountBeforeWatch1,
			hp = humAfterWatch1 and humAfterWatch1.Health,
		}
	)
	trackConn1:Disconnect()

	-- 2) Kill (starts 3s timer) + immediate respawnNow -> manual spawn wins,
	--    old 3s timer must NOT fire later -------------------------------------
	local prev2 = player.Character
	local charEvents2 = {}
	local trackConn2 = player.CharacterAdded:Connect(function(c)
		charEvents2[#charEvents2 + 1] = c
	end)
	if prev2 then
		local h2 = prev2:FindFirstChildOfClass("Humanoid")
		if h2 then
			h2:TakeDamage(10000)
		end
	end
	-- Let Died signal run (Deferred) so timer gets scheduled before manual respawn.
	task.wait(0.15)
	LifecycleService.respawnNow(player)
	local manualChar = waitForAliveCharacter(player, prev2, 8)
	check("manual respawnNow after kill respawns promptly", manualChar ~= nil and manualChar ~= prev2, {
		charCount = #charEvents2,
	})
	local afterManualCount = #charEvents2
	task.wait(3.6) -- crosses the original 3s death timer deadline
	local _, manualHumNow = findAlive(player, nil)
	check(
		"stale 3s death timer invalidated after manual respawn (no clobber)",
		player.Character == manualChar and #charEvents2 == afterManualCount and manualHumNow ~= nil and manualHumNow.Health == 100,
		{ extraChars = #charEvents2 - afterManualCount, hp = manualHumNow and manualHumNow.Health }
	)
	trackConn2:Disconnect()

	-- 3) Burst of 25 respawnNow + interleaved kills coalesces & stabilizes ----
	local prev3 = player.Character
	for i = 1, 25 do
		LifecycleService.respawnNow(player)
		if i % 6 == 0 then
			task.spawn(function()
				local c = player.Character
				local h = c and c:FindFirstChildOfClass("Humanoid")
				if h then
					h:TakeDamage(10000)
				end
			end)
		end
	end
	-- Give up to 15s to settle on one living character with full mags.
	local settleDeadline = os.clock() + 15
	local stableChar = nil
	while os.clock() < settleDeadline do
		local c, h = findAlive(player, nil)
		if c ~= nil and h ~= nil and h.Health == 100 and magsAreFull(player) then
			stableChar = c
			break
		end
		task.wait(0.1)
	end
	check("burst respawnNow x25 + random kills settles on living full-HP full-mag char", stableChar ~= nil)

	local stableRef3 = player.Character
	local charChanges3 = 0
	local connWatch3 = player.CharacterAdded:Connect(function()
		charChanges3 += 1
	end)
	task.wait(4.0)
	connWatch3:Disconnect()
	local _, humStable3 = findAlive(player, nil)
	check("no phantom swaps for 4s after burst settles", player.Character == stableRef3 and charChanges3 == 0 and humStable3 ~= nil and humStable3.Health == 100 and magsAreFull(player), {
		charChanges = charChanges3,
		hp = humStable3 and humStable3.Health,
	})

	-- 4) MatchService hardening against malformed inputs ---------------------
	local kM, dM = getStats(player)
	local malformedCalls = {
		function() MatchService.recordDamage(nil, {}, 10, "Corner", 0) end,
		function() MatchService.recordDamage("fake", { character = Instance.new("Model") }, 10, "Corner", 0) end,
		function() MatchService.recordDamage(12345, { character = Instance.new("Model") }, 10, "Corner", 0) end,
		function() MatchService.recordDamage({ Parent = Players }, { character = Instance.new("Model") }, 10, "Corner", 0) end,
		function() MatchService.recordDamage(Instance.new("Part"), { character = Instance.new("Model") }, 10, "Corner", 0) end,
		function() MatchService.recordDamage(player, nil, 10, "Corner", 0) end,
		function() MatchService.recordDamage(player, { character = "nope" }, 10, "Corner", 0) end,
		function() MatchService.recordDamage(player, { character = Instance.new("Model") }, 10, "NotAWeapon", 0) end,
		function() MatchService.recordDamage(player, { character = Instance.new("Model") }, 10, nil, 0) end,
	}
	local malformedErrors = 0
	for _, fn in malformedCalls do
		local ok = pcall(fn)
		if not ok then
			malformedErrors += 1
		end
	end
	local kM2, dM2 = getStats(player)
	check("recordDamage rejects malformed types/attacker without throwing or scoring", malformedErrors == 0 and kM == kM2 and dM == dM2, {
		errors = malformedErrors,
		kDelta = kM2 - kM,
		dDelta = dM2 - dM,
	})

	local initialLimit = MatchService.getScoreLimit()
	local invalidLimits = { 0 / 0, math.huge, -math.huge, 0, -5, 0.5, "25", nil, true }
	for _, lim in invalidLimits do
		pcall(function()
			MatchService.setScoreLimit(lim)
		end)
	end
	check("setScoreLimit rejects NaN/Inf/<=1/string/nil and stays unchanged", MatchService.getScoreLimit() == initialLimit and bb:GetAttribute("ScoreLimit") == initialLimit, {
		before = initialLimit,
		after = MatchService.getScoreLimit(),
	})
	MatchService.setScoreLimit(3.9)
	local floorOk = MatchService.getScoreLimit() == 3 and bb:GetAttribute("ScoreLimit") == 3
	MatchService.setScoreLimit(MatchConfig.SCORE_LIMIT)
	check("setScoreLimit floors fractional valid limits and replicates", floorOk and bb:GetAttribute("ScoreLimit") == MatchConfig.SCORE_LIMIT)

	-- 5) Synchronous 60-coroutine x 40-shot burst with round-robin scheduler --
	AntiCheat.resetMagazines(player)
	local cRoot = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	local originBase = (cRoot and cRoot:IsA("BasePart")) and (cRoot.Position + Vector3.new(0, 1.5, 0)) or Vector3.new(0, 10, 0)
	local nan = 0 / 0
	local metaTable = setmetatable({}, {
		__index = function()
			error("metatable __index should never be touched")
		end,
	})
	local badPayloads = {
		{ "Railgun", originBase, Vector3.new(0, 0, -1) },
		{ "", originBase, Vector3.new(0, 0, -1) },
		{ string.rep("A", 10000), originBase, Vector3.new(0, 0, -1) },
		{ 123, originBase, Vector3.new(0, 0, -1) },
		{ true, originBase, Vector3.new(0, 0, -1) },
		{ { weapon = "Corner" }, originBase, Vector3.new(0, 0, -1) },
		{ CFrame.new(), originBase, Vector3.new(0, 0, -1) },
		{ "Corner", Vector3.new(nan, 0, 0), Vector3.new(0, 0, -1) },
		{ "Corner", Vector3.new(1e38, 1e38, 1e38), Vector3.new(0, 0, -1) }, -- Magnitude overflows Inf
		{ "Corner", Vector3.new(math.huge, 0, 0), Vector3.new(0, 0, -1) },
		{ "Corner", originBase + Vector3.new(5000, 0, 0), Vector3.new(0, 0, -1) },
		{ "Corner", originBase, Vector3.new(nan, 0, 0) },
		{ "Corner", originBase, Vector3.zero },
		{ "Corner", originBase, Vector3.new(3, 0, 0) },
		{ "Corner", originBase, Vector3.new(0, 1e38, 1e38) },
		{ "Corner", metaTable, Vector3.new(0, 0, -1) },
		{ metaTable, originBase, Vector3.new(0, 0, -1) },
		{ "Corner", originBase, metaTable },
		{ "Corner", Instance.new("Part"), Vector3.new(0, 0, -1) },
	}
	local weapons = { "Corner", "BankShot", "Skipper", "Mirror" }
	local acceptedByWeapon = { Corner = 0, BankShot = 0, Skipper = 0, Mirror = 0 }
	local totalAccepted = 0
	local totalRejected = 0
	local pcallErrors = 0
	local errorSamples = {}

	-- 60 coroutines advanced round-robin (real scheduler interleaving, not just
	-- one coroutine running to completion per spawn).
	local coList = {}
	local totalCalls = 0
	for worker = 1, 60 do
		local w = worker
		local co = coroutine.create(function()
			for shotIdx = 1, 40 do
				local payload
				if (w + shotIdx) % 3 == 0 then
					local wid = weapons[((w * 7 + shotIdx) % #weapons) + 1]
					payload = { wid, originBase, Vector3.new(0, 0, -1) }
				else
					payload = badPayloads[((w + shotIdx * 3) % #badPayloads) + 1]
				end
				totalCalls += 1
				local callOk, resOk, reason = pcall(ProjectileService.processShot, player, payload[1], payload[2], payload[3])
				if not callOk then
					pcallErrors += 1
					if #errorSamples < 5 then
						errorSamples[#errorSamples + 1] = tostring(resOk)
					end
				elseif resOk == true then
					totalAccepted += 1
					local wid = payload[1]
					if type(wid) == "string" and acceptedByWeapon[wid] ~= nil then
						acceptedByWeapon[wid] += 1
					end
				else
					totalRejected += 1
					if reason == nil then
						pcallErrors += 1 -- rejected must return a failure reason
					end
				end
				coroutine.yield()
			end
		end)
		coList[#coList + 1] = co
	end

	local burstStart = os.clock()
	local warnsDuringBurst = 0
	local errorsDuringBurst = 0
	local burstLogConn = LogService.MessageOut:Connect(function(message, messageType)
		if messageType == Enum.MessageType.MessageWarning and string.find(message, "[BulletBounce]", 1, true) ~= nil then
			warnsDuringBurst += 1
		elseif messageType == Enum.MessageType.MessageError then
			errorsDuringBurst += 1
		end
	end)

	local stillRunning = true
	while stillRunning do
		stillRunning = false
		for _, co in coList do
			if coroutine.status(co) ~= "dead" then
				stillRunning = true
				local okResume, errResume = coroutine.resume(co)
				if not okResume then
					pcallErrors += 1
					if #errorSamples < 5 then
						errorSamples[#errorSamples + 1] = tostring(errResume)
					end
				end
			end
		end
	end
	burstLogConn:Disconnect()
	local burstDuration = os.clock() - burstStart

	-- CRITICAL: assert exact ammo accounting BEFORE yielding (before any 1.5s
	-- auto-reload timer can run).
	local ammoExact = true
	local ammoSnapshot = {}
	for wid, cfg in WeaponConfig do
		local a = AntiCheat.getAmmo(player, wid)
		ammoSnapshot[wid] = a
		if a ~= cfg.magazineSize - acceptedByWeapon[wid] or a < 0 then
			ammoExact = false
		end
	end

	check("2400-call interleaved processShot burst raises zero errors", pcallErrors == 0 and totalCalls == 2400 and totalAccepted + totalRejected == 2400, {
		totalCalls = totalCalls,
		accepted = totalAccepted,
		rejected = totalRejected,
		pcallErrors = pcallErrors,
		errorSamples = errorSamples,
		durationSec = burstDuration,
	})
	check("ammo accounting exact after burst (magazineSize - accepted, never negative)", ammoExact, {
		ammo = ammoSnapshot,
		acceptedByWeapon = acceptedByWeapon,
	})
	check("rejection warnings throttled during 2400-bad-shot burst (<=1 per 3s window)", warnsDuringBurst <= 1 and errorsDuringBurst == 0, {
		warnings = warnsDuringBurst,
		errors = errorsDuringBurst,
	})
	-- Reset cadence/mags after stress so subsequent lifecycle checks are clean.
	AntiCheat.resetMagazines(player)

	-- 6) Real client RemoteEvent spam (RequestFire + InspectRequest) with
	--    server-side Heartbeat invariant monitor -----------------------------
	local ammoBoundsViolations = 0
	local ownDamageDuringSpam = 0
	local monConn = RunService.Heartbeat:Connect(function()
		for wid, cfg in WeaponConfig do
			local a = AntiCheat.getAmmo(player, wid)
			if typeof(a) ~= "number" or a ~= math.floor(a) or a < 0 or a > cfg.magazineSize then
				ammoBoundsViolations += 1
			end
		end
		local char = player.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if hum and hum.Health > 0 and hum.Health < hum.MaxHealth then
			ownDamageDuringSpam += 1
		end
	end)

	local oldDone = ReplicatedStorage:FindFirstChild("_ClientSpamDone")
	if oldDone then oldDone:Destroy() end

	local syncEvent = Instance.new("RemoteEvent")
	syncEvent.Name = "_StressSyncEvent"
	syncEvent.Parent = ReplicatedStorage
	local clientDoneOk = false
	local syncConn
	syncConn = syncEvent.OnServerEvent:Connect(function(fromPlayer, tag)
		if fromPlayer == player and tag == "done" then
			clientDoneOk = true
		end
	end)

	ReplicatedStorage:SetAttribute("StressPhase", "CLIENT_SPAM")
	local clientSpamDeadline = os.clock() + 30
	while os.clock() < clientSpamDeadline and not clientDoneOk do
		task.wait(0.05)
	end
	task.wait(0.4)
	ReplicatedStorage:SetAttribute("StressPhase", "SERVER_CONT")
	syncConn:Disconnect()
	monConn:Disconnect()
	syncEvent:Destroy()

	check("client RemoteEvent spam (1200 shots + malformed Inspect) finished without server stall", clientDoneOk)
	check("client RemoteEvent spam respected server ammo bounds & caused zero self-damage", ammoBoundsViolations == 0 and ownDamageDuringSpam == 0, {
		ammoBoundsViolations = ammoBoundsViolations,
		ownDamageDuringSpam = ownDamageDuringSpam,
	})

	-- 7) Phase transitions under concurrent deaths --------------------------
	-- Kill player right as phase expires to Results -> respawn happens, no K/D,
	-- then next round Playing resets K/D and spawns fresh full-HP character.
	local roundBefore = bb:GetAttribute("RoundNumber")
	local dBeforeResults = select(2, getStats(player))
	MatchService.forceExpirePhase()
	local resultsDeadline = os.clock() + 5
	while os.clock() < resultsDeadline and MatchService.getPhase() ~= "Results" do
		task.wait(0.05)
	end
	check("phase replicates Phase LAST and matches module in Results", MatchService.getPhase() == "Results" and bb:GetAttribute("Phase") == "Results" and bb:GetAttribute("PhaseEndsAt") > workspace:GetServerTimeNow())

	local charInRes = waitForAliveCharacter(player, nil, 5)
	local kBeforeRes, dBeforeKillRes = getStats(player)
	local humInRes = charInRes and charInRes:FindFirstChildOfClass("Humanoid")
	if humInRes then
		humInRes:TakeDamage(10000)
	end
	task.wait(0.5)
	local kInRes, dInRes = getStats(player)
	local snapRes = MatchService.getSnapshot()
	check("deaths in Results never score and snapshot matches attributes", dInRes == dBeforeKillRes and dBeforeKillRes == dBeforeResults and kInRes == kBeforeRes and snapRes.phase == bb:GetAttribute("Phase") and snapRes.roundNumber == bb:GetAttribute("RoundNumber"), {
		dBefore = dBeforeResults,
		dAfter = dInRes,
	})

	MatchService.forceExpirePhase() -- Results -> Intermission
	local interDeadline = os.clock() + 5
	while os.clock() < interDeadline and MatchService.getPhase() ~= "Intermission" do
		task.wait(0.05)
	end
	local roundInInter = bb:GetAttribute("RoundNumber")
	check("Results -> Intermission advances RoundNumber and replicates atomically", MatchService.getPhase() == "Intermission" and roundInInter == roundBefore + 1 and bb:GetAttribute("Phase") == "Intermission")

	MatchService.forceExpirePhase() -- Intermission -> Playing
	local playDeadline = os.clock() + 5
	while os.clock() < playDeadline and MatchService.getPhase() ~= "Playing" do
		task.wait(0.05)
	end
	task.wait(0.3)
	local kNewRound, dNewRound = getStats(player)
	local freshChar, freshHum = waitForAliveCharacter(player, nil, 6)
	check("next Playing resets K/D and gives fresh full-HP character", MatchService.getPhase() == "Playing" and kNewRound == 0 and dNewRound == 0 and freshChar ~= nil and freshHum ~= nil and freshHum.Health == 100, {
		phase = bb:GetAttribute("Phase"),
		k = kNewRound,
		d = dNewRound,
		hp = freshHum and freshHum.Health,
	})

	-- 8) Ricochet geometry fuzzing (3000 cases) ------------------------------
	local fuzzStart = os.clock()
	local fuzzErrors = 0
	local nonFiniteSegments = 0
	local tooManySegments = 0
	local badBounces = 0
	for i = 1, 3000 do
		local angle = i * 2.399963 -- golden angle spread
		local origin
		if i % 5 == 0 then
			origin = Vector3.zero -- inside ground / origin point
		elseif i % 5 == 1 then
			origin = Vector3.new((i % 200) - 100, -10, (i % 150) - 75)
		elseif i % 5 == 2 then
			origin = Vector3.new(math.cos(angle) * 1e4, 1e3, math.sin(angle) * 1e4) -- far outside map
		else
			origin = Vector3.new(math.cos(angle) * 80, 5 + (i % 30), math.sin(angle) * 80)
		end
		local dir
		if i % 17 == 0 then
			dir = Vector3.zero
		elseif i % 17 == 1 then
			dir = Vector3.new(1e-20, 0, 1e-20)
		elseif i % 17 == 2 then
			dir = Vector3.new(0, 1, 1e-11) -- nearly vertical grazing
		else
			dir = Vector3.new(math.cos(angle), math.sin(i * 0.37) * 0.9, math.sin(angle))
		end
		local maxB = (i % 7) -- 0..6
		local rng = 10 + (i % 40) * 25

		local okCall, traj = pcall(RicochetCalculator.computeBounce, origin, dir, maxB, { range = rng })
		if not okCall or type(traj) ~= "table" then
			fuzzErrors += 1
		else
			if traj.bounces > maxB then
				badBounces += 1
			end
			if #traj.segments > maxB + 1 then
				tooManySegments += 1
			end
			local function finiteVec(v)
				return typeof(v) == "Vector3"
					and v.X == v.X and v.Y == v.Y and v.Z == v.Z
					and v.X ~= math.huge and v.X ~= -math.huge
					and v.Y ~= math.huge and v.Y ~= -math.huge
					and v.Z ~= math.huge and v.Z ~= -math.huge
			end
			for _, seg in traj.segments do
				if not finiteVec(seg.start) or not finiteVec(seg.finish) then
					nonFiniteSegments += 1
				end
			end
		end
	end
	local fuzzDuration = os.clock() - fuzzStart
	check("3000-case ricochet fuzz: no errors, bounded bounces/segments, finite coords", fuzzErrors == 0 and badBounces == 0 and tooManySegments == 0 and nonFiniteSegments == 0, {
		fuzzErrors = fuzzErrors,
		badBounces = badBounces,
		tooManySegments = tooManySegments,
		nonFiniteSegments = nonFiniteSegments,
		durationSec = fuzzDuration,
	})

	local nan = 0 / 0
	local hostileInputs = {
		{ Vector3.zero, Vector3.zero, 3, { range = 100 } },
		{ Vector3.new(0, 10, 0), Vector3.new(1e-20, 0, 1e-20), 3, { range = 100 } },
		{ Vector3.new(nan, 0, 0), Vector3.new(0, 0, -1), 3, { range = 100 } },
		{ Vector3.new(math.huge, 0, 0), Vector3.new(0, 0, -1), 3, { range = 100 } },
		{ Vector3.new(0, 10, 0), Vector3.new(nan, 1, 0), 3, { range = 100 } },
		{ Vector3.new(0, 10, 0), Vector3.new(math.huge, 1, 0), 3, { range = 100 } },
		{ Vector3.new(0, 10, 0), Vector3.new(0, 0, -1), nan, { range = nan } },
		{ Vector3.new(0, 10, 0), Vector3.new(0, 0, -1), math.huge, { range = math.huge } },
		{ Vector3.new(0, 10, 0), Vector3.new(0, 0, -1), -5, { range = -10 } },
	}
	local hostileOk = true
	for _, args in hostileInputs do
		local okH, tr = pcall(RicochetCalculator.computeBounce, args[1], args[2], args[3], args[4])
		if not okH or type(tr) ~= "table" or type(tr.segments) ~= "table" then
			hostileOk = false
		else
			for _, seg in tr.segments do
				local s, f = seg.start, seg.finish
				if s.X ~= s.X or s.Y ~= s.Y or s.Z ~= s.Z or f.X ~= f.X or f.Y ~= f.Y or f.Z ~= f.Z
					or s.Magnitude == math.huge or f.Magnitude == math.huge then
					hostileOk = false
				end
			end
		end
	end
	local refZero = RicochetCalculator.reflect(Vector3.zero, Vector3.yAxis)
	local refTiny = RicochetCalculator.reflect(Vector3.new(1e-20, 0, 0), Vector3.yAxis)
	local refNan = RicochetCalculator.reflect(Vector3.new(nan, 1, 0), Vector3.new(0, 1, nan))
	local refNormal = RicochetCalculator.reflect(Vector3.new(1, -1, 0), Vector3.yAxis)
	check("ricochet hostile edge cases (zero/tiny/NaN/Inf/negative) never emit non-finite vectors",
		hostileOk and refZero == nil and refTiny == nil and refNan == nil and refNormal ~= nil, {
			hostileOk = hostileOk,
			refNormal = tostring(refNormal),
		})

	-- Final global runtime error check ---------------------------------------
	task.wait(0.2)
	logConn:Disconnect()
	check("zero unhandled server Script runtime errors during entire suite", #unexpectedErrors == 0, unexpectedErrors)

	MatchService.setScoreLimit(MatchConfig.SCORE_LIMIT)
	return { passed = passed, failed = failed, results = results }
end

local ok, report = xpcall(runSuite, function(err)
	return tostring(err) .. "\n" .. debug.traceback()
end)

if ok then
	publish(report)
else
	publish({ passed = 0, failed = 1, fatal = tostring(report), results = {} })
end
