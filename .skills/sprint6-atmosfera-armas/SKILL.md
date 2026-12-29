---
name: sprint6-atmosfera-armas
description: Sprint 6 — vaga-lumes na arena, granadas arco-íris (física + dano + knockback) e balas com tamanho/forma por arma. Arquitetura, invariantes, testes e pegadinhas (save_place Team Create, ruído CoreGui). Use antes de mexer em GrenadeService/decorate/fireflies/WeaponConfig bullet visuals.
version: 0.1.0
author: ottolabsbr
tags: [roblox, grenades, particles, sprint6]
---

# Sprint 6 — Atmosfera e Granadas

Implementado e testado em 28/12/2026 (Solo Play, **22/22** — `dev/sprint6-test.luau`).

## O que foi construído

| Peça | Onde | Papel |
|------|------|-------|
| Granada arco-íris | `src/server/GrenadeService.luau` + remoto `RequestGrenade` | Cliente envia a direção (`G`/`ButtonX`); servidor valida (vivo, cooldown 4s, direção finita, teto de 8 ativas), spawniza part física (Neon, quica, `CanQuery=true` — tiros podem acertar a granada no ar), cicla matizes via `Color3.fromHSV` em `Heartbeat`, rastro de faíscas arco-íris (`sparkles_main.dds` built-in), fusível 2,2s → explosão: flash neon + light + burst de partículas + dano em área (raio 14, falloff linear 20→85) + knockback (`ApplyImpulse` escalado por `AssemblyMass`). Abate creditado via `damageHook` (= `MatchService.recordDamage`) com pseudo-arma `"Grenade"`. Atirador é imune à própria explosão. |
| `MatchService.recordDamage` | `src/server/MatchService.luau` | Aceita `"Grenade"` como weaponId pseudo (não existe em `WeaponConfig` — sem pente/ricochete), para o kill feed mostrar "Granada". |
| Vaga-lumes | `src/shared/Modules/ArenaLayout.luau` (`decorate`) | 12 hosts inertes/invisíveis (`FireflyHostN`, `Transparency=1`) com `ParticleEmitter` "Fireflies" (textura built-in `sparkles_main.dds`, cores quentes, drift lento + aceleração sutil para cima, transparency com "piscar" via keypoints). Assados no place via re-bake. |
| Balas por arma | `src/shared/Modules/WeaponConfig.luau` + `src/client/Modules/TracerService.luau` | Campos `bulletSize`/`bulletBolt`/`trailWidth0`/`trailWidth1`/`trailBrightness` por arma. Corner = esfera 0.12 fina; BankShot = 0.18; Skipper = 5 pellets 0.09; Mirror = **bolt** (cilindro `size × 6×size`, orientado na direção do voo via `CFrame.lookAt * Angles(90°,0,0)`, brilho 3). Defaults no TracerService mantêm compatibilidade. |
| Input/cliente | `InputService` (`ThrowGrenade`: `G` + `ButtonX`), `BulletBounceClient` (`throwGrenade` → `RequestGrenade` com `camera.LookVector`), `HudService` (`Granada` no kill feed + dica "G · Granada arco-íris (recarga 4s)") | — |

## Invariantes (não quebrar)

1. **Granada é server-authoritative**: cliente só envia direção; cooldown/vivo/
   geometria/teto são validados no servidor. Rejeições são silenciosas
   (mesma filosofia do `ProjectileService` — cadência nunca loga).
2. **Atirador imune** à própria explosão (loop de dano pula `player == thrower`).
3. **Balística intacta**: vaga-lumes são `CanQuery/CanCollide/CanTouch=false`;
   a granada é física de propósito (`CanCollide=true`, `CanQuery=true`) mas é
   um objeto único e passageiro — não toca tags nem o `RicochetCalculator`.
4. **Partículas sem asset externo**: apenas `rbxasset://textures/particles/
   sparkles_main.dds` (built-in do engine) — nada de IDs de Creator Store.
5. **Explosão limpa**: flash morre em 0,35s, burst host em 1,2s; contador
   `activeGrenades` volta à baseline (testado).

## Testes (22/22)

Runner pattern idêntico ao sprint4/5: `start_stop_play(true)` → Script
`_Sprint6TestRunner` em `ServerScriptService` com o source de
`dev/sprint6-test.luau` → poll `_Sprint6TestReport` → **destroir runner +
report antes de salvar**. Cobre: fireflies (12 hosts inertes/ocultos com
emitter), constantes e modelo puro de dano (centro/borda/fora/NaN/
monotonicidade), `damageHook` wired, remoto `RequestGrenade`, rejeição de
direções inválidas, throw real (spawn → cooldown → explosão → limpeza),
visuals de bala por arma + bolt do Mirror.

**Timing de teste**: o cleanup do burst host termina `FUSE + 1.2s` após o
throw — o wait do teste precisa ser `FUSE + 1.6` (custou 1 redo: 21/22).

## Pegadinhas desta sprint (detalhes em `.skills/luau-gotchas/SKILL.md` #19–20)

- **`save_place` com place linkado/publicado salva no Team Create (nuvem),
  não no arquivo local** (`{"location":"TeamCreate","version":N}`) — o
  `place.rbxlx` do repo fica atrás do place canônico. O jogo ao vivo só muda
  com **Publicação** (menu Arquivo → "Salvar na Roblox" → log
  `Publish succeeded for placeId ...`).
- **Ruído do CoreGui não é bug do jogo**: `TopBar`/`InExperienceShop`
  "Requested module experienced an error while loading" é interno do
  Studio/Roblox — filtre o console por `[BulletBounce]`.
- Injeção de código com place linkado: mesmo padrão hex + destroy/recreate
  (cache de compilação) do sprint 5.