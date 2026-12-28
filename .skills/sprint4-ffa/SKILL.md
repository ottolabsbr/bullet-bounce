---
name: sprint4-ffa
description: Contrato do Sprint 4 de Bullet Bounce — FFA ate 12 jogadores, ciclo de vida sem regen, placar K/D, condicao de vitoria, concorrencia e testes no Studio MCP. Use ao mexer em spawn/respawn, partidas, placar ou publicacao.
version: 0.1.0
author: ottolabsbr
tags: [roblox, ffa, respawn, matchmaking, lifecycle, sprint4]
---

# Sprint 4 — Modos e Lançamento: FFA (Bullet Bounce)

## Regras implementadas (`.docs/documentacao-inicial.md`)

- **Modo:** Quick Play FFA, até `MAX_PLAYERS = 12` (`LifecycleService` expulsa
  excedente com `player:Kick` como defesa extra; configurar `MaxPlayers = 12` no
  Creator Dashboard ao publicar).
- **Fases (`MatchService`):** `Intermission` (10s) → `Playing` (360s = 6 min, na
  janela 5–8 min do design) → `Results` (12s) → próxima `Intermission`.
  `MIN_PLAYERS_TO_START = 1` para permitir playtest solo no Studio.
- **Todas as armas liberadas:** `Corner`, `BankShot`, `Skipper`, `Mirror`, com
  pentes cheios em todo spawn (`AntiCheat.resetMagazines`) e ao iniciar `Playing`.
- **TTK puro — sem regen e sem escudo:**
  - `src/character/Health.server.luau` (server Script vazio com o nome `Health`)
    sobrescreve o script padrão de regeneração do Roblox via
    `StarterCharacterScripts` (mapeado em `default.project.json`).
  - `LifecycleService` também faz clamp de `HealthChanged` para cima
    (defesa em profundidade) e não cria `ForceField`.
- **Respawn (`LifecycleService`):** `Players.CharacterAutoLoads = false`,
  respawn manual após `RESPAWN_DELAY = 3`s usando `LoadCharacterAsync()` com
  `Player.RespawnLocation` escolhido por `MatchConfig.chooseSpawn` (longe de
  inimigos vivos, raio seguro 22 studs, penalidade para pads reivindicados há < 2s,
  distância limitada a `3 * safeRadius` para não concentrar sempre no mesmo pad).
- **Placar e vitória (`MatchService`):**
  - `Kills` e `Deaths` em `leaderstats` (só pontuam em `Playing`; warmup e
    `Results` simulam dano normalmente sem pontuar).
  - Crédito de abate: último atacante diferente da vítima dentro de
    `KILL_ATTRIBUTION_WINDOW = 8`s (`os.clock()`) e ainda em `Players`; senão é
    suicídio (`killerUserId = 0`, conta `Deaths` mas nenhum `Kills`).
  - Fim por `SCORE_LIMIT = 25` kills → vitória imediata; fim por tempo → maior
    `Kills` (empate → `"Empate"`, topo com 0 kills → `"Sem vencedor"`,
    `winnerUserId = 0`).
  - Entrar em `Playing` zera K/D, limpa `lastDamage` e força respawn de todos.

## Contrato de rede e estado replicado

- **Remotes** (`ReplicatedStorage.BulletBounce.Remotes`):
  - `RequestFire` (C→S: `weaponId, origin, direction`)
  - `InspectRequest` (C→S: `weaponId`) — tecla `R` só inspeciona (mostra 2s);
    a recarga é automática no servidor 1.5s após esvaziar o pente.
  - `FireEvent` (S→C: `ShotPayload` com `segments` e `bounces`)
  - `AmmoSyncEvent` (S→C: `weaponId, ammo, isInspect`)
  - `DamageEvent` (S→C: `damage, attackerName`)
  - `EliminationEvent` (S→C: `Types.EliminationPayload` — kill feed e banner)
- **Atributos em `ReplicatedStorage.BulletBounce`** (`MatchConfig.Attributes`):
  `Phase`, `RoundNumber`, `PhaseEndsAt` (`workspace:GetServerTimeNow()`),
  `ScoreLimit`, `WinnerUserId`, `WinnerName`.
  - `replicateState()` escreve `Phase` **por último** para quem reage à mudança de
    fase já ler os demais atributos consistentes.
- **Cliente (`BulletBounceClient` / `HudService` / `InputService`):**
  - Desliga o leaderboard padrão (`CoreGuiType.PlayerList = false`) e usa placar
    próprio ao segurar `Tab` / `ButtonSelect` (fecha em `WindowFocusReleased`).
  - HUD mostra cronômetro da fase, kill feed, placar K/D e banner de resultado
    (usa `WinnerName` mesmo quando `winnerUserId == 0` para `"Empate"` /
    `"Sem vencedor"`).
  - Tiro no cliente é bloqueado se não houver personagem vivo
    (`isLocalAlive()`); servidor revalida tudo em `AntiCheat.validateShot`.

## Modelo de concorrência do ciclo de vida (NÃO regredir)

Em `PlayerLifeState` (`LifecycleService`):

