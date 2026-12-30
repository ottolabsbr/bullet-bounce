--!strict
-- StatusEffectService — server-authoritative status effects for the two
-- special weapons (Sprint 7):
--   - ShrinkRay ("Raio Encolhedor"): shrinks the victim to 0.25x scale for 6s.
--     They take normal bullet damage (15), cannot be stomped by themselves,
--     and DIE instantly when another living player stomps or bumps into them
--     ("Stomp" pseudo-weapon, attributed to the stomper).
--   - BalloonGun ("Canhão Balão"): inflates the victim to 1.45x scale for 5s,
--     sets JumpPower = 0 and makes them float upward under a vertical-only
--     LinearVelocity, hovering below the ceiling with a balloon + highlight.
--
-- Coexistence with other WalkSpeed owners (never fights them):
--   - SpeedCubeService boost (WalkSpeed = 72, attribute SpeedBoosted): wins
--     while active; when the boost ends, shrink reasserts its speed.
--   - GrenadeService gum slow: wins while gumSlow is active; when gum expires
--     (restoreWalkSpeed clears gumSlow BEFORE writing WalkSpeed), our
--     WalkSpeed listener reasserts the shrink speed immediately.
--
-- Mutual exclusion: one effect per player in `activeEffects`. Re-applying or
-- swapping cleans the previous effect first, so scales never compound and
-- visual/constraint instances never leak or duplicate.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local bulletBounce = ReplicatedStorage:WaitForChild("BulletBounce")
local Types = require(bulletBounce:WaitForChild("Shared"):WaitForChild("Types"))
local WeaponConfig = require(bulletBounce:WaitForChild("Modules"):WaitForChild("WeaponConfig"))

local serverFolder = script.Parent :: Instance
local LifecycleService = require(serverFolder:WaitForChild("LifecycleService"))
local SpeedCubeService = require(serverFolder:WaitForChild("SpeedCubeService"))
local GrenadeService = require(serverFolder:WaitForChild("GrenadeService"))

local StatusEffectService = {}

StatusEffectService.SHRINK_SCALE = 0.25
StatusEffectService.SHRINK_DURATION = 6
StatusEffectService.SHRINK_WALKSPEED_MULT = 0.8

StatusEffectService.BALLOON_SCALE = 1.45
StatusEffectService.BALLOON_DURATION = 5

export type DamageHook = (attacker: Player, hit: Types.TargetHit, damage: number, weaponId: string, bounces: number) -> ()
StatusEffectService.damageHook = nil :: DamageHook?

local SCALE_NAMES = { "BodyHeightScale", "BodyWidthScale", "BodyDepthScale", "HeadScale" }

type ScaleEntry = {
	value: NumberValue,
	original: number,
	created: boolean,
}

type EffectRecord = {
	player: Player,
	character: Model,
	humanoid: Humanoid,
	root: BasePart,
	kind: string, -- "shrink" | "balloon"
	weaponId: string,
	scale: number,
	baseWalkSpeed: number,
	originalJumpPower: number,
	scaleEntries: { ScaleEntry },
	connections: { RBXScriptConnection },
	instances: { Instance },
	startedAt: number,
	expiresAt: number,
	updatingWalkSpeed: boolean,
	cleaned: boolean,
	stomped: boolean,
}

local activeEffects: { [Player]: EffectRecord } = {}
local initialized = false

local cleanupEffect: (player: Player, record: EffectRecord) -> ()
local applyEffect: (player: Player, weaponId: string) -> boolean
local tryStomp: (victimPlayer: Player, victimChar: Model, stomperPlayer: Player?, stomperChar: Model?) -> boolean

local function getRoot(character: Model): BasePart?
	local root = character:FindFirstChild("HumanoidRootPart")
	if root ~= nil and root:IsA("BasePart") then
		return root
	end
	return nil
end

local function isLiving(humanoid: Humanoid?, character: Model?): boolean
	return humanoid ~= nil and humanoid.Parent ~= nil and humanoid.Health > 0 and character ~= nil and character.Parent ~= nil
end

