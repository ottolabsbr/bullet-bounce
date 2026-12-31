--!strict
-- TracerService — bala em movimento com rastro curto (Sprint 5).
--
-- Projeto (.docs + feedback de playtest): a bala sai da ARMA: os disparos
-- originam na boca do cano (WeaponVisualService.getMuzzlePosition, repassada
-- ao servidor como origem do tiro), e o traçador é um pequeno projétil neon
-- que percorre a trajetória à projectileSpeed da arma, deixando um rastro
-- CURTO atrás de si cuja cauda (lado da arma) é quase invisível e se intensifica
-- até a bala. Uma faísca de impacto marca o fim do caminho; faíscas menores
-- marcam os cantos de ricochete.
--
-- Duas fontes de verdade (inalterado desde Sprint 1-4):
--   1. Predição (local): o cliente usa o MESMO RicochetCalculator compartilhado
--      que o servidor usa.
--   2. Confirmação do servidor via FireEvent para tiros de OUTROS jogadores.
--      Nossos próprios tiros não são renderizados novamente pelo servidor
--      (a predição já os mostrou).
--
-- Todas as partes do traçador têm CanQuery/CanCollide/CanTouch = false: os efeitos
-- visuais nunca interferem na balística, movimentação ou detecção de acertos.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local bulletBounce = ReplicatedStorage:WaitForChild("BulletBounce")
local Types = require(bulletBounce:WaitForChild("Shared"):WaitForChild("Types"))
local RicochetCalculator = require(bulletBounce:WaitForChild("Modules"):WaitForChild("RicochetCalculator"))
local WeaponConfig = require(bulletBounce:WaitForChild("Modules"):WaitForChild("WeaponConfig"))

local TracerService = {}

TracerService.TRAIL_LENGTH = 2.5 -- studs of trail behind the bullet
TracerService.BULLET_SIZE = 0.16
TracerService.IMPACT_LIFE = 0.12

local MAX_ACTIVE_BULLETS = 48
local TRAIL_TAIL_TRANSPARENCY = 0.92
local TRAIL_TAIL_WIDTH = 0.03
local TRAIL_HEAD_WIDTH = 0.13

local tracerFolder: Folder? = nil
local active: { any } = {}
local stepConnection: RBXScriptConnection? = nil

local function getFolder(): Folder
	local existing = tracerFolder
	if existing ~= nil and existing.Parent ~= nil then
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = "BulletBounceTracers"
	folder.Parent = workspace
	tracerFolder = folder
	return folder
end

local function makeInertPart(name: string, position: Vector3, size: number?, material: Enum.Material?, color: Color3?): BasePart
	local part = Instance.new("Part")
	part.Name = name
	part.Size = if size ~= nil then Vector3.one * size else Vector3.one * 0.1
	part.Transparency = if material == nil then 1 else 0
	part.Material = material or Enum.Material.SmoothPlastic
	part.Color = color or Color3.new(1, 1, 1)
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Anchored = true
	part.Massless = true
	part.CFrame = CFrame.new(position)
	part.Parent = getFolder()
	return part :: BasePart
end

local function makeAttachment(parent: BasePart, name: string): Attachment
	local attachment = Instance.new("Attachment")
	attachment.Name = name
	attachment.Parent = parent
	return attachment
end

local function darkColor(color: Color3): Color3
	return Color3.new(color.R * 0.1, color.G * 0.1, color.B * 0.12)
end

