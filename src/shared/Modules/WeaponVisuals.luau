--!strict
-- WeaponVisuals — builds the six visual weapon Tools from parts (Sprint 5/7).
--
-- Shared module: the server creates one Tool per weapon in each player's
-- Backpack (WeaponService); the client equips the selected one and reads the
-- Muzzle attachment for tracer/flash origins.
--
-- Ballistics are NEVER affected: every weapon part is CanQuery=false /
-- CanCollide=false / CanTouch=false, so raycasts and movement ignore the gun
-- entirely. Combat stays in ProjectileService + AntiCheat (RequestFire).
--
-- Models are stylized color-blocked guns along the +Z axis (muzzle at +Z),
-- grip (Handle) at the origin. Per-weapon Grip/GripPos tune the first-person
-- hold.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local bulletBounce = ReplicatedStorage:WaitForChild("BulletBounce")
local WeaponConfig = require(bulletBounce:WaitForChild("Modules"):WaitForChild("WeaponConfig"))

local WeaponVisuals = {}

WeaponVisuals.MUZZLE_NAME = "Muzzle"
WeaponVisuals.WEAPON_IDS = { "Corner", "BankShot", "Skipper", "Mirror", "ShrinkRay", "FreezeGun" }

local COLOR_BODY = Color3.fromRGB(52, 56, 64)
local COLOR_DARK = Color3.fromRGB(34, 36, 42)
local COLOR_METAL = Color3.fromRGB(128, 138, 150)

type PartSpec = {
	name: string,
	shape: "box" | "cylinder",
	size: Vector3, -- box: full size; cylinder: (diameter, length, diameter)
	cframe: CFrame, -- relative to the Handle
	material: Enum.Material,
	color: Color3,
}

type WeaponSpec = {
	grip: CFrame,
	gripPos: Vector3,
	handleSize: Vector3,
	handleCFrame: CFrame,
	parts: { PartSpec },
	muzzle: CFrame, -- relative to the Handle
}

-- Barrel cylinders lie along +Z: rotate the default Y-axis cylinder 90 deg
-- around X.
local function barrel(radius: number, length: number, position: Vector3): CFrame
	return CFrame.new(position) * CFrame.Angles(math.rad(90), 0, 0)
end

