--!strict
-- StatusEffectService — os "feitiços" autoritativos no servidor das duas armas
-- especiais (Sprint 7). É quem aplica e desmancha efeitos que mudam o corpo.
--
-- 🎓 Dois efeitos:
--   - ShrinkRay ("Raio Encolhedor"): encolhe a vítima para escala 0.25x por 6s.
--     Ela leva dano de bala normal (15), não pode ser pisada por si mesma, e
--     MORRE na hora quando outro jogador vivo a pisa ou encosta nela (pseudo-
--     arma "Stomp", creditada a quem pisou).
--   - FreezeGun ("Freeze"): congela a vítima no lugar por 5s — WalkSpeed 0,
--     JumpPower 0, LinearVelocity de vetor zero + AssemblyLinearVelocity zerado,
--     envolvida num bloco de gelo inerte + brilho gelado. Sobrepõe o boost de
--     velocidade e o lentidão do chiclete enquanto ativo, e depois devolve o
--     estado de movimento anterior.
--
-- 🎓 Convivência com os outros "donos" do WalkSpeed (nunca briga com eles):
--   - Boost do SpeedCubeService (WalkSpeed = 72, atributo SpeedBoosted): vence
--     enquanto ativo; quando o boost acaba, o encolhimento reassume a velocidade.
--   - Lentidão do chiclete do GrenadeService: vence enquanto gumSlow estiver
--     ativo; quando o chiclete expira (restoreWalkSpeed limpa o gumSlow ANTES de
--     escrever o WalkSpeed), nosso ouvinte de WalkSpeed reassome a velocidade do
--     encolhimento na hora.
--
-- 🎓 Exclusão mútua: UM efeito por jogador em `activeEffects`. Reaplicar ou
-- trocar limpa o efeito anterior primeiro, para que as escalas nunca se
-- multipliquem e as instâncias visuais/restrições nunca vazem nem dupliquem.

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

StatusEffectService.FREEZE_DURATION = 5
StatusEffectService.FREEZE_WALKSPEED = 0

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
	kind: string, -- "shrink" | "freeze"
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
	-- O SpeedCubeService define WalkSpeed = 72 ANTES de definir o atributo e
	-- ANTES de preencher activeBoosts; nunca sobrescreva esse frame de passagem.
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
	-- O Freeze sempre vence, até sobre um boost de velocidade ou lentidão do chiclete.
	if record.kind == "freeze" then
		return StatusEffectService.FREEZE_WALKSPEED
	end
	if isBoostActive(record.player, record.character, humanoid) then
		return nil -- o boost é o dono do WalkSpeed (72)
	end
	if GrenadeService._getGumState(record.player).slowed then
		return nil -- a lentidão do chiclete é a dona do WalkSpeed até expirar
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

	-- Janela vertical baseada nos PÉS: os pés de quem pisa não podem estar bem
	-- abaixo dos pés da vítima nem muito acima da cabeça dela. Cobre pisar de
	-- cima (pés na cabeça da vítima) e encostar no mesmo chão ("encostar").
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
	record.stomped = true -- protection against double Touched/Heartbeat in the same frame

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

	-- Registre a atribuição ANTES de causar o dano letal, para que o
	-- MatchService.onPlayerDied veja "Stomp" por stomperPlayer em lastDamage.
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

	-- Desconecte ANTES de restaurar as propriedades, para que nossos próprios ouvintes não rodem.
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

	-- Restaure as escalas (NumberValues).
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

	-- Restaure JumpPower, WalkSpeed e atributos apenas no mesmo corpo vivo.
	if character.Parent ~= nil and humanoid.Parent ~= nil then
		pcall(function()
			if record.kind == "freeze" then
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
			character:SetAttribute("Frozen", false)
		end)
	end
end

