--!strict
-- GrenadeService — rainbow grenades (Sprint 6).
--
-- The client asks (RequestGrenade: direction); the server spawns a physical
-- grenade that arcs through the air, cycles through rainbow hues with a
-- sparkle trail, and after FUSE_TIME explodes: rainbow burst + flash +
-- area damage with linear falloff + knockback. Kill credit flows through the
-- same damageHook as bullets (MatchService.recordDamage — "Grenade" is an
-- allowed pseudo-weapon there).
--
-- Safety: server-side cooldown per thrower, cap on simultaneous grenades,
-- strict direction validation (finite, non-degenerate), thrower is immune to
-- their own blast, grenades are server-network-owned.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local bulletBounce = game:GetService("ReplicatedStorage"):WaitForChild("BulletBounce")
local Types = require(bulletBounce:WaitForChild("Shared"):WaitForChild("Types"))

local GrenadeService = {}

GrenadeService.COOLDOWN = 4 -- seconds between throws per player
GrenadeService.FUSE_TIME = 2.2
GrenadeService.THROW_SPEED = 40
GrenadeService.THROW_LIFT = 9
GrenadeService.RADIUS = 14
GrenadeService.MAX_DAMAGE = 85
GrenadeService.MIN_DAMAGE = 20
GrenadeService.MAX_ACTIVE = 8

-- Wired by ServerMain to MatchService.recordDamage (same hook as bullets).
GrenadeService.damageHook = nil :: ((Player, Types.TargetHit, number, string, number) -> ())?

local activeGrenades = 0
local lastThrow: { [Player]: number } = {}
local explosionFolder: Folder? = nil

Players.PlayerRemoving:Connect(function(player: Player)
	lastThrow[player] = nil
end)

local function isFiniteVector(v: any): boolean
	if typeof(v) ~= "Vector3" then
		return false
	end
	local x, y, z = v.X, v.Y, v.Z
	return x == x and y == y and z == z
		and x ~= math.huge and x ~= -math.huge
		and y ~= math.huge and y ~= -math.huge
		and z ~= math.huge and z ~= -math.huge
end

local function rainbowSequence(): ColorSequence
	-- Hue wheel: red → orange → yellow → green → cyan → blue → magenta
	return ColorSequence.new({
		ColorSequenceKeypoint.new(0.00, Color3.fromRGB(255, 60, 60)),
		ColorSequenceKeypoint.new(0.16, Color3.fromRGB(255, 170, 40)),
		ColorSequenceKeypoint.new(0.33, Color3.fromRGB(255, 240, 80)),
		ColorSequenceKeypoint.new(0.50, Color3.fromRGB(90, 255, 110)),
		ColorSequenceKeypoint.new(0.66, Color3.fromRGB(80, 220, 255)),
		ColorSequenceKeypoint.new(0.83, Color3.fromRGB(120, 110, 255)),
		ColorSequenceKeypoint.new(1.00, Color3.fromRGB(255, 80, 220)),
	})
end

local function getExplosionFolder(): Folder
	local existing = explosionFolder
	if existing ~= nil and existing.Parent ~= nil then
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = "BulletBounceExplosions"
	folder.Parent = workspace
	explosionFolder = folder
	return folder
end

--[[
	Pure damage model (exported for tests): linear falloff from MAX_DAMAGE at
	the blast center to MIN_DAMAGE at the edge; 0 beyond the radius.
]]
function GrenadeService._computeExplosionDamage(distance: number): number
	if typeof(distance) ~= "number" or distance ~= distance or distance < 0 then
		return 0
	end
	if distance > GrenadeService.RADIUS then
		return 0
	end
	local falloff = 1 - distance / GrenadeService.RADIUS
	return math.floor(GrenadeService.MIN_DAMAGE + (GrenadeService.MAX_DAMAGE - GrenadeService.MIN_DAMAGE) * falloff + 0.5)
end