--[[
	Builds the trajectory polyline: points[1] = first start, points[i+1] =
	finish of segment i; cum[i] = distance from the start to points[i].
	Exported for tests.
]]
function TracerService.buildPolyline(segments: { Types.TrajectorySegment }): ({ Vector3 }, { number })
	local points: { Vector3 } = {}
	local cum: { number } = {}

	if #segments == 0 then
		return points, cum
	end

	points[1] = segments[1].start
	cum[1] = 0

	local total = 0
	for _, segment in segments do
		total += (segment.finish - segment.start).Magnitude
		cum[#cum + 1] = total
		points[#points + 1] = segment.finish
	end

	return points, cum
end

--[[
	Position at `distance` studs along the polyline (clamped to the ends).
	Linear scan is fine: trajectories have at most a handful of segments.
	Exported for tests.
]]
function TracerService.pointAt(points: { Vector3 }, cum: { number }, distance: number): Vector3
	local count = #points
	if count == 0 then
		return Vector3.zero
	end
	if distance <= 0 then
		return points[1]
	end

	local total = cum[count]
	if distance >= total then
		return points[count]
	end

	for i = 1, count - 1 do
		if distance <= cum[i + 1] then
			local segmentLength = cum[i + 1] - cum[i]
			if segmentLength <= 0 then
				return points[i]
			end
			local t = (distance - cum[i]) / segmentLength
			return points[i]:Lerp(points[i + 1], t)
		end
	end

	return points[count]
end

--[[
	Unit direction of the polyline segment containing `distance`.
	Exported for tests.
]]
function TracerService.directionAt(points: { Vector3 }, cum: { number }, distance: number): Vector3
	local count = #points
	if count < 2 then
		return Vector3.zero
	end

	local clamped = math.clamp(distance, 0, cum[count])
	for i = 1, count - 1 do
		if clamped <= cum[i + 1] then
			local delta = points[i + 1] - points[i]
			local length = delta.Magnitude
			if length <= 0 then
				continue
			end
			return delta / length
		end
	end

	return Vector3.zero
end

local function spawnSpark(position: Vector3, color: Color3, size: number, lightRange: number): ()
	local spark = makeInertPart("Spark", position, size, Enum.Material.Neon, color)

	local light = Instance.new("PointLight")
	light.Color = color
	light.Brightness = 2
	light.Range = lightRange
	light.Parent = spark

	task.delay(TracerService.IMPACT_LIFE, function()
		spark:Destroy()
	end)
end

type Bullet = {
	points: { Vector3 },
	cum: { number },
	total: number,
	speed: number,
	color: Color3,
	born: number,
	bullet: BasePart,
	tailAnchor: BasePart,
	headAnchor: BasePart,
	beam: Beam,
	sparkPoints: { Vector3 },
	sparkDistances: { number },
	nextSpark: number,
	isBolt: boolean,
}

local function destroyBullet(record: Bullet): ()
	record.bullet:Destroy()
	record.tailAnchor:Destroy()
	record.headAnchor:Destroy()
	record.beam:Destroy()
end

local function ensureLoop(): ()
	if stepConnection ~= nil then
		return
	end

	stepConnection = RunService.RenderStepped:Connect(function()
		local now = os.clock()

		for i = #active, 1, -1 do
			local record = active[i] :: Bullet
			local travelled = (now - record.born) * record.speed

			if travelled >= record.total then
				spawnSpark(record.points[#record.points], record.color, 0.3, 7)
				destroyBullet(record)
				table.remove(active, i)
			else
				local position = TracerService.pointAt(record.points, record.cum, travelled)
				local tailDistance = math.max(0, travelled - TracerService.TRAIL_LENGTH)
				local tailPosition = TracerService.pointAt(record.points, record.cum, tailDistance)

				if record.isBolt then
					local dir = TracerService.directionAt(record.points, record.cum, travelled)
					record.bullet.CFrame = if dir.Magnitude > 0
						then CFrame.lookAt(position, position + dir) * CFrame.Angles(math.rad(90), 0, 0)
						else CFrame.new(position)
				else
					record.bullet.CFrame = CFrame.new(position)
				end
				record.tailAnchor.CFrame = CFrame.new(tailPosition)
				record.headAnchor.CFrame = CFrame.new(position)

				while record.nextSpark <= #record.sparkPoints do
					if travelled < record.sparkDistances[record.nextSpark] then
						break
					end
					spawnSpark(record.sparkPoints[record.nextSpark], record.color, 0.18, 4)
					record.nextSpark += 1
				end
			end
		end

		if #active == 0 and stepConnection ~= nil then
			stepConnection:Disconnect()
			stepConnection = nil
		end
	end)
end

--[[
	Spawns one moving bullet along a single trajectory (one straight-or-
	ricocheting path). Shotgun pellets arrive as separate paths and each gets
	its own bullet.
]]
local function spawnBullet(segments: { Types.TrajectorySegment }, config: WeaponConfig.ConfigTable): ()
	if #segments == 0 then
		return
	end

	while #active >= MAX_ACTIVE_BULLETS do
		local oldest = table.remove(active, 1)
		if oldest ~= nil then
			destroyBullet(oldest)
		end
	end

	local points, cum = TracerService.buildPolyline(segments)
	if #points < 2 or cum[#cum] <= 0 then
		return
	end

	-- Per-weapon projectile look (Sprint 6): size, ball/bolt shape, trail
	-- widths and brightness all come from the weapon config.
	local color = config.tracerColor
	local size = config.bulletSize or TracerService.BULLET_SIZE
	local isBolt = config.bulletBolt == true

	local bullet = makeInertPart("Bullet", points[1], size, Enum.Material.Neon, color)
	if isBolt then
		bullet.Shape = Enum.PartType.Cylinder
		bullet.Size = Vector3.new(size, size * 6, size)
	end
	local tailAnchor = makeInertPart("TailAnchor", points[1])
	local headAnchor = makeInertPart("HeadAnchor", points[1])

	local beam = Instance.new("Beam")
	beam.Attachment0 = makeAttachment(tailAnchor, "Tail")
	beam.Attachment1 = makeAttachment(headAnchor, "Head")
	beam.Color = ColorSequence.new(darkColor(color), color)
	beam.Width0 = config.trailWidth0 or TRAIL_TAIL_WIDTH
	beam.Width1 = config.trailWidth1 or TRAIL_HEAD_WIDTH
	beam.FaceCamera = true
	beam.LightEmission = 1
	beam.LightInfluence = 0
	beam.Brightness = config.trailBrightness or 2
	beam.Parent = getFolder()

	-- Beam.Transparency exists on current Roblox; guard for older runtimes.
	-- The tail (weapon side) starts nearly invisible and the trail becomes
	-- fully visible at the bullet — "apagando gradualmente a partir da arma".
	pcall(function()
		(beam :: any).Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, TRAIL_TAIL_TRANSPARENCY),
			NumberSequenceKeypoint.new(1, 0),
		})
	end)

	-- Ricochet corners (interior polyline points) get small sparks as the
	-- bullet passes them.
	local sparkPoints: { Vector3 } = {}
	local sparkDistances: { number } = {}
	for i = 2, #points - 1 do
		sparkPoints[#sparkPoints + 1] = points[i]
		sparkDistances[#sparkDistances + 1] = cum[i]
	end

	active[#active + 1] = {
		points = points,
		cum = cum,
		total = cum[#cum],
		speed = config.projectileSpeed,
		color = color,
		born = os.clock(),
		bullet = bullet,
		tailAnchor = tailAnchor,
		headAnchor = headAnchor,
		beam = beam,
		sparkPoints = sparkPoints,
		sparkDistances = sparkDistances,
		nextSpark = 1,
		isBolt = isBolt,
	} :: Bullet

	ensureLoop()
end

--[[
	Splits a replicated payload's segments into individual trajectories.
	Pellet paths all start at the same origin but diverge; bounce continuations
	start within ~0.1 studs of the previous finish (BOUNCE_EPSILON + normal
	offset). A gap larger than 0.5 studs means a new path.
]]
local function splitPaths(segments: { Types.TrajectorySegment }): { { Types.TrajectorySegment } }
	local paths: { { Types.TrajectorySegment } } = {}
	local current: { Types.TrajectorySegment } = {}

	for _, segment in segments do
		if #current > 0 then
			local previous = current[#current]
			if (segment.start - previous.finish).Magnitude > 0.5 then
				paths[#paths + 1] = current
				current = {}
			end
		end
		current[#current + 1] = segment
	end

	if #current > 0 then
		paths[#paths + 1] = current
	end

	return paths
end

--[[
	Renders a trajectory replicated by the server (other players' shots).
]]
function TracerService.renderServerPayload(payload: Types.ShotPayload): ()
	local config = WeaponConfig[payload.weaponId]
	if config == nil then
		return
	end

	for _, path in splitPaths(payload.segments) do
		spawnBullet(path, config)
	end
end

--[[
	Local prediction for the local player's shot: runs the same simulation
	the server runs and renders immediately. Returns the predicted bounce
	count so the HUD can show it.
]]
function TracerService.predict(weaponId: string, origin: Vector3, direction: Vector3): number
	local config = WeaponConfig[weaponId]
	local localPlayer = Players.LocalPlayer

	local trajectory = RicochetCalculator.computeBounce(origin, direction, config.maxRicochets, {
		range = config.range,
		ignoreDescendants = { localPlayer.Character },
	})

	spawnBullet(trajectory.segments, config)

	return trajectory.bounces
end

return TracerService