--!strict
-- HealthCubeService — os cubos VERMELHOS de vida no chão (Sprint 8).
-- São os "curativos", como os cogumelos de vida de um jogo de plataforma:
-- encostar recupera vida.
--
-- 🎓 Irmão direto do SpeedCubeService (os cubos azuis de velocidade): mesmo
-- modelo de coleta, mas menor, vermelho, e em vez de boost de velocidade ele
-- RESTAURA a vida.
--
-- Regras:
--   - Vários cubos vermelhos pequenos ficam no chão da arena (CUBE_COUNT).
--   - Um jogador que encosta/pega um cubo ativo recupera HEAL_FRACTION (25%)
--     do seu MaxHealth, limitado ao MaxHealth. A cura passa por
--     LifecycleService.authorizeHeal: o clamp anti-regen do servidor reverteria
--     qualquer mudança de Health para cima sem essa autorização.
--   - Um jogador já com a vida cheia NÃO consome o cubo, então os cubos sempre
--     ficam no chão para quem ainda precisa de cura.
--   - Após ser coletado, o cubo fica escondido e REAPARECE em um lugar DIFERENTE
--     do chão após RESPAWN_DELAY segundos.
--
-- 🎓 Segurança da balística e da física (idêntica aos cubos azuis):
--   Os cubos são Anchored e têm CanCollide=false, CanQuery=false, CanTouch=false.
--   Nunca bloqueiam o movimento, nunca mudam raycasts/ricochetes e nunca disparam
--   eventos de toque de física; a coleta usa consultas de sobreposição no servidor.

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local LifecycleService = require(script.Parent:WaitForChild("LifecycleService"))

local HealthCubeService = {}

HealthCubeService.CUBE_COUNT = 4
HealthCubeService.CUBE_SIZE = Vector3.new(1.4, 1.4, 1.4) -- menor que os cubos azuis de 2 studs
HealthCubeService.CUBE_Y = 0.9
HealthCubeService.HEAL_FRACTION = 0.25 -- restaura 25% do MaxHealth
HealthCubeService.RESPAWN_DELAY = 10 -- segundos até um cubo coletado reaparecer em outro lugar
HealthCubeService.FOLDER_NAME = "HealthCubes"

local CUBE_COLOR = Color3.fromRGB(255, 55, 55)
local SPARK_COLOR = Color3.fromRGB(255, 170, 170)

-- Posições de chão escolhidas à mão nas 3 pistas (o topo do chão é y = 0),
-- longe de divisórias (x = +-16), armadilhas de absorb, painéis de ricochete,
-- painéis de canto e spawns. Lista de lugares seguros compartilhada com os cubos
-- azuis; isSpotClear adicionalmente evita lugares atualmente ocupados por um cubo
-- azul, para que os dois conjuntos nunca se empilhem.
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

local cubes: { CubeEntry } = {}
local initialized = false

local function positionForSpot(spotIndex: number): Vector3
	local spot = SPAWN_SPOTS[spotIndex]
	return Vector3.new(spot.X, HealthCubeService.CUBE_Y, spot.Y)
end

local function isSpotTaken(spotIndex: number, ignoreCubeIndex: number): boolean
	for _, cube in cubes do
		if cube.index ~= ignoreCubeIndex and cube.active and cube.spotIndex == spotIndex then
			return true
		end
	end
	return false
end

-- Verdadeiro quando o lugar está dentro de uma parede/caixote/painel/pad de
-- spawn OU já está sendo usado por um cubo azul de velocidade (para que os cubos
-- vermelho e azul nunca se empilhem na mesma peça).
local function isSpotClear(spotIndex: number): boolean
	local pos = positionForSpot(spotIndex)
	local boxSize = Vector3.new(
		HealthCubeService.CUBE_SIZE.X + 0.6,
		HealthCubeService.CUBE_SIZE.Y + 0.6,
		HealthCubeService.CUBE_SIZE.Z + 0.6
	)
	local overlap = OverlapParams.new()
	overlap.FilterType = Enum.RaycastFilterType.Exclude
	local exclude: { Instance } = {}
	local folder = Workspace:FindFirstChild(HealthCubeService.FOLDER_NAME)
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

	-- Evite empilhar em cima de um cubo azul de velocidade (serviço/pasta separada).
	local speedFolder = Workspace:FindFirstChild("SpeedCubes")
	if speedFolder ~= nil then
		for _, sc in speedFolder:GetChildren() do
			if sc:IsA("BasePart") then
				local dx = sc.Position.X - pos.X
				local dy = sc.Position.Y - pos.Y
				local dz = sc.Position.Z - pos.Z
				if (dx * dx + dy * dy + dz * dz) < 6.25 then -- dentro de 2.5 studs
					return false
				end
			end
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

