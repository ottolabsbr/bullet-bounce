--!strict
-- HudService — HUD de combate minimalista + placar FFA/UI de rodada (Sprint 4).
--
-- Elementos:
--   Crosshair      centro; fica verde quando a superfície mirada ricocheteia
--   Ammo label     OCULTA por padrão; inspeção do carregador (R) a exibe por 2s
--   Damage edges   bordas vermelhas da tela piscam quando o jogador local é atingido
--   Weapon bar     6 botões de armas + 1 botão de granada, centro inferior
--   Touch buttons  botões na tela FOGO / PENTE / PLACAR (somente toque)
--   Match bar      fase + cronômetro da rodada (centro superior), vencedor nos Resultados
--   Kill feed      últimas 5 eliminações (superior direito), inclui tags de quique
--   Kill confirm   feedback local de abate / morte (abaixo da mira)
--   Scoreboard     segure Tab (ou ButtonSelect), ou alterne PLACAR no toque:
--                  Abates / Mortes / K-D para até 12 jogadores

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local bulletBounce = ReplicatedStorage:WaitForChild("BulletBounce")
local Types = require(bulletBounce:WaitForChild("Shared"):WaitForChild("Types"))
local SurfaceTags = require(bulletBounce:WaitForChild("Modules"):WaitForChild("SurfaceTags"))
local WeaponConfig = require(bulletBounce:WaitForChild("Modules"):WaitForChild("WeaponConfig"))
local MatchConfig = require(bulletBounce:WaitForChild("Modules"):WaitForChild("MatchConfig"))

local HudService = {}

export type MatchState = {
	phase: string,
	roundNumber: number,
	phaseEndsAt: number,
	scoreLimit: number,
	winnerUserId: number,
	winnerName: string,
}

local CROSSHAIR_COLOR_DEFAULT = Color3.fromRGB(235, 235, 235)
local CROSSHAIR_COLOR_RICOCHET = Color3.fromRGB(90, 255, 140)
local CROSSHAIR_UPDATE_INTERVAL = 0.12

local COLOR_PANEL = Color3.fromRGB(16, 17, 22)
local COLOR_TEXT = Color3.fromRGB(235, 235, 235)
local COLOR_MUTED = Color3.fromRGB(175, 180, 190)
local COLOR_ACCENT = Color3.fromRGB(255, 200, 100)
local COLOR_KILL = Color3.fromRGB(110, 255, 150)
local COLOR_DEATH = Color3.fromRGB(255, 95, 95)

local WEAPON_SHORT_NAMES: { [string]: string } = {
	Corner = "Corner",
	BankShot = "Bank Shot",
	Skipper = "Skipper",
	Mirror = "Mirror",
	ShrinkRay = "Encolhedor",
	FreezeGun = "Freeze",
	Grenade = "Granada",
	Stomp = "Pisoteio",
}

local player = Players.LocalPlayer
local camera = workspace.CurrentCamera

local ammoLabel: TextLabel? = nil
local reloadLabel: TextLabel? = nil

-- Weapon bar (Sprint 9): 6 weapon slots + 1 grenade slot, click/tap to use.
local WEAPON_BAR_ORDER = {
	"Corner", "BankShot", "Skipper", "Mirror", "ShrinkRay", "FreezeGun", "Grenade",
}
local GRENADE_ACCENT = Color3.fromRGB(255, 120, 220)

type WeaponBarSlot = {
	weaponId: string,
	root: TextButton,
	key: TextLabel,
	name: TextLabel,
	underline: Frame,
	scale: UIScale,
}

local weaponBarSlots: { WeaponBarSlot } = {}
local weaponSelectCallback: ((weaponId: string) -> ())? = nil
local grenadeCallback: (() -> ())? = nil
local currentBarWeapon = "Corner"

local crosshairParts: { Frame }? = nil
local damageEdges: { Frame } = {}
local touchFireButton: TextButton? = nil
local touchReloadButton: TextButton? = nil

local matchState: MatchState = {
	phase = "Intermission",
	roundNumber = 1,
	phaseEndsAt = 0,
	scoreLimit = MatchConfig.SCORE_LIMIT,
	winnerUserId = 0,
	winnerName = "",
}

local phaseLabel: TextLabel? = nil
local phaseSubLabel: TextLabel? = nil
local respawnLabel: TextLabel? = nil
local killConfirmLabel: TextLabel? = nil
local hitmarkerLabel: TextLabel? = nil
local killFeedContainer: Frame? = nil
local resultsPanel: Frame? = nil
local resultsWinnerLabel: TextLabel? = nil
local resultsTopLabel: TextLabel? = nil
local scoreboardPanel: Frame? = nil
local scoreboardMetaLabel: TextLabel? = nil
local scoreboardScale: UIScale? = nil

type ScoreboardRowWidgets = {
	root: Frame,
	name: TextLabel,
	kills: TextLabel,
	deaths: TextLabel,
	kd: TextLabel,
}
local scoreboardRows: { ScoreboardRowWidgets } = {}

