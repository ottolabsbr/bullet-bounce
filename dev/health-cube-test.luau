-- Health cubes solo test: red floor cubes -> heal 25% of MaxHealth (capped) ->
-- full-health players do NOT consume -> cube reappears at a DIFFERENT spot
-- after RESPAWN_DELAY -> the anti-regen clamp still blocks unauthorized heals.
-- Must run as a real server Script (shares the server Luau VM and module cache
-- with ServerMain — execute_luau's Server context is an isolated command VM).
--
-- Wrapper usage (from MCP execute_luau datamodel_type = "Server" in Play):
--   create Script named "_HealthCubeTestRunner" in ServerScriptService with this
--   Source, poll ReplicatedStorage["_HealthCubeTestReport"] (StringValue, JSON),
--   then Destroy both the StringValue and the runner Script.
--
-- NEVER save the place while the runner or report StringValue exist.
--
-- Health-setup note: LifecycleService clamps UNAUTHORIZED upward Health changes
-- (no-regen rule), so this suite only ever SETS health downward by hand
-- (damage). Every "healed" state is reached through the cubes, which call
-- LifecycleService.authorizeHeal. A short settle() after each health change lets
-- the clamp commit lastHealth / HealCeiling before the next step.

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local REPORT_NAME = "_HealthCubeTestReport"
-- Middle lane; >= ~12 studs from every cube spot, so the player never picks up
-- (or steals) a cube while the suite waits for respawns.
local HOME_POS = Vector3.new(0, 4, 20)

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

local function sanitize(value, depth)
	depth = depth or 0
	local t = typeof(value)
	if t == "string" or t == "boolean" then
		return value
	elseif t == "number" then
		if value ~= value or value == math.huge or value == -math.huge then
			return tostring(value)
		end
		return math.floor(value * 1000 + 0.5) / 1000
	elseif t == "table" and depth < 6 then
		local out = {}
		for k, v in value do
			if type(k) == "string" or type(k) == "number" then
				out[k] = sanitize(v, depth + 1)
			end
		end
		return out
	end
	return tostring(value)
end

local function findHealFeedback(character)
	local flash = character:FindFirstChild("HealthCubeFlash")
	local root = character:FindFirstChild("HumanoidRootPart")
	local sparks = root and root:FindFirstChild("HealthCubeSparks") or nil
	return flash ~= nil or sparks ~= nil
end

local function runSuite()
	local serverFolder = ServerScriptService:WaitForChild("BulletBounce")
	local HealthCubeService = require(serverFolder:WaitForChild("HealthCubeService"))
	local SpeedCubeService = require(serverFolder:WaitForChild("SpeedCubeService"))
	local LifecycleService = require(serverFolder:WaitForChild("LifecycleService"))
	local MatchService = require(serverFolder:WaitForChild("MatchService"))

	-- Keep Intermission -> Playing forceRespawnAll() out of timed health checks.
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

	-- Let deferred HealthChanged / clamp state settle before the next write.
	local function settle(seconds)
		task.wait(seconds or 0.3)
	end

	-- 1) Constants match the requested rules.
	check("heals 25% of MaxHealth", HealthCubeService.HEAL_FRACTION == 0.25, {
		fraction = HealthCubeService.HEAL_FRACTION,
	})
	check("multiple cubes configured", HealthCubeService.CUBE_COUNT >= 3, { count = HealthCubeService.CUBE_COUNT })
	check("red cubes are smaller than blue speed cubes",
		HealthCubeService.CUBE_SIZE.Magnitude < SpeedCubeService.CUBE_SIZE.Magnitude, {
			red = HealthCubeService.CUBE_SIZE.Magnitude,
			blue = SpeedCubeService.CUBE_SIZE.Magnitude,
		})
	check("collected cubes reappear after a delay", HealthCubeService.RESPAWN_DELAY > 0, {
		delay = HealthCubeService.RESPAWN_DELAY,
	})

	-- 2) Structure, inertness (ballistics untouched) and red visuals.
	local folder = workspace:FindFirstChild(HealthCubeService.FOLDER_NAME)
	check("HealthCubes folder exists in workspace", folder ~= nil and folder:IsA("Folder"))

	local partsOk = true
	local redOk = true
	local floorOk = true
	local allActive = true
	local seenPositions = {}
	local positions = HealthCubeService._getCubePositions()

	for i = 1, HealthCubeService.CUBE_COUNT do
		local cubePart = HealthCubeService._getCubePart(i)
		if cubePart == nil then
			partsOk = false
		else
			if not cubePart.Anchored or cubePart.CanCollide or cubePart.CanQuery or cubePart.CanTouch then
				partsOk = false
			end
			local c = cubePart.Color
			if cubePart.Material ~= Enum.Material.Neon or c.R < 0.8 or c.R <= c.G or c.R <= c.B then
				redOk = false
			end
			if cubePart.Transparency ~= 0 then
				allActive = false
			end
		end
		local pos = positions[i]
		if pos == nil or math.abs(pos.Y - HealthCubeService.CUBE_Y) > 0.01 then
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
	check("cubes are glowing red neon", redOk)
	check("cubes sit on the floor at distinct spots", floorOk, { positions = #positions })
	check("all cubes start active and visible", allActive and HealthCubeService._getActiveCubeCount() == HealthCubeService.CUBE_COUNT, {
		activeCount = HealthCubeService._getActiveCubeCount(),
	})

	-- 2b) Red cubes never stack on a blue speed cube (shared safe-spot rule).
	local stackedOnBlue = false
	local speedPositions = SpeedCubeService._getCubePositions()
	for _, redPos in positions do
		for _, bluePos in speedPositions do
			if (redPos - bluePos).Magnitude < 2.5 then
				stackedOnBlue = true
			end
		end
	end
	check("red cubes do not stack on blue speed cubes", not stackedOnBlue)

	-- 3) Player + living character.
	local player = Players:GetPlayers()[1]
	if player == nil then
		check("test player exists", false)
		return { passed = passed, failed = failed, results = results }
	end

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
		waitedSpawn = 0
		while player.Character == nil and waitedSpawn < 8 do
			task.wait(0.2)
			waitedSpawn += 0.2
		end
	end
	if player.Character == nil then
		check("character spawned for health cube test", false)
		return { passed = passed, failed = failed, results = results }
	end

	local character = player.Character :: Model
	local humanoid = character:WaitForChild("Humanoid", 5) :: Humanoid?
	local root = character:WaitForChild("HumanoidRootPart", 5) :: BasePart?

	if humanoid == nil or root == nil or humanoid.Health <= 0 then
		check("living character ready for pickup test", false)
		return { passed = passed, failed = failed, results = results }
	end

	local maxHealth = humanoid.MaxHealth

	-- 4) Helper contract: heal, no-consume at full health, inactive cube.
	-- Cube 1: 50 -> 75. Cube 2: 75 -> 100. Cube 3: refused at full health.
	local cube1 = HealthCubeService._getCubePart(1) :: Part
	local cube1PosAtConsume = cube1.Position

	humanoid.Health = 50 -- damage (downward): allowed
	settle()
	local taken1 = HealthCubeService._collectForTest(player, 1)
	check("helper heals a hurt player 50 -> 75",
		taken1 == true and math.abs(humanoid.Health - 75) < 0.01, {
			health = humanoid.Health,
		})
	check("helper hides the consumed cube", cube1.Transparency == 1, {
		transparency = cube1.Transparency,
	})
	settle()
	check("helper rejects an inactive cube", HealthCubeService._collectForTest(player, 1) == false)

	local taken2 = HealthCubeService._collectForTest(player, 2)
	check("second heal reaches full health (75 -> 100)",
		taken2 == true and math.abs(humanoid.Health - maxHealth) < 0.01, {
			health = humanoid.Health,
		})
	settle()

	local cube3 = HealthCubeService._getCubePart(3) :: Part
	local taken3 = HealthCubeService._collectForTest(player, 3)
	check("full-health player does not consume via helper", taken3 == false and cube3.Transparency == 0, {
		taken = taken3,
		transparency = cube3.Transparency,
	})
	settle()

	-- 5) Cap at MaxHealth: damage to 90, then cube 3 heals 90 -> 100 (not 115).
	humanoid.Health = 90 -- damage (100 -> 90): allowed
	settle()
	local takenCap = HealthCubeService._collectForTest(player, 3)
	check("heal capped at MaxHealth (90 -> 100)",
		takenCap == true and math.abs(humanoid.Health - maxHealth) < 0.01, {
			health = humanoid.Health,
		})
	settle()

	-- 6) Real overlap pickup: damage to 40, stand on cube 4 -> heals 40 -> 65.
	humanoid.Health = 40 -- damage (100 -> 40): allowed
	settle()
	local cube4 = HealthCubeService._getCubePart(4) :: Part
	local cube4Pos = cube4.Position
	root.CFrame = CFrame.new(cube4Pos + Vector3.new(0, 1.5, 0))

	local consumed = false
	local guard = 0
	while not consumed and guard < 3 do
		if cube4.Transparency == 1 then
			consumed = true
		else
			task.wait(0.1)
			guard += 0.1
			-- An external respawn (round reset) would move the character; keep it on the cube.
			local c = player.Character
			if c ~= nil and c ~= character and c:FindFirstChildOfClass("Humanoid") then
				character = c
				humanoid = c:FindFirstChildOfClass("Humanoid") :: Humanoid?
				root = character:FindFirstChild("HumanoidRootPart") :: BasePart?
				if humanoid ~= nil then
					humanoid.Health = 40
				end
				if root ~= nil then
					root.CFrame = CFrame.new(cube4Pos + Vector3.new(0, 1.5, 0))
				end
			end
		end
	end

	check("cube consumed on real overlap pickup", cube4.Transparency == 1, {
		transparency = cube4.Transparency,
	})
	check("real overlap heals exactly 25% (40 -> 65)",
		humanoid ~= nil and math.abs(humanoid.Health - 65) < 0.01, {
			health = humanoid and humanoid.Health,
		})
	check("heal feedback flash appears on pickup", findHealFeedback(character))
	settle()

	-- 7) Anti-regen defense is still intact: an UNAUTHORIZED increase is clamped.
	humanoid.Health = 50 -- damage (65 -> 50): allowed, clears any heal ceiling
	settle()
	humanoid.Health = maxHealth -- unauthorized increase (50 -> 100): must be clamped back
	settle(0.5)
	check("unauthorized health increase is clamped (no regen)",
		math.abs(humanoid.Health - 50) < 0.01, {
			health = humanoid.Health,
		})

	-- 8) Move clear of the cubes, then wait for cube 1 to reappear elsewhere.
	local liveChar = player.Character
	local liveRoot = liveChar and liveChar:FindFirstChild("HumanoidRootPart")
	if liveRoot ~= nil then
		liveRoot.CFrame = CFrame.new(HOME_POS)
	end
	local respawnGuard = 0
	while cube1.Transparency ~= 0 and respawnGuard < HealthCubeService.RESPAWN_DELAY + 6 do
		task.wait(0.2)
		respawnGuard += 0.2
	end
	check("consumed cube reappears after RESPAWN_DELAY", cube1.Transparency == 0, {
		transparency = cube1.Transparency,
		waited = respawnGuard,
	})
	check("reappeared cube is at a DIFFERENT spot", (cube1.Position - cube1PosAtConsume).Magnitude > 1, {
		oldPos = { cube1PosAtConsume.X, cube1PosAtConsume.Y, cube1PosAtConsume.Z },
		newPos = { cube1.Position.X, cube1.Position.Y, cube1.Position.Z },
	})

	-- 9) Every cube eventually returns (1/2/3/4 were all consumed mid-test).
	local allGuard = 0
	while HealthCubeService._getActiveCubeCount() < HealthCubeService.CUBE_COUNT
		and allGuard < HealthCubeService.RESPAWN_DELAY + 16 do
		task.wait(0.2)
		allGuard += 0.2
	end
	check("all cubes active again at end of test", HealthCubeService._getActiveCubeCount() == HealthCubeService.CUBE_COUNT, {
		activeCount = HealthCubeService._getActiveCubeCount(),
	})

	MatchService.setScoreLimit(origScoreLimit)
	return { passed = passed, failed = failed, results = results }
end

local ok, report = xpcall(runSuite, function(err)
	return tostring(err) .. "\n" .. debug.traceback()
end)

if ok then
	publish(sanitize(report))
else
	publish({ passed = 0, failed = 1, fatal = tostring(report), results = {} })
end