--!strict
-- GrenadeService — granadas de chiclete arco-íris (Sprint 6.1).
--
-- O cliente solicita (RequestGrenade: direction); o servidor cria uma
-- granada física que QUICA (elasticidade), PINGA gotas arco-íris enquanto
-- voa (rastro de brilho acelerado pela gravidade) e, após FUSE_TIME — ou em
-- contato direto com um jogador — explode: rajada arco-íris + flash +
-- mancha no chão + dano em área com queda linear + recuo.
--
-- Efeito de chiclete: as vítimas ficam LENTAS (multiplicador de WalkSpeed) e
-- suas partes do corpo viram Foil arco-íris ciclante por alguns segundos.
-- Contato direto recebe o chiclete mais forte; vítimas no raio da explosão
-- recebem uma dose mais leve. A atribuição de abates passa pelo damageHook
-- (MatchService.recordDamage — "Grenade" é uma pseudo-arma permitida lá).
--
-- Segurança: recarga no servidor por arremessador, limite de granadas
-- simultâneas, validação rigorosa da direção, o arremessador é imune à
-- própria granada (dano e chiclete) e as granadas pertencem à rede do servidor.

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
GrenadeService.ELASTICITY = 0.55 -- bounciness ("rebate")
GrenadeService.SPLAT_LIFE = 6 -- seconds the floor splat survives

-- Gum ("chiclete"): slow multiplier + durations. Direct contact is the
-- strongest dose; blast victims get a lighter one.
GrenadeService.GUM_SLOW_DIRECT = 0.45
GrenadeService.GUM_SLOW_SPLASH = 0.7
GrenadeService.GUM_SLOW_TIME_DIRECT = 3.5
GrenadeService.GUM_SLOW_TIME_SPLASH = 2.0
GrenadeService.GUM_COAT_TIME = 2.5

-- Wired by ServerMain to MatchService.recordDamage (same hook as bullets).
GrenadeService.damageHook = nil :: ((Player, Types.TargetHit, number, string, number) -> ())?

local activeGrenades = 0
local lastThrow: { [Player]: number } = {}
local explosionFolder: Folder? = nil

-- Gum state (slow + coating), kept separate so each can restore on its own.
type SlowState = { original: number, untilTime: number }
type CoatPart = { part: BasePart, material: Enum.Material, color: Color3 }
type CoatState = { parts: { CoatPart }, untilTime: number, conn: RBXScriptConnection? }

local gumSlow: { [Player]: SlowState } = {}
local gumCoat: { [Player]: CoatState } = {}

-- Forward declaration: the PlayerRemoving hook (below) and applyGum (later)
-- both need it before its definition.
local clearGumCoatPublic: (Player) -> ()

Players.PlayerRemoving:Connect(function(player: Player)
	lastThrow[player] = nil
	gumSlow[player] = nil
	clearGumCoatPublic(player)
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

-- ============================== GUM (chiclete) ==============================

clearGumCoatPublic = function(player: Player): ()
	local entry = gumCoat[player]
	if entry == nil then
		return
	end
	gumCoat[player] = nil
	if entry.conn ~= nil then
		entry.conn:Disconnect()
	end
	for _, p in entry.parts do
		if p.part.Parent ~= nil then
			p.part.Material = p.material
			p.part.Color = p.color
		end
	end
end

local function restoreWalkSpeed(player: Player): ()
	local entry = gumSlow[player]
	if entry == nil then
		return
	end
	gumSlow[player] = nil
	local character = player.Character
	local humanoid = character ~= nil and character:FindFirstChildOfClass("Humanoid") or nil
	if humanoid ~= nil and humanoid.Health > 0 then
		humanoid.WalkSpeed = entry.original
	end
end

local function spawnVictimSplash(character: Model): ()
	local root = character:FindFirstChild("HumanoidRootPart")
	if root == nil or not root:IsA("BasePart") then
		return
	end

	local host = Instance.new("Part")
	host.Name = "GumSplash"
	host.Size = Vector3.one * 0.2
	host.Transparency = 1
	host.CanCollide = false
	host.CanQuery = false
	host.CanTouch = false
	host.Anchored = true
	host.CFrame = CFrame.new(root.Position)
	host.Parent = getExplosionFolder()

	local splash = Instance.new("ParticleEmitter")
	splash.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	splash.Color = rainbowSequence()
	splash.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.8),
		NumberSequenceKeypoint.new(1, 0.1),
	})
	splash.Lifetime = NumberRange.new(0.3, 0.6)
	splash.Rate = 200
	splash.Speed = NumberRange.new(6, 16)
	splash.SpreadAngle = Vector2.new(180, 180)
	splash.Acceleration = Vector3.new(0, -20, 0)
	splash.LightEmission = 1
	splash.LightInfluence = 0
	splash.Parent = host

	task.delay(0.12, function()
		splash.Rate = 0
	end)
	task.delay(0.9, function()
		host:Destroy()
	end)