local feedItems: { TextLabel } = {}
local scoreboardHeld = false
local scoreboardToggled = false
local hideAmmoToken = 0
local killConfirmToken = 0
local hitmarkerToken = 0

local refreshScoreboard: () -> ()

local function makeFrame(name: string, parent: GuiObject, size: UDim2, position: UDim2, color: Color3): Frame
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.AnchorPoint = Vector2.new(0.5, 0.5)
	frame.Size = size
	frame.Position = position
	frame.BackgroundColor3 = color
	frame.BorderSizePixel = 0
	frame.Parent = parent
	return frame
end

local function makeLabel(name: string, parent: GuiObject, position: UDim2, size: UDim2): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Size = size
	label.Position = position
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamMedium
	label.TextSize = 18
	label.TextColor3 = COLOR_TEXT
	label.TextStrokeTransparency = 0.6
	label.Text = ""
	label.Parent = parent
	return label
end

local function addCorner(parent: GuiObject, radius: number): ()
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = parent
end

local function escapeRich(text: string): string
	return (text:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

local function formatClock(seconds: number): string
	local s = math.max(0, math.ceil(seconds))
	return string.format("%02d:%02d", math.floor(s / 60), s % 60)
end

local function getKills(target: Player): number
	local folder = target:FindFirstChild("leaderstats")
	local stat = folder and folder:FindFirstChild("Kills")
	if stat ~= nil and stat:IsA("IntValue") then
		return stat.Value
	end
	return 0
end

local function getDeaths(target: Player): number
	local folder = target:FindFirstChild("leaderstats")
	local stat = folder and folder:FindFirstChild("Deaths")
	if stat ~= nil and stat:IsA("IntValue") then
		return stat.Value
	end
	return 0
end

local function getSortedPlayers(): { Player }
	local list = Players:GetPlayers()
	table.sort(list, function(a: Player, b: Player): boolean
		local ka, kb = getKills(a), getKills(b)
		if ka ~= kb then
			return ka > kb
		end
		local da, db = getDeaths(a), getDeaths(b)
		if da ~= db then
			return da < db
		end
		return a.Name < b.Name
	end)
	return list
end

local function buildCrosshair(root: ScreenGui): ()
	local container = Instance.new("Frame")
	container.Name = "Crosshair"
	container.AnchorPoint = Vector2.new(0.5, 0.5)
	container.Size = UDim2.fromOffset(40, 40)
	container.Position = UDim2.fromScale(0.5, 0.5)
	container.BackgroundTransparency = 1
	container.Parent = root

	local parts = {}
	local thickness = 2
	local gap = 5
	local length = 9

	-- horizontal left / right, vertical top / bottom (offsets in pixels)
	local specs = {
		{ size = UDim2.fromOffset(length, thickness), dx = -(gap + length / 2), dy = 0 },
		{ size = UDim2.fromOffset(length, thickness), dx = gap + length / 2, dy = 0 },
		{ size = UDim2.fromOffset(thickness, length), dx = 0, dy = -(gap + length / 2) },
		{ size = UDim2.fromOffset(thickness, length), dx = 0, dy = gap + length / 2 },
	}

	for i, spec in specs do
		local bar = Instance.new("Frame")
		bar.Name = "Bar" .. i
		bar.AnchorPoint = Vector2.new(0.5, 0.5)
		bar.Size = spec.size
		bar.Position = UDim2.fromOffset(20 + spec.dx, 20 + spec.dy)
		bar.BackgroundColor3 = CROSSHAIR_COLOR_DEFAULT
		bar.BorderSizePixel = 0
		bar.Parent = container
		table.insert(parts, bar)
	end

	crosshairParts = parts

	local hitmarker = makeLabel(
		"Hitmarker",
		root,
		UDim2.new(0.5, 0, 0.5, 26),
		UDim2.fromOffset(40, 24)
	)
	hitmarker.Text = "✕"
	hitmarker.TextSize = 20
	hitmarker.Font = Enum.Font.GothamBold
	hitmarker.TextColor3 = COLOR_ACCENT
	hitmarker.TextTransparency = 1
	hitmarkerLabel = hitmarker
end

local function buildDamageEdges(root: ScreenGui): ()
	damageEdges = {}

	local thickness = UDim2.fromScale(0.06, 1)
	local thicknessH = UDim2.fromScale(1, 0.06)

	local specs = {
		{ size = thicknessH, position = UDim2.fromScale(0.5, 0.03) },
		{ size = thicknessH, position = UDim2.fromScale(0.5, 0.97) },
		{ size = thickness, position = UDim2.fromScale(0.03, 0.5) },
		{ size = thickness, position = UDim2.fromScale(0.97, 0.5) },
	}

	for i, spec in specs do
		local edge = makeFrame("DamageEdge" .. i, root, spec.size, spec.position, Color3.fromRGB(200, 20, 20))
		edge.BackgroundTransparency = 1
		local gradient = Instance.new("UIGradient")
		gradient.Rotation = 90
		gradient.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.2),
			NumberSequenceKeypoint.new(0.5, 0.75),
			NumberSequenceKeypoint.new(1, 0.2),
		})
		gradient.Parent = edge
		table.insert(damageEdges, edge)
	end
