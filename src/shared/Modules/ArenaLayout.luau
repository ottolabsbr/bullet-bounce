--!strict
-- ArenaLayout — "The Three Lanes" greybox (design doc section 4).
--
-- Idempotent builder: calling build(workspace) replaces any existing arena
-- with the same tagged geometry. Lives in ReplicatedStorage so it can be
-- invoked by the server at runtime AND from the Studio MCP in Edit mode to
-- bake the map into the canonical place.rbxlx.

local CollectionService = game:GetService("CollectionService")
local Lighting = game:GetService("Lighting")

local bulletBounce = game:GetService("ReplicatedStorage"):WaitForChild("BulletBounce")
local SurfaceTags = require(script.Parent:WaitForChild("SurfaceTags"))

local ArenaLayout = {}

ArenaLayout.NAME = "BulletBounceArena"
ArenaLayout.CEILING_HEIGHT = 10
ArenaLayout.LANE_DIVIDER_X = 16
ArenaLayout.CROSSING_HALF_WIDTH = 8

local function makePart(
	parent: Model,
	name: string,
	size: Vector3,
	position: Vector3,
	material: Enum.Material,
	color: Color3,
	tag: string?,
	yawDegrees: number?
): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = CFrame.new(position) * CFrame.Angles(0, math.rad(yawDegrees or 0), 0)
	part.Anchored = true
	part.Material = material
	part.Color = color
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent

	if tag ~= nil then
		CollectionService:AddTag(part, tag)
	end
	return part
end

local function makeSpawn(parent: Model, name: string, position: Vector3, color: Color3): SpawnLocation
	local spawn = Instance.new("SpawnLocation")
	spawn.Name = name
	spawn.Size = Vector3.new(6, 0.6, 6)
	spawn.CFrame = CFrame.new(position)
	spawn.Anchored = true
	spawn.Neutral = true
	spawn.Enabled = true
	spawn.Duration = 0
	spawn.Material = Enum.Material.SmoothPlastic
	spawn.Color = color
	spawn.Transparency = 0.35
	spawn.Parent = parent
	return spawn
end

local function styleLighting(): ()
	Lighting.ClockTime = 21
	Lighting.Brightness = 1.5
	Lighting.Ambient = Color3.fromRGB(38, 42, 52)
	Lighting.OutdoorAmbient = Color3.fromRGB(42, 48, 60)
	Lighting.FogEnd = 180

	local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere")
	if atmosphere == nil then
		atmosphere = Instance.new("Atmosphere")
		atmosphere.Parent = Lighting
	end
	atmosphere.Density = 0.25
	atmosphere.Glare = 0.1
	atmosphere.Color = Color3.fromRGB(70, 82, 105)
end

