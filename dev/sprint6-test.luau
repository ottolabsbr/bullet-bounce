-- Sprint 6 solo test: fireflies + rainbow grenades + per-weapon bullets.
-- Must run as a real server Script (shares the server Luau VM and module cache
-- with ServerMain — execute_luau's Server context is an isolated command VM).
--
-- Wrapper usage (from MCP execute_luau datamodel_type = "Server" in Play):
--   create Script named "_Sprint6TestRunner" in ServerScriptService with this
--   Source, poll ReplicatedStorage["_Sprint6TestReport"] (StringValue, JSON),
--   then Destroy both the StringValue and the runner Script.
--
-- NEVER save the place while the runner or report StringValue exist.

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local REPORT_NAME = "_Sprint6TestReport"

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
	local starterScripts = game:GetService("StarterPlayer")
		:WaitForChild("StarterPlayerScripts")
		:WaitForChild("BulletBounce")

	local WeaponConfig = require(bb.Modules:WaitForChild("WeaponConfig"))
	local ArenaLayout = require(bb.Modules:WaitForChild("ArenaLayout"))
	local GrenadeService = require(serverFolder:WaitForChild("GrenadeService"))
	local MatchService = require(serverFolder:WaitForChild("MatchService"))
	local TracerService = require(starterScripts.Modules:WaitForChild("TracerService"))

	local origScoreLimit = MatchService.getScoreLimit()
	-- Avoid Intermission -> Playing forceRespawnAll() swapping player.Character
	-- in the middle of timed grenade/gum checks.
	MatchService.setScoreLimit(999)
	local phaseDeadline = os.clock() + 30
	while MatchService.getPhase() ~= "Playing" and os.clock() < phaseDeadline do
		MatchService.forceExpirePhase()
		task.wait(0.5)
	end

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

	-- =====================================================================
	-- 1) Fireflies baked into the arena (inert hosts + emitters)
	-- =====================================================================
	ArenaLayout.build(workspace)
	local arena = workspace:FindFirstChild(ArenaLayout.NAME)
	check("arena rebuilt with fireflies", arena ~= nil)

	if arena ~= nil then
		local hosts = 0
		local emittersOk = true
		local hostsInert = true
		local hostsHidden = true
		for _, inst in arena:GetDescendants() do
			if inst:IsA("BasePart") and inst.Name:match("^FireflyHost") then
				hosts += 1
				local emitter = inst:FindFirstChild("Fireflies")
				if emitter == nil or not emitter:IsA("ParticleEmitter") then
					emittersOk = false
				end
				if inst.CanQuery or inst.CanCollide or inst.CanTouch then
					hostsInert = false
				end
				if inst.Transparency ~= 1 then
					hostsHidden = false
				end
			end
		end
		check("firefly hosts exist (>= 10)", hosts >= 10, { hosts = hosts })
		check("every host has a Fireflies emitter", emittersOk)
		check("firefly hosts are inert", hostsInert)
		check("firefly hosts are invisible", hostsHidden)
	end

	-- =====================================================================
	-- 2) GrenadeService — constants, pure damage model, validation
	-- =====================================================================
	check(
		"grenade constants positive",
		GrenadeService.COOLDOWN > 0
			and GrenadeService.FUSE_TIME > 0
			and GrenadeService.RADIUS > 0
			and GrenadeService.MAX_DAMAGE > GrenadeService.MIN_DAMAGE
			and GrenadeService.MIN_DAMAGE > 0
	)

	check(
		"gum constants valid",
		GrenadeService.GUM_SLOW_DIRECT > 0 and GrenadeService.GUM_SLOW_DIRECT < 1
			and GrenadeService.GUM_SLOW_SPLASH > 0 and GrenadeService.GUM_SLOW_SPLASH < 1
			and GrenadeService.GUM_SLOW_TIME_DIRECT > 0
			and GrenadeService.GUM_COAT_TIME > 0
			and GrenadeService.ELASTICITY > 0
			and GrenadeService.SPLAT_LIFE > 0
	)

	check("damage at center = MAX", GrenadeService._computeExplosionDamage(0) == GrenadeService.MAX_DAMAGE)
	check("damage at edge = MIN", GrenadeService._computeExplosionDamage(GrenadeService.RADIUS) == GrenadeService.MIN_DAMAGE)
	check("damage beyond radius = 0", GrenadeService._computeExplosionDamage(GrenadeService.RADIUS + 1) == 0)
	check("damage negative = 0", GrenadeService._computeExplosionDamage(-5) == 0)
	check("damage NaN = 0", GrenadeService._computeExplosionDamage(0 / 0) == 0)
	check("damage falloff is monotonic",
		GrenadeService._computeExplosionDamage(2) > GrenadeService._computeExplosionDamage(7)
			and GrenadeService._computeExplosionDamage(7) > GrenadeService._computeExplosionDamage(12))

	check("damageHook wired by ServerMain", GrenadeService.damageHook ~= nil)

	-- Remote contract: RequestGrenade exists.
	local remotes = bb:FindFirstChild("Remotes")
	check("RequestGrenade remote exists", remotes ~= nil and remotes:FindFirstChild("RequestGrenade") ~= nil)

	-- =====================================================================
	-- 3) GrenadeService.handleRequest — validation + real throw
	-- =====================================================================
	check("match phase is Playing before timed tests", MatchService.getPhase() == "Playing", {
		phase = MatchService.getPhase(),
	})

	local player = Players:GetPlayers()[1]
	if player ~= nil then
		-- Wait for enterPlaying's forceRespawnAll to settle into a living character.
		task.wait(1)
		local deadline = os.clock() + 10
		while os.clock() < deadline do
			local char = player.Character
			local hum = char ~= nil and char:FindFirstChildOfClass("Humanoid")
			if char ~= nil and char.Parent ~= nil and hum ~= nil and hum.Health > 0 then
				break
			end
			task.wait(0.2)
		end

		local before = GrenadeService._getActiveCount()
		GrenadeService.handleRequest(player, nil)
		GrenadeService.handleRequest(player, Vector3.zero)
		GrenadeService.handleRequest(player, Vector3.new(0 / 0, 0, 0))
		check("invalid directions rejected (no grenade)", GrenadeService._getActiveCount() == before, {
			before = before,
			after = GrenadeService._getActiveCount(),
		})

		-- Real throw: grenade spawns, flies, explodes after the fuse.
		GrenadeService.handleRequest(player, Vector3.new(0, 0, -1))
		check("valid throw spawns a grenade", GrenadeService._getActiveCount() == before + 1, {
			count = GrenadeService._getActiveCount(),
		})

		-- Grenade structure: rainbow trail + gravity drips + elasticity.
		local grenadePart = workspace:FindFirstChild("RainbowGrenade")
		check("grenade part exists in workspace", grenadePart ~= nil)
		if grenadePart ~= nil and grenadePart:IsA("BasePart") then
			check("grenade has Trail emitter", grenadePart:FindFirstChild("Trail") ~= nil)
			check("grenade has Drips emitter", grenadePart:FindFirstChild("Drips") ~= nil)
			check("grenade is elastic", math.abs(grenadePart.Elasticity - GrenadeService.ELASTICITY) < 0.01, {
				elasticity = grenadePart.Elasticity,
			})
		end

		-- Cooldown: an immediate second throw is rejected.
		GrenadeService.handleRequest(player, Vector3.new(0, 0, 1))
		check("cooldown rejects immediate second throw", GrenadeService._getActiveCount() == before + 1)

		-- Wait past the full explosion cleanup window: the burst host is
		-- destroyed 1.2s after the blast (fuse + 1.2 = 3.4s total).
		task.wait(GrenadeService.FUSE_TIME + 1.6)
		check("grenade exploded (active count back to baseline)", GrenadeService._getActiveCount() == before, {
			count = GrenadeService._getActiveCount(),
		})

		-- Explosion leftovers are cleaned up (folder parts destroyed).
		local folder = workspace:FindFirstChild("BulletBounceExplosions")
		local leftovers = 0
		if folder ~= nil then
			for _, inst in folder:GetChildren() do
				if inst.Name == "BlastFlash" or inst.Name == "BurstHost" then
					leftovers += 1
				end
			end
		end
		check("explosion visuals cleaned up", leftovers == 0, { leftovers = leftovers })

		-- Gum (chiclete): slow + rainbow coating apply and restore.
		-- (The thrower is immune to their own grenade, so no gum leaked in.)
		local character = player.Character
		local hum = character ~= nil and character:FindFirstChildOfClass("Humanoid") or nil
		if hum ~= nil then
			local originalSpeed = hum.WalkSpeed
			GrenadeService._applyGumForTest(player)
			local state = GrenadeService._getGumState(player)
			check("gum applies slow + coat", state.slowed and state.coated, state)
			check("gum slows the victim", hum.WalkSpeed < originalSpeed, {
				speed = hum.WalkSpeed,
				original = originalSpeed,
			})
			local coatedPartIsFoil = false
			for _, inst in character:GetDescendants() do
				if inst:IsA("BasePart") and inst.Name ~= "HumanoidRootPart"
					and inst.Material == Enum.Material.Foil then
					coatedPartIsFoil = true
					break
				end
			end
			check("victim parts coated with rainbow foil", coatedPartIsFoil)
			task.wait(1.8)
			local stateAfter = GrenadeService._getGumState(player)
			check("gum expires (state cleared)", not stateAfter.slowed and not stateAfter.coated, stateAfter)
			check("walk speed restored", hum.WalkSpeed == originalSpeed, { speed = hum.WalkSpeed })
		else
			check("humanoid available for gum test", false)
		end
	else
		check("local player exists for grenade test", false, "no players in Play")
	end

	-- =====================================================================
	-- 4) Per-weapon bullet visuals (Sprint 6)
	-- =====================================================================
	local visualsOk = true
	local mirrorIsBolt = false
	for weaponId, config in WeaponConfig do
		if config.bulletSize == nil or config.bulletSize <= 0 then
			visualsOk = false
		end
		if config.trailWidth0 == nil or config.trailWidth1 == nil
			or config.trailWidth0 <= 0 or config.trailWidth1 <= config.trailWidth0 then
			visualsOk = false
		end
		if config.trailBrightness == nil or config.trailBrightness <= 0 then
			visualsOk = false
		end
		if weaponId == "Mirror" then
			mirrorIsBolt = config.bulletBolt == true
		end
	end
	check("all weapons define valid bullet visuals", visualsOk)
	check("Mirror uses the bolt shape", mirrorIsBolt)

	check(
		"tracer constants still positive",
		TracerService.TRAIL_LENGTH > 0 and TracerService.BULLET_SIZE > 0 and TracerService.IMPACT_LIFE > 0
	)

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