end

local function buildTouchButtons(root: ScreenGui): ()
	local fire = Instance.new("TextButton")
	fire.Name = "TouchFire"
	fire.AnchorPoint = Vector2.new(0.5, 0.5)
	fire.Size = UDim2.fromOffset(110, 110)
	fire.Position = UDim2.new(1, -90, 1, -200)
	fire.BackgroundColor3 = Color3.fromRGB(30, 30, 30)
	fire.BackgroundTransparency = 0.35
	fire.Text = "FOGO"
	fire.TextColor3 = Color3.fromRGB(255, 255, 255)
	fire.Font = Enum.Font.GothamBold
	fire.TextSize = 20
	fire.Visible = false
	fire.Parent = root
	addCorner(fire, 55)
	touchFireButton = fire

	local reload = Instance.new("TextButton")
	reload.Name = "TouchReload"
	reload.AnchorPoint = Vector2.new(0.5, 0.5)
	reload.Size = UDim2.fromOffset(70, 70)
	reload.Position = UDim2.new(1, -90, 1, -300)
	reload.BackgroundColor3 = Color3.fromRGB(30, 30, 30)
	reload.BackgroundTransparency = 0.35
	reload.Text = "PENTE"
	reload.TextColor3 = Color3.fromRGB(255, 255, 255)
	reload.Font = Enum.Font.GothamBold
	reload.TextSize = 14
	reload.Visible = false
	reload.Parent = root
	addCorner(reload, 35)
	touchReloadButton = reload

	local scoreboard = Instance.new("TextButton")
	scoreboard.Name = "TouchScoreboard"
	scoreboard.AnchorPoint = Vector2.new(0.5, 0.5)
	scoreboard.Size = UDim2.fromOffset(70, 56)
	scoreboard.Position = UDim2.new(1, -90, 1, -375)
	scoreboard.BackgroundColor3 = Color3.fromRGB(30, 30, 30)
	scoreboard.BackgroundTransparency = 0.35
	scoreboard.Text = "PLACAR"
	scoreboard.TextColor3 = Color3.fromRGB(255, 255, 255)
	scoreboard.Font = Enum.Font.GothamBold
	scoreboard.TextSize = 13
	scoreboard.Visible = false
	scoreboard.Parent = root
	addCorner(scoreboard, 12)
	scoreboard.Activated:Connect(function()
		scoreboardToggled = not scoreboardToggled
		if scoreboardPanel ~= nil then
			scoreboardPanel.Visible = scoreboardHeld or scoreboardToggled
		end
		refreshScoreboard()
	end)

	local function updateVisibility(): ()
		local isTouch = UserInputService.PreferredInput == Enum.PreferredInput.Touch
		fire.Visible = isTouch
		reload.Visible = isTouch
		scoreboard.Visible = isTouch
	end

	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(updateVisibility)
	updateVisibility()
end

local function buildMatchWidgets(root: ScreenGui): ()
	local bar = makeFrame("MatchBar", root, UDim2.fromOffset(350, 56), UDim2.new(0.5, 0, 0, 42), COLOR_PANEL)
	bar.AnchorPoint = Vector2.new(0.5, 0)
	bar.BackgroundTransparency = 0.3
	addCorner(bar, 8)

	local pLabel = makeLabel("PhaseLabel", bar, UDim2.new(0.5, 0, 0, 18), UDim2.new(1, -16, 0, 24))
	pLabel.Font = Enum.Font.GothamBold
	pLabel.TextSize = 16
	phaseLabel = pLabel

	local subLabel = makeLabel("PhaseSubLabel", bar, UDim2.new(0.5, 0, 0, 39), UDim2.new(1, -16, 0, 20))
	subLabel.TextSize = 12
	subLabel.TextColor3 = COLOR_MUTED
	phaseSubLabel = subLabel

	local feed = Instance.new("Frame")
	feed.Name = "KillFeed"
	feed.AnchorPoint = Vector2.new(1, 0)
	feed.Position = UDim2.new(1, -16, 0, 16)
	feed.Size = UDim2.fromOffset(480, 160)
	feed.BackgroundTransparency = 1
	feed.Parent = root
	killFeedContainer = feed

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	layout.VerticalAlignment = Enum.VerticalAlignment.Top
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 4)
	layout.Parent = feed

	local confirm = makeLabel("KillConfirm", root, UDim2.new(0.5, 0, 0.5, 64), UDim2.fromOffset(560, 34))
	confirm.Font = Enum.Font.GothamBold
	confirm.TextSize = 22
	confirm.TextTransparency = 1
	killConfirmLabel = confirm

	local respawn = makeLabel("RespawnLabel", root, UDim2.new(0.5, 0, 0.5, 98), UDim2.fromOffset(520, 26))
	respawn.Font = Enum.Font.GothamMedium
	respawn.TextSize = 15
	respawn.TextColor3 = COLOR_DEATH
	respawn.Visible = false
	respawnLabel = respawn
