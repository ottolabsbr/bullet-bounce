---
name: sprint5-weapon-visuals
description: Sprint 5 — armas visuais em primeira pessoa (Tools inertes), bala que sai do cano com rastro curto que apaga a partir da arma, troca por botão direito + barra de seleção no HUD e decoração de arena inerte. Arquitetura, invariantes, testes e pegadinhas. Use antes de mexer em WeaponVisuals/WeaponService/WeaponVisualService/TracerService.
version: 0.1.0
author: ottolabsbr
tags: [roblox, weapons, visuals, sprint5]
---

# Sprint 5 — Armas Visuais e Polimento

Implementado e testado em 28/12/2026 (Solo Play, **72/72**). Publicado junto
com o Sprint 4 quando o usuário publicar a atualização.

## O que foi construído

| Módulo | Papel |
|--------|-------|
| `src/shared/Modules/WeaponVisuals.luau` | Constrói as 4 Tools estilizadas a partir de Parts (silhueta por arma, accent = `WeaponConfig[id].tracerColor` em Neon, `Handle` + `Attachment "Muzzle"` no cano). `build(weaponId)`, `buildAll()`, `getMuzzle(tool)`. |
| `src/server/WeaponService.luau` | Garante as 4 Tools no `Backpack` de cada jogador **a cada spawn** (idempotente por nome; recria a que morreu com o personagem). Puro visual — nunca dispara. |
| `src/client/Modules/WeaponVisualService.luau` | Equipa a arma selecionada (teclas/RMB/gamepad/clique na barra) e re-equipa no respawn (`CharacterAdded` + espera bounded do Tool replicar). `getMuzzlePosition()` e `playMuzzleFlash()` (neon ball + PointLight, 60ms). |
| `src/client/Modules/TracerService.luau` | **Reescrito**: projétil neon móvel viaja a trajetória na `projectileSpeed` da arma, com rastro curto (`TRAIL_LENGTH = 2.5` studs) cujo tail (lado da arma) tem `Transparency 0.92` + cor escura → "apaga gradualmente a partir da arma". Faíscas de impacto no fim e nos quiques. Shotgun: `splitPaths` separa os pellets (gap > 0.5 studs = nova trajetória). Helpers puros exportados: `buildPolyline`, `pointAt`, `directionAt`. |
| `src/client/Modules/HudService.luau` | Barra de seleção: 4 slots clicáveis (tecla + nome + underline no tracerColor), arma atual em destaque (fundo/tipo/pulso via UIScale). `setWeaponSelectCallback`. |
| `src/client/Modules/InputService.luau` | `CycleWeaponRmb`: `Enum.KeyCode.MouseRightButton` (KeyCode 1027) cicla arma — em `LockFirstPerson` + mouse lock o botão direito é livre (sem função de câmera default). |
| `src/shared/Modules/ArenaLayout.luau` | `decorate(arena)`: 53 peças decorativas inertes (faixas de pista neon, acabamentos de parede, 6 luminárias de teto com PointLight — só lanes central/exterior, a interna tem a laje `CeilingBounce` em y≈8.3, listras de perigo amarelo/preto nas 4 zonas de absorb, bandas nos painéis de ricochete, brilho nos 6 spawns) + `BloomEffect` (Intensity 0.4, Threshold 1, Size 28). |

## Invariantes (não quebrar)

1. **Balística intacta**: toda peça de arma e decoração tem
   `CanCollide = CanQuery = CanTouch = false` e **nenhuma tag**
   (`RicochetSurface`/`AbsorbSurface`). Raycasts nunca veem armas nem
   decoração — o teste 72/72 verifica isso (incl. raycast da lane batendo
   `EastWall` taggeado, nunca decoração).
2. **Origem do tiro = cano (muzzle)**: o cliente envia
   `WeaponVisualService.getMuzzlePosition()` (fallback: câmera) como `origin`
   do `RequestFire`. Passa no AntiCheat (exige origem finita e < 10 studs do
   `HumanoidRootPart`; o muzzle fica a ~1–2 studs). O servidor ignora o
   personagem do atirador nos raycasts (`ignoreList = { player.Character }`),
   então o tiro nunca acerta a própria arma.
3. **Combate continua server-authoritative**: as Tools nunca disparam
   (sem handler `Activated`); dano/munição/cadência seguem em
   `ProjectileService` + `AntiCheat`. Equipar é decisão do cliente e replica
   (outros players veem a arma na mão do atirador).
