--!strict
-- InputService — controles de jogo via Input Action System
-- (InputContext -> InputAction -> InputBinding), a substituição recomendada
-- multiplataforma para UserInputService.InputBegan.
--
-- Um manipulador por ação cobre teclado, gamepad e toque:
--   Fire         MouseLeftButton | ButtonR2   | botão na tela (toque)
--   Reload       R               | DPadUp     | botão na tela (toque)
--   Scoreboard   Tab (segurar)    | ButtonSelect (segurar)
--   Weapon1-6    One..Six        (seleção direta no teclado)
--   PrevWeapon / NextWeapon      ButtonL1 / ButtonR1 (ciclo no gamepad)
--
-- Os botões de toque são criados pelo HudService e passados via `touchButtons`
-- para que os InputBindings possam controlá-los com UIButton.

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

local InputService = {}

export type InputHandlers = {
	onFire: () -> (),
	onReload: (weaponIdHint: string?) -> (),
	onWeaponSelected: (index: number) -> (),
	onWeaponCycle: (delta: number) -> (),
	onGrenade: (() -> ())?,
	onScoreboard: ((pressed: boolean) -> ())?,
	getFireRate: (() -> number)?,
	touchButtons: { fire: TextButton?, reload: TextButton? }?,
}

local WEAPON_KEYS = {
	{ key = Enum.KeyCode.One, index = 1 },
	{ key = Enum.KeyCode.Two, index = 2 },
	{ key = Enum.KeyCode.Three, index = 3 },
	{ key = Enum.KeyCode.Four, index = 4 },
	{ key = Enum.KeyCode.Five, index = 5 },
	{ key = Enum.KeyCode.Six, index = 6 },
}

local function makeAction(context: Instance, name: string, actionType: Enum.InputActionType): InputAction
	local action = Instance.new("InputAction")
	action.Name = name
	action.Type = actionType
	action.Parent = context
	return action
end

local function bindKeyCode(action: InputAction, keyCode: Enum.KeyCode): InputBinding
	local binding = Instance.new("InputBinding")
	binding.KeyCode = keyCode
	binding.Parent = action
	return binding
end

local function bindUIButton(action: InputAction, button: GuiObject?): InputBinding?
	if button == nil then
		return nil
	end

	local binding = Instance.new("InputBinding")
	binding.UIButton = button
	binding.Parent = action
	return binding
end

--[[
	Creates the PlayContext under the local player's PlayerScripts and wires
	handlers. Returns the context so other systems can disable it (menus etc).
]]
function InputService.init(handlers: InputHandlers): InputContext
	local player = Players.LocalPlayer

	local context = Instance.new("InputContext")
	context.Name = "PlayContext"
	context.Priority = 1000

	-- Fire (auto-fire while held) ----------------------------------------
	local fire = makeAction(context, "Fire", Enum.InputActionType.Bool)
	bindKeyCode(fire, Enum.KeyCode.MouseLeftButton) -- keyboard + mouse
	bindKeyCode(fire, Enum.KeyCode.ButtonR2) -- gamepad trigger
	if handlers.touchButtons then
		bindUIButton(fire, handlers.touchButtons.fire)
	end

	-- Holding fire keeps shooting at the weapon's cadence; releasing stops.
	-- The server still validates and rate-limits every single shot.
	local fireHeld = false
	local fireLoopToken = 0
	fire.Pressed:Connect(function()
		handlers.onFire()
		if fireHeld then
			return
		end
		fireHeld = true
		fireLoopToken += 1
		local myToken = fireLoopToken
		task.spawn(function()
			while fireHeld and fireLoopToken == myToken do
				local rate = 0.5
				if handlers.getFireRate ~= nil then
					local ok, r = pcall(handlers.getFireRate)
					if ok and type(r) == "number" and r > 0.05 then
						rate = r
					end
				end
				task.wait(rate)
				if fireHeld and fireLoopToken == myToken then
					handlers.onFire()
				end
			end
		end)
	end)
	fire.Released:Connect(function()
		fireHeld = false
	end)

	-- Reload / magazine inspection ---------------------------------------
	local reload = makeAction(context, "Reload", Enum.InputActionType.Bool)
	bindKeyCode(reload, Enum.KeyCode.R)
	bindKeyCode(reload, Enum.KeyCode.DPadUp)
	if handlers.touchButtons then
		bindUIButton(reload, handlers.touchButtons.reload)
	end
	reload.Pressed:Connect(function()
		handlers.onReload(nil)
	end)

	-- Scoreboard (hold Tab / ButtonSelect) --------------------------------
	if handlers.onScoreboard ~= nil then
		local onScoreboard = handlers.onScoreboard :: (boolean) -> ()
		local scoreboard = makeAction(context, "Scoreboard", Enum.InputActionType.Bool)
		bindKeyCode(scoreboard, Enum.KeyCode.Tab)
		bindKeyCode(scoreboard, Enum.KeyCode.ButtonSelect)
		scoreboard.Pressed:Connect(function()
			onScoreboard(true)
		end)
		scoreboard.Released:Connect(function()
			onScoreboard(false)
		end)

		-- Never leave the scoreboard stuck open if the window loses focus.
		UserInputService.WindowFocusReleased:Connect(function()
			onScoreboard(false)
		end)
	end

	-- Direct weapon select (keyboard) ------------------------------------
	for _, entry in WEAPON_KEYS do
		local action = makeAction(context, "Weapon" .. entry.index, Enum.InputActionType.Bool)
		bindKeyCode(action, entry.key)
		local index = entry.index
		action.Pressed:Connect(function()
			handlers.onWeaponSelected(index)
		end)
	end

	-- Weapon cycle (gamepad) ---------------------------------------------
	local prevWeapon = makeAction(context, "PrevWeapon", Enum.InputActionType.Bool)
	bindKeyCode(prevWeapon, Enum.KeyCode.ButtonL1)
	prevWeapon.Pressed:Connect(function()
		handlers.onWeaponCycle(-1)
	end)

	local nextWeapon = makeAction(context, "NextWeapon", Enum.InputActionType.Bool)
	bindKeyCode(nextWeapon, Enum.KeyCode.ButtonR1)
	nextWeapon.Pressed:Connect(function()
		handlers.onWeaponCycle(1)
	end)

	-- Weapon cycle (right mouse button tap). First person (LockFirstPerson +
	-- mouse lock) leaves RMB free — no default camera function uses it — so a
	-- tap cycles to the next weapon (Sprint 5 request).
	local cycleRmb = makeAction(context, "CycleWeaponRmb", Enum.InputActionType.Bool)
	bindKeyCode(cycleRmb, Enum.KeyCode.MouseRightButton)
	cycleRmb.Pressed:Connect(function()
		handlers.onWeaponCycle(1)
	end)

	-- Rainbow grenade (Sprint 6): G key / gamepad ButtonX.
	if handlers.onGrenade ~= nil then
		local onGrenade = handlers.onGrenade
		local grenade = makeAction(context, "ThrowGrenade", Enum.InputActionType.Bool)
		bindKeyCode(grenade, Enum.KeyCode.G)
		bindKeyCode(grenade, Enum.KeyCode.ButtonX)
		grenade.Pressed:Connect(function()
			onGrenade()
		end)
	end

	context.Parent = player:WaitForChild("PlayerScripts")

	return context
end

return InputService
