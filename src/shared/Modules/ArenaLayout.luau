--!strict
-- ArenaLayout — o greybox "The Three Lanes" (os Três Corredores) (doc de design, seção 4).
--
-- 🎓 "Greybox" = a arena montada em caixas cinzas simples, antes de ter arte
-- bonita. É a planta baixa do jogo: paredes, pisos e divisórias que já definem
-- ONDE as balas quicam e ONDE elas morrem. Pense no esqueleto de um prédio antes
-- da fachada.
--
-- Construtor "idempotente": chamar build(workspace) SUBSTITUI qualquer arena
-- existente por uma igual (a mesma geometria etiquetada). Chamar duas vezes não
-- duplica nada — como imprimir uma página: sai sempre uma.
--
-- Mora em ReplicatedStorage para poder ser chamado pelo servidor EM RUNTIME e
-- também pelo Studio MCP em modo Edit, para "assar" (bake) o mapa no place
-- canônico place.rbxlx.

local CollectionService = game:GetService("CollectionService")
local Lighting = game:GetService("Lighting")

local bulletBounce = game:GetService("ReplicatedStorage"):WaitForChild("BulletBounce")
local SurfaceTags = require(script.Parent:WaitForChild("SurfaceTags"))

local ArenaLayout = {}

ArenaLayout.NAME = "BulletBounceArena"
ArenaLayout.CEILING_HEIGHT = 10
ArenaLayout.LANE_DIVIDER_X = 16
ArenaLayout.CROSSING_HALF_WIDTH = 8

local function makePart(
	parent: Model,
	name: string,
	size: Vector3,
	position: Vector3,
	material: Enum.Material,
	color: Color3,
	tag: string?,
	yawDegrees: number?
): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = CFrame.new(position) * CFrame.Angles(0, math.rad(yawDegrees or 0), 0)
	part.Anchored = true
	part.Material = material
	part.Color = color
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent

	if tag ~= nil then
		CollectionService:AddTag(part, tag)
	end
	return part
end

local function makeSpawn(parent: Model, name: string, position: Vector3, color: Color3): SpawnLocation
	local spawn = Instance.new("SpawnLocation")
	spawn.Name = name
	spawn.Size = Vector3.new(6, 0.6, 6)
	spawn.CFrame = CFrame.new(position)
	spawn.Anchored = true
	spawn.Neutral = true
	spawn.Enabled = true
	spawn.Duration = 0
	spawn.Material = Enum.Material.SmoothPlastic
	spawn.Color = color
	spawn.Transparency = 0.35
	spawn.Parent = parent
	return spawn
end

local function styleLighting(): ()
	Lighting.ClockTime = 21
	Lighting.Brightness = 1.5
	Lighting.Ambient = Color3.fromRGB(38, 42, 52)
	Lighting.OutdoorAmbient = Color3.fromRGB(42, 48, 60)
	Lighting.FogEnd = 180

	local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere")
	if atmosphere == nil then
		atmosphere = Instance.new("Atmosphere")
		atmosphere.Parent = Lighting
	end
	atmosphere.Density = 0.25
	atmosphere.Glare = 0.1
	atmosphere.Color = Color3.fromRGB(70, 82, 105)

	-- Polimento do Sprint 5: um bloom (brilho) sutil no neon/emissivo.
	-- O Roblox atual renomeou as classes de pós-efeito: "Bloom" agora é
	-- "BloomEffect" (Instance.new("Bloom") falha), e o ColorCorrection foi
	-- substituído pelo ColorGradingEffect da migração (conjunto de propriedades
	-- diferente — deixado no padrão). Defensivo: um contratempo de pós-efeito
	-- NUNCA pode quebrar a construção da arena (por isso o pcall).
	local bloom = Lighting:FindFirstChildOfClass("BloomEffect")
	if bloom == nil then
		local okCreate, created = pcall(function()
			return Instance.new("BloomEffect")
		end)
		if okCreate and created ~= nil then
			(created :: Instance).Parent = Lighting
			bloom = created :: Instance
		end
	end
	if bloom ~= nil then
		(bloom :: any).Intensity = 0.4
		(bloom :: any).Threshold = 1
		(bloom :: any).Size = 28
	end