--[[
	Builds (or replaces) the three-lane arena under `parent` (workspace).
	Returns the created Model.
]]
function ArenaLayout.build(parent: Instance): Model
	local previous = parent:FindFirstChild(ArenaLayout.NAME)
	if previous ~= nil then
		previous:Destroy()
	end

	local arena = Instance.new("Model")
	arena.Name = ArenaLayout.NAME
	arena.Parent = parent

	local concrete = Color3.fromRGB(96, 100, 108)
	local metal = Color3.fromRGB(76, 96, 112)
	local steel = Color3.fromRGB(120, 138, 152)
	local wood = Color3.fromRGB(118, 82, 52)
	local dirt = Color3.fromRGB(88, 72, 54)

	local ricochet = SurfaceTags.RICOCHET_TAG
	local absorb = SurfaceTags.ABSORB_TAG
	local ceilingHeight = ArenaLayout.CEILING_HEIGHT
	local dividerX = ArenaLayout.LANE_DIVIDER_X

	-- Shell: floor + 10-stud ceiling + four outer walls.
	makePart(arena, "Floor", Vector3.new(100, 1, 100), Vector3.new(0, -0.5, 0), Enum.Material.Concrete, concrete, ricochet)
	makePart(arena, "Ceiling", Vector3.new(100, 1, 100), Vector3.new(0, ceilingHeight + 0.5, 0), Enum.Material.Concrete, concrete, ricochet)
	makePart(arena, "WestWall", Vector3.new(1, 12, 102), Vector3.new(-50.5, 5, 0), Enum.Material.Concrete, concrete, ricochet)
	makePart(arena, "EastWall", Vector3.new(1, 12, 102), Vector3.new(50.5, 5, 0), Enum.Material.CorrodedMetal, metal, ricochet)
	makePart(arena, "NorthWall", Vector3.new(102, 12, 1), Vector3.new(0, 5, -50.5), Enum.Material.Concrete, concrete, ricochet)
	makePart(arena, "SouthWall", Vector3.new(102, 12, 1), Vector3.new(0, 5, 50.5), Enum.Material.Concrete, concrete, ricochet)

	-- Lane dividers: three legs each, leaving 16-stud crossings at z = ±12.
	local dividerSegments = {
		{ name = "SouthLeg", z = -33, length = 34 },
		{ name = "CenterLeg", z = 0, length = 16 },
		{ name = "NorthLeg", z = 33, length = 34 },
	}
	for _, seg in dividerSegments do
		makePart(
			arena,
			"InteriorDivider_" .. seg.name,
			Vector3.new(1, ceilingHeight, seg.length),
			Vector3.new(-dividerX, ceilingHeight / 2, seg.z),
			Enum.Material.Concrete,
			concrete,
			ricochet
		)
		makePart(
			arena,
			"ExteriorDivider_" .. seg.name,
			Vector3.new(1, ceilingHeight, seg.length),
			Vector3.new(dividerX, ceilingHeight / 2, seg.z),
			Enum.Material.CorrodedMetal,
			metal,
			ricochet
		)
	end

	-- Interior lane low ceiling (8 studs) for floor/ceiling ping-pong.
	makePart(
		arena,
		"CeilingBounce",
		Vector3.new(28, 0.6, 68),
		Vector3.new(-34, 8.3, 0),
		Enum.Material.Concrete,
		concrete,
		ricochet
	)

	-- 45° corner panels for intentional double-bounce geometry.
	makePart(arena, "CornerShot_Interior", Vector3.new(0.6, 8, 10), Vector3.new(-44, 4, -34), Enum.Material.CorrodedMetal, steel, ricochet, 45)
	makePart(arena, "CornerShot_Exterior", Vector3.new(0.6, 8, 10), Vector3.new(44, 4, 34), Enum.Material.CorrodedMetal, steel, ricochet, -45)
	makePart(arena, "CornerShot_Middle", Vector3.new(0.6, 8, 8), Vector3.new(0, 4, 0), Enum.Material.DiamondPlate, steel, ricochet, 45)

	-- Designated metal ricochet panels in the middle lane (with tactical rim light).
	local panelPositions = {
		Vector3.new(-7, 4, -26),
		Vector3.new(7, 4, -26),
		Vector3.new(-7, 4, 26),
		Vector3.new(7, 4, 26),
	}
	for i, position in panelPositions do
		local panel = makePart(
			arena,
			"RicochetPanel" .. i,
			Vector3.new(0.5, 8, 10),
			position,
			Enum.Material.Metal,
			steel,
			ricochet
		)

		local light = Instance.new("PointLight")
		light.Color = Color3.fromRGB(120, 190, 255)
		light.Brightness = 0.6
		light.Range = 14
		light.Parent = panel
	end

	-- Absorb traps: wood crates and dirt mound kill the ricochet.
	makePart(arena, "AbsorbZone_Interior", Vector3.new(8, 3, 8), Vector3.new(-34, 1.5, 0), Enum.Material.WoodPlanks, wood, absorb)
	makePart(arena, "AbsorbZone_Middle", Vector3.new(6, 3, 6), Vector3.new(0, 1.5, -32), Enum.Material.WoodPlanks, wood, absorb)
	makePart(arena, "AbsorbZone_Exterior", Vector3.new(8, 3, 8), Vector3.new(34, 1.5, 24), Enum.Material.WoodPlanks, wood, absorb)
	makePart(arena, "AbsorbZone_Crossing", Vector3.new(4, 2, 4), Vector3.new(0, 1, 12), Enum.Material.Mud, dirt, absorb)

	-- Psychological warfare: visually reflective, non-ballistic (no query/collision).
	local mirror = makePart(arena, "MirrorWall", Vector3.new(10, 8, 0.2), Vector3.new(0, 4, 42), Enum.Material.Foil, Color3.fromRGB(220, 230, 240))
	mirror.CanCollide = false
	mirror.CanQuery = false
	mirror.CanTouch = false
	mirror.Reflectance = 0.85
	CollectionService:AddTag(mirror, "MirrorSurface")

	-- Spawns: 84 studs apart across lanes, 0s respawn delay for quick iterations.
	makeSpawn(arena, "Spawn_Interior_South", Vector3.new(-34, 0.6, -42), Color3.fromRGB(90, 160, 220))
	makeSpawn(arena, "Spawn_Middle_South", Vector3.new(0, 0.6, -42), Color3.fromRGB(90, 160, 220))
	makeSpawn(arena, "Spawn_Exterior_South", Vector3.new(34, 0.6, -42), Color3.fromRGB(90, 160, 220))
	makeSpawn(arena, "Spawn_Interior_North", Vector3.new(-34, 0.6, 42), Color3.fromRGB(220, 120, 90))
	makeSpawn(arena, "Spawn_Middle_North", Vector3.new(0, 0.6, 42), Color3.fromRGB(220, 120, 90))
	makeSpawn(arena, "Spawn_Exterior_North", Vector3.new(34, 0.6, 42), Color3.fromRGB(220, 120, 90))

	styleLighting()
	print(`[BulletBounce] arena built: {#arena:GetChildren()} parts, ` ..
		`{ #CollectionService:GetTagged(ricochet)} ricochet, ` ..
		`{ #CollectionService:GetTagged(absorb)} absorb`)
	return arena
end

return ArenaLayout
