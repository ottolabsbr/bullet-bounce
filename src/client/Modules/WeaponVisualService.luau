--!strict
-- WeaponVisualService — manuseio de arma em primeira pessoa (Sprint 5).
--
-- Responsabilidades:
--   - Equipar a Tool da arma selecionada (teclas 1-6, botão direito do mouse,
--     LB/RB do gamepad ou clique na barra de armas do HUD) e reequipá-la
--     a cada renascimento.
--   - Expor a posição mundial da boca do cano da arma equipada para que os
--     tiros saiam da arma em vez da câmera ("a bala sai da arma").
--   - Tocar um breve clarão de boca (esfera neon + PointLight) ao atirar.
--
-- As Tools são concedidas no servidor (WeaponService, Backpack);
-- este módulo apenas as equipa e lê. Equipar replica, então outros
-- jogadores veem a arma na mão do atirador.

local Players = game:GetService("Players")

local bulletBounce = game:GetService("ReplicatedStorage"):WaitForChild("BulletBounce")
local WeaponVisuals = require(bulletBounce:WaitForChild("Modules"):WaitForChild("WeaponVisuals"))
local WeaponConfig = require(bulletBounce:WaitForChild("Modules"):WaitForChild("WeaponConfig"))

local WeaponVisualService = {}

local player = Players.LocalPlayer

local currentWeaponId = "Corner"
local equippedTool: Tool? = nil
local flashFolder: Folder? = nil
local initialized = false

local FLASH_LIFETIME = 0.06

local function findTool(weaponId: string): Tool?
	local backpack = player:FindFirstChildOfClass("Backpack")
	local fromBackpack = backpack and backpack:FindFirstChild(weaponId)
	if fromBackpack ~= nil and fromBackpack:IsA("Tool") then
		return fromBackpack :: Tool
	end

	local character = player.Character
	local fromCharacter = character and character:FindFirstChild(weaponId)
	if fromCharacter ~= nil and fromCharacter:IsA("Tool") then
		return fromCharacter :: Tool
	end

	return nil
end

local function getHumanoid(): Humanoid?
	local character = player.Character
	if character == nil or character.Parent == nil then
		return nil
	end
	return character:FindFirstChildOfClass("Humanoid")
end

local function equipCurrent(): ()
	local humanoid = getHumanoid()
	if humanoid == nil or humanoid.Health <= 0 then
		return
	end

	local tool = findTool(currentWeaponId)
	if tool == nil then
		return
	end

	humanoid:UnequipTools()
	humanoid:EquipTool(tool)
	equippedTool = tool
end

local function getFlashFolder(): Folder
	local existing = flashFolder
	if existing ~= nil and existing.Parent ~= nil then
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = "BulletBounceFlashes"
	folder.Parent = workspace
	flashFolder = folder
	return folder
end

--[[
	Selects and equips `weaponId`. Safe to call before the character/Tools
	exist (the CharacterAdded hook re-equips later).
]]
function WeaponVisualService.selectWeapon(weaponId: string): ()
	if WeaponConfig[weaponId] == nil then
		return
	end
	currentWeaponId = weaponId
	equipCurrent()
end

function WeaponVisualService.getCurrentWeapon(): string
	return currentWeaponId
end

--[[
	World position of the equipped weapon's muzzle, or nil when no weapon is
	equipped/replicated yet. Callers fall back to the camera position.
]]
function WeaponVisualService.getMuzzlePosition(): Vector3?
	local tool = equippedTool
	if tool == nil or tool.Parent == nil then
		-- The equipped tool may have been destroyed with the old character.
		local refreshed = findTool(currentWeaponId)
		if refreshed ~= nil and refreshed.Parent ~= nil and refreshed:FindFirstChildWhichIsA("Humanoid") == nil then
			local character = player.Character
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			if humanoid ~= nil and humanoid.Health > 0 then
				humanoid:EquipTool(refreshed)
				equippedTool = refreshed
				tool = refreshed
			end
		end
		if tool == nil or tool.Parent == nil then
			return nil
		end
	end

	local muzzle = WeaponVisuals.getMuzzle(tool)
	if muzzle == nil then
		return nil
	end
	return muzzle.WorldCFrame.Position
end

--[[
	Short neon flash + light at the muzzle. Called by the client on every
	local shot (the visual trail originates here too).
]]
function WeaponVisualService.playMuzzleFlash(): ()
	local muzzlePosition = WeaponVisualService.getMuzzlePosition()
	if muzzlePosition == nil then
		return
	end

	local config = WeaponConfig[currentWeaponId]
	if config == nil then
		return
	end

	local flash = Instance.new("Part")
	flash.Name = "MuzzleFlash"
	flash.Shape = Enum.PartType.Ball
	flash.Size = Vector3.one * 0.3
	flash.Material = Enum.Material.Neon
	flash.Color = config.tracerColor
	flash.CanCollide = false
	flash.CanQuery = false
	flash.CanTouch = false
	flash.CFrame = CFrame.new(muzzlePosition)
	flash.Parent = getFlashFolder()

	local light = Instance.new("PointLight")
	light.Color = config.tracerColor
	light.Brightness = 3
	light.Range = 10
	light.Parent = flash

	task.delay(FLASH_LIFETIME, function()
		flash:Destroy()
	end)
end

--[[
	Wires respawn re-equipping. Call once at client startup.
]]
function WeaponVisualService.init(): ()
	if initialized then
		return
	end
	initialized = true

	player.CharacterAdded:Connect(function(character: Model)
		task.spawn(function()
			local humanoid = character:WaitForChild("Humanoid", 10)
			if humanoid == nil then
				return
			end

			-- The server grants the Backpack Tools on spawn; wait (bounded)
			-- for the current weapon to replicate before equipping.
			local deadline = os.clock() + 5
			local tool = findTool(currentWeaponId)
			while tool == nil and os.clock() < deadline do
				task.wait(0.1)
				tool = findTool(currentWeaponId)
			end

			equippedTool = nil
			if tool ~= nil and character.Parent ~= nil and humanoid.Health > 0 then
				humanoid:UnequipTools()
				humanoid:EquipTool(tool)
				equippedTool = tool
			end
		end)
	end)

	-- Adopt an already-existing character (client started after spawn).
	task.spawn(function()
		local deadline = os.clock() + 5
		while os.clock() < deadline do
			local tool = findTool(currentWeaponId)
			if tool ~= nil then
				equipCurrent()
				return
			end
			task.wait(0.2)
		end
	end)
end

return WeaponVisualService