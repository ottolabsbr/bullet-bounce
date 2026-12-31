# Handoff de Sessão — Bullet Bounce

**Data:** 31/12/2026 · **Branch:** `main` · **Último commit:** `7870ac7` (tudo pushado)

> Onde paramos. Leia isto antes de continuar.

## Feito nesta sessão (commitado + pushado)

| Commit | Entrega |
|--------|---------|
| `7870ac7` | **Verificação dos cubos vermelhos + correção real**: `LifecycleService.authorizeHeal` permite a cura dos cubos sem liberar regen; `HealthCubeService` passa a chamá-lo. Suite `dev/health-cube-test.luau` (**23/23**) + regressão `dev/speed-cube-test.luau` (**28/28**) no Studio, console limpo. README atualizado. |

## Feito nas sessões anteriores (commitado + pushado)

| Commit | Entrega |
|--------|---------|
| `838ee58` | **Sprint 7** — ShrinkRay (Raio Encolhedor) + BalloonGun (Canhão Balão) + `StatusEffectService`. 6 armas (teclas 1–6). Testado: suite focada 17/17 + load limpo. |
| `d296232` | **Sprint 8** — cubos **vermelhos de vida** (`HealthCubeService`): menores que os azuis, curam 25% do MaxHealth (teto no máx), vida cheia não consome, respawn em outro lugar. ✅ **Agora verificado e corrigido em `7870ac7`**. |
| `a589732` | **Bug 1 (mira)** — bala sai do cano mas converge no ponto da cruz (antes errava à direita). **Bug 4 (mobile)** — botões de toque (FOGO/PENTE/PLACAR) subiram p/ não cobrir o pulo. ⚠️ Bug 4 **precisa de teste em celular**. |
| `4cdd3ec` | **Bug 3 (fogo parado)** — **tiro automático ao segurar** (cadência da arma, servidor valida) + aviso **"RECARREGANDO…"** quando o pente esvazia. ⚠️ Precisa de teste. |

## Pendente / próxima fila (nesta ordem)

1. **Bug 2 — "arma em cima da outra"** (seleção de armas): **aguardando screenshot/clarificação** do usuário. A lógica de equip (`WeaponVisualService.equipCurrent`) já faz `UnequipTools()` antes de `EquipTool()`, então a causa da sobreposição ainda não foi identificada no código. Não mexer até entender o sintoma real.
2. ~~Verificar os cubos vermelhos no Studio~~ — **concluído em `7870ac7`** (23/23 + regressão 28/28).
3. **Tradução PT-BR** de TODOS os comentários (`src/`, `dev/`, `.docs/`) + crédito **"Tiago de Abreu"** como desenvolvedor no README. Passada grande e dedicada (`docs:`), após os bugs. Decisão: a partir daí, código novo já nasce com comentários em PT.
4. **Armas estilo Duke Nukem 3D** — overhaul visual (estética FPS anos 90: chunky/metálica; pistola, shotgun, chaingun, lança-granadas, lança-foguetes). Referência pesquisada: repo `GelimTH/roblox-studio-pro-skills` (skills de modelagem estilizada / `ProceduralModel` / `generate_mesh`).

## Notas técnicas (gotchas)

- **`place.rbxlx` local está DEFASADO** (nível Sprint 5). O place canônico é a **nuvem/Team Create** (publicado no Sprint 6). O `place.rbxlx` **não está publicado** → `save_place` local grava no arquivo local, sem tocar a nuvem. Publicação ao vivo é manual (menu Arquivo → Salvar na Roblox).
- **Workflow de teste Studio**: `rojo build --output build/<x>.rbxlx` → `open_place` → assar arena (`ArenaLayout.build(workspace)`) → `start_stop_play(true)` → runner Script (VM real do servidor) → poll StringValue → destruir runner/report antes de salvar. `execute_luau` Server/Client roda em VM isolada (não vê módulos vivos).
- **NUNCA chamar `save_place` depois de um `rojo build` sem ter fechado o place antes**: isso sobrescreve o build novo com o código antigo ainda em memória no Studio. Ciclo seguro: parar Play → `save_place` → `close_place` → `rojo build` → reabrir.
- **Studio MCP**: fechar/reabrir place **muda o `studio_id`** (re-listar com `list_roblox_studios`). Na sessão 30/12 o Studio **desconectou** no meio (lista vazia) — reabrir o Studio antes de testar.
- **Cura e anti-regen**: `LifecycleService` clampa TODO aumento de `Health` (sem regen). Curas legítimas (cubos vermelhos) DEVEM chamar `LifecycleService.authorizeHeal(humanoid, newHealth)` antes de escrever `Health`; o teto `HealCeiling` é gasto no próximo dano. Em suites de teste, nunca setar `Health` para cima à mão (só dano + cura via cubos).
- **Cadência** = `fireRate * 0.9` (AntiCheat). Recarga automática = 1.5s após pente vazio.
- Commits: Conventional Commits em PT; **push em todo commit**.

## Arquivos-chave

- `src/server/StatusEffectService.luau` — efeitos ShrinkRay/BalloonGun.
- `src/server/HealthCubeService.luau` — cubos vermelhos (Sprint 8, verificado).
- `src/server/LifecycleService.luau` — `authorizeHeal` + clamp anti-regen.
- `src/server/SpeedCubeService.luau` — cubos azuis (espelho dos vermelhos).
- `src/client/BulletBounceClient.client.luau` — tiro (mira convergente, auto-fire, getFireRate, aviso recarga).
- `src/client/Modules/InputService.luau` — auto-fire ao segurar.
- `src/client/Modules/HudService.luau` — botões de toque (subidos), label de recarga, barra de 6 armas.
- `dev/health-cube-test.luau` — suite dos cubos vermelhos (23 checks, runner pattern).
- `dev/speed-cube-test.luau` — suite dos cubos azuis (28 checks, runner pattern).
- `dev/sprint7-weapons-test.luau` — suite Sprint 7 (runner pattern).
