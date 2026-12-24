--!strict
-- HudService — minimalist HUD (design doc section 5).
--
-- Elements:
--   Crosshair      center; turns green when the aimed surface ricochets
--   Ammo label     HIDDEN by default; magazine inspection (R) shows it 2s
--   Ricochet hint  weapon name + max ricochets, bottom center
--   Damage edges   red screen edges flash when the local player is hit
--   Touch buttons  fire/reload on-screen buttons, only for Touch input
--
-- No minimap, no permanent ammo counter: scarcity is the point.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local bulletBounce = ReplicatedStorage:WaitForChild("BulletBounce")
local SurfaceTags = require(bulletBounce:WaitForChild("Modules"):WaitForChild("SurfaceTags"))
local WeaponConfig = require(bulletBounce:WaitForChild("Modules"):WaitForChild("WeaponConfig"))

local HudService = {}

local CROSSHAIR_COLOR_DEFAULT = Color3.fromRGB(235, 235, 235)
local CROSSHAIR_COLOR_RICOCHET = Color3.fromRGB(90, 255, 140)
local CROSSHAIR_UPDATE_INTERVAL = 0.12

local player = Players.LocalPlayer
local camera = workspace.CurrentCamera

local ammoLabel: TextLabel? = nil
local weaponLabel: TextLabel? = nil
local crosshairParts: { Frame }? = nil
local damageEdges: { Frame } = {}
local touchFireButton: TextButton? = nil
local touchReloadButton: TextButton? = nil

local hideAmmoToken = 0

local function makeFrame(name: string, parent: GuiObject, size: UDim2, position: UDim2, color: Color3): Frame
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.AnchorPoint = Vector2.new(0.5, 0.5)
	frame.Size = size
	frame.Position = position
	frame.BackgroundColor3 = color
	frame.BorderSizePixel = 0
	frame.Parent = parent
	return frame
end

local function makeLabel(name: string, parent: GuiObject, position: UDim2, size: UDim2): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Size = size
	label.Position = position
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamMedium
	label.TextSize = 18
	label.TextColor3 = Color3.fromRGB(235, 235, 235)
	label.TextStrokeTransparency = 0.6
	label.Text = ""
	label.Parent = parent
	return label
end

local function buildCrosshair(root: ScreenGui): ()
	local container = Instance.new("Frame")
	container.Name = "Crosshair"
	container.AnchorPoint = Vector2.new(0.5, 0.5)
	container.Size = UDim2.fromOffset(40, 40)
	container.Position = UDim2.fromScale(0.5, 0.5)
	container.BackgroundTransparency = 1
	container.Parent = root

	local parts = {}
	local thickness = 2
	local gap = 5
	local length = 9

	-- horizontal left / right, vertical top / bottom (offsets in pixels)
	local specs = {
		{ size = UDim2.fromOffset(length, thickness), dx = -(gap + length / 2), dy = 0 },
		{ size = UDim2.fromOffset(length, thickness), dx = gap + length / 2, dy = 0 },
		{ size = UDim2.fromOffset(thickness, length), dx = 0, dy = -(gap + length / 2) },
		{ size = UDim2.fromOffset(thickness, length), dx = 0, dy = gap + length / 2 },
	}

	for i, spec in specs do
		local bar = Instance.new("Frame")
		bar.Name = "Bar" .. i
		bar.AnchorPoint = Vector2.new(0.5, 0.5)
		bar.Size = spec.size
		bar.Position = UDim2.fromOffset(20 + spec.dx, 20 + spec.dy)
		bar.BackgroundColor3 = CROSSHAIR_COLOR_DEFAULT
		bar.BorderSizePixel = 0
		bar.Parent = container
		table.insert(parts, bar)
	end

	crosshairParts = parts
end

local function buildDamageEdges(root: ScreenGui): ()
	damageEdges = {}

	local thickness = UDim2.fromScale(0.06, 1)
	local thicknessH = UDim2.fromScale(1, 0.06)

	local specs = {
		{ size = thicknessH, position = UDim2.fromScale(0.5, 0.03) },
		{ size = thicknessH, position = UDim2.fromScale(0.5, 0.97) },
		{ size = thickness, position = UDim2.fromScale(0.03, 0.5) },
		{ size = thickness, position = UDim2.fromScale(0.97, 0.5) },
	}

	for i, spec in specs do
		local edge = makeFrame("DamageEdge" .. i, root, spec.size, spec.position, Color3.fromRGB(200, 20, 20))
		edge.BackgroundTransparency = 1
		local gradient = Instance.new("UIGradient")
		gradient.Rotation = 90
		gradient.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.2),
			NumberSequenceKeypoint.new(0.5, 0.75),
			NumberSequenceKeypoint.new(1, 0.2),
		})
		gradient.Parent = edge
		table.insert(damageEdges, edge)
	end
end