local function isBoostActive(player: Player, character: Model, humanoid: Humanoid): boolean
	if character:GetAttribute("SpeedBoosted") == true then
		return true
	end
	if SpeedCubeService.isBoosted(player) then
		return true
	end
	-- SpeedCubeService sets WalkSpeed = 72 BEFORE setting the attribute and
	-- BEFORE populating activeBoosts; never overwrite that handoff frame.
	if humanoid.WalkSpeed >= SpeedCubeService.BOOST_WALKSPEED then
		return true
	end
	return false
end

local function computeBaseWalkSpeed(player: Player, character: Model, humanoid: Humanoid): number
	if isBoostActive(player, character, humanoid) then
		return SpeedCubeService.BASE_WALKSPEED
	end
	if GrenadeService._getGumState(player).slowed then
		return SpeedCubeService.BASE_WALKSPEED
	end
	return math.max(SpeedCubeService.BASE_WALKSPEED, humanoid.WalkSpeed)
end

local function desiredWalkSpeed(record: EffectRecord): number?
	local humanoid = record.humanoid
	if isBoostActive(record.player, record.character, humanoid) then
		return nil -- boost owns WalkSpeed (72)
	end
	if GrenadeService._getGumState(record.player).slowed then
		return nil -- gum slow owns WalkSpeed until it expires
	end
	if record.kind == "shrink" then
		return record.baseWalkSpeed * StatusEffectService.SHRINK_WALKSPEED_MULT
	end
	return record.baseWalkSpeed
end

local function applyEffectWalkSpeed(record: EffectRecord)
	if record.cleaned or record.updatingWalkSpeed then
		return
	end
	if not isLiving(record.humanoid, record.character) then
		return
	end
	local target = desiredWalkSpeed(record)
	if target ~= nil and math.abs(record.humanoid.WalkSpeed - target) > 0.01 then
		record.updatingWalkSpeed = true
		record.humanoid.WalkSpeed = target
		record.updatingWalkSpeed = false
	end
end