local function buildFreezeVisuals(record: EffectRecord)
	local character = record.character
	local root = record.root
	local freezeColor = WeaponConfig.FreezeGun.tracerColor

	pcall(function()
		root.AssemblyLinearVelocity = Vector3.zero
	end)

	local attachment = Instance.new("Attachment")
	attachment.Name = "FreezeAttachment"
	attachment.Parent = root
	record.instances[#record.instances + 1] = attachment

	local velocity = Instance.new("LinearVelocity")
	velocity.Name = "FreezeLinearVelocity"
	velocity.Attachment0 = attachment
	velocity.RelativeTo = Enum.ActuatorRelativeTo.World
	-- O modo Vector com velocidade zero prega o assembly inteiro no lugar, até
	-- contra knockback, sem ancorar a raiz (o Humanoid continua saudável).
	velocity.VelocityConstraintMode = Enum.VelocityConstraintMode.Vector
	velocity.VectorVelocity = Vector3.zero
	velocity.MaxForce = math.max(50000, root.AssemblyMass * 8000)
	velocity.Parent = root
	record.instances[#record.instances + 1] = velocity

	local ice = Instance.new("Part")
	ice.Name = "FreezeIceBlock"
	ice.Size = Vector3.new(3.0, 5.2, 3.0)
	ice.Material = Enum.Material.Ice
	ice.Color = freezeColor
	ice.Transparency = 0.55
	ice.CanCollide = false
	ice.CanTouch = false
	ice.CanQuery = false
	ice.Massless = true
	ice.Anchored = false
	ice.Parent = character

	local weld = Instance.new("WeldConstraint")
	weld.Name = "FreezeIceWeld"
	weld.Part0 = root
	weld.Part1 = ice
	weld.Parent = character
	record.instances[#record.instances + 1] = weld

	record.instances[#record.instances + 1] = ice

	local highlight = Instance.new("Highlight")
	highlight.Name = "FreezeHighlight"
	highlight.FillColor = freezeColor
	highlight.FillTransparency = 0.62
	highlight.OutlineColor = Color3.fromRGB(225, 245, 255)
	highlight.OutlineTransparency = 0.15
	highlight.Parent = character
	record.instances[#record.instances + 1] = highlight

	table.insert(record.connections, RunService.Heartbeat:Connect(function()
		if record.cleaned or velocity.Parent == nil then
			return
		end
		velocity.MaxForce = math.max(50000, root.AssemblyMass * 8000)
		velocity.VectorVelocity = Vector3.zero
		pcall(function()
			root.AssemblyLinearVelocity = Vector3.zero
		end)
	end))
end

local function setupShrinkStomp(record: EffectRecord)
	local player = record.player
	local character = record.character

	-- Touched nas partes do corpo (a geometria é revalidada por canStomp).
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

	-- A checagem de proximidade no Heartbeat captura pisões de cima mesmo quando
	-- partes miúdas não registram um evento Touched de colisão.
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
	elseif weaponId == "FreezeGun" then
		kind = "freeze"
		scale = 1 -- o freeze envolve a vítima sem mudar o tamanho dela
		duration = StatusEffectService.FREEZE_DURATION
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

	-- Limpe qualquer efeito anterior primeiro: restaure as escalas originais
	-- antes do novo snapshot, para que reaplicar nunca multiplique escala nem WalkSpeed.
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
	character:SetAttribute("Frozen", kind == "freeze")

	if kind == "freeze" then
		humanoid.JumpPower = 0
	end
	applyEffectWalkSpeed(record)

	-- Mudanças externas de WalkSpeed (fim do boost, chiclete expira/aplica, reset de rodada).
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

	-- Rede de segurança periódica (ex.: scripts de spawn resetando o WalkSpeed em silêncio).
	table.insert(record.connections, RunService.Heartbeat:Connect(function()
		if record.cleaned then
			return
		end
		applyEffectWalkSpeed(record)
	end))

	-- Limpeza do ciclo de vida: morte (Humanoid.Died + LifecycleService),
	-- destruição do personagem, jogador saindo.
	table.insert(record.connections, humanoid.Died:Connect(function()
		cleanupEffect(player, record)
	end))
	table.insert(record.connections, character.Destroying:Connect(function()
		cleanupEffect(player, record)
	end))

	if kind == "shrink" then
		setupShrinkStomp(record)
	else
		buildFreezeVisuals(record)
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
		-- Corpo novo: limpe o estado velho e garanta que os atributos padrão estão limpos.
		local record = activeEffects[player]
		if record ~= nil then
			cleanupEffect(player, record)
		end
		character:SetAttribute("Shrunk", false)
		character:SetAttribute("Frozen", false)
	end)
end

function StatusEffectService.onWeaponHit(attacker: any, hit: any, weaponId: any): boolean
	if weaponId ~= "ShrinkRay" and weaponId ~= "FreezeGun" then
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

-- ======================== AJUDANTES DE TESTE ========================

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
