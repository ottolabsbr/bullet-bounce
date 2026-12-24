---
name: sprint3-map-audio
description: Contrato do Sprint 3 de Bullet Bounce — arena dos tres corredores, timbres por superficie, assets de audio gratuitos validados e balanceamento de armas. Use ao mexer no mapa, audio ou numeros das armas.
version: 0.1.0
author: ottolabsbr
tags: [roblox, mapa, audio, balanceamento, sprint3]
---

# Sprint 3 — Mapa e Polimento (Bullet Bounce)

## Mapa: The Three Lanes

- `src/shared/Modules/ArenaLayout.luau` (`ArenaLayout.build(parent)`) é o builder
  idempotente: apaga `workspace.BulletBounceArena` e recria 31 elementos.
- `src/server/ArenaBuilder.server.luau` só chama o builder se a arena não existir
  no place; o mapa é assado no `place.rbxlx` via Studio MCP (`Edit`) para que o
  place canônico já nasça jogável.
- Geometria: 100x100 studs, teto a 10 studs, corredores Interior/Middle/Exterior
  separados por divisórias em `x = ±16` com travessias de 16 studs em `z = ±12`,
  teto baixo de 8 studs no Interior, 3 painéis de 45°, 4 `RicochetPanel` com
  PointLight, 4 `AbsorbZone` (madeira/lama), `MirrorWall` apenas visual
  (`CanCollide`, `CanQuery`, `CanTouch` = false) e 6 spawns a 84 studs.
- Tags CollectionService: `RicochetSurface` (20), `AbsorbSurface` (4),
  `MirrorSurface` (1). `SurfaceTags` continua sendo a fonte das tags de balística.
- Iluminação noturna de contraste: `ClockTime = 21`, `Brightness = 1.5`,
  `Ambient`, `OutdoorAmbient`, `FogEnd = 180` e `Atmosphere`.

## Áudio por superfície

- `src/shared/Modules/SurfaceAudioConfig.luau` mapeia `metal`, `concrete`,
  `wood`, `body`, `gunshot` para IDs gratuitos do Creator Store e decide o timbre
  pela material do `BasePart` (com prioridade para modelos com `Humanoid` → `body`).
- IDs validados no playtest (todos tocaram sem erro de console):
  - metal: `9118168612` (`Ricochet Metal 1`)
  - concreto: `131554175554758` (`concrete_impact_bullet3`)
  - madeira: `131036980739699` (`wood_solid_impact_bullet5`)
  - corpo: `111824338056647` (`bullet-body-hit1`)
  - disparo: `3102797479` (`Heavy Pistol Gunshot`)
- `SurfaceAudioService` usa **`Sound` clássico** com `SoundGroup`
  `BulletBounceSFX`: 2D (`RollOffMaxDistance = 0`) para o próprio gatilho e 3D
  (`RollOffMode.Linear`, min 12 / max por perfil) num `Part` âncora temporário
  para impactos e tiros de outros jogadores. Limpeza por `Ended:Once` + fallback
  de 5s; preload assíncrono em background.
- `BulletBounceClient` toca impacto para **todo** `FireEvent` (inclusive próprio
  tiro, para o atirador ouvir o timbre da superfície), limitado a 4 impactos por
  tiro e deduplicando posições de pellets; o disparo local só toca no client que
  atirou e o `gunshot` 3D só replica para os outros.

## Balanceamento

- `dev/balance-test.luau` valida a regra "1–2 acertos = morte" (HP 100) para
  todas as armas e todos os números de quiques, além de velocidade positiva:
  - `Mirror`: 120 (1 tiro) / 96 (2 tiros)
  - `BankShot`: 100 / 80 / 64 / 51.2 (1–2 tiros)
  - `Corner`: 80 / 64 / 51.2 (2 tiros)
  - `Skipper`: 40×5 = 200 / 32×5 = 160 (1 tiro)

## Pegadinhas do Sprint 3

- Assets "Audio" gratuitos do Creator Store são IDs legados de `Sound`:
  `AudioPlayer.Asset` falha com `Asset type does not match requested type`.
  Confirme com `insert_asset` (retorna `className: "Sound"`) antes de escolher
  entre Audio API e `Sound` clássico.
- `SoundService.DefaultListenerLocation` exige capacidade `PluginOrOpenCloud`:
  escrever num script de cliente lança "The current thread cannot write";
  configure no Studio/Edit (ou não use, já que `Sound` clássico usa o listener
  padrão).
- `AudioEmitter:SetDistanceAttenuation(mode, min, max)` aceita 3 ou 4 args,
  mas só faz sentido com a Audio API moderna.
- Em `execute_luau` (Code Mode) não há `import("fs")`: repasse o código do
  script de teste diretamente na string `code`.
