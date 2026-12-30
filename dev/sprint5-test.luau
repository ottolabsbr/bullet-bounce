-- Sprint 5 solo test: visual weapons + trail math + arena decoration safety.
-- Must run as a real server Script (shares the server Luau VM and module cache
-- with ServerMain — execute_luau's Server context is an isolated command VM).
--
-- Wrapper usage (from MCP execute_luau datamodel_type = "Server" in Play):
--   create Script named "_Sprint5TestRunner" in ServerScriptService with this
--   Source, poll ReplicatedStorage["_Sprint5TestReport"] (StringValue, JSON),
--   then Destroy both the StringValue and the runner Script.
--
-- NEVER save the place while the runner or report StringValue exist.

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local CollectionService = game:GetService("CollectionService")

local REPORT_NAME = "_Sprint5TestReport"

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
	local WeaponVisuals = require(bb.Modules:WaitForChild("WeaponVisuals"))
	local ArenaLayout = require(bb.Modules:WaitForChild("ArenaLayout"))
	local SurfaceTags = require(bb.Modules:WaitForChild("SurfaceTags"))
	local TracerService = require(starterScripts.Modules:WaitForChild("TracerService"))
	local WeaponService = require(serverFolder:WaitForChild("WeaponService"))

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
	-- 1) WeaponVisuals.build — structure, inertness, welds, muzzle, accent
	-- =====================================================================
	local createdTools = {}
	for _, weaponId in WeaponVisuals.WEAPON_IDS do
		local config = WeaponConfig[weaponId]
		local okBuild, toolOrError = pcall(WeaponVisuals.build, weaponId)

		if not check(`build {weaponId} succeeds`, okBuild, toolOrError) then
			continue
		end

		local tool = toolOrError :: Tool
		createdTools[weaponId] = tool

		check(`{weaponId}: name matches weaponId`, tool.Name == weaponId)
		check(
			`{weaponId}: Tool flags (CanBeDropped=false, RequiresHandle=true)`,
			tool:IsA("Tool") and tool.CanBeDropped == false and tool.RequiresHandle == true
		)

		local handle = tool:FindFirstChild("Handle")
		check(`{weaponId}: Handle is a BasePart`, handle ~= nil and handle:IsA("BasePart"))

		local muzzle = handle and handle:FindFirstChild("Muzzle")
		check(`{weaponId}: Muzzle attachment under Handle`, muzzle ~= nil and muzzle:IsA("Attachment"))

		if handle ~= nil and handle:IsA("BasePart") and muzzle ~= nil and muzzle:IsA("Attachment") then
			check(
				`{weaponId}: muzzle points forward (+Z) of the handle`,
				muzzle.WorldCFrame.Position.Z > handle.Position.Z + 1,
				{ muzzleZ = muzzle.WorldCFrame.Position.Z, handleZ = handle.Position.Z }
			)
		end

		-- Every part must be invisible to raycasts/bullets/movement.
		local allInert = true
		local partCount = 0
		local neonAccentFound = false
		for _, inst in tool:GetDescendants() do
			if inst:IsA("BasePart") then
				partCount += 1
				if inst.CanQuery or inst.CanCollide or inst.CanTouch then
					allInert = false
				end
				if inst.Material == Enum.Material.Neon and config ~= nil and inst.Color == config.tracerColor then
					neonAccentFound = true
				end
			end
		end
		check(`{weaponId}: has parts (handle + body)`, partCount >= 3, { parts = partCount })
		check(`{weaponId}: all parts inert (CanQuery/CanCollide/CanTouch=false)`, allInert)
		check(`{weaponId}: neon accent uses tracerColor`, neonAccentFound)

		-- Every non-handle part welded to the Handle.
		local allWelded = true
		if handle ~= nil and handle:IsA("BasePart") then
			for _, inst in tool:GetDescendants() do
				if inst:IsA("BasePart") and inst ~= handle then
					local welded = false
					for _, weld in handle:GetChildren() do
						if weld:IsA("WeldConstraint") and weld.Part0 == handle and weld.Part1 == inst then
							welded = true
							break
						end
					end
					if not welded then
						allWelded = false
					end
				end
			end
		end
		check(`{weaponId}: all parts welded to Handle`, allWelded)
	end

	-- Cleanup: never leave test tools in workspace.
	for _, tool in createdTools do
		tool:Destroy()
	end

	local okUnknown = pcall(WeaponVisuals.build, "NotAWeapon")
	check("unknown weaponId throws", okUnknown == false)

	local builtAll = WeaponVisuals.buildAll()
	local builtCount = 0
	for _, tool in builtAll do
		builtCount += 1
		tool:Destroy()
	end
	check("buildAll returns 6 tools", builtCount == 6, { count = builtCount })

	-- =====================================================================
	-- 2) TracerService — polyline / pointAt / directionAt (trail math)
	-- =====================================================================
	local function seg(startX, startY, startZ, finishX, finishY, finishZ, bounces)
		return {
			start = Vector3.new(startX, startY, startZ),
			finish = Vector3.new(finishX, finishY, finishZ),
			bouncesBefore = bounces or 0,
		} :: any
	end

	local pts1, cum1 = TracerService.buildPolyline({ seg(0, 0, 0, 10, 0, 0) })
	check("polyline single: 2 points", #pts1 == 2)
	check("polyline single: cum total", cum1[2] == 10, { cum = cum1[2] })
	check("pointAt start", TracerService.pointAt(pts1, cum1, 0) == Vector3.zero)
	check("pointAt mid", TracerService.pointAt(pts1, cum1, 5) == Vector3.new(5, 0, 0))
	check("pointAt end", TracerService.pointAt(pts1, cum1, 10) == Vector3.new(10, 0, 0))
	check("pointAt clamps beyond end", TracerService.pointAt(pts1, cum1, 99) == Vector3.new(10, 0, 0))
	check("directionAt single leg", TracerService.directionAt(pts1, cum1, 5) == Vector3.new(1, 0, 0))

	local pts2, cum2 = TracerService.buildPolyline({
		seg(0, 0, 0, 5, 0, 0),
		seg(5, 0, 0, 5, 0, 5, 1),
	})
	check("polyline bounce: 3 points", #pts2 == 3)
	check("polyline bounce: cum total", cum2[3] == 10, { cum = cum2[3] })
	check("pointAt corner", TracerService.pointAt(pts2, cum2, 5) == Vector3.new(5, 0, 0))
	check("pointAt second leg", TracerService.pointAt(pts2, cum2, 7.5) == Vector3.new(5, 0, 2.5))
	check("directionAt leg 1", TracerService.directionAt(pts2, cum2, 2) == Vector3.new(1, 0, 0))
	check("directionAt leg 2", TracerService.directionAt(pts2, cum2, 8) == Vector3.new(0, 0, 1))

	local emptyPts, emptyCum = TracerService.buildPolyline({})
	check("polyline empty", #emptyPts == 0 and #emptyCum == 0)

	local pts3, cum3 = TracerService.buildPolyline({
		seg(0, 0, 0, 0, 0, 0),
		seg(0, 0, 0, 3, 0, 0),
	})
	check("directionAt skips degenerate zero leg", TracerService.directionAt(pts3, cum3, 0) == Vector3.new(1, 0, 0))

	check(
		"trail constants positive",
		TracerService.TRAIL_LENGTH > 0 and TracerService.BULLET_SIZE > 0 and TracerService.IMPACT_LIFE > 0
	)

	-- =====================================================================
	-- 3) WeaponService — Backpack integration (Solo Play has a local player)
	-- =====================================================================
	local player = Players:GetPlayers()[1]
	if player ~= nil then
		-- WeaponVisualService may auto-equip one Tool into Character, so a
		-- weapon Tool is owned whether it is in Backpack or equipped.
		local function findOwnedTool(weaponId)
			local backpack = player:FindFirstChildOfClass("Backpack")
			local inBp = backpack ~= nil and backpack:FindFirstChild(weaponId) or nil
			if inBp ~= nil and inBp:IsA("Tool") then
				return inBp
			end
			local char = player.Character
			local inChar = char ~= nil and char:FindFirstChild(weaponId) or nil
			if inChar ~= nil and inChar:IsA("Tool") then
				return inChar
			end
			return nil
		end

		local function countOwnedTools()
			local total = 0
			for weaponId in WeaponConfig do
				if findOwnedTool(weaponId) ~= nil then
					total += 1
				end
			end
			return total
		end

		local function totalWeaponToolInstances()
			local total = 0
			local backpack = player:FindFirstChildOfClass("Backpack")
			local char = player.Character
			for _, container in { backpack, char } do
				if container ~= nil then
					for _, child in container:GetChildren() do
						if child:IsA("Tool") and WeaponConfig[child.Name] ~= nil then
							total += 1
						end
					end
				end
			end
			return total
		end

		local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
		if hum ~= nil then
			hum:UnequipTools()
		end
		WeaponService._ensureTools(player)
		local backpack = player:FindFirstChildOfClass("Backpack")

		local found = countOwnedTools()
		local muzzlesOk = true
		for weaponId in WeaponConfig do
			local tool = findOwnedTool(weaponId)
			if tool ~= nil and WeaponVisuals.getMuzzle(tool :: Tool) == nil then
				muzzlesOk = false
			end
		end
		check("player owns all 6 weapon tools (Backpack or equipped)", found == 6 and backpack ~= nil, { found = found })
		check("backpack tools have muzzles", muzzlesOk)

		WeaponService._ensureTools(player)
		check("ensureTools is idempotent (no duplicates)",
			countOwnedTools() == 6 and totalWeaponToolInstances() == 6, {
				owned = countOwnedTools(),
				instances = totalWeaponToolInstances(),
			})

		local victim = findOwnedTool("Corner")
		if victim ~= nil then
			victim:Destroy()
		end
		WeaponService._ensureTools(player)
		check("ensureTools recreates a destroyed tool",
			backpack ~= nil and backpack:FindFirstChild("Corner") ~= nil and countOwnedTools() == 6)
	else
		check("local player exists for backpack test", false, "no players in Play")
	end

	-- =====================================================================
	-- 4) Arena decoration must NOT touch ballistics
	-- =====================================================================
	ArenaLayout.build(workspace)
	local arena = workspace:FindFirstChild(ArenaLayout.NAME)
	check("arena rebuilds with decoration", arena ~= nil)

	if arena ~= nil then
		local decorOk = true
		local decorCount = 0
		for _, inst in arena:GetDescendants() do
			if inst:IsA("BasePart") then
				local n = inst.Name
				local isDecor = n:match("^LaneStrip") ~= nil
					or n:match("^Trim") ~= nil
					or n:match("^DividerAccent") ~= nil
					or n:match("^Fixture_") ~= nil
					or n:match("^Hazard_") ~= nil
					or n:match("^PanelBand") ~= nil
					or n:match("^SpawnGlow") ~= nil
				if isDecor then
					decorCount += 1
					if inst.CanQuery or inst.CanCollide or inst.CanTouch then
						decorOk = false
					end
				end
			end
		end
		check("decoration parts exist (>= 40)", decorCount >= 40, { count = decorCount })
		check("decoration parts are all inert", decorOk)

		local ricochetCount = #CollectionService:GetTagged(SurfaceTags.RICOCHET_TAG)
		local absorbCount = #CollectionService:GetTagged(SurfaceTags.ABSORB_TAG)
		check("ricochet surfaces preserved", ricochetCount >= 10, { n = ricochetCount })
		check("absorb surfaces preserved", absorbCount >= 4, { n = absorbCount })

		-- Raycast across the exterior lane at y=5 toward the east wall:
		-- must hit a ricochet-tagged wall, never a decoration part.
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = if player ~= nil and player.Character ~= nil
			then { player.Character }
			else {}
		params.RespectCanCollide = true

		local result = workspace:Raycast(Vector3.new(33, 5, 0), Vector3.new(1, 0, 0) * 100, params)
		check("lane raycast hits something", result ~= nil)
		if result ~= nil then
			check("lane raycast hits a ricochet-tagged surface", SurfaceTags.isRicochet(result.Instance), {
				hit = result.Instance.Name,
			})
			local hitName = result.Instance.Name
			check(
				"lane raycast hit is not decoration",
				not hitName:match("^Trim") and not hitName:match("^DividerAccent") and not hitName:match("^Fixture_"),
				{ hit = hitName }
			)
		end

		local fixtures = 0
		for _, inst in arena:GetDescendants() do
			if inst:IsA("PointLight") and inst.Parent ~= nil and inst.Parent:IsA("BasePart")
				and inst.Parent.Name:match("^Fixture_") then
				fixtures += 1
			end
		end
		check("6 ceiling fixtures with lights", fixtures == 6, { n = fixtures })
	end

	-- =====================================================================
	-- 5) WeaponConfig invariants the moving bullet relies on
	-- =====================================================================
	local configOk = true
	for _, config in WeaponConfig do
		if config.projectileSpeed <= 0 or config.tracerColor == nil or config.magazineSize <= 0 then
			configOk = false
		end
	end
	check("weapon configs support bullet travel (speed/color/mag)", configOk)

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