end

--[[
	Peça de DECORAÇÃO: ancorada, sem etiqueta e invisível para raycasts/balas/
	movimento (CanQuery/CanCollide/CanTouch = false). O polimento visual do
	Sprint 5 nunca toca a balística — é só enfeite.
]]
local function makeDecor(
	parent: Model,
	name: string,
	size: Vector3,
	position: Vector3,
	material: Enum.Material,
	color: Color3
): BasePart
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = CFrame.new(position)
	part.Material = material
	part.Color = color
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Anchored = true
	part.Massless = true
	part.Parent = parent
	return part :: BasePart
end

local function decorate(arena: Model): ()
	-- Faixas de pista no chão: linhas-guia neon fracas descendo cada corredor.
	local laneXs = { -33, 0, 33 }
	local laneColors = {
		Color3.fromRGB(40, 58, 88),
		Color3.fromRGB(52, 50, 84),
		Color3.fromRGB(40, 58, 88),
	}
	for i, laneX in laneXs do
		makeDecor(arena, "LaneStrip" .. i, Vector3.new(1.6, 0.06, 92), Vector3.new(laneX, 0.03, 0), Enum.Material.Neon, laneColors[i])
	end

	-- Acabamento das paredes: duas faixas horizontais em cada parede externa.
	local trimColor = Color3.fromRGB(28, 32, 40)
	for _, y in { 1.4, 8.6 } do
		makeDecor(arena, "TrimWest" .. y, Vector3.new(1.2, 0.5, 100), Vector3.new(-50.5, y, 0), Enum.Material.Metal, trimColor)
		makeDecor(arena, "TrimEast" .. y, Vector3.new(1.2, 0.5, 100), Vector3.new(50.5, y, 0), Enum.Material.Metal, trimColor)
		makeDecor(arena, "TrimNorth" .. y, Vector3.new(100, 0.5, 1.2), Vector3.new(0, y, -50.5), Enum.Material.Metal, trimColor)
		makeDecor(arena, "TrimSouth" .. y, Vector3.new(100, 0.5, 1.2), Vector3.new(0, y, 50.5), Enum.Material.Metal, trimColor)
	end

	-- Destques no topo das divisórias: quente na divisória interna, frio na externa.
	local dividerSegments = {
		{ z = -33, length = 34 },
		{ z = 0, length = 16 },
		{ z = 33, length = 34 },
	}
	for _, seg in dividerSegments do
		makeDecor(arena, "DividerAccentInt" .. seg.z, Vector3.new(1.1, 0.16, seg.length), Vector3.new(-16, 9.6, seg.z), Enum.Material.Neon, Color3.fromRGB(112, 72, 36))
		makeDecor(arena, "DividerAccentExt" .. seg.z, Vector3.new(1.1, 0.16, seg.length), Vector3.new(16, 9.6, seg.z), Enum.Material.Neon, Color3.fromRGB(42, 74, 104))
	end

	-- Luminárias de teto (corredores do meio + externo; o corredor interno tem
	-- a laje baixa CeilingBounce em y≈8.3).
	local warmFixture = Color3.fromRGB(255, 238, 205)
	for _, fx in { 0, 34 } do
		for _, fz in { -30, 0, 30 } do
			local fixture = makeDecor(arena, `Fixture_{fx}_{fz}`, Vector3.new(5, 0.12, 1.4), Vector3.new(fx, 9.8, fz), Enum.Material.Neon, warmFixture)
			local light = Instance.new("PointLight")
			light.Color = Color3.fromRGB(255, 240, 214)
			light.Brightness = 0.55
			light.Range = 20
			light.Parent = fixture
		end
	end

	-- Faixas de perigo nas zonas de absorb (bandas amarelo/preto, borda da frente).
	local hazardYellow = Color3.fromRGB(222, 184, 40)
	local hazardBlack = Color3.fromRGB(24, 24, 27)
	local absorbZones = {
		{ name = "Interior", centerX = -34, centerZ = 0, topY = 3, width = 8, depth = 8 },
		{ name = "Middle", centerX = 0, centerZ = -32, topY = 3, width = 6, depth = 6 },
		{ name = "Exterior", centerX = 34, centerZ = 24, topY = 3, width = 8, depth = 8 },
		{ name = "Crossing", centerX = 0, centerZ = 12, topY = 2, width = 4, depth = 4 },
	}
	for _, zone in absorbZones do
		local stripeWidth = zone.width / 5
		for s = 1, 5 do
			local color = if s % 2 == 1 then hazardYellow else hazardBlack
			local x = zone.centerX - zone.width / 2 + stripeWidth * (s - 0.5)
			local z = zone.centerZ - zone.depth / 2 + 0.7
			makeDecor(arena, `Hazard_{zone.name}_{s}`, Vector3.new(stripeWidth, 0.07, 1.2), Vector3.new(x, zone.topY + 0.04, z), Enum.Material.SmoothPlastic, color)
		end
	end

	-- Faixa brilhante atravessando cada painel de ricochete.
	local panelPositions = {
		Vector3.new(-7, 4, -26),
		Vector3.new(7, 4, -26),
		Vector3.new(-7, 4, 26),
		Vector3.new(7, 4, 26),
	}
	for i, position in panelPositions do
		makeDecor(arena, "PanelBand" .. i, Vector3.new(0.56, 0.3, 9.4), position, Enum.Material.Neon, Color3.fromRGB(56, 128, 168))
	end

	-- Placas brilhantes nos pads de spawn (azul no lado sul, laranja no norte).
	local southGlow = Color3.fromRGB(56, 100, 140)
	local northGlow = Color3.fromRGB(140, 76, 58)
	local spawnSpecs = {
		{ x = -34, z = -42, color = southGlow },
		{ x = 0, z = -42, color = southGlow },
		{ x = 34, z = -42, color = southGlow },
		{ x = -34, z = 42, color = northGlow },
		{ x = 0, z = 42, color = northGlow },
		{ x = 34, z = 42, color = northGlow },
	}
	for i, spec in spawnSpecs do
		makeDecor(arena, "SpawnGlow" .. i, Vector3.new(5.4, 0.06, 5.4), Vector3.new(spec.x, 0.93, spec.z), Enum.Material.Neon, spec.color)
	end

	-- Atmosfera de vaga-lumes (Sprint 6): faíscas quentes à deriva preenchendo a arena.
	-- Hóspedes inertes e ancorados; textura sparkles embutida (sem asset externo).
	local fireflyPositions = {
		Vector3.new(-33, 3, -30), Vector3.new(-33, 5, 2), Vector3.new(-33, 3, 30),
		Vector3.new(0, 4, -24), Vector3.new(0, 6, 6), Vector3.new(0, 3, 30),
		Vector3.new(33, 3, -30), Vector3.new(33, 5, 2), Vector3.new(33, 3, 30),
		Vector3.new(-16, 4, -12), Vector3.new(16, 4, 12), Vector3.new(0, 5, -45),
	}
	for i, position in fireflyPositions do
		local host = makeDecor(arena, "FireflyHost" .. i, Vector3.new(0.2, 0.2, 0.2), position, Enum.Material.SmoothPlastic, Color3.fromRGB(255, 240, 160))
		host.Transparency = 1

		local emitter = Instance.new("ParticleEmitter")
		emitter.Name = "Fireflies"
		emitter.Texture = "rbxasset://textures/particles/sparkles_main.dds"
		emitter.Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0.0, Color3.fromRGB(255, 244, 160)),
			ColorSequenceKeypoint.new(0.5, Color3.fromRGB(214, 255, 140)),
			ColorSequenceKeypoint.new(1.0, Color3.fromRGB(255, 214, 110)),
		})
		emitter.Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0.0, 0),
			NumberSequenceKeypoint.new(0.2, 0.34),
			NumberSequenceKeypoint.new(0.8, 0.28),
			NumberSequenceKeypoint.new(1.0, 0),
		})
		emitter.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0.0, 1),
			NumberSequenceKeypoint.new(0.15, 0.25),
			NumberSequenceKeypoint.new(0.5, 0.6),
			NumberSequenceKeypoint.new(0.85, 0.3),
			NumberSequenceKeypoint.new(1.0, 1),
		})
		emitter.Lifetime = NumberRange.new(4, 7)
		emitter.Rate = 6
		emitter.Speed = NumberRange.new(0.3, 0.9)
		emitter.SpreadAngle = Vector2.new(180, 180)
		emitter.Acceleration = Vector3.new(0, 0.12, 0)
		emitter.LightEmission = 1
		emitter.LightInfluence = 0
		emitter.ZOffset = 1
		emitter.Parent = host
	end