end

local function buildResultsPanel(root: ScreenGui): ()
	local panel = makeFrame("ResultsPanel", root, UDim2.fromOffset(460, 216), UDim2.new(0.5, 0, 0.28, 0), COLOR_PANEL)
	panel.BackgroundTransparency = 0.18
	panel.Visible = false
	addCorner(panel, 10)
	resultsPanel = panel

	local title = makeLabel("Title", panel, UDim2.new(0.5, 0, 0, 24), UDim2.new(1, -24, 0, 22))
	title.Text = "FIM DE RODADA"
	title.Font = Enum.Font.GothamBold
	title.TextSize = 14
	title.TextColor3 = COLOR_MUTED

	local winner = makeLabel("Winner", panel, UDim2.new(0.5, 0, 0, 62), UDim2.new(1, -24, 0, 38))
	winner.Font = Enum.Font.GothamBold
	winner.TextSize = 28
	winner.TextColor3 = COLOR_ACCENT
	winner.TextTruncate = Enum.TextTruncate.AtEnd
	resultsWinnerLabel = winner

	local top = makeLabel("TopThree", panel, UDim2.new(0.5, 0, 0, 140), UDim2.new(1, -32, 0, 110))
	top.Font = Enum.Font.GothamMedium
	top.TextSize = 15
	top.TextYAlignment = Enum.TextYAlignment.Top
	top.RichText = true
	top.Text = ""
	resultsTopLabel = top
end

local function makeScoreboardRow(parent: Frame, index: number): ScoreboardRowWidgets
	local row = Instance.new("Frame")
	row.Name = "Row" .. index
	row.Position = UDim2.fromOffset(12, 98 + (index - 1) * 27)
	row.Size = UDim2.new(1, -24, 0, 25)
	row.BackgroundColor3 = Color3.fromRGB(40, 44, 54)
	row.BackgroundTransparency = 1
	row.BorderSizePixel = 0
	row.Visible = false
	row.Parent = parent
	addCorner(row, 5)

	local name = makeLabel("Name", row, UDim2.fromOffset(168, 12.5), UDim2.fromOffset(320, 24))
	name.AnchorPoint = Vector2.new(0.5, 0.5)
	name.Position = UDim2.fromOffset(12 + 160, 12.5)
	name.TextXAlignment = Enum.TextXAlignment.Left
	name.TextSize = 14
	name.TextTruncate = Enum.TextTruncate.AtEnd

	local kills = makeLabel("Kills", row, UDim2.new(0, 368, 0.5, 0), UDim2.fromOffset(52, 24))
	kills.TextSize = 14
	kills.Font = Enum.Font.GothamBold

	local deaths = makeLabel("Deaths", row, UDim2.new(0, 452, 0.5, 0), UDim2.fromOffset(52, 24))
	deaths.TextSize = 14
	deaths.TextColor3 = COLOR_MUTED

	local kd = makeLabel("KD", row, UDim2.new(0, 536, 0.5, 0), UDim2.fromOffset(52, 24))
	kd.TextSize = 13
	kd.TextColor3 = COLOR_MUTED

	return { root = row, name = name, kills = kills, deaths = deaths, kd = kd }
end

local function buildScoreboard(root: ScreenGui): ()
	local panel = makeFrame("ScoreboardPanel", root, UDim2.fromOffset(600, 464), UDim2.fromScale(0.5, 0.5), COLOR_PANEL)
	panel.BackgroundTransparency = 0.1
	panel.Visible = false
	addCorner(panel, 10)
	scoreboardPanel = panel

	local scale = Instance.new("UIScale")
	scale.Parent = panel
	scoreboardScale = scale

	local function updateScale(): ()
		local viewport = camera and camera.ViewportSize or Vector2.new(1280, 720)
		scale.Scale = math.clamp(math.min(viewport.X / 660, viewport.Y / 520), 0.5, 1)
	end
	updateScale()
	if camera ~= nil then
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(updateScale)
	end

	local title = makeLabel("Title", panel, UDim2.fromOffset(300, 26), UDim2.fromOffset(560, 28))
	title.Text = "PLACAR  —  FFA"
	title.Font = Enum.Font.GothamBold
	title.TextSize = 20
	title.TextColor3 = COLOR_ACCENT

	local meta = makeLabel("Meta", panel, UDim2.fromOffset(300, 52), UDim2.fromOffset(560, 20))
	meta.Font = Enum.Font.GothamMedium
	meta.TextSize = 13
	meta.TextColor3 = COLOR_MUTED
	scoreboardMetaLabel = meta

	local colSpecs = {
		{ text = "JOGADOR", x = 28, align = Enum.TextXAlignment.Left, w = 320 },
		{ text = "ABATES", x = 342, align = Enum.TextXAlignment.Center, w = 52 },
		{ text = "MORTES", x = 426, align = Enum.TextXAlignment.Center, w = 52 },
		{ text = "K/D", x = 510, align = Enum.TextXAlignment.Center, w = 52 },
	}
	for i, spec in colSpecs do
		local col = makeLabel("Col" .. i, panel, UDim2.fromOffset(spec.x + spec.w / 2, 82), UDim2.fromOffset(spec.w, 20))
		col.Text = spec.text
		col.TextXAlignment = spec.align
		col.TextSize = 12
		col.Font = Enum.Font.GothamBold
		col.TextColor3 = COLOR_MUTED
	end

	local footer = makeLabel("Footer", panel, UDim2.new(0.5, 0, 1, -22), UDim2.fromOffset(560, 20))
	footer.Text = "Segure Tab para ver   ·   Armas liberadas   ·   Sem regeneração de vida"
	footer.TextSize = 12
	footer.TextColor3 = COLOR_MUTED

	for i = 1, MatchConfig.MAX_PLAYERS do
		scoreboardRows[i] = makeScoreboardRow(panel, i)
	end