local function buildTouchButtons(root: ScreenGui): ()
	local fire = Instance.new("TextButton")
	fire.Name = "TouchFire"
	fire.AnchorPoint = Vector2.new(0.5, 0.5)
	fire.Size = UDim2.fromOffset(110, 110)
	fire.Position = UDim2.new(1, -90, 1, -110)
	fire.BackgroundColor3 = Color3.fromRGB(30, 30, 30)
	fire.BackgroundTransparency = 0.35
	fire.Text = "FOGO"
	fire.TextColor3 = Color3.fromRGB(255, 255, 255)
	fire.Font = Enum.Font.GothamBold
	fire.TextSize = 20
	fire.Visible = false
	fire.Parent = root
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.5, 0)
	corner.Parent = fire
	touchFireButton = fire

	local reload = Instance.new("TextButton")
	reload.Name = "TouchReload"
	reload.AnchorPoint = Vector2.new(0.5, 0.5)
	reload.Size = UDim2.fromOffset(70, 70)
	reload.Position = UDim2.new(1, -90, 1, -220)
	reload.BackgroundColor3 = Color3.fromRGB(30, 30, 30)
	reload.BackgroundTransparency = 0.35
	reload.Text = "PENTE"
	reload.TextColor3 = Color3.fromRGB(255, 255, 255)
	reload.Font = Enum.Font.GothamBold
	reload.TextSize = 14
	reload.Visible = false
	reload.Parent = root
	local reloadCorner = Instance.new("UICorner")
	reloadCorner.CornerRadius = UDim.new(0.5, 0)
	reloadCorner.Parent = reload
	touchReloadButton = reload

	local function updateVisibility(): ()
		local isTouch = UserInputService.PreferredInput == Enum.PreferredInput.Touch
		fire.Visible = isTouch
		reload.Visible = isTouch
	end

	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(updateVisibility)
	updateVisibility()
end

local function startCrosshairTracker(): ()
	task.spawn(function()
		local rayParams = RaycastParams.new()
		rayParams.FilterType = Enum.RaycastFilterType.Exclude

		while camera ~= nil do
			local parts = crosshairParts
			if parts ~= nil then
				local viewportSize = camera.ViewportSize
				local ray = camera:ViewportPointToRay(viewportSize.X / 2, viewportSize.Y / 2)

				rayParams.FilterDescendantsInstances = { player.Character }
				local result = workspace:Raycast(ray.Origin, ray.Direction * 60, rayParams)

				local color = CROSSHAIR_COLOR_DEFAULT
				if result ~= nil and SurfaceTags.isRicochet(result.Instance) then
					color = CROSSHAIR_COLOR_RICOCHET
				end

				for _, bar in parts do
					if bar.BackgroundColor3 ~= color then
						bar.BackgroundColor3 = color
					end
				end
			end
			task.wait(CROSSHAIR_UPDATE_INTERVAL)
		end
	end)
end

--[[
	Creates the HUD. Must run before InputService.init so the touch buttons
	exist for the UIButton bindings. Returns the buttons for input wiring.
]]
function HudService.init(): { fire: TextButton?, reload: TextButton? }
	local gui = Instance.new("ScreenGui")
	gui.Name = "BulletBounceHud"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 10
	gui.Parent = player:WaitForChild("PlayerGui")

	buildCrosshair(gui)
	buildDamageEdges(gui)
	buildTouchButtons(gui)

	ammoLabel = makeLabel("AmmoLabel", gui, UDim2.new(0.5, 0, 0.86, 0), UDim2.fromOffset(300, 30))
	-- TTK heritage: the magazine is hidden until inspected (R).
	ammoLabel.Visible = false
	weaponLabel = makeLabel("WeaponLabel", gui, UDim2.new(0.5, 0, 0.92, 0), UDim2.fromOffset(500, 24))
	weaponLabel.TextSize = 15

	startCrosshairTracker()

	return {
		fire = touchFireButton,
		reload = touchReloadButton,
	}
end

--[[
	Shows the magazine count for `seconds` (TTK-style manual inspection),
	then hides it again.
]]
function HudService.showAmmo(ammo: number, weaponId: string, seconds: number?): ()
	local label = ammoLabel
	if label == nil then
		return
	end

	hideAmmoToken += 1
	local token = hideAmmoToken

	local config = WeaponConfig[weaponId]
	label.Text = string.format("PENTE  %d / %d", ammo, config.magazineSize)
	label.Visible = true
	label.TextTransparency = 0

	task.delay(seconds or 2, function()
		if hideAmmoToken == token then
			label.Visible = false
		end
	end)
end

function HudService.setWeapon(weaponId: string): ()
	local label = weaponLabel
	if label == nil then
		return
	end

	local config = WeaponConfig[weaponId]
	label.Text = string.format("%s   ·   quiques máx: %d", config.name, config.maxRicochets)
end

function HudService.flashDamage(): ()
	local tweenInfo = TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

	for _, edge in damageEdges do
		edge.BackgroundTransparency = 1
		local tween = TweenService:Create(edge, tweenInfo, { BackgroundTransparency = 0.35 })
		tween:Play()
	end

	task.delay(0.55, function()
		for _, edge in damageEdges do
			local tween = TweenService:Create(edge, tweenInfo, { BackgroundTransparency = 1 })
			tween:Play()
		end
	end)
end

return HudService