4. **Tracer não interfere**: partes de tracer/flash/faísca são inertes e
   `Anchored`; loop único em `RenderStepped` com teto de `MAX_ACTIVE_BULLETS
   = 48` (descarta a mais antiga).
5. **Mira continua pela câmera**: crosshair raycasta do centro da câmera
   (inalterado); o muzzle é só a origem visual/balística do projétil.

## Fluxo (spawn → tiro)

```text
spawn do personagem
  └─ LifecycleService.notifySpawned
       └─ WeaponService.ensureTools → Backpack ganha Corner/BankShot/Skipper/Mirror
            └─ WeaponVisualService (CharacterAdded) espera o Tool replicar e equipa a arma atual

mármota (M1 / RMB-cicla / teclas 1-4 / clique na barra)
  ├─ selectWeapon → equip da Tool + destaque na barra
  └─ fireCurrentWeapon
       ├─ origin = muzzle (fallback câmera), direction = câmera
       ├─ TracerService.predict (mesma RicochetCalculator do servidor)
       ├─ WeaponVisualService.playMuzzleFlash
       └─ RequestFire → servidor valida (AntiCheat) → simula → dano → FireEvent
            └─ outros clientes: renderServerPayload (splitPaths por pellet)
```

## Testes

```powershell
# suíte solo (72 testes) — runner pattern do Studio MCP:
# 1) start_stop_play(is_start: true)
# 2) execute_luau Server: cria Script "_Sprint5TestRunner" em
#    ServerScriptService com o source de dev/sprint5-test.luau
# 3) poll ReplicatedStorage["_Sprint5TestReport"] (StringValue JSON)
# 4) DESTRUIR runner + report antes de salvar o place
```

Cobertura: build das 4 Tools (flags/Handle/Muzzle/muzzle-forward/inertes/
welds/accent=tracerColor), `buildAll`, weaponId desconhecido lança, matemática
do rastro (polyline/pointAt/directionAt: reto, quique, vazio, degenerado),
Backpack (4 tools, muzzles, idempotência, recriação), arena (53 decors
inertes, 20 ricochet + 4 absorb preservados, raycast da lane → EastWall,
6 luminárias), configs (speed/cor/pente > 0).

## Pegadinhas desta sprint (detalhes em `.skills/luau-gotchas/SKILL.md` #15–18)

- `Part.CanThrow` **não existe** (custou 4 Tools falhas no primeiro playtest).
- `Instance.new("Bloom"/"ColorCorrection"/"DepthOfField"/"SunRays")` falha no
  Roblox atual → usar `BloomEffect` (a migração de iluminação já injeta
  `BloomEffect` + `ColorGradingEffect` no Lighting).
- Injetar `.Source` num script existente pode deixar o **chunk compilado
  antigo** em cache na sessão → `Destroy` + recriar a instância.
- Catalog API sem auth: search GET só retorna ids; details POST exige XSRF;
  429 em buscas paralelas.

## Jogabilidade aprendida (referência FPS)

- **Convergência do cano**: em FPS real a bala sai do cano mas a mira é a
  câmera; a divergência (parallax ~1 stud) é irrelevante a 150–600 studs.
  Aqui o origin do tiro é o muzzle → todos veem o rastro saindo da arma.
- **Rastro curto > tracer completo**: o projétil móvel com rastro de ~2.5
  studs que apaga do lado da arma lê melhor "bala saindo da arma" do que o
  beam instantâneo completo dos Sprints 1–4.
- **Troca de arma**: números (1–4) para seleção direta, botão direito para
  ciclar (padrão de muitos FPS táticos), gamepad LB/RB, e barra visível com
  a arma atual em destaque (feedback de estado + descoberta no touch/clique).
- **Muzzle flash + faísca de impacto + som por superfície** (Sprint 3) formam
  o pacote de feedback por disparo.

## Pendências

- **Ajuste fino do `Grip`** das 4 armas: o modelo não pôde ser verificado
  visualmente (modelo sem visão de imagem) — `Grip = CFrame.new()` em todas.
  Pedir playtest ao usuário e ajustar `SPECS[id].grip`/`gripPos` (uma linha
  por arma) conforme o feedback.
- Publicar a atualização no Roblox (wizard `Alt+P` → "Atualizar experiência
  atual...") — exige confirmação do usuário.
- `MaxPlayers = 12` / `PreferredPlayers = 12` no Creator Dashboard.
- Renomear a experiência de "Experiência sem título" para "Bullet Bounce".