end

refreshScoreboard = function(): ()
	local panel = scoreboardPanel
	if panel == nil or not panel.Visible then
		return
	end

	local sorted = getSortedPlayers()
	local remaining = math.max(0, matchState.phaseEndsAt - workspace:GetServerTimeNow())

	if scoreboardMetaLabel ~= nil then
		local phaseText = if matchState.phase == "Playing"
			then "Em andamento  ·  " .. formatClock(remaining)
			elseif matchState.phase == "Intermission" then "Aquecimento  ·  " .. formatClock(remaining)
			else "Resultado"
		scoreboardMetaLabel.Text = string.format(
			"Rodada %d  ·  %s  ·  Meta: %d abates  ·  %d/%d jogadores",
			matchState.roundNumber,
			phaseText,
			matchState.scoreLimit,
			#sorted,
			MatchConfig.MAX_PLAYERS
		)
	end

	local topKills = if #sorted > 0 then getKills(sorted[1]) else 0

	for i, widgets in scoreboardRows do
		local target = sorted[i]
		if target == nil then
			widgets.root.Visible = false
			continue
		end

		local kills = getKills(target)
		local deaths = getDeaths(target)
		local ratio = kills / math.max(deaths, 1)

		widgets.name.Text = target.DisplayName
		widgets.kills.Text = tostring(kills)
		widgets.deaths.Text = tostring(deaths)
		widgets.kd.Text = string.format("%.1f", ratio)

		local isLocal = target == player
		widgets.name.TextColor3 = if isLocal then COLOR_ACCENT else COLOR_TEXT
		widgets.name.Font = if isLocal then Enum.Font.GothamBold else Enum.Font.GothamMedium

		if kills > 0 and kills == topKills then
			widgets.root.BackgroundColor3 = Color3.fromRGB(70, 58, 28)
			widgets.root.BackgroundTransparency = 0.35
		elseif isLocal then
			widgets.root.BackgroundColor3 = Color3.fromRGB(36, 58, 86)
			widgets.root.BackgroundTransparency = 0.35
		else
			widgets.root.BackgroundTransparency = 1
		end
		widgets.root.Visible = true
	end
end