local SPECS: { [string]: WeaponSpec } = {
	Corner = {
		grip = CFrame.new(),
		gripPos = Vector3.zero,
		handleSize = Vector3.new(0.6, 1.4, 0.7),
		handleCFrame = CFrame.new(0, -0.5, -0.5),
		parts = {
			{ name = "Slide", shape = "box", size = Vector3.new(0.55, 0.55, 2.2), cframe = CFrame.new(0, 0.35, 0.2), material = Enum.Material.Metal, color = COLOR_BODY },
			{ name = "AccentStripe", shape = "box", size = Vector3.new(0.57, 0.12, 1.6), cframe = CFrame.new(0, 0.62, 0.2), material = Enum.Material.Neon, color = COLOR_DARK }, -- accent set below
			{ name = "Barrel", shape = "cylinder", size = Vector3.new(0.24, 0.5, 0.24), cframe = barrel(0.12, 0.5, Vector3.new(0, 0.35, 1.45)), material = Enum.Material.Metal, color = COLOR_METAL },
		},
		muzzle = CFrame.new(0, 0.35, 1.75),
	},
	BankShot = {
		grip = CFrame.new(),
		gripPos = Vector3.zero,
		handleSize = Vector3.new(0.6, 1.4, 0.7),
		handleCFrame = CFrame.new(0, -0.5, -0.7),
		parts = {
			{ name = "Receiver", shape = "box", size = Vector3.new(0.5, 0.6, 3.4), cframe = CFrame.new(0, 0.3, 0.1), material = Enum.Material.Metal, color = COLOR_BODY },
			{ name = "Barrel", shape = "cylinder", size = Vector3.new(0.2, 1.6, 0.2), cframe = barrel(0.1, 1.6, Vector3.new(0, 0.3, 2.3)), material = Enum.Material.Metal, color = COLOR_METAL },
			{ name = "Stock", shape = "box", size = Vector3.new(0.45, 0.7, 1.2), cframe = CFrame.new(0, 0.15, -1.9), material = Enum.Material.SmoothPlastic, color = COLOR_DARK },
			{ name = "Magazine", shape = "box", size = Vector3.new(0.4, 0.9, 0.5), cframe = CFrame.new(0, -0.35, 0.4), material = Enum.Material.SmoothPlastic, color = COLOR_DARK },
			{ name = "AccentRail", shape = "box", size = Vector3.new(0.52, 0.1, 2.4), cframe = CFrame.new(0, 0.62, 0.3), material = Enum.Material.Neon, color = COLOR_DARK },
		},
		muzzle = CFrame.new(0, 0.3, 3.15),
	},
	Skipper = {
		grip = CFrame.new(),
		gripPos = Vector3.zero,
		handleSize = Vector3.new(0.6, 1.4, 0.7),
		handleCFrame = CFrame.new(0, -0.5, -0.8),
		parts = {
			{ name = "Body", shape = "box", size = Vector3.new(0.8, 0.7, 2.6), cframe = CFrame.new(0, 0.25, 0), material = Enum.Material.Metal, color = COLOR_BODY },
			{ name = "BarrelLeft", shape = "cylinder", size = Vector3.new(0.32, 1.8, 0.32), cframe = barrel(0.16, 1.8, Vector3.new(-0.18, 0.42, 2.0)), material = Enum.Material.Metal, color = COLOR_METAL },
			{ name = "BarrelRight", shape = "cylinder", size = Vector3.new(0.32, 1.8, 0.32), cframe = barrel(0.16, 1.8, Vector3.new(0.18, 0.42, 2.0)), material = Enum.Material.Metal, color = COLOR_METAL },
			{ name = "Pump", shape = "box", size = Vector3.new(0.5, 0.4, 0.8), cframe = CFrame.new(0, -0.05, 1.1), material = Enum.Material.SmoothPlastic, color = COLOR_DARK },
			{ name = "AccentRing", shape = "box", size = Vector3.new(0.84, 0.12, 0.3), cframe = CFrame.new(0, 0.25, 1.5), material = Enum.Material.Neon, color = COLOR_DARK },
		},
		muzzle = CFrame.new(0, 0.42, 3.0),
	},
	Mirror = {
		grip = CFrame.new(),
		gripPos = Vector3.zero,
		handleSize = Vector3.new(0.6, 1.4, 0.7),
		handleCFrame = CFrame.new(0, -0.5, -1.1),
		parts = {
			{ name = "Body", shape = "box", size = Vector3.new(0.45, 0.55, 4.2), cframe = CFrame.new(0, 0.25, 0), material = Enum.Material.Metal, color = COLOR_BODY },
			{ name = "Barrel", shape = "cylinder", size = Vector3.new(0.18, 2.0, 0.18), cframe = barrel(0.09, 2.0, Vector3.new(0, 0.25, 3.0)), material = Enum.Material.Metal, color = COLOR_METAL },
			{ name = "Scope", shape = "cylinder", size = Vector3.new(0.36, 1.2, 0.36), cframe = barrel(0.18, 1.2, Vector3.new(0, 0.78, 0.4)), material = Enum.Material.SmoothPlastic, color = COLOR_DARK },
			{ name = "ScopeLens", shape = "cylinder", size = Vector3.new(0.32, 0.06, 0.32), cframe = barrel(0.16, 0.06, Vector3.new(0, 0.78, 1.02)), material = Enum.Material.Neon, color = COLOR_DARK },
			{ name = "Stock", shape = "box", size = Vector3.new(0.4, 0.6, 1.4), cframe = CFrame.new(0, 0.1, -2.5), material = Enum.Material.SmoothPlastic, color = COLOR_DARK },
		},
		muzzle = CFrame.new(0, 0.25, 4.1),
	},
	ShrinkRay = {
		-- Small sci-fi shrink ray: compact body + dish + glowing coil.
		grip = CFrame.new(),
		gripPos = Vector3.zero,
		handleSize = Vector3.new(0.55, 1.3, 0.6),
		handleCFrame = CFrame.new(0, -0.5, -0.4),
		parts = {
			{ name = "Body", shape = "box", size = Vector3.new(0.5, 0.6, 2.0), cframe = CFrame.new(0, 0.3, 0.1), material = Enum.Material.Metal, color = COLOR_BODY },
			{ name = "Coil", shape = "cylinder", size = Vector3.new(0.32, 0.9, 0.32), cframe = barrel(0.16, 0.9, Vector3.new(0, 0.3, 0.8)), material = Enum.Material.Neon, color = COLOR_DARK },
			{ name = "Dish", shape = "cylinder", size = Vector3.new(0.9, 0.12, 0.9), cframe = barrel(0.45, 0.12, Vector3.new(0, 0.3, 1.5)), material = Enum.Material.Metal, color = COLOR_METAL },
			{ name = "Barrel", shape = "cylinder", size = Vector3.new(0.16, 0.8, 0.16), cframe = barrel(0.08, 0.8, Vector3.new(0, 0.3, 1.9)), material = Enum.Material.Metal, color = COLOR_METAL },
			{ name = "Antenna", shape = "box", size = Vector3.new(0.06, 0.5, 0.06), cframe = CFrame.new(0.18, 0.8, 0.2), material = Enum.Material.Neon, color = COLOR_DARK },
		},
		muzzle = CFrame.new(0, 0.3, 2.35),
	},
	FreezeGun = {
		-- Chunky cryo blaster with a glowing coolant canister and frost nozzle.
		grip = CFrame.new(),
		gripPos = Vector3.zero,
		handleSize = Vector3.new(0.6, 1.4, 0.7),
		handleCFrame = CFrame.new(0, -0.5, -0.5),
		parts = {
			{ name = "Body", shape = "box", size = Vector3.new(0.7, 0.7, 2.0), cframe = CFrame.new(0, 0.25, 0.1), material = Enum.Material.SmoothPlastic, color = COLOR_BODY },
			{ name = "CoolantTank", shape = "cylinder", size = Vector3.new(0.9, 0.9, 0.9), cframe = CFrame.new(0, 0.55, -0.2), material = Enum.Material.Neon, color = COLOR_DARK },
			{ name = "Barrel", shape = "cylinder", size = Vector3.new(0.38, 1.4, 0.38), cframe = barrel(0.19, 1.4, Vector3.new(0, 0.25, 1.6)), material = Enum.Material.Metal, color = COLOR_METAL },
			{ name = "FrostNozzle", shape = "cylinder", size = Vector3.new(0.5, 0.2, 0.5), cframe = barrel(0.25, 0.2, Vector3.new(0, 0.25, 2.35)), material = Enum.Material.SmoothPlastic, color = COLOR_DARK },
			{ name = "Valve", shape = "box", size = Vector3.new(0.5, 0.35, 0.9), cframe = CFrame.new(0, -0.1, 0.9), material = Enum.Material.SmoothPlastic, color = COLOR_DARK },
		},
		muzzle = CFrame.new(0, 0.25, 2.5),
	},
}

