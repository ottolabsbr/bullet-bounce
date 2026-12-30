-- Speed cubes solo test: blue floor cubes -> 10s fast boost + blue trail ->
-- cube reappears in a DIFFERENT place after the effect ends.
-- Must run as a real server Script (shares the server Luau VM and module cache
-- with ServerMain — execute_luau's Server context is an isolated command VM).
--
-- Wrapper usage (from MCP execute_luau datamodel_type = "Server" in Play):
--   create Script named "_SpeedCubeTestRunner" in ServerScriptService with this
--   Source, poll ReplicatedStorage["_SpeedCubeTestReport"] (StringValue, JSON),
--   then Destroy both the StringValue and the runner Script.
--
-- NEVER save the place while the runner or report StringValue exist.

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local REPORT_NAME = "_SpeedCubeTestReport"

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

local function findTrailInCharacter(character): Instance?
	local root = character:FindFirstChild("HumanoidRootPart")
	if root == nil then
		return nil
	end
	return root:FindFirstChild("SpeedCubeTrail")
end

local function runSuite()
	local serverFolder = ServerScriptService:WaitForChild("BulletBounce")
	local SpeedCubeService = require(serverFolder:WaitForChild("SpeedCubeService"))
	local LifecycleService = require(serverFolder:WaitForChild("LifecycleService"))
	local MatchService = require(serverFolder:WaitForChild("MatchService"))

	-- Keep Intermission -> Playing forceRespawnAll() out of timed boost checks.
	local origScoreLimit = MatchService.getScoreLimit()
	MatchService.setScoreLimit(999)
	local phaseDeadline = os.clock() + 30
	while MatchService.getPhase() ~= "Playing" and os.clock() < phaseDeadline do
		MatchService.forceExpirePhase()
		task.wait(0.5)
	end
	task.wait(1)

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

	-- 1) Constants match the requested rules.
	check("effect duration is 10 seconds", SpeedCubeService.BOOST_DURATION == 10, {
		duration = SpeedCubeService.BOOST_DURATION,
	})
	check("boost is very fast (4.5x base speed)", SpeedCubeService.BOOST_WALKSPEED >= 3 * SpeedCubeService.BASE_WALKSPEED, {
		boost = SpeedCubeService.BOOST_WALKSPEED,
		base = SpeedCubeService.BASE_WALKSPEED,
	})
	check("multiple cubes configured", SpeedCubeService.CUBE_COUNT >= 3, { count = SpeedCubeService.CUBE_COUNT })

	-- 2) Structure, inertness (ballistics untouched) and blue visuals.
	local folder = workspace:FindFirstChild(SpeedCubeService.FOLDER_NAME)
	check("SpeedCubes folder exists in workspace", folder ~= nil and folder:IsA("Folder"))

	local partsOk = true
	local blueOk = true
	local floorOk = true
	local allActive = true
	local seenPositions = {}
	local positions = SpeedCubeService._getCubePositions()

	for i = 1, SpeedCubeService.CUBE_COUNT do
		local cubePart = SpeedCubeService._getCubePart(i)
		if cubePart == nil then
			partsOk = false
		else
			if not cubePart.Anchored or cubePart.CanCollide or cubePart.CanQuery or cubePart.CanTouch then
				partsOk = false
			end
			local c = cubePart.Color
			if cubePart.Material ~= Enum.Material.Neon or c.B < 0.8 or c.B <= c.R then
				blueOk = false
			end
			if cubePart.Transparency ~= 0 then
				allActive = false
			end
		end
		local pos = positions[i]
		if pos == nil or math.abs(pos.Y - SpeedCubeService.CUBE_Y) > 0.01 then
			floorOk = false
		else
			local key = string.format("%.1f,%.1f", pos.X, pos.Z)
			if seenPositions[key] then
				floorOk = false
			end
			seenPositions[key] = true
		end
	end

	check("cubes anchored and inert to physics/bullets", partsOk)
	check("cubes are glowing blue neon", blueOk)
	check("cubes sit on the floor at distinct spots", floorOk, { positions = #positions })
	check("all cubes start active and visible", allActive and SpeedCubeService._getActiveCubeCount() == SpeedCubeService.CUBE_COUNT, {
		activeCount = SpeedCubeService._getActiveCubeCount(),
	})

	-- 3) Real pickup by walking/moving into the cube (overlap detection).
	local player = Players:GetPlayers()[1]
	if player == nil then
		check("test player exists", false)
		return { passed = passed, failed = failed, results = results }
	end

	-- Ensure a living character exists.
	if player.Character == nil then
		LifecycleService.respawnNow(player)
	end
	local waitedSpawn = 0
	while player.Character == nil and waitedSpawn < 8 do
		task.wait(0.2)
		waitedSpawn += 0.2
	end
	if player.Character == nil then
		player:LoadCharacterAsync()
	end
	local character = player.Character :: Model
	local humanoid = character:WaitForChild("Humanoid", 5) :: Humanoid?
	local root = character:WaitForChild("HumanoidRootPart", 5) :: BasePart?

	if humanoid == nil or root == nil or humanoid.Health <= 0 then
		check("living character ready for pickup test", false)
		return { passed = passed, failed = failed, results = results }
	end
	humanoid.WalkSpeed = SpeedCubeService.BASE_WALKSPEED
	local baseSpeedBefore = humanoid.WalkSpeed

	-- Move onto the first active cube's position.
	local targetCubeIndex = 1
	local cubeBefore = SpeedCubeService._getCubePart(targetCubeIndex) :: Part
	local oldPos = cubeBefore.Position

	-- Overlap box pickup runs every 0.2s; put the character right on it.
	root.CFrame = CFrame.new(oldPos + Vector3.new(0, 1.5, 0))
	task.wait(0.6)

	check("cube consumed on player pickup (hidden/inactive)", cubeBefore.Transparency == 1, {
		transparency = cubeBefore.Transparency,
	})
	check("player gets very fast on pickup", humanoid.WalkSpeed == SpeedCubeService.BOOST_WALKSPEED, {
		speed = humanoid.WalkSpeed,
	})
	check("blue trail attached to player", findTrailInCharacter(character) ~= nil)

	-- 4) Already-boosted player cannot consume a second cube.
	local secondCubeIndex = 2
	local cube2 = SpeedCubeService._getCubePart(secondCubeIndex) :: Part
	local pos2 = cube2.Position
	root.CFrame = CFrame.new(pos2 + Vector3.new(0, 1.5, 0))
	task.wait(0.5)
	check("second cube not consumed while boost active", cube2.Transparency == 0, {
		transparency = cube2.Transparency,
	})

	-- 5) Death ends boost early and brings cube back at a different place.
	humanoid.Health = 0
	task.wait(0.4)
	local newPosAfterDeath = cubeBefore.Position
	check("death clears speed boost", SpeedCubeService.isBoosted(player) == false)
	check("cube reappears after boost ends (death)", cubeBefore.Transparency == 0 and SpeedCubeService._getActiveCubeCount() == SpeedCubeService.CUBE_COUNT, {
		transparency = cubeBefore.Transparency,
		activeCount = SpeedCubeService._getActiveCubeCount(),
	})
	check("cube respawns in a DIFFERENT place (death)", (newPosAfterDeath - oldPos).Magnitude > 1, {
		oldPos = { oldPos.X, oldPos.Y, oldPos.Z },
		newPos = { newPosAfterDeath.X, newPosAfterDeath.Y, newPosAfterDeath.Z },
	})
	check("trail removed after boost ends (death)", findTrailInCharacter(character) == nil)

	-- 6) Timer expiry: effect ends -> speed restored + trail removed + cube moves.
	-- Wait for automatic respawn after death (LifecycleService respawn delay).
	local newCharacter: Model? = nil
	local waitedRespawn = 0
	while waitedRespawn < 8 do
		local c = player.Character
		if c ~= nil and c ~= character and c.Parent ~= nil then
			local h = c:FindFirstChildOfClass("Humanoid")
			if h ~= nil and h.Health > 0 then
				newCharacter = c
				break
			end
		end
		task.wait(0.2)
		waitedRespawn += 0.2
	end

	if newCharacter == nil then
		-- Fallback in case respawn service timing differs in test env.
		LifecycleService.respawnNow(player)
		task.wait(1.5)
		local c = player.Character
		if c ~= nil and c.Parent ~= nil then
			newCharacter = c
		end
	end

	local liveHum = newCharacter and newCharacter:FindFirstChildOfClass("Humanoid") or nil
	if newCharacter ~= nil and liveHum ~= nil and liveHum.Health > 0 then
		local idxBefore = nil
		-- Find an active cube part to test timed grant.
		local cube3 = SpeedCubeService._getCubePart(3) :: Part
		local pos3 = cube3.Position
		idxBefore = 3
		local granted = SpeedCubeService._grantBoostForTest(player, idxBefore, 1.0)
		check("test boost granted with custom duration", granted == true)
		check("boost active after grant", SpeedCubeService.isBoosted(player) == true)
		check("trail present during timed boost", findTrailInCharacter(newCharacter) ~= nil)

		task.wait(1.6)
		check("boost expires after duration", SpeedCubeService.isBoosted(player) == false)
		check("walk speed restored after boost expires", liveHum.WalkSpeed == SpeedCubeService.BASE_WALKSPEED, {
			speed = liveHum.WalkSpeed,
		})
		check("trail removed after boost expires", findTrailInCharacter(newCharacter) == nil)
		check("cube reappeared active after timer expiry", cube3.Transparency == 0)
		check("cube respawns in a DIFFERENT place (timer)", (cube3.Position - pos3).Magnitude > 1, {
			oldPos = { pos3.X, pos3.Y, pos3.Z },
			newPos = { cube3.Position.X, cube3.Position.Y, cube3.Position.Z },
		})
		check("all cubes back active at end of test", SpeedCubeService._getActiveCubeCount() == SpeedCubeService.CUBE_COUNT, {
			activeCount = SpeedCubeService._getActiveCubeCount(),
		})
	else
		check("character respawned for timer expiry test", false)
	end

	-- 7) Full real-duration check: pickup uses BOOST_DURATION (10s) by default.
	-- Measure actual active time on a living character (re-reading player.Character
	-- so external round-reset respawns cannot produce false negatives).
	local liveChar = player.Character
	local liveH = liveChar and liveChar:FindFirstChildOfClass("Humanoid")
	if liveChar and liveH and liveH.Health > 0 then
		liveH.WalkSpeed = SpeedCubeService.BASE_WALKSPEED
		-- Put character on an active cube to trigger real overlap pickup.
		local realCubeIndex = nil
		local activeCubes = SpeedCubeService._getActiveCubeCount()
		if activeCubes == SpeedCubeService.CUBE_COUNT then
			realCubeIndex = 4
		end
		if realCubeIndex ~= nil then
			local realCube = SpeedCubeService._getCubePart(realCubeIndex) :: Part
			local realOldPos = realCube.Position
			local t0 = os.clock()
			liveChar:PivotTo(CFrame.new(realOldPos + Vector3.new(0, 1.5, 0)))
			-- Wait until boost becomes active
			local guard = 0
			while not SpeedCubeService.isBoosted(player) and guard < 3 do
				task.wait(0.1)
				guard += 0.1
				local c = player.Character
				if c and c ~= liveChar and c:FindFirstChildOfClass("Humanoid") then
					liveChar = c
					liveChar:PivotTo(CFrame.new(realOldPos + Vector3.new(0, 1.5, 0)))
				end
			end
			check("real 10s pickup activates boost", SpeedCubeService.isBoosted(player))

			local lastActive = os.clock()
			while SpeedCubeService.isBoosted(player) and (os.clock() - t0) < 15 do
				lastActive = os.clock()
				task.wait(0.1)
			end
			local elapsed = lastActive - t0
			-- Account for pickup poll interval (0.2s) by also checking it is still active at 8.5s.
			check("real effect lasts about 10 seconds", elapsed >= 8.5 and elapsed <= 11.5, {
				measuredSeconds = elapsed,
			})
			check("cube reappears elsewhere after real 10s effect", realCube.Transparency == 0 and (realCube.Position - realOldPos).Magnitude > 1, {
				transparent = realCube.Transparency,
				moved = (realCube.Position - realOldPos).Magnitude,
			})
		else
			check("cubes all active before real 10s test", false, { activeCubes = activeCubes })
		end
	else
		check("living character ready for real 10s test", false)
	end

	MatchService.setScoreLimit(origScoreLimit)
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
