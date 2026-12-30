--!strict
-- WeaponService — grants the six visual weapon Tools to each player's
-- Backpack on every spawn (Sprint 5).
--
-- Purely visual: these Tools never fire by themselves (no Activated handler);
-- combat stays server-authoritative in ProjectileService + AntiCheat via the
-- RequestFire remote. Equipping is a client decision (WeaponVisualService),
-- and equipping replicates, so every player sees each other's weapons.
--
-- Idempotent per spawn: a Tool already in the Backpack OR currently equipped
-- on the character is kept (equipping moves it out of the Backpack, so checking
-- only the Backpack would create duplicate Tools); only missing ones are built.

local Players = game:GetService("Players")

local bulletBounce = game:GetService("ReplicatedStorage"):WaitForChild("BulletBounce")
local WeaponConfig = require(bulletBounce:WaitForChild("Modules"):WaitForChild("WeaponConfig"))
local WeaponVisuals = require(bulletBounce:WaitForChild("Modules"):WaitForChild("WeaponVisuals"))

local LifecycleService = require(script.Parent:WaitForChild("LifecycleService"))

local WeaponService = {}

local initialized = false

local function ensureTools(player: Player): ()
	local backpack = player:FindFirstChildOfClass("Backpack")
	if backpack == nil then
		backpack = player:WaitForChild("Backpack", 5)
	end
	if backpack == nil or player.Parent == nil then
		return
	end

	for weaponId in WeaponConfig do
		if player.Parent == nil then
			return
		end
		local character = player.Character
		local inBackpack = backpack:FindFirstChild(weaponId :: string)
		local inCharacter = if character ~= nil
			then character:FindFirstChild(weaponId :: string)
			else nil
		local hasTool = (inBackpack ~= nil and inBackpack:IsA("Tool"))
			or (inCharacter ~= nil and inCharacter:IsA("Tool"))
		if not hasTool then
			local ok, tool = pcall(WeaponVisuals.build, weaponId :: string)
			if ok and tool ~= nil then
				(tool :: Tool).Parent = backpack
			elseif not ok then
				warn(`[BulletBounce] failed to build weapon tool {weaponId}: {tool}`)
			end
		end
	end
end

function WeaponService.init(): ()
	if initialized then
		return
	end
	initialized = true

	LifecycleService.addCharacterSpawnedListener(function(player: Player, _character: Model)
		task.spawn(ensureTools, player)
	end)

	-- Players who joined before this service initialized.
	for _, player in Players:GetPlayers() do
		task.spawn(ensureTools, player)
	end
end

-- Exposed for the Sprint 5 test suite (dev/sprint5-test.luau).
WeaponService._ensureTools = ensureTools

return WeaponService