local function makePart(parent: Instance, spec: PartSpec, color: Color3): BasePart
	local part = Instance.new("Part")
	part.Name = spec.name
	part.Size = spec.size
	part.CFrame = spec.cframe
	part.Material = spec.material
	part.Color = color
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	-- The gun must never interfere with raycasts, bullets or movement.
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Massless = true
	part.Parent = parent
	return part :: BasePart
end

--[[
	Builds one weapon Tool. Returns the Tool with:
	  - Handle (the grip; the hand holds this)
	  - welded decorative parts
	  - a Muzzle Attachment at the barrel tip
	Throws when weaponId is unknown.
]]
function WeaponVisuals.build(weaponId: string): Tool
	local spec = SPECS[weaponId]
	local config = WeaponConfig[weaponId]
	if spec == nil or config == nil then
		error(`WeaponVisuals: unknown weaponId {weaponId}`, 2)
	end

	local accent = config.tracerColor

	local tool = Instance.new("Tool")
	tool.Name = weaponId
	tool.RequiresHandle = true
	tool.CanBeDropped = false
	tool.ToolTip = config.name
	tool.Grip = spec.grip
	tool.GripPos = spec.gripPos

	local handle = Instance.new("Part")
	handle.Name = "Handle"
	handle.Size = spec.handleSize
	handle.CFrame = spec.handleCFrame
	handle.Material = Enum.Material.SmoothPlastic
	handle.Color = COLOR_DARK
	handle.TopSurface = Enum.SurfaceType.Smooth
	handle.BottomSurface = Enum.SurfaceType.Smooth
	handle.CanCollide = false
	handle.CanQuery = false
	handle.CanTouch = false
	handle.Massless = true
	handle.Parent = tool
	local handlePart = handle :: BasePart

	for _, partSpec in spec.parts do
		local color = if partSpec.material == Enum.Material.Neon then accent else partSpec.color
		local part = makePart(tool, partSpec, color)
		local weld = Instance.new("WeldConstraint")
		weld.Name = "Weld_" .. partSpec.name
		weld.Part0 = handlePart
		weld.Part1 = part
		weld.Parent = handlePart
	end

	local muzzle = Instance.new("Attachment")
	muzzle.Name = WeaponVisuals.MUZZLE_NAME
	muzzle.CFrame = spec.muzzle
	muzzle.Parent = handlePart

	tool.Parent = workspace -- temporary; caller reparents (Backpack/StarterPack)
	return tool
end

function WeaponVisuals.buildAll(): { [string]: Tool }
	local tools: { [string]: Tool } = {}
	for _, weaponId in WeaponVisuals.WEAPON_IDS do
		tools[weaponId] = WeaponVisuals.build(weaponId)
	end
	return tools
end

--[[
	Returns the Muzzle attachment of a weapon Tool, or nil when missing.
]]
function WeaponVisuals.getMuzzle(tool: Tool): Attachment?
	local handle = tool:FindFirstChild("Handle")
	if handle == nil or not handle:IsA("BasePart") then
		return nil
	end
	local muzzle = handle:FindFirstChild(WeaponVisuals.MUZZLE_NAME)
	if muzzle ~= nil and muzzle:IsA("Attachment") then
		return muzzle :: Attachment
	end
	return nil
end

return WeaponVisuals