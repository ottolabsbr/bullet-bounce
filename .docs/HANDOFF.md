# Handoff de Sessão — Bullet Bounce

**Data:** 31/12/2026 · **Branch:** `main` · **Último commit:** `bac3b49` (tudo pushado)

> Onde paramos. Leia isto antes de continuar.
>
> **Fonte da verdade do "já fizemos o quê":** [`.docs/MESTRE.md`](MESTRE.md) (o
> comentário mestre com o passo a passo de tudo que foi criado). **Todo commit que
> muda o jogo deve atualizar a seção "Histórico" do MESTRE.md.**

## Feito nesta sessão (commitado + pushado)

| Commit | Entrega |
|--------|---------|
| `bac3b49` | **README no padrão do modelo `devtiagoabreu/pdmtextil`**: badges, Visão geral (tabela de sistemas), Funcionalidades (armas, granada, cubos, FFA, HUD/controles), Stack, Estrutura, Testes, Desenvolvimento, **Licença MIT — © 2026 Tiago de Abreu** e Créditos com badges GitHub/LinkedIn. |
| `350292a` | **HUD limpo + botão de granada + Freeze**: removidos `SpecialHint`/`GrenadeHint` (textos atrás/acima da barra); barra com **7 botões** (1–6 armas + `G` Granada, `setGrenadeCallback` → `throwGrenade`), auto-scale para telas estreitas. `BalloonGun`/`Canhão Balão` → `FreezeGun`/**Freeze** (congela 5s: `WalkSpeed`/`JumpPower` 0, `LinearVelocity` Vector.zero em World, bloco de gelo + `Highlight`, vence sobre boost/goma; limpeza completa na expiração, troca e morte). Suite `dev/sprint7-weapons-test.luau` **45/45** + regressões **23/23** e **28/28**, console limpo. Place salvo no Team Create (v22). |

## Feito nas sessões anteriores (commitado + pushado)

| Commit | Entrega |
|--------|---------|
| `7870ac7` | **Verificação dos cubos vermelhos + correção real**: `LifecycleService.authorizeHeal` permite a cura dos cubos sem liberar regen; `HealthCubeService` passa a chamá-lo. Suite `dev/health-cube-test.luau` (**23/23**) + regressão `dev/speed-cube-test.luau` (**28/28**) no Studio, console limpo. README atualizado. |
| `838ee58` | **Sprint 7 original** — ShrinkRay (Raio Encolhedor) + efeito de balão + `StatusEffectService`. 6 armas (teclas 1–6). Substituído em `350292a`. |
| `d296232` | **Sprint 8** — cubos **vermelhos de vida** (`HealthCubeService`): menores que os azuis, curam 25% do MaxHealth (teto no máx), vida cheia não consome, respawn em outro lugar. ✅ **Verificado e corrigido em `7870ac7`**. |
| `a589732` | **Bug 1 (mira)** — bala sai do cano mas converge no ponto da cruz (antes errava à direita). **Bug 4 (mobile)** — botões de toque (FOGO/PENTE/PLACAR) subiram p/ não cobrir o pulo. ⚠️ Bug 4 **precisa de teste em celular**. |
| `4cdd3ec` | **Bug 3 (fogo parado)** — **tiro automático ao segurar** (cadência da arma, servidor valida) + aviso **"RECARREGANDO…"** quando o pente esvazia. ⚠️ Precisa de teste. |

## Pendente / próxima fila (nesta ordem)

1. ~~Bug 2 — "arma em cima da outra"~~ — **resolvido em `350292a`**: era o texto de dicas do HUD (`SpecialHint`/`GrenadeHint`), não sobreposição de modelos. Não mexer em `WeaponVisualService.equipCurrent`.
2. ~~Verificar os cubos vermelhos no Studio~~ — **concluído em `7870ac7`** (23/23 + regressão 28/28).
3. **Tradução PT-BR** de TODOS os comentários (`src/`, `dev/`; `.docs/` já está em PT). O crédito **"Tiago de Abreu"** no README **já foi feito** (`bac3b49`, padrão do repo modelo `devtiagoabreu/pdmtextil`). Falta só a tradução dos ~913 comentários em inglês (fazer direto na sessão, sem subagentes — eles esbarraram no limite de uso). Decisão: a partir daí, código novo já nasce com comentários em PT.
4. **Armas estilo Duke Nukem 3D** — overhaul visual (estética FPS anos 90: chunky/metálica; pistola, shotgun, chaingun, lança-granadas, lança-foguetes). Referência pesquisada: repo `GelimTH/roblox-studio-pro-skills` (skills de modelagem estilizada / `ProceduralModel` / `generate_mesh`).
5. **Publicação ao vivo** das atualizações Sprint 6–8 (manual: Arquivo → Salvar na Roblox/Team Create) quando o usuário pedir.

## Notas técnicas (gotchas)

- **`place.rbxlx` local está DEFASADO** (nível Sprint 5). O place canônico é a **nuvem/Team Create** (placeId `108190588034738`, universeId `10796416562`). `save_place` no place aberto da nuvem grava no Team Create (v22), **não publica ao vivo**: publicação é manual (menu Arquivo → Salvar na Roblox).
- **Workflow de teste Studio**: `rojo build --output build/<x>.rbxlx` → `open_place` → assar arena (`ArenaLayout.build(workspace)`) → `start_stop_play(true)` → runner Script (VM real do servidor) → poll StringValue → destruir runner/report antes de salvar. `execute_luau` Server/Client roda em VM isolada (não vê módulos vivos).
- **Injeção de Scripts longos no Studio**: `execute_luau` com `Source = [[...]]` inteiro (sem concatenar chunks — concatenar pode produzir erro de parse espúrio na linha da emenda); `multi_edit` só aceita `datamodel_type: "Edit"`. Sempre `Destroy` + recriar para limpar cache de compilação.
- **NUNCA chamar `save_place` depois de um `rojo build` sem ter fechado o place antes**: isso sobrescreve o build novo com o código antigo ainda em memória no Studio. Ciclo seguro: parar Play → `save_place` → `close_place` → `rojo build` → reabrir.
- **Studio MCP**: fechar/reabrir place **muda o `studio_id`** (re-listar com `list_roblox_studios`); após fechar aguardar ~3s antes de `open_place`. Erros `TopBar`/`InExperienceShop` no console são ruído CoreGui conhecido.
- **Cura e anti-regen**: `LifecycleService` clampa TODO aumento de `Health` (sem regen). Curas legítimas (cubos vermelhos) DEVEM chamar `LifecycleService.authorizeHeal(humanoid, newHealth)` antes de escrever `Health`; o teto `HealCeiling` é gasto no próximo dano. Em suites de teste, nunca setar `Health` para cima à mão (só dano + cura via cubos).
- **Cadência** = `fireRate * 0.9` (AntiCheat). Recarga automática = 1.5s após pente vazio.
- Commits: Conventional Commits em PT; **push em todo commit**.

## Arquivos-chave

- `src/server/StatusEffectService.luau` — efeitos ShrinkRay/Freeze (fluxo + limpeza).
- `src/server/HealthCubeService.luau` — cubos vermelhos (Sprint 8, verificado).
- `src/server/LifecycleService.luau` — `authorizeHeal` + clamp anti-regen.
- `src/server/SpeedCubeService.luau` — cubos azuis (espelho dos vermelhos).
- `src/client/BulletBounceClient.client.luau` — tiro (mira convergente, auto-fire, `setGrenadeCallback`).
- `src/client/Modules/InputService.luau` — auto-fire ao segurar; `G` / `ButtonX` → granada.
- `src/client/Modules/HudService.luau` — botões de toque, label de recarga, barra de 7 slots (6 armas + Granada), sem textos de dica.
- `dev/health-cube-test.luau` — suite dos cubos vermelhos (23 checks, runner pattern).
- `dev/speed-cube-test.luau` — suite dos cubos azuis (28 checks, runner pattern).
- `dev/sprint7-weapons-test.luau` — suite Sprint 7 / Freeze (45 checks, runner pattern).
