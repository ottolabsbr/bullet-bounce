--!strict
-- SpeedCubeService — os cubos AZUIS de velocidade no chão (Sprint 6.3).
-- São os "power-ups de velocidade", como os cogumelos de aceleração de um jogo
-- de corrida: encostar dá um turbo temporário.
--
-- 🎓 Regras:
--   - Vários cubos azuis ficam no chão da arena (CUBE_COUNT).
--   - Um jogador que encosta/pega um cubo ativo fica MUITO rápido
--     (WalkSpeed = BOOST_WALKSPEED) por BOOST_DURATION (10s) e deixa um rastro
--     azul brillante para trás.
--   - Enquanto o efeito de um cubo está ativo em quem o pegou, o cubo fica
--     escondido. Quando o efeito acaba (após 10s, ou antes se o jogador morre
--     ou sai), o cubo REAPARECE em um lugar DIFERENTE do chão.
--   - Um jogador que já tem boost ativo não pode consumir outro cubo
--     (1 cubo <-> 1 boost ativo), então os cubos sempre voltam.
--
-- 🎓 Segurança da balística e da física:
--   Os cubos são Anchored e têm CanCollide=false, CanQuery=false, CanTouch=false.
--   Eles nunca bloqueiam o movimento, nunca mudam raycasts/ricochetes e nunca
--   disparam eventos de toque de física; a coleta usa consultas de sobreposição
--   (overlap) no servidor.

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local LifecycleService = require(script.Parent:WaitForChild("LifecycleService"))

local SpeedCubeService = {}

SpeedCubeService.CUBE_COUNT = 6
SpeedCubeService.CUBE_SIZE = Vector3.new(2, 2, 2)
SpeedCubeService.CUBE_Y = 1.2
SpeedCubeService.BOOST_DURATION = 10
SpeedCubeService.BASE_WALKSPEED = 16
SpeedCubeService.BOOST_WALKSPEED = 72 -- 4.5x o WalkSpeed padrão
SpeedCubeService.TRAIL_LIFETIME = 0.7
SpeedCubeService.FOLDER_NAME = "SpeedCubes"

local CUBE_COLOR = Color3.fromRGB(40, 180, 255)
local TRAIL_COLOR = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(90, 220, 255)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(20, 100, 255)),
})

-- Posições de chão escolhidas à mão nas 3 pistas (o topo do chão é y = 0),
-- longe de divisórias (x = +-16), armadilhas de absorb, painéis de ricochete,
-- painéis de canto e spawns.
local SPAWN_SPOTS: { Vector2 } = {
	-- Pista interna (x em [-46, -20])
	Vector2.new(-26, -24),
	Vector2.new(-26, 0),
	Vector2.new(-26, 24),
	Vector2.new(-42, -18),
	Vector2.new(-42, 18),
	Vector2.new(-26, -12),
	Vector2.new(-26, 12),
	Vector2.new(-42, -8),
	Vector2.new(-42, 8),
	Vector2.new(-38, 30),
	Vector2.new(-28, -32),
	-- Pista do meio (x em [-12, 12])
	Vector2.new(-11, -12),
	Vector2.new(11, -12),
	Vector2.new(-11, 26),
	Vector2.new(11, 26),
	Vector2.new(-11, -26),
	Vector2.new(11, -26),
	Vector2.new(0, -16),
	Vector2.new(-11, 38),
	-- Pista externa (x em [20, 46])
	Vector2.new(26, -24),
	Vector2.new(26, 0),
	Vector2.new(26, 14),
	Vector2.new(26, 38),
	Vector2.new(42, -18),
	Vector2.new(42, 4),
	Vector2.new(42, -36),
	Vector2.new(26, -38),
	Vector2.new(42, -4),
	Vector2.new(38, 12),
}

type CubeEntry = {
	index: number,
	part: Part,
	light: PointLight,
	sparkles: ParticleEmitter,
	active: boolean,
	spotIndex: number,
}

type BoostState = {
	character: Model,
	humanoid: Humanoid,
	baseSpeed: number,
	token: number,
	cubeIndex: number,
	objects: { Instance },
}

local cubes: { CubeEntry } = {}
local activeBoosts: { [Player]: BoostState } = {}
local boostTokenCounter = 0
local initialized = false

local function positionForSpot(spotIndex: number): Vector3
	local spot = SPAWN_SPOTS[spotIndex]
	return Vector3.new(spot.X, SpeedCubeService.CUBE_Y, spot.Y)
end

