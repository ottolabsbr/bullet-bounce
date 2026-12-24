--!strict
-- AntiCheat — server-side shot validation.
--
-- The client only ever ASKS to shoot; every decision (cadence, ammo,
-- geometry sanity, weapon validity) lives here. Checks from the design
-- doc section 3.5, plus NaN/Inf sanitization required by roblox-security.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local bulletBounce = ReplicatedStorage:WaitForChild("BulletBounce")
local WeaponConfig = require(bulletBounce:WaitForChild("Modules"):WaitForChild("WeaponConfig"))

local AntiCheat = {}

local lastShotTime: { [Player]: number } = {}
local ammoRemaining: { [Player]: { [string]: number } } = {}

export type ValidationFailure =
	"invalid-weapon"
	| "invalid-origin"
	| "invalid-direction"
	| "origin-far-from-player"
	| "cadence"
	| "no-ammo"

local function isFiniteVector(v: any): boolean
	if typeof(v) ~= "Vector3" then
		return false
	end
	local vec = v :: Vector3
	return vec.X == vec.X -- NaN check (NaN ~= NaN)
		and vec.Y == vec.Y
		and vec.Z == vec.Z
		and vec.Magnitude < math.huge
end

function AntiCheat.onPlayerAdded(player: Player): ()
	local magazines: { [string]: number } = {}
	for weaponId, config in WeaponConfig do
		magazines[weaponId] = config.magazineSize
	end
	ammoRemaining[player] = magazines
	lastShotTime[player] = 0
end

function AntiCheat.onPlayerRemoving(player: Player): ()
	lastShotTime[player] = nil
	ammoRemaining[player] = nil
end

function AntiCheat.getAmmo(player: Player, weaponId: string): number?
	local magazines = ammoRemaining[player]
	if magazines == nil then
		return nil
	end
	return magazines[weaponId]
end

function AntiCheat.reload(player: Player, weaponId: string): ()
	local magazines = ammoRemaining[player]
	local config = WeaponConfig[weaponId]
	if magazines ~= nil and config ~= nil then
		magazines[weaponId] = config.magazineSize
	end
end

--[[
	Validates a shot request. Returns (true) when the shot may proceed,
	or (false, reason) when it must be rejected.

	The server NEVER trusts client-supplied geometry: `origin` must be close
	to the player's HumanoidRootPart and `direction` must be a sane, finite,
	(normalized) vector.
]]
function AntiCheat.validateShot(
	player: Player,
	weaponId: any,
	origin: any,
	direction: any
): (boolean, ValidationFailure?)
	if typeof(weaponId) ~= "string" or WeaponConfig[weaponId :: string] == nil then
		return false, "invalid-weapon"
	end

	if not isFiniteVector(origin) or not isFiniteVector(direction) then
		return false, "invalid-origin"
	end

	local originVec = origin :: Vector3
	local directionVec = direction :: Vector3

	-- Direction must arrive normalized (allow small float slack).
	local directionMagnitude = directionVec.Magnitude
	if directionMagnitude < 0.9 or directionMagnitude > 1.1 then
		return false, "invalid-direction"
	end

	-- Origin must be near the player's torso: nobody else's gun.
	local character = player.Character
	local rootPart = character and character:FindFirstChild("HumanoidRootPart")
	if rootPart == nil or not rootPart:IsA("BasePart") then
		return false, "origin-far-from-player"
	end

	local distance = (originVec - rootPart.Position).Magnitude
	if distance > 10 then
		return false, "origin-far-from-player"
	end

	-- Cadence: faster than the weapon allows = tampering.
	local config = WeaponConfig[weaponId :: string]
	local now = os.clock()
	local last = lastShotTime[player] or 0
	if now - last < config.fireRate * 0.9 then
		return false, "cadence"
	end

	-- Ammo: server-side counter is the only source of truth.
	local magazines = ammoRemaining[player]
	if magazines == nil or (magazines[weaponId :: string] or 0) <= 0 then
		return false, "no-ammo"
	end

	return true, nil
end

--[[
	Consumes one round. Call AFTER the shot was validated and simulated.
]]
function AntiCheat.consumeShot(player: Player, weaponId: string): ()
	lastShotTime[player] = os.clock()

	local magazines = ammoRemaining[player]
	if magazines ~= nil and (magazines[weaponId] or 0) > 0 then
		magazines[weaponId] -= 1
	end
end

return AntiCheat