local function refreshResultsPanel(): ()
	local panel = resultsPanel
	if panel == nil then
		return
	end

	local isResults = matchState.phase == "Results"
	panel.Visible = isResults
	if not isResults then
		return
	end

	if resultsWinnerLabel ~= nil then
		if matchState.winnerUserId ~= 0 then
			resultsWinnerLabel.Text = matchState.winnerName
			resultsWinnerLabel.TextColor3 = COLOR_ACCENT
		elseif matchState.winnerName == "Empate" then
			resultsWinnerLabel.Text = "EMPATE"
			resultsWinnerLabel.TextColor3 = COLOR_TEXT
		else
			resultsWinnerLabel.Text = "SEM VENCEDOR"
			resultsWinnerLabel.TextColor3 = COLOR_MUTED
		end
	end

	if resultsTopLabel ~= nil then
		local sorted = getSortedPlayers()
		local lines: { string } = {}
		local medals = { "1º", "2º", "3º" }
		for i = 1, math.min(3, #sorted) do
			local target = sorted[i]
			lines[#lines + 1] = string.format(
				"%s  %s   —   %d abates / %d mortes",
				medals[i],
				escapeRich(target.DisplayName),
				getKills(target),
				getDeaths(target)
			)
		end
		resultsTopLabel.RichText = true
		resultsTopLabel.Text = if #lines > 0 then table.concat(lines, "\n") else "Sem jogadores"
	end
end

local function refreshMatchLoop(): ()
	task.spawn(function()
		local lastScoreboardRefresh = 0
		while true do
			local remaining = math.max(0, matchState.phaseEndsAt - workspace:GetServerTimeNow())

			if phaseLabel ~= nil then
				if matchState.phase == "Playing" then
					phaseLabel.Text = string.format("RODADA %d  ·  %s", matchState.roundNumber, formatClock(remaining))
					phaseLabel.TextColor3 = COLOR_TEXT
				elseif matchState.phase == "Intermission" then
					phaseLabel.Text = "AQUECIMENTO  ·  " .. formatClock(remaining)
					phaseLabel.TextColor3 = COLOR_ACCENT
				else
					phaseLabel.Text = "FIM DE RODADA  ·  " .. formatClock(remaining)
					phaseLabel.TextColor3 = COLOR_ACCENT
				end
			end

			if phaseSubLabel ~= nil then
				if matchState.phase == "Playing" then
					phaseSubLabel.Text = string.format("Meta: %d abates   ·   Segure Tab: placar", matchState.scoreLimit)
				elseif matchState.phase == "Intermission" then
					phaseSubLabel.Text = "Tiros livres de aquecimento (não contam no placar)"
				else
					phaseSubLabel.Text = "Próxima rodada em " .. math.ceil(remaining) .. "s"
				end
			end

			if respawnLabel ~= nil then
				local character = player.Character
				local humanoid = character and character:FindFirstChildOfClass("Humanoid")
				local isDead = humanoid == nil or humanoid.Health <= 0
				respawnLabel.Visible = isDead
				if isDead then
					respawnLabel.Text = "ELIMINADO — renascendo em instantes..."
				end
			end

			if scoreboardPanel ~= nil then
				scoreboardPanel.Visible = scoreboardHeld or scoreboardToggled
			end

			local now = os.clock()
			if now - lastScoreboardRefresh >= 0.3 then
				lastScoreboardRefresh = now
				refreshScoreboard()
				refreshResultsPanel()
			end

			task.wait(0.2)
		end
	end)
end

local function startCrosshairTracker(): ()
	task.spawn(function()
		local rayParams = RaycastParams.new()
		rayParams.FilterType = Enum.RaycastFilterType.Exclude

		while camera ~= nil do
			local parts = crosshairParts
			if parts ~= nil then
				local viewportSize = camera.ViewportSize
				local ray = camera:ViewportPointToRay(viewportSize.X / 2, viewportSize.Y / 2)

				rayParams.FilterDescendantsInstances = { player.Character }
				local result = workspace:Raycast(ray.Origin, ray.Direction * 60, rayParams)

				local color = CROSSHAIR_COLOR_DEFAULT
				if result ~= nil and SurfaceTags.isRicochet(result.Instance) then
					color = CROSSHAIR_COLOR_RICOCHET
				end

				for _, bar in parts do
					if bar.BackgroundColor3 ~= color then
						bar.BackgroundColor3 = color
					end
				end
			end
			task.wait(CROSSHAIR_UPDATE_INTERVAL)
		end
	end)
end

local function refreshWeaponBar(): ()
	for _, slot in weaponBarSlots do
		local selected = slot.weaponId == currentBarWeapon
		slot.root.BackgroundColor3 = if selected then Color3.fromRGB(64, 54, 30) else COLOR_PANEL
		slot.root.BackgroundTransparency = if selected then 0.12 else 0.45
		slot.key.TextColor3 = if selected then COLOR_ACCENT else COLOR_MUTED
		slot.name.Font = if selected then Enum.Font.GothamBold else Enum.Font.GothamMedium
		slot.name.TextColor3 = if selected then COLOR_TEXT else COLOR_MUTED
		slot.underline.BackgroundTransparency = if selected or slot.weaponId == "Grenade" then 0 else 0.65

		local target = if selected then 1.06 else 1
		local tween = TweenService:Create(
			slot.scale,
			TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ Scale = target }
		)
		tween:Play()
	end
end