end

--[[
	Constrói (ou substitui) a arena de três corredores sob `parent` (workspace).
	Devolve o Model criado.
]]
function ArenaLayout.build(parent: Instance): Model
	local previous = parent:FindFirstChild(ArenaLayout.NAME)
	if previous ~= nil then
		previous:Destroy()
	end

	local arena = Instance.new("Model")
	arena.Name = ArenaLayout.NAME
	arena.Parent = parent

	local concrete = Color3.fromRGB(96, 100, 108)
	local metal = Color3.fromRGB(76, 96, 112)
	local steel = Color3.fromRGB(120, 138, 152)
	local wood = Color3.fromRGB(118, 82, 52)
	local dirt = Color3.fromRGB(88, 72, 54)

	local ricochet = SurfaceTags.RICOCHET_TAG
	local absorb = SurfaceTags.ABSORB_TAG
	local ceilingHeight = ArenaLayout.CEILING_HEIGHT
	local dividerX = ArenaLayout.LANE_DIVIDER_X

	-- A "casca" da arena: piso + teto a 10 studs + quatro paredes externas.
	makePart(arena, "Floor", Vector3.new(100, 1, 100), Vector3.new(0, -0.5, 0), Enum.Material.Concrete, concrete, ricochet)
	makePart(arena, "Ceiling", Vector3.new(100, 1, 100), Vector3.new(0, ceilingHeight + 0.5, 0), Enum.Material.Concrete, concrete, ricochet)
	makePart(arena, "WestWall", Vector3.new(1, 12, 102), Vector3.new(-50.5, 5, 0), Enum.Material.Concrete, concrete, ricochet)
	makePart(arena, "EastWall", Vector3.new(1, 12, 102), Vector3.new(50.5, 5, 0), Enum.Material.CorrodedMetal, metal, ricochet)
	makePart(arena, "NorthWall", Vector3.new(102, 12, 1), Vector3.new(0, 5, -50.5), Enum.Material.Concrete, concrete, ricochet)
	makePart(arena, "SouthWall", Vector3.new(102, 12, 1), Vector3.new(0, 5, 50.5), Enum.Material.Concrete, concrete, ricochet)

	-- Divisórias dos corredores: três "pernas" cada uma, deixando passagens de
	-- 16 studs em z = ±12 (os cruzamentos entre corredores).
	local dividerSegments = {
		{ name = "SouthLeg", z = -33, length = 34 },
		{ name = "CenterLeg", z = 0, length = 16 },
		{ name = "NorthLeg", z = 33, length = 34 },
	}
	for _, seg in dividerSegments do
		makePart(
			arena,
			"InteriorDivider_" .. seg.name,
			Vector3.new(1, ceilingHeight, seg.length),
			Vector3.new(-dividerX, ceilingHeight / 2, seg.z),
			Enum.Material.Concrete,
			concrete,
			ricochet
		)
		makePart(
			arena,
			"ExteriorDivider_" .. seg.name,
			Vector3.new(1, ceilingHeight, seg.length),
			Vector3.new(dividerX, ceilingHeight / 2, seg.z),
			Enum.Material.CorrodedMetal,
			metal,
			ricochet
		)
	end

	-- Teto baixo (8 studs) no corredor interno, para o "ping-pong" chão/teto.
	makePart(
		arena,
		"CeilingBounce",
		Vector3.new(28, 0.6, 68),
		Vector3.new(-34, 8.3, 0),
		Enum.Material.Concrete,
		concrete,
		ricochet
	)

	-- Painéis de canto a 45° para geometria de "dobre quique" proposital.
	makePart(arena, "CornerShot_Interior", Vector3.new(0.6, 8, 10), Vector3.new(-44, 4, -34), Enum.Material.CorrodedMetal, steel, ricochet, 45)
	makePart(arena, "CornerShot_Exterior", Vector3.new(0.6, 8, 10), Vector3.new(44, 4, 34), Enum.Material.CorrodedMetal, steel, ricochet, -45)
	makePart(arena, "CornerShot_Middle", Vector3.new(0.6, 8, 8), Vector3.new(0, 4, 0), Enum.Material.DiamondPlate, steel, ricochet, 45)

	-- Painéis de metal de ricochete designados no corredor do meio (com luz de borda tática).
	local panelPositions = {
		Vector3.new(-7, 4, -26),
		Vector3.new(7, 4, -26),
		Vector3.new(-7, 4, 26),
		Vector3.new(7, 4, 26),
	}
	for i, position in panelPositions do
		local panel = makePart(
			arena,
			"RicochetPanel" .. i,
			Vector3.new(0.5, 8, 10),
			position,
			Enum.Material.Metal,
			steel,
			ricochet
		)

		local light = Instance.new("PointLight")
		light.Color = Color3.fromRGB(120, 190, 255)
		light.Brightness = 0.6
		light.Range = 14
		light.Parent = panel
	end

	-- Armadilhas de absorb: caixotes de madeira e montes de terra matam o ricochete.
	makePart(arena, "AbsorbZone_Interior", Vector3.new(8, 3, 8), Vector3.new(-34, 1.5, 0), Enum.Material.WoodPlanks, wood, absorb)
	makePart(arena, "AbsorbZone_Middle", Vector3.new(6, 3, 6), Vector3.new(0, 1.5, -32), Enum.Material.WoodPlanks, wood, absorb)
	makePart(arena, "AbsorbZone_Exterior", Vector3.new(8, 3, 8), Vector3.new(34, 1.5, 24), Enum.Material.WoodPlanks, wood, absorb)
	makePart(arena, "AbsorbZone_Crossing", Vector3.new(4, 2, 4), Vector3.new(0, 1, 12), Enum.Material.Mud, dirt, absorb)

	-- "Guerra psicológica": parece reflexiva, mas NÃO é balística (sem query/colisão).
	local mirror = makePart(arena, "MirrorWall", Vector3.new(10, 8, 0.2), Vector3.new(0, 4, 42), Enum.Material.Foil, Color3.fromRGB(220, 230, 240))
	mirror.CanCollide = false
	mirror.CanQuery = false
	mirror.CanTouch = false
	mirror.Reflectance = 0.85
	CollectionService:AddTag(mirror, "MirrorSurface")

	-- Spawns: a 84 studs de distância entre corredores, respawn de 0s para iteração rápida.
	makeSpawn(arena, "Spawn_Interior_South", Vector3.new(-34, 0.6, -42), Color3.fromRGB(90, 160, 220))
	makeSpawn(arena, "Spawn_Middle_South", Vector3.new(0, 0.6, -42), Color3.fromRGB(90, 160, 220))
	makeSpawn(arena, "Spawn_Exterior_South", Vector3.new(34, 0.6, -42), Color3.fromRGB(90, 160, 220))
	makeSpawn(arena, "Spawn_Interior_North", Vector3.new(-34, 0.6, 42), Color3.fromRGB(220, 120, 90))
	makeSpawn(arena, "Spawn_Middle_North", Vector3.new(0, 0.6, 42), Color3.fromRGB(220, 120, 90))
	makeSpawn(arena, "Spawn_Exterior_North", Vector3.new(34, 0.6, 42), Color3.fromRGB(220, 120, 90))

	-- Polimento visual do Sprint 5 (só decoração — a balística fica intacta).
	decorate(arena)

	styleLighting()
	print(`[BulletBounce] arena built: {#arena:GetChildren()} parts, ` ..
		`{ #CollectionService:GetTagged(ricochet)} ricochet, ` ..
		`{ #CollectionService:GetTagged(absorb)} absorb`)
	return arena
end

return ArenaLayout