local function setScaleValues(humanoid: Humanoid, scale: number): { ScaleEntry }
	local entries: { ScaleEntry } = {}
	for _, name in SCALE_NAMES do
		local existing = humanoid:FindFirstChild(name)
		if existing ~= nil and existing:IsA("NumberValue") then
			entries[#entries + 1] = { value = existing, original = existing.Value, created = false }
			existing.Value = scale
		else
			local nv = Instance.new("NumberValue")
			nv.Name = name
			nv.Value = scale
			nv.Parent = humanoid
			entries[#entries + 1] = { value = nv, original = 1, created = true }
		end
	end
	return entries
end

local function canStomp(
	victimPlayer: Player,
	victimChar: Model,
	stomperPlayer: Player?,
	stomperChar: Model?
): boolean
	if stomperPlayer == nil or stomperChar == nil then
		return false
	end
	if stomperPlayer == victimPlayer or stomperChar == victimChar then
		return false
	end
	if stomperPlayer.Parent ~= Players or victimPlayer.Parent ~= Players then
		return false
	end
	if victimPlayer.Character ~= victimChar or stomperPlayer.Character ~= stomperChar then
		return false
	end

	local record = activeEffects[victimPlayer]
	if record == nil or record.cleaned or record.stomped or record.kind ~= "shrink" then
		return false
	end
	if record.character ~= victimChar then
		return false
	end

	local victimHum = victimChar:FindFirstChildOfClass("Humanoid")
	local stomperHum = stomperChar:FindFirstChildOfClass("Humanoid")
	if not isLiving(victimHum, victimChar) or not isLiving(stomperHum, stomperChar) then
		return false
	end

	local victimRoot = getRoot(victimChar)
	local stomperRoot = getRoot(stomperChar)
	if victimRoot == nil or stomperRoot == nil then
		return false
	end

	local dx = stomperRoot.Position.X - victimRoot.Position.X
	local dz = stomperRoot.Position.Z - victimRoot.Position.Z
	local distXZ = math.sqrt(dx * dx + dz * dz)
	if distXZ >= 1.6 then
		return false
	end

	local vHum = victimHum :: Humanoid
	local sHum = stomperHum :: Humanoid
	local vRoot = victimRoot :: BasePart
	local sRoot = stomperRoot :: BasePart

	local stomperFeetY = sRoot.Position.Y - sRoot.Size.Y * 0.5 - sHum.HipHeight
	local victimFeetY = vRoot.Position.Y - vRoot.Size.Y * 0.5 - vHum.HipHeight
	local victimTopY = vRoot.Position.Y + vRoot.Size.Y * 0.5 + vHum.HipHeight

	-- Feet-based vertical window: stomper's feet cannot be deep below the
	-- victim's feet nor way above their head. Covers stomping from above
	-- (feet on victim's head) and bumping on the same floor ("encostar").
	return stomperFeetY >= victimFeetY - 0.4 and stomperFeetY <= victimTopY + 2.5
end

tryStomp = function(victimPlayer: Player, victimChar: Model, stomperPlayer: Player?, stomperChar: Model?): boolean
	if not canStomp(victimPlayer, victimChar, stomperPlayer, stomperChar) then
		return false
	end

	local record = activeEffects[victimPlayer]
	if record == nil then
		return false
	end
	record.stomped = true -- guard against double Touched/Heartbeat in same frame

	local victimHum = victimChar:FindFirstChildOfClass("Humanoid")
	local victimRoot = getRoot(victimChar)
	if victimHum == nil or victimRoot == nil then
		cleanupEffect(victimPlayer, record)
		return false
	end

	local victimHit: Types.TargetHit = {
		character = victimChar,
		humanoid = victimHum,
		position = victimRoot.Position,
		instance = victimRoot,
	}

	-- Record attribution BEFORE dealing lethal damage so MatchService.onPlayerDied
	-- sees "Stomp" by stomperPlayer in lastDamage.
	if stomperPlayer ~= nil then
		local hook = StatusEffectService.damageHook
		if hook ~= nil then
			pcall(hook, stomperPlayer, victimHit, 999, "Stomp", 0)
		end
	end

	cleanupEffect(victimPlayer, record)
	if victimHum.Parent ~= nil and victimHum.Health > 0 then
		victimHum:TakeDamage(999)
	end
	return true
end

cleanupEffect = function(player: Player, record: EffectRecord)
	if record.cleaned then
		return
	end
	record.cleaned = true
	if activeEffects[player] == record then
		activeEffects[player] = nil
	end

	-- Disconnect BEFORE restoring properties so our own listeners do not run.
	for _, conn in record.connections do
		pcall(function()
			conn:Disconnect()
		end)
	end
	table.clear(record.connections)

	for _, inst in record.instances do
		pcall(function()
			if inst.Parent ~= nil then
				inst:Destroy()
			end
		end)
	end
	table.clear(record.instances)

	local character = record.character
	local humanoid = record.humanoid

	-- Restore scales (NumberValues).
	for _, entry in record.scaleEntries do
		pcall(function()
			if entry.created then
				if entry.value.Parent ~= nil then
					entry.value:Destroy()
				end
			elseif entry.value.Parent ~= nil then
				entry.value.Value = entry.original
			end
		end)
	end

	-- Restore JumpPower, WalkSpeed and attributes only on the same living body.
	if character.Parent ~= nil and humanoid.Parent ~= nil then
		pcall(function()
			if record.kind == "balloon" then
				humanoid.JumpPower = record.originalJumpPower
			end
		end)
		pcall(function()
			local gumSlowed = GrenadeService._getGumState(player).slowed
			local boosted = isBoostActive(player, character, humanoid)
			if not gumSlowed and not boosted and humanoid.Health > 0 then
				humanoid.WalkSpeed = record.baseWalkSpeed
			end
		end)
		pcall(function()
			character:SetAttribute("Shrunk", false)
			character:SetAttribute("Ballooned", false)
		end)
	end
end

local function buildBalloonVisuals(record: EffectRecord)
	local character = record.character
	local root = record.root

	local balloonColor = (WeaponConfig :: any).BalloonGun.tracerColor :: Color3

	local attachment = Instance.new("Attachment")
	attachment.Name = "BalloonFloatAttachment"
	attachment.Parent = root
	record.instances[#record.instances + 1] = attachment

	local velocity = Instance.new("LinearVelocity")
	velocity.Name = "BalloonLinearVelocity"
	velocity.Attachment0 = attachment
	velocity.RelativeTo = Enum.ActuatorRelativeTo.World
	-- Line mode constrains ONLY the vertical axis so horizontal WASD movement
	-- stays completely free and responsive.
	velocity.VelocityConstraintMode = Enum.VelocityConstraintMode.Line
	velocity.LineDirection = Vector3.new(0, 1, 0)
	velocity.LineVelocity = 0
	velocity.MaxForce = math.max(50000, root.AssemblyMass * 8000)
	velocity.Parent = root
	record.instances[#record.instances + 1] = velocity

	local head = character:FindFirstChild("Head")
	if head ~= nil and head:IsA("BasePart") then
		local bubble = Instance.new("Part")
		bubble.Name = "BalloonBubble"
		bubble.Shape = Enum.PartType.Ball
		bubble.Size = Vector3.new(1.7, 1.7, 1.7)
		bubble.Material = Enum.Material.Neon
		bubble.Color = balloonColor
		bubble.Transparency = 0.18
		bubble.CanCollide = false
		bubble.CanTouch = false
		bubble.CanQuery = false
		bubble.Massless = true
		bubble.Anchored = false
		bubble.Parent = character

		local weld = Instance.new("Weld")
		weld.Name = "BalloonBubbleWeld"
		weld.Part0 = head
		weld.Part1 = bubble
		weld.C0 = CFrame.new(1.45, 0.35, 0)
		weld.Parent = bubble

		record.instances[#record.instances + 1] = bubble
	end

	local highlight = Instance.new("Highlight")
	highlight.Name = "BalloonHighlight"
	highlight.FillColor = balloonColor
	highlight.FillTransparency = 0.62
	highlight.OutlineColor = Color3.fromRGB(255, 225, 250)
	highlight.OutlineTransparency = 0.15
	highlight.Parent = character
	record.instances[#record.instances + 1] = highlight

	-- Hover controller: raycasts ground and ceiling (only CanCollide geometry),
	-- hovers ~5.8 studs above the floor, always below the ceiling, gentle bob.
	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.FilterDescendantsInstances = { character }
	rayParams.RespectCanCollide = true

	table.insert(record.connections, RunService.Heartbeat:Connect(function()
		if record.cleaned or velocity.Parent == nil then
			return
		end
		local now = os.clock()
		local pos = root.Position
		local groundResult = workspace:Raycast(pos, Vector3.new(0, -60, 0), rayParams)
		local groundY = if groundResult ~= nil then groundResult.Position.Y else (pos.Y - 5.8)
		local ceilingResult = workspace:Raycast(pos, Vector3.new(0, 40, 0), rayParams)
		local ceilingY = if ceilingResult ~= nil then ceilingResult.Position.Y else (pos.Y + 20)

		local bob = 0.22 * math.sin((now - record.startedAt) * 2.5)
		local targetY = groundY + 5.5 + bob
		local maxY = ceilingY - (root.Size.Y * 0.5 + 2.6)
		if targetY > maxY then
			targetY = math.max(groundY + 2.0, maxY)
		end

		local vy = math.clamp((targetY - pos.Y) * 2.5, -8, 8)
		velocity.MaxForce = math.max(50000, root.AssemblyMass * 8000)
		velocity.LineDirection = Vector3.new(0, 1, 0)
		velocity.LineVelocity = vy
	end))
end

local function setupShrinkStomp(record: EffectRecord)
	local player = record.player
	local character = record.character

	-- Touched on body parts (geometry is re-validated by canStomp).
	local function connectPart(inst: Instance)
		if inst:IsA("BasePart") and inst.CanTouch then
			table.insert(record.connections, inst.Touched:Connect(function(otherPart: BasePart)
				if record.cleaned or record.stomped then
					return
				end
				local stomperChar = otherPart:FindFirstAncestorOfClass("Model")
				if stomperChar == nil then
					return
				end
				local stomperPlayer = Players:GetPlayerFromCharacter(stomperChar)
				if stomperPlayer ~= nil and stomperPlayer ~= player then
					tryStomp(player, character, stomperPlayer, stomperChar)
				end
			end))
		end
	end

	for _, inst in character:GetDescendants() do
		connectPart(inst)
	end

	-- Proximity check on Heartbeat catches stomps from above even when tiny
	-- parts do not register a collision Touched event.
	local lastScan = 0
	table.insert(record.connections, RunService.Heartbeat:Connect(function()
		if record.cleaned or record.stomped then
			return
		end
		local now = os.clock()
		if now - lastScan < 0.05 then
			return
		end
		lastScan = now
		for _, other in Players:GetPlayers() do
			if other ~= player and other.Character ~= nil then
				if tryStomp(player, character, other, other.Character) then
					return
				end
			end
		end
	end))
end

applyEffect = function(player: Player, weaponId: string): boolean
	local kind: string
	local scale: number
	local duration: number
	if weaponId == "ShrinkRay" then
		kind = "shrink"
		scale = StatusEffectService.SHRINK_SCALE
		duration = StatusEffectService.SHRINK_DURATION
	elseif weaponId == "BalloonGun" then
		kind = "balloon"
		scale = StatusEffectService.BALLOON_SCALE
		duration = StatusEffectService.BALLOON_DURATION
	else
		return false
	end

	local character = player.Character
	if character == nil or character.Parent == nil then
		return false
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = getRoot(character)
	if humanoid == nil or root == nil or not isLiving(humanoid, character) then
		return false
	end

	-- Clean any previous effect first: restores original scales before the new
	-- snapshot so re-applying never compounds scale or WalkSpeed.
	local existing = activeEffects[player]
	if existing ~= nil then
		cleanupEffect(player, existing)
	end

	local baseWalkSpeed = computeBaseWalkSpeed(player, character, humanoid)
	local scaleEntries = setScaleValues(humanoid, scale)

	local record: EffectRecord = {
		player = player,
		character = character,
		humanoid = humanoid,
		root = root,
		kind = kind,
		weaponId = weaponId,
		scale = scale,
		baseWalkSpeed = baseWalkSpeed,
		originalJumpPower = humanoid.JumpPower,
		scaleEntries = scaleEntries,
		connections = {},
		instances = {},
		startedAt = os.clock(),
		expiresAt = os.clock() + duration,
		updatingWalkSpeed = false,
		cleaned = false,
		stomped = false,
	}
	activeEffects[player] = record

	character:SetAttribute("Shrunk", kind == "shrink")
	character:SetAttribute("Ballooned", kind == "balloon")

	if kind == "balloon" then
		humanoid.JumpPower = 0
	end
	applyEffectWalkSpeed(record)

	-- External WalkSpeed changes (boost end, gum expire/apply, round resets).
	table.insert(record.connections, humanoid:GetPropertyChangedSignal("WalkSpeed"):Connect(function()
		if record.cleaned or record.updatingWalkSpeed then
			return
		end
		applyEffectWalkSpeed(record)
	end))

	table.insert(record.connections, character:GetAttributeChangedSignal("SpeedBoosted"):Connect(function()
		if record.cleaned then
			return
		end
		applyEffectWalkSpeed(record)
	end))

	-- Periodic safety net (e.g. spawn scripts resetting WalkSpeed silently).
	table.insert(record.connections, RunService.Heartbeat:Connect(function()
		if record.cleaned then
			return
		end
		applyEffectWalkSpeed(record)
	end))

	-- Lifecycle cleanup: death (Humanoid.Died + LifecycleService), character
	-- destruction, player leaving.
	table.insert(record.connections, humanoid.Died:Connect(function()
		cleanupEffect(player, record)
	end))
	table.insert(record.connections, character.Destroying:Connect(function()
		cleanupEffect(player, record)
	end))

	if kind == "shrink" then
		setupShrinkStomp(record)
	else
		buildBalloonVisuals(record)
	end

	task.delay(duration, function()
		if activeEffects[player] == record and not record.cleaned then
			cleanupEffect(player, record)
		end
	end)

	return true
end

function StatusEffectService.init(): ()
	if initialized then
		return
	end
	initialized = true

	Players.PlayerRemoving:Connect(function(player: Player)
		local record = activeEffects[player]
		if record ~= nil then
			cleanupEffect(player, record)
		end
	end)

	LifecycleService.addDiedListener(function(player: Player, character: Model)
		local record = activeEffects[player]
		if record ~= nil and record.character == character then
			cleanupEffect(player, record)
		end
	end)

	LifecycleService.addCharacterSpawnedListener(function(player: Player, character: Model)
		-- New body: clear stale state and make sure default attributes are clean.
		local record = activeEffects[player]
		if record ~= nil then
			cleanupEffect(player, record)
		end
		character:SetAttribute("Shrunk", false)
		character:SetAttribute("Ballooned", false)
	end)
end

function StatusEffectService.onWeaponHit(attacker: any, hit: any, weaponId: any): boolean
	if weaponId ~= "ShrinkRay" and weaponId ~= "BalloonGun" then
		return false
	end
	if typeof(attacker) ~= "Instance" or not attacker:IsA("Player") or attacker.Parent ~= Players then
		return false
	end
	local attackerChar = attacker.Character
	if attackerChar == nil then
		return false
	end
	local attackerHum = attackerChar:FindFirstChildOfClass("Humanoid")
	if not isLiving(attackerHum, attackerChar) then
		return false
	end

	if typeof(hit) ~= "table" then
		return false
	end
	local humanoid = hit.humanoid
	local character = hit.character
	if typeof(humanoid) ~= "Instance" or not humanoid:IsA("Humanoid") then
		return false
	end
	if typeof(character) ~= "Instance" or not character:IsA("Model") then
		return false
	end
	if humanoid.Parent ~= character or not isLiving(humanoid, character) then
		return false
	end

	local victim = Players:GetPlayerFromCharacter(character)
	if victim == nil or victim == attacker or victim.Parent ~= Players then
		return false
	end

	return applyEffect(victim, weaponId)
end

-- ======================== TEST HELPERS ========================

function StatusEffectService._applyForTest(player: Player, weaponId: string): boolean
	return applyEffect(player, weaponId)
end

function StatusEffectService._clearForTest(player: Player): ()
	local record = activeEffects[player]
	if record ~= nil then
		cleanupEffect(player, record)
	end
end

function StatusEffectService._getEffectState(player: Player): { [string]: any }?
	local record = activeEffects[player]
	if record == nil or record.cleaned then
		return nil
	end
	return {
		kind = record.kind,
		weaponId = record.weaponId,
		scale = record.scale,
		remaining = math.max(0, record.expiresAt - os.clock()),
		stomped = record.stomped,
	}
end

function StatusEffectService._canStompForTest(victimPlayer: Player, stomperPlayer: Player?): boolean
	local victimChar = victimPlayer.Character
	local stomperChar = if stomperPlayer ~= nil then stomperPlayer.Character else nil
	if victimChar == nil then
		return false
	end
	return canStomp(victimPlayer, victimChar, stomperPlayer, stomperChar)
end

function StatusEffectService._tryStompCharacterForTest(victimChar: Model, stomperChar: Model?): boolean
	local victimPlayer = Players:GetPlayerFromCharacter(victimChar)
	if victimPlayer == nil then
		return false
	end
	local stomperPlayer = if stomperChar ~= nil then Players:GetPlayerFromCharacter(stomperChar) else nil
	return tryStomp(victimPlayer, victimChar, stomperPlayer, stomperChar)
end

function StatusEffectService._tryStompForTest(victimPlayer: Player, stomperPlayer: Player?): boolean
	local victimChar = victimPlayer.Character
	if victimChar == nil then
		return false
	end
	local stomperChar = if stomperPlayer ~= nil then stomperPlayer.Character else nil
	return tryStomp(victimPlayer, victimChar, stomperPlayer, stomperChar)
end

return StatusEffectService