-- Um flash vermelho breve + faíscas no jogador curado, como feedback da coleta.
local function spawnHealFeedback(character: Model): ()
	local objects: { Instance } = {}

	local highlight = Instance.new("Highlight")
	highlight.Name = "HealthCubeFlash"
	highlight.FillColor = CUBE_COLOR
	highlight.FillTransparency = 0.5
	highlight.OutlineColor = SPARK_COLOR
	highlight.OutlineTransparency = 0.2
	highlight.Parent = character
	objects[#objects + 1] = highlight

	local root = character:FindFirstChild("HumanoidRootPart")
	if root ~= nil and root:IsA("BasePart") then
		local sparks = Instance.new("ParticleEmitter")
		sparks.Name = "HealthCubeSparks"
		sparks.Texture = "rbxasset://textures/particles/sparkles_main.dds"
		sparks.Color = ColorSequence.new(CUBE_COLOR, SPARK_COLOR)
		sparks.Size = NumberSequence.new(0.5, 0)
		sparks.Lifetime = NumberRange.new(0.3, 0.6)
		sparks.Speed = NumberRange.new(2, 5)
		sparks.Rate = 60
		sparks.LightEmission = 1
		sparks.Parent = root
		objects[#objects + 1] = sparks
	end

	task.delay(0.6, function()
		for _, obj in objects do
			if obj.Parent ~= nil then
				pcall(function()
					obj:Destroy()
				end)
			end
		end
	end)
end

-- Cura o jogador, esconde o cubo e agenda seu reaparecimento em outro lugar.
-- Devolve false (e deixa o cubo intacto) quando o jogador está com a vida cheia.
local function healFromCube(player: Player, entry: CubeEntry): boolean
	local character = player.Character
	if character == nil or character.Parent == nil then
		return false
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid == nil or humanoid.Health <= 0 then
		return false
	end
	-- Jogadores com a vida cheia deixam o cubo no chão para os outros.
	if humanoid.Health >= humanoid.MaxHealth then
		return false
	end

	setCubeActive(entry, false, nil)

	local healAmount = humanoid.MaxHealth * HealthCubeService.HEAL_FRACTION
	local newHealth = math.min(humanoid.MaxHealth, humanoid.Health + healAmount)
	-- O LifecycleService trava mudanças de Health para cima (regra do sem-regen):
	-- autorize ESTA cura exata para que o cubo realmente restaure a vida (bug do Sprint 8).
	LifecycleService.authorizeHeal(humanoid, newHealth)
	humanoid.Health = newHealth

	spawnHealFeedback(character)

	task.delay(HealthCubeService.RESPAWN_DELAY, function()
		if entry.active then
			return
		end
		local nextSpot = pickFreeSpot(entry.spotIndex, entry.index)
		if nextSpot == entry.spotIndex then
			nextSpot = (entry.spotIndex % #SPAWN_SPOTS) + 1
		end
		setCubeActive(entry, true, nextSpot)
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

	-- Caixa de coleta levemente generosa em volta do cubo (menor) no chão.
	local boxSize = Vector3.new(
		HealthCubeService.CUBE_SIZE.X + 1,
		HealthCubeService.CUBE_SIZE.Y + 2,
		HealthCubeService.CUBE_SIZE.Z + 1
	)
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
				-- Jogadores com a vida cheia deixam os cubos no chão para os outros.
				if humanoid.Health < humanoid.MaxHealth then
					if healFromCube(player, entry) then
						return
					end
				end
			end
		end
	end
end

local function buildCube(parent: Instance, index: number, spotIndex: number): CubeEntry
	local part = Instance.new("Part")
	part.Name = "HealthCube" .. index
	part.Size = HealthCubeService.CUBE_SIZE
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
	light.Range = 12
	light.Parent = part

	local sparkles = Instance.new("ParticleEmitter")
	sparkles.Name = "Sparkles"
	sparkles.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	sparkles.Color = ColorSequence.new(SPARK_COLOR, CUBE_COLOR)
	sparkles.Size = NumberSequence.new(0.35, 0)
	sparkles.Lifetime = NumberRange.new(0.8, 1.4)
	sparkles.Speed = NumberRange.new(0.5, 1.5)
	sparkles.Rate = 12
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

function HealthCubeService.init(): ()
	if initialized then
		return
	end
	initialized = true

	local folder = Workspace:FindFirstChild(HealthCubeService.FOLDER_NAME)
	if folder ~= nil and not folder:IsA("Folder") then
		folder:Destroy()
		folder = nil
	end
	if folder == nil then
		local newFolder = Instance.new("Folder")
		newFolder.Name = HealthCubeService.FOLDER_NAME
		newFolder.Parent = Workspace
		folder = newFolder
	end
	table.clear(cubes)

	local usedSpots: { [number]: boolean } = {}
	local count = math.min(HealthCubeService.CUBE_COUNT, #SPAWN_SPOTS)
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
		local spotIndex = candidates[math.random(1, #candidates)]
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
end

-- ======================== AJUDANTES DE TESTE ========================

function HealthCubeService._getActiveCubeCount(): number
	local n = 0
	for _, entry in cubes do
		if entry.active then
			n += 1
		end
	end
	return n
end

function HealthCubeService._getCubePositions(): { Vector3 }
	local positions: { Vector3 } = {}
	for _, entry in cubes do
		positions[#positions + 1] = entry.part.Position
	end
	return positions
end

function HealthCubeService._getCubePart(index: number): Part?
	local entry = cubes[index]
	if entry == nil then
		return nil
	end
	return entry.part
end

-- Coleta o cubo em cubeIndex para o jogador (cura se não estiver com a vida cheia).
-- Devolve true quando o cubo foi consumido.
function HealthCubeService._collectForTest(player: Player, cubeIndex: number): boolean
	local entry = cubes[cubeIndex]
	if entry == nil or not entry.active then
		return false
	end
	return healFromCube(player, entry)
end

return HealthCubeService