end

--[[
	Gums a victim: slows them (WalkSpeed multiplier, strongest dose wins
	against the stored original) and paints their body parts with cycling
	rainbow Foil ("toda cheia de arco-iris como chiclete").
]]
local function applyGum(victim: Player, slowMult: number, slowTime: number, coatTime: number): ()
	local character = victim.Character
	if character == nil or character.Parent == nil then
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid == nil or humanoid.Health <= 0 then
		return
	end

	local now = os.clock()

	-- Slow: remember the original speed only while not already gummed.
	local existing = gumSlow[victim]
	if existing == nil or existing.untilTime <= now then
		existing = { original = humanoid.WalkSpeed, untilTime = 0 }
		gumSlow[victim] = existing
	end
	existing.untilTime = now + slowTime
	humanoid.WalkSpeed = existing.original * slowMult

	task.delay(slowTime + 0.1, function()
		local current = gumSlow[victim]
		if current == existing and current.untilTime <= os.clock() + 0.001 then
			restoreWalkSpeed(victim)
		end
	end)

	-- Coat: restart cleanly (previous coating restored first).
	clearGumCoatPublic(victim)
	local parts: { CoatPart } = {}
	for _, inst in character:GetDescendants() do
		if inst:IsA("BasePart") and inst.Name ~= "HumanoidRootPart" then
			parts[#parts + 1] = { part = inst, material = inst.Material, color = inst.Color }
			inst.Material = Enum.Material.Foil
		end
	end

	local coatEntry: CoatState = { parts = parts, untilTime = now + coatTime, conn = nil }
	gumCoat[victim] = coatEntry
	local bornAt = os.clock()
	coatEntry.conn = RunService.Heartbeat:Connect(function()
		if gumCoat[victim] ~= coatEntry then
			return
		end
		if os.clock() > coatEntry.untilTime then
			clearGumCoatPublic(victim)
			return
		end
		for i, p in coatEntry.parts do
			if p.part.Parent ~= nil then
				p.part.Color = Color3.fromHSV(((os.clock() - bornAt) * 1.1 + i * 0.07) % 1, 0.8, 1)
			end
		end
	end)

	spawnVictimSplash(character)
end

-- ============================== EXPLOSION ==============================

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

local function spawnFloorSplat(position: Vector3): ()
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { getExplosionFolder() }
	params.RespectCanCollide = true

	local hit = workspace:Raycast(position + Vector3.new(0, 3, 0), Vector3.new(0, -40, 0), params)
	if hit == nil then
		return
	end

	local splat = Instance.new("Part")
	splat.Name = "RainbowSplat"
	splat.Shape = Enum.PartType.Cylinder
	splat.Size = Vector3.new(0.08, 5.5, 5.5) -- flat disc lying on the floor
	splat.CFrame = CFrame.new(hit.Position + Vector3.new(0, 0.06, 0))
	splat.Material = Enum.Material.Neon
	splat.Color = Color3.fromHSV(0, 0.9, 1)
	splat.Transparency = 0.15
	splat.CanCollide = false
	splat.CanQuery = false
	splat.CanTouch = false
	splat.Anchored = true
	splat.Parent = getExplosionFolder()

	local bornAt = os.clock()
	local fadeStart = GrenadeService.SPLAT_LIFE - 1.5
	local conn: RBXScriptConnection? = nil
	conn = RunService.Heartbeat:Connect(function()
		if splat.Parent == nil then
			if conn ~= nil then
				conn:Disconnect()
			end
			return
		end
		local age = os.clock() - bornAt
		if age > GrenadeService.SPLAT_LIFE then
			if conn ~= nil then
				conn:Disconnect()
			end
			splat:Destroy()
			return
		end
		splat.Color = Color3.fromHSV((age * 0.5) % 1, 0.9, 1)
		if age > fadeStart then
			splat.Transparency = math.clamp(0.15 + (age - fadeStart) / 1.5 * 0.85, 0.15, 1)
		end
	end)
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

	-- 3) Rainbow splat on the floor below the blast
	spawnFloorSplat(position)

	-- 4) Area damage + knockback + light gum (the thrower is immune)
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

						-- Blast victims get the lighter gum dose.
						applyGum(player, GrenadeService.GUM_SLOW_SPLASH, GrenadeService.GUM_SLOW_TIME_SPLASH, GrenadeService.GUM_COAT_TIME)
					end
				end
			end
		end
	end