local function explode(position: Vector3, thrower: Player): ()
	-- 1) Flash + light
	local flash = Instance.new("Part")
	flash.Name = "BlastFlash"
	flash.Shape = Enum.PartType.Ball
	flash.Size = Vector3.one * 1.5
	flash.Material = Enum.Material.Neon
	flash.Color = Color3.fromRGB(255, 245, 235)
	flash.Transparency = 0.15
	flash.CanCollide = false
	flash.CanQuery = false
	flash.CanTouch = false
	flash.Anchored = true
	flash.CFrame = CFrame.new(position)
	flash.Parent = getExplosionFolder()

	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(255, 230, 200)
	light.Brightness = 12
	light.Range = 42
	light.Parent = flash

	local tween = TweenService:Create(flash, TweenInfo.new(0.28, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = Vector3.one * 11,
		Transparency = 1,
	})
	tween:Play()
	task.delay(0.35, function()
		flash:Destroy()
	end)

	-- 2) Rainbow burst
	local burstHost = Instance.new("Part")
	burstHost.Name = "BurstHost"
	burstHost.Size = Vector3.one * 0.2
	burstHost.Transparency = 1
	burstHost.CanCollide = false
	burstHost.CanQuery = false
	burstHost.CanTouch = false
	burstHost.Anchored = true
	burstHost.CFrame = CFrame.new(position)
	burstHost.Parent = getExplosionFolder()

	local burst = Instance.new("ParticleEmitter")
	burst.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	burst.Color = rainbowSequence()
	burst.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1.4),
		NumberSequenceKeypoint.new(1, 0.2),
	})
	burst.Lifetime = NumberRange.new(0.35, 0.8)
	burst.Rate = 500
	burst.Speed = NumberRange.new(16, 44)
	burst.SpreadAngle = Vector2.new(180, 180)
	burst.Acceleration = Vector3.new(0, -24, 0)
	burst.LightEmission = 1
	burst.LightInfluence = 0
	burst.Parent = burstHost

	task.delay(0.14, function()
		burst.Rate = 0
	end)
	task.delay(1.2, function()
		burstHost:Destroy()
	end)

	-- 3) Area damage + knockback (the thrower is immune to their own blast)
	for _, player in Players:GetPlayers() do
		if player ~= thrower and player.Parent ~= nil then
			local character = player.Character
			if character ~= nil and character.Parent ~= nil then
				local humanoid = character:FindFirstChildOfClass("Humanoid")
				local root = character:FindFirstChild("HumanoidRootPart")
				if
					humanoid ~= nil
					and humanoid.Health > 0
					and root ~= nil
					and root:IsA("BasePart")
				then
					local distance = (root.Position - position).Magnitude
					if distance <= GrenadeService.RADIUS then
						local damage = GrenadeService._computeExplosionDamage(distance)
						local hook = GrenadeService.damageHook
						if hook ~= nil then
							local hit: Types.TargetHit = {
								character = character,
								humanoid = humanoid,
								position = position,
								instance = root,
							}
							local ok, err = pcall(hook, thrower, hit, damage, "Grenade", 0)
							if not ok then
								warn("[BulletBounce] grenade damageHook failed:", err)
							end
						end
						humanoid:TakeDamage(damage)

						local knock = root.Position - position
						if knock.Magnitude > 0.5 then
							local falloff = 1 - distance / GrenadeService.RADIUS
							local mass = root.AssemblyMass
							root:ApplyImpulse(knock.Unit * (35 * falloff) * mass + Vector3.new(0, 22 * falloff, 0) * mass)
						end
					end
				end
			end
		end
	end
end

local function spawnGrenade(thrower: Player, direction: Vector3): ()
	local character = thrower.Character
	if character == nil or character.Parent == nil then
		return
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if root == nil or not root:IsA("BasePart") then
		return
	end

	activeGrenades += 1

	local grenade = Instance.new("Part")
	grenade.Name = "RainbowGrenade"
	grenade.Shape = Enum.PartType.Ball
	grenade.Size = Vector3.one * 0.7
	grenade.Material = Enum.Material.Neon
	grenade.Color = Color3.fromHSV(0, 1, 1)
	grenade.CanCollide = true
	grenade.CanQuery = true
	grenade.CanTouch = false
	grenade.CFrame = CFrame.new(root.Position + Vector3.new(0, 1.6, 0) + direction * 1.5)
	grenade.Velocity = direction * GrenadeService.THROW_SPEED + Vector3.new(0, GrenadeService.THROW_LIFT, 0)

	local trail = Instance.new("ParticleEmitter")
	trail.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	trail.Color = rainbowSequence()
	trail.Size = NumberSequence.new(0.45)
	trail.Lifetime = NumberRange.new(0.25, 0.55)
	trail.Rate = 90
	trail.Speed = NumberRange.new(0, 2)
	trail.LightEmission = 1
	trail.LightInfluence = 0
	trail.Parent = grenade

	grenade.Parent = workspace

	local bornAt = os.clock()
	local colorConn: RBXScriptConnection? = nil
	colorConn = RunService.Heartbeat:Connect(function()
		if grenade.Parent == nil then
			if colorConn ~= nil then
				colorConn:Disconnect()
			end
			return
		end
		grenade.Color = Color3.fromHSV(((os.clock() - bornAt) * 1.6) % 1, 1, 1)
	end)

	task.delay(GrenadeService.FUSE_TIME, function()
		if colorConn ~= nil then
			colorConn:Disconnect()
		end
		activeGrenades = math.max(0, activeGrenades - 1)
		if grenade.Parent == nil then
			return
		end
		local position = grenade.Position
		grenade:Destroy()
		explode(position, thrower)
	end)
end

--[[
	Handles RequestGrenade from a client. Silently rejects invalid/spammy
	requests (same philosophy as ProjectileService: cadence failures are
	never logged).
]]
function GrenadeService.handleRequest(player: Player, direction: any): ()
	if player.Parent ~= Players then
		return
	end
	local character = player.Character
	if character == nil or character.Parent == nil then
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid == nil or humanoid.Health <= 0 then
		return
	end

	local now = os.clock()
	local last = lastThrow[player] or -math.huge
	if now - last < GrenadeService.COOLDOWN then
		return
	end
	if activeGrenades >= GrenadeService.MAX_ACTIVE then
		return
	end
	if not isFiniteVector(direction) then
		return
	end
	local dir = direction :: Vector3
	if dir.Magnitude < 0.05 then
		return
	end

	lastThrow[player] = now
	spawnGrenade(player, dir.Unit)
end

-- Exposed for the Sprint 6 test suite (dev/sprint6-test.luau).
function GrenadeService._getActiveCount(): number
	return activeGrenades
end

return GrenadeService