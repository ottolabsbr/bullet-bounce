-- Sprint 4 solo lifecycle / AntiCheat / Match loop test.
-- Must run as a real server Script (shares the server Luau VM and module cache
-- with ServerMain — execute_luau's Server context is an isolated command VM).
--
-- Wrapper usage (from MCP execute_luau datamodel_type = "Server" in Play):
--   create Script named "_Sprint4TestRunner" in ServerScriptService with this
--   Source, poll ReplicatedStorage["_Sprint4TestReport"] (StringValue, JSON),
--   then Destroy both the StringValue and the runner Script.

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local REPORT_NAME = "_Sprint4TestReport"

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
	local serverFolder = game:GetService("ServerScriptService"):WaitForChild("BulletBounce")

	local MatchConfig = require(bb.Modules:WaitForChild("MatchConfig"))
	local WeaponConfig = require(bb.Modules:WaitForChild("WeaponConfig"))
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
			return nil, nil, nil
		end
		local hum = char:FindFirstChildOfClass("Humanoid")
		local root = char:FindFirstChild("HumanoidRootPart")
		if hum and hum.Health > 0 and root and root:IsA("BasePart") then
			return char, hum, root
		end
		return nil, nil, nil
	end

	-- Waits for a living character different from `previousChar` (pass nil to
	-- accept any living character). Always verifies the old character is gone
	-- before returning so we never measure a character mid-replacement.
	local function waitForAliveCharacter(p, previousChar, timeoutSec)
		local deadline = os.clock() + timeoutSec
		while os.clock() < deadline do
			local char, hum, root = findAlive(p, previousChar)
			if char ~= nil then
				return char, hum, root
			end
			task.wait(0.05)
		end
		return findAlive(p, previousChar)
	end

	local function currentShotOrigin(p)
		local char = p.Character
		local root = char and char:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") then
			return root.Position + Vector3.new(0, 1.5, 0)
		end
		return nil
	end

	local function waitForPhase(targetPhase, timeoutSec)
		local deadline = os.clock() + timeoutSec
		while os.clock() < deadline do
			if MatchService.getPhase() == targetPhase and bb:GetAttribute("Phase") == targetPhase then
				return true
			end
			task.wait(0.05)
		end
		return MatchService.getPhase() == targetPhase and bb:GetAttribute("Phase") == targetPhase
	end

	check("_G.BulletBounce shared with ServerMain", _G.BulletBounce ~= nil and _G.BulletBounce.MatchService == MatchService)
	check("module state matches replicated Phase", MatchService.getPhase() == bb:GetAttribute("Phase"), {
		modulePhase = MatchService.getPhase(),
		attributePhase = bb:GetAttribute("Phase"),
	})
	check("CharacterAutoLoads disabled", Players.CharacterAutoLoads == false, Players.CharacterAutoLoads)
	check("MaxPlayers == 12", Players.MaxPlayers == 12, Players.MaxPlayers)

	-- 0) Pure safe-spawn selection -----------------------------------------
	local padA = Instance.new("SpawnLocation")
	padA.Position = Vector3.new(0, 0, 0)
	local padB = Instance.new("SpawnLocation")
	padB.Position = Vector3.new(100, 0, 0)
	local padC = Instance.new("SpawnLocation")
	padC.Position = Vector3.new(200, 0, 0)
	local spawns = { padA, padB, padC }

	-- padB and padC both exceed safeRadius*3 (66) so they tie by design;
	-- deterministic randomIndex picks index 1 (padB) then index 2 (padC).
	local chosenFar = MatchConfig.chooseSpawn(spawns, { Vector3.new(5, 0, 0) }, 22, 100, nil, 2, function() return 1 end)
	check("chooseSpawn avoids unsafe pad next to enemy (picks safe tie)", chosenFar == padB, chosenFar and chosenFar.Position)

	local chosenTie2 = MatchConfig.chooseSpawn(spawns, { Vector3.new(5, 0, 0) }, 22, 100, nil, 2, function() return 2 end)
	check("chooseSpawn tie-break randomIndex selects among safe ties", chosenTie2 == padC, chosenTie2 and chosenTie2.Position)

	local recentClaims = { [padC] = 99 }
	local chosenNotClaimed = MatchConfig.chooseSpawn(spawns, { Vector3.new(195, 0, 0), Vector3.new(5, 0, 0) }, 22, 100, recentClaims, 2, function() return 1 end)
	check("chooseSpawn avoids recently claimed pad", chosenNotClaimed == padB, chosenNotClaimed and chosenNotClaimed.Position)

	check("chooseSpawn returns nil for empty list", MatchConfig.chooseSpawn({}, {}, 22, 100) == nil)
	padA:Destroy()
	padB:Destroy()
	padC:Destroy()

	local player = Players:GetPlayers()[1]
	check("local player exists", player ~= nil, player and player.Name)
	if player == nil then
		return { passed = passed, failed = failed, results = results }
	end

	-- Ensure a scored round is active for score-related assertions.
	-- Capture character BEFORE forceExpirePhase because forceRespawnAll runs
	-- after setPhase writes the Phase attribute (otherwise prev could already
	-- be the fresh round-start character and never change again).
	local char
	if MatchService.getPhase() ~= "Playing" then
		local prevBeforeTransition = player.Character
		MatchService.forceExpirePhase()
		waitForPhase("Playing", 20)
		char = waitForAliveCharacter(player, prevBeforeTransition, 10)
	else
		char = waitForAliveCharacter(player, nil, 8)
	end
	check("round is Playing before combat tests", MatchService.getPhase() == "Playing", MatchService.getPhase())
	check("alive character available", char ~= nil)
	local shotPos = currentShotOrigin(player)
	check("shot origin computed from live character", shotPos ~= nil, shotPos)
	local dir = Vector3.new(0, 0, -1)

	-- 1) Per-weapon cadence and independent magazines ----------------------
	AntiCheat.resetMagazines(player)
	shotPos = currentShotOrigin(player)
	local ok1, r1 = ProjectileService.processShot(player, "Corner", shotPos, dir)
	local okSwitch, rSwitch = ProjectileService.processShot(player, "BankShot", shotPos, dir)
	local okRepeat, rRepeat = ProjectileService.processShot(player, "BankShot", shotPos, dir)
	local okBack, rBack = ProjectileService.processShot(player, "Corner", shotPos, dir)

	check("first Corner shot accepted", ok1 == true, r1 and r1.weaponId)
	check("BankShot immediately after Corner accepted (per-weapon timer)", okSwitch == true, rSwitch and rSwitch.weaponId)
	check("second BankShot immediately rejected for cadence", okRepeat == false and rRepeat == "cadence", rRepeat)
	check("Corner still on its own cadence after BankShot", okBack == false and rBack == "cadence", rBack)
	check(
		"rejected shots do not consume ammo",
		AntiCheat.getAmmo(player, "Corner") == WeaponConfig.Corner.magazineSize - 1
			and AntiCheat.getAmmo(player, "BankShot") == WeaponConfig.BankShot.magazineSize - 1,
		{ corner = AntiCheat.getAmmo(player, "Corner"), bank = AntiCheat.getAmmo(player, "BankShot") }
	)

	-- 2) Exploit geometry / type rejection ---------------------------------
	local nan = 0 / 0
	local _, fWeapon = ProjectileService.processShot(player, "Railgun", shotPos, dir)
	local _, fType = ProjectileService.processShot(player, 123, shotPos, dir)
	local _, fNaNPos = ProjectileService.processShot(player, "Corner", Vector3.new(nan, 0, 0), dir)
	local _, fInfPos = ProjectileService.processShot(player, "Corner", Vector3.new(math.huge, 0, 0), dir)
	local _, fNanDir = ProjectileService.processShot(player, "Corner", shotPos, Vector3.new(0, nan, 1))
	local _, fInfDir = ProjectileService.processShot(player, "Corner", shotPos, Vector3.new(math.huge, 0, 0))
	local _, fZeroDir = ProjectileService.processShot(player, "Corner", shotPos, Vector3.zero)
	local _, fUnnorm = ProjectileService.processShot(player, "Corner", shotPos, Vector3.new(4, 0, 0))
	local _, fFar = ProjectileService.processShot(player, "Corner", shotPos + Vector3.new(60, 0, 0), dir)
	local _, fNilWeapon = ProjectileService.processShot(player, nil, shotPos, dir)
	local _, fTableOrigin = ProjectileService.processShot(player, "Corner", { x = 0 }, dir)

	check("invalid weapon string rejected", fWeapon == "invalid-weapon", fWeapon)
	check("non-string weapon rejected", fType == "invalid-weapon", fType)
	check("nil weapon rejected", fNilWeapon == "invalid-weapon", fNilWeapon)
	check("NaN origin rejected", fNaNPos == "invalid-origin", fNaNPos)
	check("Inf origin rejected", fInfPos == "invalid-origin", fInfPos)
	check("table origin rejected", fTableOrigin == "invalid-origin", fTableOrigin)
	check("NaN direction rejected", fNanDir == "invalid-origin", fNanDir)
	check("Inf direction rejected", fInfDir == "invalid-origin", fInfDir)
	check("zero direction rejected", fZeroDir == "invalid-direction", fZeroDir)
	check("unnormalized direction rejected", fUnnorm == "invalid-direction", fUnnorm)
	check("origin far from player rejected", fFar == "origin-far-from-player", fFar)

	-- 3) No health regen + server upward clamp -----------------------------
	local _, hum = waitForAliveCharacter(player, nil, 5)
	shotPos = currentShotOrigin(player)
	hum:TakeDamage(30)
	local hpAfterHit = hum.Health
	task.wait(2.5)
	check("no passive health regen over 2.5s", hum.Health == hpAfterHit, { afterHit = hpAfterHit, after2_5s = hum.Health })
	hum.Health = math.min(hum.MaxHealth, hpAfterHit + 25)
	task.wait(0.15)
	check("upward health change clamped back by server", hum.Health == hpAfterHit, { hp = hum.Health, expected = hpAfterHit })

	-- 4) Dry magazine auto-reload does not clobber respawn magazines --------
	AntiCheat.resetMagazines(player)
	for _ = 1, WeaponConfig.Corner.magazineSize - 1 do
		AntiCheat.consumeShot(player, "Corner")
	end
	task.wait(WeaponConfig.Corner.fireRate + 0.1)
	local oldChar = player.Character
	shotPos = currentShotOrigin(player)
	local dryOk = ProjectileService.processShot(player, "Corner", shotPos, dir)
	local ammoRightAfterDry = AntiCheat.getAmmo(player, "Corner")
	check("last round of dry mag fired and counter hit 0", dryOk == true and ammoRightAfterDry == 0, { dryOk = dryOk, ammo = ammoRightAfterDry })

	LifecycleService.respawnNow(player)
	local newCharAfterDry, newHumAfterDry = waitForAliveCharacter(player, oldChar, 6)
	check("respawnNow produced a new character (not stale one)", newCharAfterDry ~= nil and newCharAfterDry ~= oldChar)
	task.wait(3.5) -- past AUTO_RELOAD_TIME (1.5s) AND RESPAWN_DELAY (3s)
	local ammoAfterTimer = AntiCheat.getAmmo(player, "Corner")
	check("ammo stays at full magazine after respawn + reload timer", ammoAfterTimer == WeaponConfig.Corner.magazineSize, ammoAfterTimer)
	check("no phantom respawn 3.5s after manual respawn", player.Character == newCharAfterDry and newHumAfterDry ~= nil and newHumAfterDry.Health == 100, {
		sameChar = player.Character == newCharAfterDry,
		hp = newHumAfterDry and newHumAfterDry.Health,
	})

	-- 5) Death -> no shooting while dead -> respawn full HP/mags, suicide ---
	local kBefore, dBefore = getStats(player)
	local deathChar = player.Character
	local deathHum = deathChar and deathChar:FindFirstChildOfClass("Humanoid")
	if deathHum then
		deathHum:TakeDamage(500)
	end

	-- Poll until the death is actually processed (Deferred signals).
	local deathDeadline = os.clock() + 3
	while os.clock() < deathDeadline do
		local _, dNow = getStats(player)
		if dNow == dBefore + 1 or (deathHum and deathHum.Health <= 0 and player.Character ~= deathChar) then
			break
		end
		task.wait(0.05)
	end

	local okDead, fDead = ProjectileService.processShot(player, "Mirror", currentShotOrigin(player) or Vector3.zero, dir)
	check("dead player shot rejected with 'dead'", okDead == false and fDead == "dead", fDead)

	local kAfter, dAfter = getStats(player)
	check("suicide in Playing increments Deaths only", kAfter == kBefore and dAfter == dBefore + 1, {
		kBefore = kBefore, kAfter = kAfter, dBefore = dBefore, dAfter = dAfter,
	})

	local spawnedChar, spawnedHum = waitForAliveCharacter(player, deathChar, 8)
	check("respawned automatically as a new character within RESPAWN_DELAY + margin", spawnedChar ~= nil and spawnedChar ~= deathChar)
	if spawnedChar and spawnedHum then
		local ff = spawnedChar:FindFirstChildOfClass("ForceField")
		local magsOk = true
		local magSnapshot = {}
		for wid, cfg in WeaponConfig do
			local a = AntiCheat.getAmmo(player, wid)
			magSnapshot[wid] = a
			if a ~= cfg.magazineSize then
				magsOk = false
			end
		end
		check("fresh spawn HP is 100", spawnedHum.Health == 100 and spawnedHum.MaxHealth == 100, spawnedHum.Health)
		check("fresh spawn has no ForceField", ff == nil, ff)
		check("fresh spawn refills all 4 magazines", magsOk, magSnapshot)

		-- Self-damage attribution must never grant a kill.
		MatchService.recordDamage(player, {
			instance = spawnedChar:FindFirstChild("HumanoidRootPart"),
			character = spawnedChar,
			humanoid = spawnedHum,
			position = spawnedChar:GetPivot().Position,
			distance = 0,
		}, 10, "Corner", 0)
	end

	-- 6) Timer expiry -> Results -> Intermission -> Playing ----------------
	local killsBeforeResults = select(1, getStats(player))
	MatchService.forceExpirePhase()
	local gotResults = waitForPhase("Results", 4)
	task.wait(0.3)
	check("Playing expires into Results on timer", gotResults and MatchService.getPhase() == "Results" and bb:GetAttribute("Phase") == "Results")
	check("zero-kill timer expiry yields 'Sem vencedor'", bb:GetAttribute("WinnerUserId") == 0 and bb:GetAttribute("WinnerName") == "Sem vencedor", bb:GetAttribute("WinnerName"))

	local charInResults, humInResults = waitForAliveCharacter(player, nil, 5)
	local _, dResultsBefore = getStats(player)
	if humInResults then
		humInResults:TakeDamage(500)
	end
	task.wait(0.4)
	local _, dResultsAfter = getStats(player)
	check("deaths during Results do not change scoreboard", dResultsAfter == dResultsBefore and killsBeforeResults == select(1, getStats(player)), {
		before = dResultsBefore,
		after = dResultsAfter,
		charStillSameOrRespawning = charInResults ~= nil,
	})

	local roundBefore = bb:GetAttribute("RoundNumber")
	MatchService.forceExpirePhase()
	local gotInter = waitForPhase("Intermission", 4)
	check("Results expires into Intermission with next round number", gotInter and bb:GetAttribute("RoundNumber") == roundBefore + 1, {
		round = bb:GetAttribute("RoundNumber"),
		expectedRound = roundBefore + 1,
	})

	MatchService.forceExpirePhase()
	local gotPlaying = waitForPhase("Playing", 4)
	local kReset, dReset = 0, 0
	local deadlineReset = os.clock() + 3
	repeat
		kReset, dReset = getStats(player)
		if gotPlaying and kReset == 0 and dReset == 0 then
			break
		end
		task.wait(0.1)
	until os.clock() >= deadlineReset

	check("Intermission expires into Playing and resets K/D", gotPlaying and kReset == 0 and dReset == 0, { phase = bb:GetAttribute("Phase"), k = kReset, d = dReset })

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
