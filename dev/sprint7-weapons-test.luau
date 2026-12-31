-- Sprint 7 solo test: ShrinkRay (Raio Encolhedor) + FreezeGun (Freeze).
-- Must run as a real server Script (shares the server Luau VM and module cache
-- with ServerMain — execute_luau's Server context is an isolated command VM).
--
-- Wrapper usage (from MCP execute_luau datamodel_type = "Server" in Play):
--   create Script named "_Sprint7TestRunner" in ServerScriptService with this
--   Source, poll ReplicatedStorage["_Sprint7TestReport"] (StringValue, JSON),
--   then Destroy both the StringValue and the runner Script.
--
-- NEVER save the place while the runner or report StringValue exist.

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local REPORT_NAME = "_Sprint7TestReport"
local HOME_POS = Vector3.new(0, 4, 20) -- middle lane, clear of CornerShot (z=0), AbsorbCrossing (z=12) and cubes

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
	elseif t == "table" and depth < 3 then
		local out = {}
		for k, v in value do
			if type(k) == "string" or type(k) == "number" then
				out[k] = sanitize(v, depth + 1)
			end
		end
		return out
	else
		return tostring(value)
	end
	return nil
end

local function runSuite()
	local bb = ReplicatedStorage:WaitForChild("BulletBounce")
	local serverFolder = ServerScriptService:WaitForChild("BulletBounce")

	local WeaponConfig = require(bb.Modules:WaitForChild("WeaponConfig"))
	local WeaponVisuals = require(bb.Modules:WaitForChild("WeaponVisuals"))

	local ProjectileService = require(serverFolder:WaitForChild("ProjectileService"))
	local AntiCheat = require(serverFolder:WaitForChild("AntiCheat"))
	local LifecycleService = require(serverFolder:WaitForChild("LifecycleService"))
	local MatchService = require(serverFolder:WaitForChild("MatchService"))
	local WeaponService = require(serverFolder:WaitForChild("WeaponService"))
	local GrenadeService = require(serverFolder:WaitForChild("GrenadeService"))
	local SpeedCubeService = require(serverFolder:WaitForChild("SpeedCubeService"))
	local StatusEffectService = require(serverFolder:WaitForChild("StatusEffectService"))

	local results = {}
	local passed = 0
	local failed = 0

	local function check(name, cond, detail)
		local ok = cond == true
		results[#results + 1] = { name = name, pass = ok, detail = sanitize(detail) }
		if ok then
			passed += 1
		else
			failed += 1
		end
		return ok
	end

	local function getPlayer()
		return Players:GetPlayers()[1]
	end

	local function getParts(character)
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if root ~= nil and not root:IsA("BasePart") then
			root = nil
		end
		return humanoid, root
	end

	local function moveTo(character, pos)
		local _, root = getParts(character)
		if root then
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
		end
		character:PivotTo(CFrame.new(pos))
	end

	local function ensureAliveAt(player, pos, timeoutSeconds)
		local deadline = os.clock() + (timeoutSeconds or 15)
		local lastRespawn = 0
		local char, hum, root = nil, nil, nil
		while os.clock() < deadline do
			char = player.Character
			hum, root = getParts(char)
			if char ~= nil and char.Parent ~= nil and hum ~= nil and root ~= nil and hum.Health > 0 then
				break
			end
			if os.clock() - lastRespawn > 1.2 then
				lastRespawn = os.clock()
				LifecycleService.respawnNow(player)
			end
			task.wait(0.25)
		end
		if hum == nil or root == nil or hum.Health <= 0 then
			return nil, nil, nil
		end
		moveTo(char, pos or HOME_POS)
		task.wait(0.25)
		-- Re-check still alive after teleport settling.
		hum, root = getParts(char)
		return char, hum, root
	end

	local function ensurePlaying()
		MatchService.setScoreLimit(999)
		local deadline = os.clock() + 30
		while MatchService.getPhase() ~= "Playing" and os.clock() < deadline do
			MatchService.forceExpirePhase()
			task.wait(0.5)
		end
		return MatchService.getPhase()
	end

	local function getScale(hum, name)
		local nv = hum:FindFirstChild(name)
		if nv ~= nil and nv:IsA("NumberValue") then
			return nv.Value
		end
		return -1
	end

	local function allScalesAre(hum, expected)
		for _, name in { "BodyHeightScale", "BodyWidthScale", "BodyDepthScale", "HeadScale" } do
			if math.abs(getScale(hum, name) - expected) > 0.001 then
				return false
			end
		end
		return true
	end

	local function countByName(rootInst, name)
		local n = 0
		for _, inst in rootInst:GetDescendants() do
			if inst.Name == name then
				n += 1
			end
		end
		return n
	end

	local function near(a, b, tol)
		return type(a) == "number" and math.abs(a - b) <= tol
	end

	local origScoreLimit = MatchService.getScoreLimit()
	local origDamageHook = StatusEffectService.damageHook
	local dummy = nil

	local runOk, runErr = xpcall(function()
		local player = getPlayer()
		assert(player ~= nil, "expected at least one player in Play solo")
		local phase = ensurePlaying()
		check("match phase is Playing with safe score limit", phase == "Playing", {
			phase = MatchService.getPhase(),
			scoreLimit = MatchService.getScoreLimit(),
		})

		local char, hum, root = ensureAliveAt(player, HOME_POS, 15)
		assert(hum ~= nil and root ~= nil and char ~= nil, "player failed to spawn alive")
		hum.WalkSpeed = SpeedCubeService.BASE_WALKSPEED
		hum.JumpPower = 50
		hum.Health = hum.MaxHealth

		-- =================================================================
		-- 1) Config, WeaponVisuals, Tools and magazine ammo
		-- =================================================================
		local configCount = 0
		for _ in WeaponConfig do
			configCount += 1
		end
		local srCfg = WeaponConfig.ShrinkRay
		local bgCfg = WeaponConfig.FreezeGun
		check("WeaponConfig has 6 weapons (4 originals + 2 new)", configCount == 6
			and WeaponConfig.Corner ~= nil and WeaponConfig.BankShot ~= nil
			and WeaponConfig.Skipper ~= nil and WeaponConfig.Mirror ~= nil
			and srCfg ~= nil and bgCfg ~= nil, { count = configCount })

		check("ShrinkRay config values and UTF-8 name",
			srCfg ~= nil and srCfg.name == "Raio Encolhedor" and srCfg.baseDamage == 15
				and srCfg.fireRate == 1.4 and srCfg.maxRicochets == 2 and srCfg.magazineSize == 4
				and srCfg.bulletSize ~= nil and srCfg.trailWidth1 > srCfg.trailWidth0,
			srCfg and { name = srCfg.name, dmg = srCfg.baseDamage, mag = srCfg.magazineSize })

		check("FreezeGun config values and UTF-8 name",
			bgCfg ~= nil and bgCfg.name == "Freeze" and bgCfg.baseDamage == 10
				and bgCfg.fireRate == 1.6 and bgCfg.maxRicochets == 1 and bgCfg.magazineSize == 3
				and bgCfg.bulletSize ~= nil and bgCfg.trailWidth1 > bgCfg.trailWidth0,
			bgCfg and { name = bgCfg.name, dmg = bgCfg.baseDamage, mag = bgCfg.magazineSize })

		check("WeaponVisuals.WEAPON_IDS lists the 6 weapons",
			#WeaponVisuals.WEAPON_IDS == 6 and table.find(WeaponVisuals.WEAPON_IDS, "ShrinkRay") ~= nil
				and table.find(WeaponVisuals.WEAPON_IDS, "FreezeGun") ~= nil,
			WeaponVisuals.WEAPON_IDS)

		local built = WeaponVisuals.buildAll()
		local builtCount = 0
		local toolsStructOk = true
		local neonAccentOk = true
		for id, tool in built do
			builtCount += 1
			local handle = tool:FindFirstChild("Handle")
			local muzzle = WeaponVisuals.getMuzzle(tool)
			if not tool:IsA("Tool") or tool.Name ~= id or handle == nil or not handle:IsA("BasePart")
				or handle.CanQuery or handle.CanCollide or handle.CanTouch or muzzle == nil then
				toolsStructOk = false
			end
			for _, desc in tool:GetDescendants() do
				if desc:IsA("BasePart") and (desc.CanQuery or desc.CanCollide or desc.CanTouch) then
					toolsStructOk = false
				end
			end
		end
		for _, id in { "ShrinkRay", "FreezeGun" } do
			local tool = built[id]
			local hasAccentNeon = false
			if tool ~= nil then
				for _, desc in tool:GetDescendants() do
					if desc:IsA("BasePart") and desc.Material == Enum.Material.Neon
						and desc.Color == WeaponConfig[id].tracerColor then
						hasAccentNeon = true
					end
				end
			end
			if not hasAccentNeon then
				neonAccentOk = false
			end
			if tool then
				tool:Destroy()
			end
		end
		-- Clean any other tools left by buildAll.
		for _, child in workspace:GetChildren() do
			if child:IsA("Tool") and WeaponConfig[child.Name] ~= nil then
				child:Destroy()
			end
		end
		check("buildAll returns 6 inert Tools with Handle and Muzzle",
			builtCount == 6 and toolsStructOk, { count = builtCount })
		check("ShrinkRay and FreezeGun have neon accents in tracerColor", neonAccentOk)

		hum:UnequipTools()
		WeaponService._ensureTools(player)
		task.wait(0.2)
		local backpack = player:FindFirstChildOfClass("Backpack")
		local bpTools = 0
		local bpHasBoth = false
		if backpack ~= nil then
			for _, child in backpack:GetChildren() do
				if child:IsA("Tool") and WeaponConfig[child.Name] ~= nil then
					bpTools += 1
				end
			end
			bpHasBoth = backpack:FindFirstChild("ShrinkRay") ~= nil and backpack:FindFirstChild("FreezeGun") ~= nil
		end
		AntiCheat.resetMagazines(player)
		check("WeaponService._ensureTools puts all 6 weapon Tools in Backpack",
			bpTools == 6 and bpHasBoth, { backpackTools = bpTools })
		check("initial magazines are 4 (ShrinkRay) and 3 (FreezeGun)",
			AntiCheat.getAmmo(player, "ShrinkRay") == 4 and AntiCheat.getAmmo(player, "FreezeGun") == 3)

		-- An equipped Tool lives in Character, not Backpack: ensureTools must
		-- not build a second copy of it.
		local cornerTool = backpack ~= nil and backpack:FindFirstChild("Corner") or nil
		if hum ~= nil and hum.Parent ~= nil and cornerTool ~= nil and cornerTool:IsA("Tool") then
			hum:EquipTool(cornerTool)
			task.wait(0.1)
			WeaponService._ensureTools(player)
			local cornerInBp = 0
			if backpack ~= nil then
				for _, child in backpack:GetChildren() do
					if child:IsA("Tool") and child.Name == "Corner" then
						cornerInBp += 1
					end
				end
			end
			hum:UnequipTools()
			check("_ensureTools does not duplicate an equipped weapon Tool", cornerInBp == 0, {
				cornerInBackpack = cornerInBp,
			})
		else
			check("_ensureTools does not duplicate an equipped weapon Tool", false, "Corner or humanoid missing")
		end

		-- =================================================================
		-- 2) Wiring and validation guards
		-- =================================================================
		check("ServerMain wired statusEffectHook and damageHook",
			type(ProjectileService.statusEffectHook) == "function"
				and StatusEffectService.damageHook == MatchService.recordDamage)

		local selfHit = { character = char, humanoid = hum, position = root.Position, instance = root }
		local rejectedWeapons = not StatusEffectService.onWeaponHit(player, selfHit, "Corner")
			and not StatusEffectService.onWeaponHit(player, selfHit, "HackGun")
			and not StatusEffectService.onWeaponHit(player, selfHit, "ShrinkRay") -- self-hit rejected
			and not StatusEffectService.onWeaponHit(nil, selfHit, "FreezeGun")
			and not StatusEffectService.onWeaponHit(player, { character = char }, "ShrinkRay")
		check("onWeaponHit rejects non-special weapons, invalid targets and self-hits",
			rejectedWeapons and StatusEffectService._getEffectState(player) == nil
				and char:GetAttribute("Shrunk") ~= true)

		local badHookOk = pcall(function()
			StatusEffectService.damageHook(player, selfHit, 10, "HackGun", 0)
		end)
		check("recordDamage safely ignores unknown pseudo-weapon HackGun without error", badHookOk)

		-- =================================================================
		-- 3) Real processShot against a non-player dummy: damage + ammo
		-- =================================================================
		char, hum, root = ensureAliveAt(player, Vector3.new(0, 4, 20), 10)
		AntiCheat.resetMagazines(player)
		-- Damage Scale > 0? Keep default humanoid damage handling. Create a sturdy target.
		dummy = Instance.new("Model")
		dummy.Name = "_Sprint7Dummy"
		local dummyPart = Instance.new("Part")
		dummyPart.Name = "HumanoidRootPart"
		dummyPart.Size = Vector3.new(4, 4, 2)
		dummyPart.Anchored = true
		dummyPart.CanCollide = true
		dummyPart.CanQuery = true
		dummyPart.CanTouch = false
		dummyPart.CFrame = CFrame.new(0, root.Position.Y, 32)
		dummyPart.Parent = dummy
		local dummyHum = Instance.new("Humanoid")
		dummyHum.MaxHealth = 200
		dummyHum.Health = 200
		dummyHum.Parent = dummy
		dummy.PrimaryPart = dummyPart
		dummy.Parent = workspace
		task.wait(0.15)

		local origin1 = root.Position + Vector3.new(0, 0.4, 0)
		local dir1 = (dummyPart.Position - origin1).Unit
		local shotOk1, shotInfo1 = ProjectileService.processShot(player, "ShrinkRay", origin1, dir1)
		local hpAfterSr = dummyHum.Health
		local ammoAfterSr = AntiCheat.getAmmo(player, "ShrinkRay")

		local origin2 = root.Position + Vector3.new(0, 0.4, 0)
		local dir2 = (dummyPart.Position - origin2).Unit
		local shotOk2 = ProjectileService.processShot(player, "FreezeGun", origin2, dir2)
		local hpAfterBg = dummyHum.Health
		local ammoAfterBg = AntiCheat.getAmmo(player, "FreezeGun")

		check("ShrinkRay processShot hits dummy non-lethally (15 dmg) and consumes 1 ammo",
			shotOk1 == true and ammoAfterSr == 3 and hpAfterSr < 200 and hpAfterSr >= 175,
			{ ok = shotOk1, info = shotInfo1, hp = hpAfterSr, ammo = ammoAfterSr })
		check("FreezeGun processShot hits dummy non-lethally (10 dmg) and consumes 1 ammo",
			shotOk2 == true and ammoAfterBg == 2 and hpAfterBg < hpAfterSr and hpAfterBg >= 165,
			{ ok = shotOk2, hpAfterSr = hpAfterSr, hpAfterBg = hpAfterBg, ammo = ammoAfterBg })
		check("dummy (non-player) never receives status effect state",
			StatusEffectService._getEffectState(player) == nil)
		dummy:Destroy()
		dummy = nil

		-- =================================================================
		-- 4) ShrinkRay effect: scales, HipHeight, WalkSpeed, self-stomp guard
		-- =================================================================
		StatusEffectService._clearForTest(player)
		char, hum, root = ensureAliveAt(player, HOME_POS, 10)
		hum.WalkSpeed = 16
		hum.JumpPower = 50
		hum.Health = hum.MaxHealth
		task.wait(0.1)

		local appliedShrink = StatusEffectService._applyForTest(player, "ShrinkRay")
		local stShrink = StatusEffectService._getEffectState(player)
		check("ShrinkRay applies: Shrunk attribute and shrink state",
			appliedShrink == true and char:GetAttribute("Shrunk") == true
				and char:GetAttribute("Frozen") == false and stShrink ~= nil and stShrink.kind == "shrink"
				and near(stShrink.remaining, 6, 0.5),
			stShrink)
		check("ShrinkRay sets all 4 scale NumberValues to 0.25 immediately",
			allScalesAre(hum, 0.25))

		task.wait(0.4)
		check("ShrinkRay shrinks physical size and HipHeight (server physics)",
			hum.HipHeight < 0.8 and hum.HipHeight > 0.35 and root.Size.Y < 0.8,
			{ hipHeight = hum.HipHeight, rootY = root.Size.Y, posY = root.Position.Y })
		check("ShrinkRay sets WalkSpeed to 12.8 (0.8x of 16) without healing",
			near(hum.WalkSpeed, 12.8, 0.05) and hum.Health == hum.MaxHealth,
			{ walkSpeed = hum.WalkSpeed, hp = hum.Health })

		local spyCalls = {}
		StatusEffectService.damageHook = function(attacker, hit, damage, weaponId, bounces)
			spyCalls[#spyCalls + 1] = {
				attacker = attacker and attacker.Name or "nil",
				weaponId = weaponId,
				damage = damage,
				bounces = bounces,
				hasInstance = hit ~= nil and hit.instance ~= nil,
			}
			-- Do not record self-damage; solo self-stomp is rejected anyway.
		end

		local selfStompOk = StatusEffectService._tryStompForTest(player, player)
		local selfCanStomp = StatusEffectService._canStompForTest(player, player)
		task.wait(0.1)
		check("shrunk player cannot stomp themselves (hook untouched, still alive)",
			selfStompOk == false and selfCanStomp == false and #spyCalls == 0 and hum.Health > 0)

		StatusEffectService.damageHook = origDamageHook

		-- =================================================================
		-- 5) ShrinkRay natural expiration (6s) restores everything, no heal
		-- =================================================================
		StatusEffectService._clearForTest(player)
		task.wait(0.2)
		hum.Health = 73 -- verify expiration never heals above pre-existing HP
		StatusEffectService._applyForTest(player, "ShrinkRay")
		task.wait(0.3)
		local expireDeadline = os.clock() + 8
		while StatusEffectService._getEffectState(player) ~= nil and os.clock() < expireDeadline do
			task.wait(0.2)
		end
		task.wait(0.35)
		check("ShrinkRay expires naturally after ~6s (state cleared, Shrunk=false)",
			StatusEffectService._getEffectState(player) == nil and char:GetAttribute("Shrunk") == false)
		check("ShrinkRay expiration restores scales, HipHeight, WalkSpeed and JumpPower",
			allScalesAre(hum, 1) and near(hum.HipHeight, 2.1, 0.15) and near(hum.WalkSpeed, 16, 0.1)
				and hum.JumpPower == 50,
			{ scale = getScale(hum, "BodyHeightScale"), hip = hum.HipHeight, ws = hum.WalkSpeed, jp = hum.JumpPower })
		check("ShrinkRay expiration never heals Health", hum.Health <= 73.01, { hp = hum.Health })
		hum.Health = hum.MaxHealth

		-- =================================================================
		-- 6) Boost (SpeedCube) coexistence with ShrinkRay
		-- =================================================================
		-- 6a) Shrink active, short boost on top: boost wins (72), then shrink
		-- speed (12.8) returns when boost expires while shrink still active.
		StatusEffectService._clearForTest(player)
		task.wait(0.2)
		moveTo(char, HOME_POS)
		task.wait(0.1)
		StatusEffectService._applyForTest(player, "ShrinkRay")
		task.wait(0.15)
		local grantedShort = false
		for idx = 1, 12 do
			if SpeedCubeService._grantBoostForTest(player, idx, 2.0) then
				grantedShort = true
				break
			end
		end
		task.wait(0.15)
		local wsDuringBoost = hum.WalkSpeed
		local boostDuringShrink = SpeedCubeService.isBoosted(player) and hum.WalkSpeed == SpeedCubeService.BOOST_WALKSPEED
		local boostDeadline = os.clock() + 4.5
		while SpeedCubeService.isBoosted(player) and os.clock() < boostDeadline do
			task.wait(0.2)
		end
		task.wait(0.25)
		local shrinkAfterBoost = StatusEffectService._getEffectState(player)
		check("active SpeedCube boost overrides shrink WalkSpeed (72 wins while boosted)",
			grantedShort and boostDuringShrink,
			{ granted = grantedShort, wsDuringBoost = wsDuringBoost, wsAfterBoost = hum.WalkSpeed })
		-- Explicit check right after boost ends (shrink must still be active ~3.5s left):
		check("after short boost expires, active shrink reasserts 12.8 WalkSpeed",
			shrinkAfterBoost ~= nil and shrinkAfterBoost.kind == "shrink" and near(hum.WalkSpeed, 12.8, 0.15),
			{ state = shrinkAfterBoost, ws = hum.WalkSpeed })

		-- 6b) Shrink expires while a longer boost is still running: WalkSpeed
		-- must stay 72 and scales must still return to 1.
		StatusEffectService._clearForTest(player)
		task.wait(0.3)
		local grantedLong = false
		for idx = 1, 12 do
			if SpeedCubeService._grantBoostForTest(player, idx, 8.0) then
				grantedLong = true
				break
			end
		end
		task.wait(0.1)
		StatusEffectService._applyForTest(player, "ShrinkRay")
		local wsWithBoostAndShrink = hum.WalkSpeed
		local longDeadline = os.clock() + 8.0
		while StatusEffectService._getEffectState(player) ~= nil and os.clock() < longDeadline do
			task.wait(0.25)
		end
		task.wait(0.25)
		check("shrink applied during boost keeps WalkSpeed 72 (no tug-of-war)",
			grantedLong and wsWithBoostAndShrink == SpeedCubeService.BOOST_WALKSPEED,
			{ granted = grantedLong, ws = wsWithBoostAndShrink })
		check("shrink expires during longer boost: scales=1 and WalkSpeed stays 72",
			StatusEffectService._getEffectState(player) == nil and allScalesAre(hum, 1)
				and SpeedCubeService.isBoosted(player) and near(hum.WalkSpeed, 72, 0.1),
			{ ws = hum.WalkSpeed, boosted = SpeedCubeService.isBoosted(player), scale = getScale(hum, "BodyHeightScale") })

		-- Let long boost finish cleanly before gum tests.
		local endBoostDeadline = os.clock() + 5
		while SpeedCubeService.isBoosted(player) and os.clock() < endBoostDeadline do
			task.wait(0.2)
		end
		task.wait(0.25)
		check("WalkSpeed returns to base 16 once long boost ends",
			not SpeedCubeService.isBoosted(player) and near(hum.WalkSpeed, 16, 0.1),
			{ ws = hum.WalkSpeed })

		-- =================================================================
		-- 7) Gum slow coexistence with ShrinkRay
		-- =================================================================
		GrenadeService._applyGumForTest(player)
		task.wait(0.1)
		StatusEffectService._applyForTest(player, "ShrinkRay")
		task.wait(0.2)
		local wsWhileGum = hum.WalkSpeed
		check("gum slow wins while gum is active (shrink does not overwrite gum slow)",
			GrenadeService._getGumState(player).slowed and wsWhileGum < 10,
			{ wsDuringGum = wsWhileGum, slowed = GrenadeService._getGumState(player).slowed })

		local gumDeadline = os.clock() + 3.5
		while GrenadeService._getGumState(player).slowed and os.clock() < gumDeadline do
			task.wait(0.1)
		end
		task.wait(0.25)
		check("when gum expires (its late restore), shrink immediately reasserts 12.8",
			not GrenadeService._getGumState(player).slowed and near(hum.WalkSpeed, 12.8, 0.15),
			{ ws = hum.WalkSpeed })
		StatusEffectService._clearForTest(player)
		task.wait(0.15)
		check("clearing shrink after gum restores base WalkSpeed 16",
			near(hum.WalkSpeed, 16, 0.1) and allScalesAre(hum, 1), { ws = hum.WalkSpeed })

		-- =================================================================
		-- 8) FreezeGun effect: frozen in place, ice visuals, expire cleanly
		-- =================================================================
		StatusEffectService._clearForTest(player)
		char, hum, root = ensureAliveAt(player, HOME_POS, 10)
		hum.WalkSpeed = 16
		hum.JumpPower = 50
		hum.Health = hum.MaxHealth
		task.wait(0.2)
		local frozenStart = root.Position

		local appliedFreeze = StatusEffectService._applyForTest(player, "FreezeGun")
		local ice = char:FindFirstChild("FreezeIceBlock")
		local iceVisOk = ice ~= nil and ice:IsA("BasePart")
			and not ice.CanCollide and not ice.CanQuery and not ice.CanTouch
			and char:FindFirstChild("FreezeHighlight") ~= nil
			and char:FindFirstChild("FreezeIceWeld") ~= nil
		local att = root:FindFirstChild("FreezeAttachment")
		local lv = root:FindFirstChild("FreezeLinearVelocity")
		local lvModeOk = att ~= nil and att:IsA("Attachment") and lv ~= nil and lv:IsA("LinearVelocity")
			and lv.VelocityConstraintMode == Enum.VelocityConstraintMode.Vector
			and lv.VectorVelocity == Vector3.zero
			and lv.RelativeTo == Enum.ActuatorRelativeTo.World

		check("FreezeGun applies: Frozen=true, scale 1, WalkSpeed=0, JumpPower=0, inert ice visuals",
			appliedFreeze == true and char:GetAttribute("Frozen") == true
				and char:GetAttribute("Shrunk") == false and allScalesAre(hum, 1)
				and hum.WalkSpeed == 0 and hum.JumpPower == 0 and iceVisOk,
			{ ws = hum.WalkSpeed, jumpPower = hum.JumpPower, scale = getScale(hum, "BodyHeightScale"), visOk = iceVisOk })
		check("Freeze uses zero-vector LinearVelocity in World space", lvModeOk)

		local maxDrift = 0
		for _ = 1, 10 do
			task.wait(0.25)
			local drift = (root.Position - frozenStart).Magnitude
			if drift > maxDrift then
				maxDrift = drift
			end
		end
		check("Frozen victim stays pinned in place over 2.5s (drift < 0.4 studs)",
			maxDrift < 0.4, { maxDrift = maxDrift })
		check("Freeze WalkSpeed/JumpPower stay 0 while frozen", hum.WalkSpeed == 0 and hum.JumpPower == 0)

		local frzExpireDeadline = os.clock() + 6
		while StatusEffectService._getEffectState(player) ~= nil and os.clock() < frzExpireDeadline do
			task.wait(0.2)
		end
		task.wait(0.15)
		local cleanedFreezeInsts = countByName(char, "FreezeIceBlock") == 0
			and countByName(char, "FreezeHighlight") == 0
			and countByName(char, "FreezeIceWeld") == 0
			and countByName(root, "FreezeAttachment") == 0
			and countByName(root, "FreezeLinearVelocity") == 0
		check("Freeze expires after ~5s: state off, scale 1, WalkSpeed 16, JumpPower 50, no orphans",
			StatusEffectService._getEffectState(player) == nil and char:GetAttribute("Frozen") == false
				and allScalesAre(hum, 1) and near(hum.WalkSpeed, 16, 0.1) and hum.JumpPower == 50
				and cleanedFreezeInsts,
			{ ws = hum.WalkSpeed, jp = hum.JumpPower, clean = cleanedFreezeInsts })

		-- =================================================================
		-- 9) Swaps and re-application: no compounding, no leaks, exclusive attrs
		-- =================================================================
		StatusEffectService._applyForTest(player, "FreezeGun")
		task.wait(0.5)
		StatusEffectService._applyForTest(player, "ShrinkRay")
		task.wait(0.2)
		local freezeLeftovers = countByName(char, "FreezeIceBlock") + countByName(char, "FreezeHighlight")
			+ countByName(char, "FreezeIceWeld")
			+ countByName(root, "FreezeAttachment") + countByName(root, "FreezeLinearVelocity")
		check("swap Freeze -> Shrink: freeze fully cleaned, scale 0.25, JumpPower restored",
			StatusEffectService._getEffectState(player) ~= nil
				and StatusEffectService._getEffectState(player).kind == "shrink"
				and char:GetAttribute("Shrunk") == true and char:GetAttribute("Frozen") == false
				and allScalesAre(hum, 0.25) and hum.JumpPower == 50 and near(hum.WalkSpeed, 12.8, 0.15)
				and freezeLeftovers == 0,
			{ leftovers = freezeLeftovers, jp = hum.JumpPower, scale = getScale(hum, "BodyHeightScale"), ws = hum.WalkSpeed })

		StatusEffectService._applyForTest(player, "ShrinkRay")
		task.wait(0.15)
		check("re-applying ShrinkRay keeps exact 0.25 scale (no drift/compounding)",
			allScalesAre(hum, 0.25) and char:GetAttribute("Shrunk") == true
				and StatusEffectService._getEffectState(player).kind == "shrink")

		StatusEffectService._applyForTest(player, "FreezeGun")
		task.wait(0.25)
		check("swap Shrink -> Freeze: scale 1, Frozen=true, WalkSpeed 0, 1 ice/highlight/weld/LV, Shrunk=false",
			allScalesAre(hum, 1) and char:GetAttribute("Frozen") == true
				and char:GetAttribute("Shrunk") == false and hum.JumpPower == 0 and hum.WalkSpeed == 0
				and countByName(char, "FreezeIceBlock") == 1
				and countByName(char, "FreezeHighlight") == 1
				and countByName(char, "FreezeIceWeld") == 1
				and countByName(root, "FreezeLinearVelocity") == 1,
			{ ws = hum.WalkSpeed, scale = getScale(hum, "BodyHeightScale"), ice = countByName(char, "FreezeIceBlock") })

		StatusEffectService._clearForTest(player)
		task.wait(0.15)
		check("_clearForTest on Freeze restores scale 1, JumpPower 50, WalkSpeed 16, attributes",
			StatusEffectService._getEffectState(player) == nil and allScalesAre(hum, 1)
				and hum.JumpPower == 50 and near(hum.WalkSpeed, 16, 0.1)
				and char:GetAttribute("Frozen") == false and char:GetAttribute("Shrunk") == false
				and countByName(char, "FreezeIceBlock") == 0)

		-- =================================================================
		-- 10) Death cleanup (Freeze and Shrink) and clean respawn
		-- =================================================================
		StatusEffectService._applyForTest(player, "FreezeGun")
		task.wait(0.4)
		local oldCharFreeze = player.Character
		hum:TakeDamage(999)
		task.wait(0.35)
		local freezeCleanOnDeath = StatusEffectService._getEffectState(player) == nil
		if oldCharFreeze ~= nil and oldCharFreeze.Parent ~= nil then
			freezeCleanOnDeath = freezeCleanOnDeath
				and countByName(oldCharFreeze, "FreezeIceBlock") == 0
				and countByName(oldCharFreeze, "FreezeHighlight") == 0
		end
		check("death while Frozen cleans effect and destroys all ice instances", freezeCleanOnDeath)

		char, hum, root = ensureAliveAt(player, HOME_POS, 15)
		assert(hum ~= nil and root ~= nil and char ~= nil, "respawn after freeze death failed")
		task.wait(0.2)
		check("fresh spawn after Freeze death has scale 1, Shrunk/Frozen false, WS 16, JP 50",
			allScalesAre(hum, 1) and char:GetAttribute("Shrunk") ~= true
				and char:GetAttribute("Frozen") ~= true and near(hum.WalkSpeed, 16, 0.1)
				and hum.JumpPower == 50 and hum.Health > 0,
			{ ws = hum.WalkSpeed, jp = hum.JumpPower, hip = hum.HipHeight })

		StatusEffectService._applyForTest(player, "ShrinkRay")
		task.wait(0.35)
		hum:TakeDamage(999)
		task.wait(0.35)
		check("death while Shrunk cleans effect immediately", StatusEffectService._getEffectState(player) == nil)
		char, hum, root = ensureAliveAt(player, HOME_POS, 15)
		assert(hum ~= nil and root ~= nil and char ~= nil, "respawn after shrink death failed")
		task.wait(0.2)
		check("fresh spawn after Shrink death is normal size with Shrunk=false",
			allScalesAre(hum, 1) and char:GetAttribute("Shrunk") ~= true and near(hum.HipHeight, 2.1, 0.15)
				and near(hum.WalkSpeed, 16, 0.1),
			{ hip = hum.HipHeight, ws = hum.WalkSpeed, scale = getScale(hum, "BodyHeightScale") })
	end, function(err)
		return tostring(err) .. "\n" .. debug.traceback()
	end)

	-- Guaranteed cleanup (runs even if an assertion helper errored mid-suite).
	pcall(function()
		StatusEffectService.damageHook = origDamageHook
		local player = getPlayer()
		if player ~= nil then
			StatusEffectService._clearForTest(player)
			if dummy ~= nil then
				dummy:Destroy()
			end
			for _, child in workspace:GetChildren() do
				if child.Name == "_Sprint7Dummy" then
					child:Destroy()
				end
			end
			-- Respawn fresh life to clear any lingering boost/gum/cadence cleanly.
			LifecycleService.respawnNow(player)
			task.wait(1.5)
			AntiCheat.resetMagazines(player)
			local freshChar = player.Character
			local freshHum = freshChar and freshChar:FindFirstChildOfClass("Humanoid")
			if freshHum ~= nil and freshHum.Health > 0 and not SpeedCubeService.isBoosted(player)
				and not GrenadeService._getGumState(player).slowed then
				freshHum.WalkSpeed = 16
				freshHum.JumpPower = 50
			end
		end
		MatchService.setScoreLimit(origScoreLimit)
	end)

	if not runOk then
		failed += 1
		results[#results + 1] = { name = "FATAL suite runtime error", pass = false, detail = sanitize(runErr) }
	end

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