local function isSpotTaken(spotIndex: number, ignoreCubeIndex: number): boolean
	for _, cube in cubes do
		if cube.index ~= ignoreCubeIndex and cube.active and cube.spotIndex == spotIndex then
			return true
		end
	end
	return false
end

-- Garante que um lugar não está dentro de uma parede, caixote, painel de
-- ricochete ou pad de spawn.
local function isSpotClear(spotIndex: number): boolean
	local pos = positionForSpot(spotIndex)
	local boxSize = Vector3.new(
		SpeedCubeService.CUBE_SIZE.X + 0.6,
		SpeedCubeService.CUBE_SIZE.Y + 0.6,
		SpeedCubeService.CUBE_SIZE.Z + 0.6
	)
	local overlap = OverlapParams.new()
	overlap.FilterType = Enum.RaycastFilterType.Exclude
	local exclude: { Instance } = {}
	local folder = Workspace:FindFirstChild(SpeedCubeService.FOLDER_NAME)
	if folder ~= nil then
		exclude[#exclude + 1] = folder
	end
	for _, plr in Players:GetPlayers() do
		if plr.Character ~= nil then
			exclude[#exclude + 1] = plr.Character
		end
	end
	overlap.FilterDescendantsInstances = exclude

	local parts = Workspace:GetPartBoundsInBox(CFrame.new(pos), boxSize, overlap)
	for _, p in parts do
		if p:IsA("SpawnLocation") then
			return false
		end
		-- O topo do chão é y = 0; qualquer geometria sólida acima da altura do tornozelo bloqueia o lugar.
		if p.CanCollide and (p.Position.Y + p.Size.Y / 2) > 0.2 then
			return false
		end
	end
	return true
end

-- Escolhe um lugar aleatório diferente de excludeSpotIndex e não usado por outro cubo ativo.
local function pickFreeSpot(excludeSpotIndex: number, cubeIndex: number): number
	local candidates: { number } = {}
	for i = 1, #SPAWN_SPOTS do
		if i ~= excludeSpotIndex and not isSpotTaken(i, cubeIndex) and isSpotClear(i) then
			candidates[#candidates + 1] = i
		end
	end
	if #candidates == 0 then
		-- Reserva: aceite qualquer lugar que não seja o anterior.
		for i = 1, #SPAWN_SPOTS do
			if i ~= excludeSpotIndex then
				candidates[#candidates + 1] = i
			end
		end
	end
	return candidates[math.random(1, #candidates)]
end

local function setCubeActive(entry: CubeEntry, active: boolean, newSpotIndex: number?)
	if newSpotIndex ~= nil then
		entry.spotIndex = newSpotIndex
	end
	entry.active = active
	entry.part.CFrame = CFrame.new(positionForSpot(entry.spotIndex))
	entry.part.Transparency = if active then 0 else 1
	entry.light.Enabled = active
	entry.sparkles.Enabled = active
end

local function clearBoost(player: Player): ()
	local state = activeBoosts[player]
	if state == nil then
		return
	end
	activeBoosts[player] = nil
	state.character:SetAttribute("SpeedBoosted", false)

	for _, obj in state.objects do
		if obj.Parent ~= nil then
			pcall(function()
				obj:Destroy()
			end)
		end
	end

	-- Restaure a velocidade na MESMA instância de humanoid (nunca numa vida nova).
	if state.character.Parent ~= nil then
		local hum = state.character:FindFirstChildOfClass("Humanoid")
		if hum ~= nil and hum == state.humanoid then
			hum.WalkSpeed = math.max(state.baseSpeed, SpeedCubeService.BASE_WALKSPEED)
		end
	end

	-- Faça o cubo que alimentou este boost reaparecer em um lugar DIFERENTE.
	local entry = cubes[state.cubeIndex]
	if entry ~= nil and not entry.active then
		local nextSpot = pickFreeSpot(entry.spotIndex, entry.index)
		if nextSpot == entry.spotIndex then
			nextSpot = (entry.spotIndex % #SPAWN_SPOTS) + 1
		end
		setCubeActive(entry, true, nextSpot)
	end
end

local function grantBoost(player: Player, entry: CubeEntry, duration: number): boolean
	local character = player.Character
	if character == nil or character.Parent == nil then
		return false
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid == nil or humanoid.Health <= 0 then
		return false
	end

	-- Esconda o cubo coletado; ele reaparece quando este boost terminar.
	setCubeActive(entry, false, nil)

	local root = character:FindFirstChild("HumanoidRootPart")
	local baseSpeed = humanoid.WalkSpeed
	humanoid.WalkSpeed = SpeedCubeService.BOOST_WALKSPEED

	local objects: { Instance } = {}

	if root ~= nil and root:IsA("BasePart") then
		local a0 = Instance.new("Attachment")
		a0.Name = "SpeedTrailA0"
		a0.Position = Vector3.new(0, 1.2, 0)
		a0.Parent = root
		objects[#objects + 1] = a0

		local a1 = Instance.new("Attachment")
		a1.Name = "SpeedTrailA1"
		a1.Position = Vector3.new(0, -1.2, 0)
		a1.Parent = root
		objects[#objects + 1] = a1

		local trail = Instance.new("Trail")
		trail.Name = "SpeedCubeTrail"
		trail.Attachment0 = a0
		trail.Attachment1 = a1
		trail.Color = TRAIL_COLOR
		trail.Lifetime = SpeedCubeService.TRAIL_LIFETIME
		trail.MinLength = 0.1
		trail.LightEmission = 1
		trail.LightInfluence = 0
		trail.WidthScale = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(1, 0.1),
		})
		trail.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.1),
			NumberSequenceKeypoint.new(1, 0.6),
		})
		trail.FaceCamera = true
		trail.Parent = root
		objects[#objects + 1] = trail

		local sparks = Instance.new("ParticleEmitter")
		sparks.Name = "SpeedCubeSparks"
		sparks.Texture = "rbxasset://textures/particles/sparkles_main.dds"
		sparks.Color = ColorSequence.new(CUBE_COLOR, Color3.fromRGB(120, 230, 255))
		sparks.Size = NumberSequence.new(0.5, 0)
		sparks.Lifetime = NumberRange.new(0.3, 0.6)
		sparks.Speed = NumberRange.new(1, 3)
		sparks.Rate = 35
		sparks.LightEmission = 1
		sparks.Parent = root
		objects[#objects + 1] = sparks
	end

	local highlight = Instance.new("Highlight")
	highlight.Name = "SpeedCubeHighlight"
	highlight.FillColor = CUBE_COLOR
	highlight.FillTransparency = 0.55
	highlight.OutlineColor = Color3.fromRGB(180, 245, 255)
	highlight.OutlineTransparency = 0.2
	highlight.Parent = character
	objects[#objects + 1] = highlight

	character:SetAttribute("SpeedBoosted", true)

	boostTokenCounter += 1
	local token = boostTokenCounter
	local durationSeconds = math.max(0.1, duration)

	activeBoosts[player] = {
		character = character,
		humanoid = humanoid,
		baseSpeed = baseSpeed,
		token = token,
		cubeIndex = entry.index,
		objects = objects,
	}

	task.delay(durationSeconds, function()
		local current = activeBoosts[player]
		if current ~= nil and current.token == token then
			clearBoost(player)
		end
	end)

	return true
end

local function tryCollectAtPosition(entry: CubeEntry): ()
	if not entry.active then
		return
	end

	local overlap = OverlapParams.new()
	overlap.FilterType = Enum.RaycastFilterType.Exclude
	overlap.FilterDescendantsInstances = { entry.part }
	overlap.MaxParts = 32

	-- Caixa de coleta levemente generosa em volta do cubo no chão.
	local boxSize = Vector3.new(SpeedCubeService.CUBE_SIZE.X + 1, SpeedCubeService.CUBE_SIZE.Y + 2, SpeedCubeService.CUBE_SIZE.Z + 1)
	local parts = Workspace:GetPartBoundsInBox(entry.part.CFrame, boxSize, overlap)

	local seen: { [Player]: boolean } = {}
	for _, part in parts do
		if not entry.active then
			return
		end
		local character = part:FindFirstAncestorOfClass("Model")
		if character ~= nil and character.Parent ~= nil then
			local humanoid = character:FindFirstChildOfClass("Humanoid")
			local player = Players:GetPlayerFromCharacter(character)
			if player ~= nil and humanoid ~= nil and humanoid.Health > 0 and not seen[player] then
				seen[player] = true
				-- Jogadores já com boost deixam os cubos no chão para os outros.
				if activeBoosts[player] == nil then
					if grantBoost(player, entry, SpeedCubeService.BOOST_DURATION) then
						return
					end
				end
			end
		end
	end
end

local function buildCube(parent: Instance, index: number, spotIndex: number): CubeEntry
	local part = Instance.new("Part")
	part.Name = "SpeedCube" .. index
	part.Size = SpeedCubeService.CUBE_SIZE
	part.Anchored = true
	part.Material = Enum.Material.Neon
	part.Color = CUBE_COLOR
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	-- Nunca afete o movimento nem as trajetórias das balas.
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Massless = true

	local light = Instance.new("PointLight")
	light.Name = "Glow"
	light.Color = CUBE_COLOR
	light.Brightness = 2
	light.Range = 16
	light.Parent = part

	local sparkles = Instance.new("ParticleEmitter")
	sparkles.Name = "Sparkles"
	sparkles.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	sparkles.Color = ColorSequence.new(Color3.fromRGB(120, 230, 255), CUBE_COLOR)
	sparkles.Size = NumberSequence.new(0.45, 0)
	sparkles.Lifetime = NumberRange.new(0.8, 1.4)
	sparkles.Speed = NumberRange.new(0.5, 1.5)
	sparkles.Rate = 14
	sparkles.SpreadAngle = Vector2.new(180, 180)
	sparkles.Acceleration = Vector3.new(0, 1.2, 0)
	sparkles.LightEmission = 1
	sparkles.LightInfluence = 0
	sparkles.Parent = part

	local entry: CubeEntry = {
		index = index,
		part = part,
		light = light,
		sparkles = sparkles,
		active = true,
		spotIndex = spotIndex,
	}
	setCubeActive(entry, true, spotIndex)
	part.Parent = parent
	return entry
end

function SpeedCubeService.init(): ()
	if initialized then
		return
	end
	initialized = true

	local folder = Workspace:FindFirstChild(SpeedCubeService.FOLDER_NAME)
	if folder ~= nil and not folder:IsA("Folder") then
		folder:Destroy()
		folder = nil
	end
	if folder == nil then
		local newFolder = Instance.new("Folder")
		newFolder.Name = SpeedCubeService.FOLDER_NAME
		newFolder.Parent = Workspace
		folder = newFolder
	end
	table.clear(cubes)

	local usedSpots: { [number]: boolean } = {}
	local count = math.min(SpeedCubeService.CUBE_COUNT, #SPAWN_SPOTS)
	for i = 1, count do
		-- Aleatorize o layout inicial sem duplicatas.
		local candidates: { number } = {}
		for s = 1, #SPAWN_SPOTS do
			if not usedSpots[s] and isSpotClear(s) then
				candidates[#candidates + 1] = s
			end
		end
		if #candidates == 0 then
			for s = 1, #SPAWN_SPOTS do
				if not usedSpots[s] then
					candidates[#candidates + 1] = s
				end
			end
		end
		spotIndex = candidates[math.random(1, #candidates)]
		usedSpots[spotIndex] = true
		cubes[i] = buildCube(folder :: Folder, i, spotIndex)
	end

	-- Loop de coleta no servidor (confiável mesmo com WalkSpeed muito alto).
	task.spawn(function()
		while initialized do
			for _, entry in cubes do
				if entry.active then
					tryCollectAtPosition(entry)
				end
			end
			task.wait(0.2)
		end
	end)

	-- Limpeza na morte / respawn / saída, para que os cubos nunca fiquem presos faltando.
	LifecycleService.addDiedListener(function(player: Player, character: Model)
		local state = activeBoosts[player]
		if state ~= nil and state.character == character then
			clearBoost(player)
		end
	end)

	Players.PlayerRemoving:Connect(function(player: Player)
		clearBoost(player)
	end)
end

function SpeedCubeService.isBoosted(player: Player): boolean
	return activeBoosts[player] ~= nil
end

-- ======================== AJUDANTES DE TESTE ========================

function SpeedCubeService._getActiveCubeCount(): number
	local n = 0
	for _, entry in cubes do
		if entry.active then
			n += 1
		end
	end
	return n
end

function SpeedCubeService._getCubePositions(): { Vector3 }
	local positions: { Vector3 } = {}
	for _, entry in cubes do
		positions[#positions + 1] = entry.part.Position
	end
	return positions
end

function SpeedCubeService._getCubePart(index: number): Part?
	local entry = cubes[index]
	if entry == nil then
		return nil
	end
	return entry.part
end

-- Concede boost diretamente com duração personalizada opcional (para testes rápidos).
function SpeedCubeService._grantBoostForTest(player: Player, cubeIndex: number, duration: number?): boolean
	local entry = cubes[cubeIndex]
	if entry == nil or not entry.active or activeBoosts[player] ~= nil then
		return false
	end
	return grantBoost(player, entry, duration or SpeedCubeService.BOOST_DURATION)
end

return SpeedCubeService