local function buildWeaponBar(root: ScreenGui): ()
	local bar = Instance.new("Frame")
	bar.Name = "WeaponBar"
	bar.AnchorPoint = Vector2.new(0.5, 1)
	bar.Position = UDim2.new(0.5, 0, 1, -14)
	bar.Size = UDim2.fromOffset(0, 50)
	bar.AutomaticSize = Enum.AutomaticSize.X
	bar.BackgroundTransparency = 1
	bar.Parent = root

	-- Shrink the bar to fit narrow phone screens without wrapping or clipping.
	local barScale = Instance.new("UIScale")
	barScale.Parent = bar
	local buttonWidth = 96
	local buttonGap = 6
	local fullWidth = #WEAPON_BAR_ORDER * buttonWidth + (#WEAPON_BAR_ORDER - 1) * buttonGap
	local function updateBarScale(): ()
		local viewportX = root.AbsoluteSize.X
		if viewportX <= 0 then
			return
		end
		barScale.Scale = math.min(1, (viewportX - 16) / fullWidth)
	end
	root:GetPropertyChangedSignal("AbsoluteSize"):Connect(updateBarScale)
	updateBarScale()

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.VerticalAlignment = Enum.VerticalAlignment.Bottom
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, buttonGap)
	layout.Parent = bar

	for i, weaponId in WEAPON_BAR_ORDER do
		local config = WeaponConfig[weaponId]
		local isGrenade = weaponId == "Grenade"

		local slot = Instance.new("TextButton")
		slot.Name = "Slot" .. weaponId
		slot.Size = UDim2.fromOffset(buttonWidth, 48)
		slot.BackgroundColor3 = COLOR_PANEL
		slot.BackgroundTransparency = 0.45
		slot.AutoButtonColor = false
		slot.Text = ""
		slot.LayoutOrder = i
		slot.Parent = bar
		addCorner(slot, 7)

		local scale = Instance.new("UIScale")
		scale.Parent = slot

		local key = makeLabel("Key", slot, UDim2.new(0, 14, 0, 12), UDim2.fromOffset(20, 18))
		key.AnchorPoint = Vector2.new(0, 0)
		key.Text = if isGrenade then "G" else tostring(i)
		key.TextSize = 12
		key.Font = Enum.Font.GothamBold
		key.TextXAlignment = Enum.TextXAlignment.Left
		key.TextColor3 = COLOR_MUTED

		local name = makeLabel("Name", slot, UDim2.new(0.5, 0, 0.5, 2), UDim2.fromOffset(88, 20))
		name.Text = WEAPON_SHORT_NAMES[weaponId] or weaponId
		name.TextSize = 12

		local underline = Instance.new("Frame")
		underline.Name = "Accent"
		underline.AnchorPoint = Vector2.new(0.5, 1)
		underline.Position = UDim2.new(0.5, 0, 1, -4)
		underline.Size = UDim2.fromOffset(64, 3)
		underline.BackgroundColor3 = if isGrenade then GRENADE_ACCENT else config.tracerColor
		underline.BorderSizePixel = 0
		underline.BackgroundTransparency = if isGrenade then 0 else 0.65
		underline.Parent = slot
		addCorner(underline, 2)

		slot.Activated:Connect(function()
			if isGrenade then
				if grenadeCallback ~= nil then
					grenadeCallback()
				end
			elseif weaponSelectCallback ~= nil then
				weaponSelectCallback(weaponId)
			end
		end)

		weaponBarSlots[#weaponBarSlots + 1] = {
			weaponId = weaponId,
			root = slot,
			key = key,
			name = name,
			underline = underline,
			scale = scale,
		}
	end

	refreshWeaponBar()
end

--[[
	Creates the HUD. Must run before InputService.init so the touch buttons
	exist for the UIButton bindings. Returns the buttons for input wiring.
]]
function HudService.init(): { fire: TextButton?, reload: TextButton? }
	local gui = Instance.new("ScreenGui")
	gui.Name = "BulletBounceHud"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 10
	gui.Parent = player:WaitForChild("PlayerGui")

	buildCrosshair(gui)
	buildDamageEdges(gui)
	buildTouchButtons(gui)
	buildMatchWidgets(gui)
	buildResultsPanel(gui)
	buildScoreboard(gui)

	ammoLabel = makeLabel("AmmoLabel", gui, UDim2.new(0.5, 0, 0.80, 0), UDim2.fromOffset(300, 30))
	-- TTK heritage: the magazine is hidden until inspected (R).
	ammoLabel.Visible = false

	-- Reload warning (Sprint 8): visible while the magazine is empty/reloading.
	reloadLabel = makeLabel("ReloadLabel", gui, UDim2.new(0.5, 0, 0.62, 0), UDim2.fromOffset(360, 28))
	reloadLabel.Text = "RECARREGANDO…"
	reloadLabel.TextSize = 20
	reloadLabel.Font = Enum.Font.GothamBold
	reloadLabel.TextColor3 = Color3.fromRGB(255, 120, 90)
	reloadLabel.Visible = false

	-- Only the clickable buttons (no extra weapon text behind the bar).
	buildWeaponBar(gui)

	startCrosshairTracker()
	refreshMatchLoop()

	return {
		fire = touchFireButton,
		reload = touchReloadButton,
	}
end

function HudService.setScoreboardHeld(pressed: boolean): ()
	scoreboardHeld = pressed
	if scoreboardPanel ~= nil then
		scoreboardPanel.Visible = scoreboardHeld or scoreboardToggled
	end
	if scoreboardHeld then
		refreshScoreboard()
	end
end

function HudService.setMatchState(state: MatchState): ()
	matchState = state
	refreshScoreboard()
	refreshResultsPanel()
end

function HudService.getMatchState(): MatchState
	return matchState
end

function HudService.setReloading(show: boolean): ()
	if reloadLabel ~= nil then
		reloadLabel.Visible = show
	end
end

local function flashKillConfirm(text: string, color: Color3): ()
	local label = killConfirmLabel
	if label == nil then
		return
	end

	killConfirmToken += 1
	local token = killConfirmToken
	label.Text = text
	label.TextColor3 = color
	label.TextTransparency = 0

	task.delay(2.4, function()
		if killConfirmToken ~= token or killConfirmLabel == nil then
			return
		end
		local tween = TweenService:Create(label, TweenInfo.new(0.4), { TextTransparency = 1 })
		tween:Play()
	end)
end

local function flashHitmarker(): ()
	local label = hitmarkerLabel
	if label == nil then
		return
	end

	hitmarkerToken += 1
	local token = hitmarkerToken
	label.TextTransparency = 0

	task.delay(0.35, function()
		if hitmarkerToken == token and hitmarkerLabel ~= nil then
			hitmarkerLabel.TextTransparency = 1
		end
	end)