end

-- ============================== GRENADE ==============================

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
	grenade.Elasticity = GrenadeService.ELASTICITY
	grenade.CFrame = CFrame.new(root.Position + Vector3.new(0, 1.6, 0) + direction * 1.5)
	grenade.Velocity = direction * GrenadeService.THROW_SPEED + Vector3.new(0, GrenadeService.THROW_LIFT, 0)

	-- Sparkle trail (the rainbow path in the air).
	local trail = Instance.new("ParticleEmitter")
	trail.Name = "Trail"
	trail.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	trail.Color = rainbowSequence()
	trail.Size = NumberSequence.new(0.45)
	trail.Lifetime = NumberRange.new(0.25, 0.55)
	trail.Rate = 90
	trail.Speed = NumberRange.new(0, 2)
	trail.LightEmission = 1
	trail.LightInfluence = 0
	trail.Parent = grenade

	-- Drips: rainbow droplets falling with gravity ("a granada pinga").
	local drips = Instance.new("ParticleEmitter")
	drips.Name = "Drips"
	drips.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	drips.Color = rainbowSequence()
	drips.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.5),
		NumberSequenceKeypoint.new(1, 0.15),
	})
	drips.Lifetime = NumberRange.new(0.5, 1.1)
	drips.Rate = 45
	drips.Speed = NumberRange.new(0, 1.5)
	drips.SpreadAngle = Vector2.new(180, 180)
	drips.Acceleration = Vector3.new(0, -45, 0)
	drips.LightEmission = 1
	drips.LightInfluence = 0
	drips.Parent = grenade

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

	-- Single-detonation guard: fuse OR direct contact, whichever comes first.
	local detonated = false

	local function detonate(atPosition: Vector3): ()
		if detonated then
			return
		end
		detonated = true
		activeGrenades = math.max(0, activeGrenades - 1)
		if colorConn ~= nil then
			colorConn:Disconnect()
		end
		if grenade.Parent ~= nil then
			grenade:Destroy()
		end
		explode(atPosition, thrower)
	end

	-- Direct contact with another player: gum them (strongest dose) + boom.
	local touchedConn: RBXScriptConnection? = nil
	touchedConn = grenade.Touched:Connect(function(hit: BasePart)
		if detonated or grenade.Parent == nil then
			return
		end
		local hitCharacter = hit.Parent
		while hitCharacter ~= nil and not hitCharacter:IsA("Model") do
			hitCharacter = hitCharacter.Parent
		end
		if hitCharacter == nil then
			return
		end
		local victim = Players:GetPlayerFromCharacter(hitCharacter :: Model)
		if victim == nil or victim == thrower then
			return
		end
		local victimHumanoid = hitCharacter:FindFirstChildOfClass("Humanoid")
		if victimHumanoid == nil or victimHumanoid.Health <= 0 then
			return
		end

		local position = grenade.Position
		if touchedConn ~= nil then
			touchedConn:Disconnect()
		end
		detonate(position)
		-- Strongest gum on top of the blast's light dose.
		applyGum(victim, GrenadeService.GUM_SLOW_DIRECT, GrenadeService.GUM_SLOW_TIME_DIRECT, GrenadeService.GUM_COAT_TIME + 1)
	end)

	task.delay(GrenadeService.FUSE_TIME, function()
		if touchedConn ~= nil then
			touchedConn:Disconnect()
		end
		if detonated then
			return
		end
		if grenade.Parent == nil then
			-- Destroyed externally without detonating: just release the slot.
			detonated = true
			activeGrenades = math.max(0, activeGrenades - 1)
			if colorConn ~= nil then
				colorConn:Disconnect()
			end
			return
		end
		detonate(grenade.Position)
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

function GrenadeService._applyGumForTest(victim: Player): ()
	applyGum(victim, GrenadeService.GUM_SLOW_DIRECT, 1.5, 1.5)
end

function GrenadeService._getGumState(player: Player): { slowed: boolean, coated: boolean }
	return {
		slowed = gumSlow[player] ~= nil,
		coated = gumCoat[player] ~= nil,
	}
end

return GrenadeService