- `generation` só avança em `respawnNow` explícito / saída do jogador.
- `respawnToken` invalida timers de respawn agendados; qualquer vida nova
  (`hookCharacter`), `endLife` ou `respawnNow` incrementa `respawnToken`.
- `endLife` só age se `st.currentCharacter == character` (zera
  `currentCharacter` ANTES de callbacks para reentrância virar no-op).
- Matar durante `LoadCharacterAsync` **não** gera loop instantâneo: o `repeat`
  de `spawnInternal` só repete imediatamente por `spawnAgain` explícito
  (`respawnNow` concorrente); morte natural cai no `scheduleRespawn` de 3s.
- `spawnInternal` tem rede de segurança no `finally`: nunca deixa jogador sem
  `currentCharacter` e sem `pendingTimerToken` (agenda respawn de 3s).

## Bugs reais encontrados pelo stress test (já corrigidos)

1. **`CharacterAdded` dispara com `character.Parent == nil` e Humanoid já
   presente.** Retornar cedo por `character.Parent == nil` fazia o serviço marcar
   `hookedCharacters[character] = true` e `currentCharacter` sem conectar `Died`,
   sem clamp anti-regen e sem `notifySpawned` (não resetava `lastDamage` nem
   enviava `AmmoSyncEvent`). Fix: `hookCharacter` nunca dá yield no signal;
   reivindica `currentCharacter` síncrono, zera munição na hora e termina o
   wiring numa corrotina revalidando `st.currentCharacter == character` após
   cada espera (sem exigir `Parent` para conectar os sinais do Humanoid).
2. **Matar o Humanoid antes do fim do spawn deixa `Health = -9900` preso em
   `Running`, sem entrar em `Dead` e sem disparar `Died`.** Detecção de morte
   usa `HealthChanged (newHealth <= 0)` + `Died` + `StateChanged (Dead)` +
   checagem pós-wire, e `endLife` força `Health = 0` + `ChangeState(Dead)` se
   preso. `Destroying` também chama `endLife` e conexões são desconectadas.
3. **`Vector3.Unit` não é seguro para vetores zero/tiny.** Em Luau
   `Vector3.zero.Unit` é `(nan, nan, nan)` e `Vector3.new(1e-20,0,1e-20).Unit`
   vira `(inf, nan, inf)` (underflow float32) — e `NaN < 1e-6` é **falso**, então
   a checagem antiga deixava passar. `RicochetCalculator` agora usa
   `safeUnitWithMinLen` (módulo em float64 via `math.sqrt`, rejeita NaN/±Inf) em
   `reflect` e `computeBounce`, e sanitiza `origin`, `range` e `maxBounces`.
4. **Atribuição de dano e `setScoreLimit` endurecidos:** `MatchService.recordDamage`
   rejeita sem lançar erro atacante não-Player/fora de `Players`, `weaponId`
   inválido e `hit` malformado; `setScoreLimit` rejeita NaN/±Inf/não-número/<= 1.

## Testes automatizados (Solo Play no Studio MCP)

Ambos rodam como **Script real** em `ServerScriptService` durante Play (não via
`execute_luau` direto, que tem cache de módulos isolado — ver `luau-gotchas`).

- `dev/sprint4-test.luau` — 45 testes de regras FFA/lifecycle/AntiCheat/match.
  Runner cria `_Sprint4TestRunner` e lê `_Sprint4TestReport` (`StringValue` JSON
  em `ReplicatedStorage`). Resultado validado: **45/45**, 0 `MessageError`.
- `dev/sprint4-concurrency-test.luau` — 26 testes de corrida/estresse/fuzz:
  morte durante `LoadCharacterAsync`, timer obsoleto após `respawnNow` manual,
  2400 chamadas `processShot` intercaladas (munição exata = pente − aceitos),
  fuzz de tipos em `recordDamage`/`setScoreLimit`, spam real do cliente (1200
  `RequestFire` + `InspectRequest` malformados com NaN/Inf via rede, fase
  `StressPhase = "CLIENT_SPAM"` sincronizada por `_StressSyncEvent`), fuzz de
  3000 trajetórias + casos hostis, fases e vitória. Resultado: **26/26**.
- Sempre destruir runner Scripts e `StringValue`s de relatório ao terminar e
  **nunca** salvá-los no `place.rbxlx`. Reiniciar Solo Play entre suítes para
  não herdar timers/atributos da suíte anterior.

## Pendente (exige login do usuário no Roblox Studio)

- `place.PlaceId == 0`, `game.GameId == 0`, `game.CreatorId == 0`; log do Studio
  mostra `Authenticated : NO` e Open Cloud sem token (`Could not acquire an
  Open Cloud access token`). Child Studios de `StudioTestService:
  ExecuteMultiplayerTestAsync` caem na tela de login QR.
- Após o usuário logar no Studio: rodar teste multiplayer real com múltiplos
  clientes (`ExecuteMultiplayerTestAsync` com timeout interno via `task.delay`),
  publicar o place, setar `MaxPlayers = 12` e `PreferredPlayers = 12` no
  Creator Dashboard e registrar `PlaceId`/`UniverseId` no `README.md`.