end

function HudService.pushElimination(payload: Types.EliminationPayload): ()
	local feed = killFeedContainer
	if feed ~= nil and typeof(payload) == "table" then
		local label = Instance.new("TextLabel")
		label.Name = "Elimination"
		label.AnchorPoint = Vector2.new(1, 0)
		label.AutomaticSize = Enum.AutomaticSize.X
		label.Size = UDim2.fromOffset(0, 24)
		label.BackgroundColor3 = COLOR_PANEL
		label.BackgroundTransparency = 0.3
		label.BorderSizePixel = 0
		label.Font = Enum.Font.GothamMedium
		label.TextSize = 13
		label.TextColor3 = COLOR_TEXT
		label.RichText = true
		label.LayoutOrder = 1
		label.Parent = feed
		addCorner(label, 6)

		local pad = Instance.new("UIPadding")
		pad.PaddingLeft = UDim.new(0, 10)
		pad.PaddingRight = UDim.new(0, 10)
		pad.Parent = label

		local text: string
		if payload.isSuicide or payload.killerUserId == 0 then
			text = string.format('<font color="#FF7777">%s</font> se eliminou', escapeRich(tostring(payload.victimName)))
		else
			local weaponName = WEAPON_SHORT_NAMES[tostring(payload.weaponId)] or tostring(payload.weaponId)
			local bounceTag = ""
			local bounces = tonumber(payload.bounces) or 0
			if bounces == 1 then
				bounceTag = " (1 quique)"
			elseif bounces > 1 then
				bounceTag = string.format(" (%d quiques)", bounces)
			end
			local warmupTag = if payload.counted == false then " [treino]" else ""
			text = string.format(
				'<font color="#FFFFFF">%s</font>  ·  <font color="#FFD27A">%s%s</font>  ·  <font color="#FF8888">%s</font>%s',
				escapeRich(tostring(payload.killerName)),
				escapeRich(weaponName),
				bounceTag,
				escapeRich(tostring(payload.victimName)),
				warmupTag
			)
		end
		label.Text = text

		table.insert(feedItems, 1, label)
		for i, item in feedItems do
			item.LayoutOrder = i
		end
		while #feedItems > 5 do
			local oldest = table.remove(feedItems)
			if oldest ~= nil then
				oldest:Destroy()
			end
		end

		task.delay(6.5, function()
			local index = table.find(feedItems, label)
			if index ~= nil then
				table.remove(feedItems, index)
				for i, item in feedItems do
					item.LayoutOrder = i
				end
			end
			label:Destroy()
		end)
	end

	if typeof(payload) ~= "table" then
		return
	end

	if payload.killerUserId == player.UserId and not payload.isSuicide then
		flashKillConfirm("ELIMINOU " .. tostring(payload.victimName), COLOR_KILL)
		flashHitmarker()
	elseif payload.victimUserId == player.UserId then
		local who = if payload.isSuicide or payload.killerUserId == 0 then "queda" else tostring(payload.killerName)
		flashKillConfirm("ELIMINADO por " .. who, COLOR_DEATH)
	end
end

--[[
	Shows the magazine count for `seconds` (TTK-style manual inspection),
	then hides it again.
]]
function HudService.showAmmo(ammo: number, weaponId: string, seconds: number?): ()
	local label = ammoLabel
	if label == nil then
		return
	end

	hideAmmoToken += 1
	local token = hideAmmoToken

	local config = WeaponConfig[weaponId]
	label.Text = string.format("PENTE  %d / %d", ammo, config.magazineSize)
	label.Visible = true
	label.TextTransparency = 0

	task.delay(seconds or 2, function()
		if hideAmmoToken == token then
			label.Visible = false
		end
	end)
end

function HudService.setWeapon(weaponId: string): ()
	currentBarWeapon = weaponId
	refreshWeaponBar()
end

--[[
	Wires clicks/taps on the weapon bar slots to weapon selection (Sprint 5).
	The client passes its own selectWeapon so keys, RMB, gamepad and clicks all
	stay in sync.
]]
function HudService.setWeaponSelectCallback(callback: (weaponId: string) -> ()): ()
	weaponSelectCallback = callback
end

--[[
	Wires the grenade slot in the bar to the same throw handler as G / ButtonX.
]]
function HudService.setGrenadeCallback(callback: () -> ()): ()
	grenadeCallback = callback
end

function HudService.flashDamage(): ()
	local tweenInfo = TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

	for _, edge in damageEdges do
		edge.BackgroundTransparency = 1
		local tween = TweenService:Create(edge, tweenInfo, { BackgroundTransparency = 0.35 })
		tween:Play()
	end

	task.delay(0.55, function()
		for _, edge in damageEdges do
			local tween = TweenService:Create(edge, tweenInfo, { BackgroundTransparency = 1 })
			tween:Play()
		end
	end)
end

return HudService
