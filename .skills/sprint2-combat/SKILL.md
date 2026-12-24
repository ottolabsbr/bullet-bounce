---
name: sprint2-combat
description: Arquitetura e validação do combate do Sprint 2 em Bullet Bounce — remotes, munição autoritativa, Input Action System, HUD e predição local. Use ao mexer em client/server de tiro ou HUD.
version: 0.1.0
author: ottolabsbr
tags: [roblox, combat, input, hud, remotes]
---

# Sprint 2 — Combate (descobertas verificadas no Studio)

## Contrato de remotes (`ReplicatedStorage.BulletBounce.Remotes`)

| Remote | Direção | Arg(s) | Papel |
|--------|---------|--------|-------|
| `RequestFire` | client → server | `weaponId, origin, direction` | único caminho de tiro; todo raycast/dano roda no server |
| `InspectRequest` | client → server | `weaponId` | inspecionar pente (R); server responde com `AmmoSyncEvent(isInspect=true)` |
| `FireEvent` | server → todos | `ShotPayload` | trajetória confirmada; cliente ignora se `payload.shooter == LocalPlayer` (já predisse) |
| `AmmoSyncEvent` | server → atirador | `weaponId, ammo, isInspect` | espelha contagem real; `isInspect=true` revela por 2s no HUD |
| `DamageEvent` | server → vítima | `damage, attackerName` | flash vermelho nas bordas da tela |

Criados por `ServerMain.server.luau` **antes** de qualquer módulo fazer `WaitForChild("Remotes")`.

## Munição escassa (herança TTK)

- `AntiCheat` guarda `ammoRemaining[Player][weaponId]`; `validateShot` rejeita `no-ammo`.
- `ProjectileService` chama `consumeShot`, publica `AmmoSyncEvent` e agenda
  **auto-reload** (`AUTO_RELOAD_TIME = 1.5s`) **somente se** `getAmmo == 0`
  ao fim do delay (evita sobrescrever pente recém-reposto).
- HUD **nunca** mostra munição fixa: `AmmoLabel.Visible = false` no `init`,
  `R` → `InspectRequest` → `HudService.showAmmo(ammo, id, 2)`.
- Teste validado (24/12/2026): `6/6 → 5/6 → … → 0/6 → (1.5s) → 6/6`,
  label some sozinho após 2s.

## Input Action System (`InputContext → InputAction → InputBinding`)

- Contexto `PlayContext` (Priority 1000) em `PlayerScripts`; um handler por ação
  cobre teclado, gamepad e touch (`UIButton`):
  - `Fire`: `MouseLeftButton`, `ButtonR2`, `TouchFire`
  - `Reload`: `R`, `DPadUp`, `TouchReload`
  - `Weapon1..4`: `One..Four`
  - `PrevWeapon/NextWeapon`: `ButtonL1` / `ButtonR1`
- Botões touch são criados por `HudService.init()` e passados a `InputService.init`
  (ordem obrigatória: HUD primeiro, Input depois).

## Predição local + render

- `TracerService.predict` usa o **mesmo** `RicochetCalculator` do server e
  desenha `Beam` instantaneamente (~0.9ms medidos no Studio); `FireEvent`
  só desenha tiros de **outros** jogadores (evita duplicar tracer).
- `HudService` faz raycast do centro da viewport a cada `0.12s`; crosshair fica
  verde (`90,255,140`) sobre `RicochetSurface`, branco (`235,235,235`) no resto.
- `DamageEvent` aciona `HudService.flashDamage()` (bordas vermelhas em tween).

## Pegadinhas do Sprint 2

- `Modules` é **irmão** do LocalScript em `PlayerScripts`, não filho:
  use `script.Parent:WaitForChild("Modules")`, nunca `script:WaitForChild("Modules")`.
- KeyCodes válidos: `ButtonR2` (não `ButtonRt2`), `DPadUp` (não `ButtonDpadUp`).
- `UDim2.fromOffset` recebe **números**; não misure `UDim2.X` (é `UDim`, não
  número) — guarde offsets `dx/dy` separados ao montar specs de crosshair.
- `_G.BulletBounce` é exportado para testes via `execute_luau` em **Edit**;
  durante `Play`, os módulos vivem em `ServerScriptService.BulletBounce` /
  `ReplicatedStorage.BulletBounce` e há VM separada por contexto Client/Server.
