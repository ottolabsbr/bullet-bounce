# Bullet Bounce

[![Roblox](https://img.shields.io/badge/Roblox-place-00A2FF?logo=roblox&logoColor=white)](https://www.roblox.com/games/108190588034738) [![Luau](https://img.shields.io/badge/Luau-strict-2C2C54)](https://luau-lang.org/) [![Rojo](https://img.shields.io/badge/Rojo-build-orange)](https://rojo.space/) [![Studio MCP](https://img.shields.io/badge/Studio-MCP-success)](https://create.roblox.com/docs) [![License](https://img.shields.io/badge/License-MIT-green)](LICENSE)

> Um FPS tático onde cada bala ricocheteia — você não mira no inimigo, mira na parede que leva até ele.

Jogo Roblox inspirado na filosofia de alta letalidade do TTK Testing, com uma camada de quebra-cabeça balístico: toda bala reflete em superfícies duras com perda progressiva de dano e velocidade. Modo **Quick Play FFA** (até 12 jogadores) com ciclo de rodadas, abates por crédito do último atacante e arena "The Three Lanes" feita de concreto, metal, pedra e madeira absorvente.

Design completo em [`.docs/documentacao-inicial.md`](.docs/documentacao-inicial.md). Jogo publicado: https://www.roblox.com/games/108190588034738 (`PlaceId = 108190588034738`, `UniverseId = 10796416562`).

---

## 🎓 Este código é uma aula

> **Este repositório é didático de propósito.** O objetivo não é só ter um jogo
> funcionando, mas **ensinar um programador iniciante** a construir um jogo Roblox
> de verdade, do zero, entendendo cada tijolo.

- **O jogo não usa IA em tempo de execução.** Não há nenhum LLM, robô ou "mágica"
  rodando dentro do jogo — cada sistema (tiro, dano, cura, fases) é lógica pura em
  Luau, escrita para ser lida e entendida. O que você vê na tela é física, math
  e boas práticas, não uma caixa-preta.
- **Caráter didático, estilo Felipe Deschamps.** Os comentários seguem o espírito
  do **Felipe Deschamps**: explicar como se você estivesse ensinando um amigo, sem
  jargão desnecessário, partindo do óbvio e sempre respondendo "por que isso existe?".
- **Exemplos do dia a dia.** Cada conceito abstrato vem com uma analogia do mundo
  real. Ricochete de bala = **bolinha de gude quicando na parede**. Servidor que
  decide a vida = **árbitro do jogo**. `RemoteEvent` = **interfone** entre o jogador
  e a central. Se a analogia não fizer sentido, o comentário está ruim — e aí a
  gente conserta.
- **Leia na ordem certa.** Comece pelo [`.docs/MESTRE.md`](.docs/MESTRE.md) (o
  comentário mestre: o passo a passo de tudo que foi criado, sempre atualizado) e
  pelos conceitos da tabela abaixo antes de mergulhar nos arquivos.

| Se quer entender... | Comece por aqui |
| --- | --- |
| A história e a ordem de construção | [`.docs/MESTRE.md`](.docs/MESTRE.md) |
| Como o servidor "manda" e o cliente "pede" | `src/server/ServerMain.server.luau` |
| A matemática do quique da bala | `src/shared/Modules/RicochetCalculator.luau` |
| Como um tiro vira dano de verdade | `src/server/ProjectileService.luau` |
| Como o HUD nasce do zero | `src/client/Modules/HudService.luau` |

> **Filosofia:** código bom é código que um iniciante consegue ler em voz alta e
> entender. Se você travar, o comentário deveria te puxar pela mão.

---

## Visão geral

| Sistema | Papel |
| --- | --- |
| `ProjectileService` + `RicochetCalculator` | Simulação autoritativa de tiros, reflexão física e perda de dano/velocidade por quique |
| `WeaponConfig` / `WeaponVisuals` | 6 armas com dano, cadência, pente e visual próprio (Tools inertes construídas em código) |
| `StatusEffectService` | **Encolhedor** (alvo encolhe e fica lento) e **Freeze** (alvo congelado 5s no lugar) |
| `GrenadeService` | Granada arco-íris de chiclete: física, dano em área e chão pegajoso que atrasa vítimas |
| `SpeedCubeService` | 6 cubos azuis: +velocidade (WalkSpeed 72) por 10s com rastro e respawn |
| `HealthCubeService` | 4 cubos vermelhos: cura 25% do máx (só se ferido) com respawn |
| `MatchService` + `LifecycleService` | Fases FFA, K/D, kill feed, vitória (25 abates ou tempo), spawn seguro, respawn 3s, sem regen |
| `HudService` / `InputService` | HUD minimalista (crosshair que muda de cor, barra de 7 botões, placar), teclado/mouse/touch/gamepad |
| `AntiCheat` | Validação server-side: cadência por arma, munição por pente, alvo vivo, sem dano inválido |

---

## Funcionalidades

### Armas (6, desbloqueadas)

- **Corner** (`1`) — bala de quique fechado, letal em ângulos rasos
- **Bank Shot** (`2`) — padrão, confiável em tabelas de ricochete
- **Skipper** (`3`) — 5 pellets miúdos para abafar cantos
- **Mirror** (`4`) — mantém a velocidade no primeiro quique (bolt longo e brilhante)
- **Raio Encolhedor** (`5`) — encolhe a vítima (0,25×) e reduz a velocidade dela por 6s; vítimas encolhidas podem ser finalizadas por pisão de quem está encolhido
- **Freeze** (`6`) — **congela a vítima no lugar por 5s**: imobilizada dentro de um bloco de gelo, sem andar/pular; tudo volta ao normal ao expirar, trocar de efeito ou morrer

### Granada de chiclete arco-íris

- Tecla `G`, `ButtonX` ou **botão Granada** na barra do HUD; quica fisicamente e pinga manchas arco-íris pelo chão
- Estoura em 2,2s: flash + burst + dano em área com falloff linear (20–85) + knockback
- Vítimas atingidas ficam **lentas e cobertas de chiclete** até o efeito expirar; abate creditado como "Granada" no kill feed
- Cooldown de 4s validado no servidor; atirador imune à própria explosão

### Cubos de chão (autoritativos)

- **Azuis de velocidade** — tocar concede boost de WalkSpeed 72 por 10s com rastro azul; reaparecem em outro lugar após o efeito
- **Vermelhos de vida** — tocar cura 25% do `MaxHealth` (teto no máximo; vida cheia não consome); reaparecem em outro lugar após 10s
- Todos inertes (`CanCollide/CanQuery/CanTouch = false`) — a balística nunca é alterada

### Modos e regras (Quick Play FFA)

| Item | Valor |
|------|-------|
| Jogadores | até 12 (mínimo 1 para playtest solo) |
| Fases | Intermission 10s → Playing 6 min → Results 12s |
| Vida / escudo | 100 HP, **sem regen**, sem `ForceField` / escudo de spawn |
| Respawn | 3s após a morte, em `SpawnLocation` seguro distante de inimigos vivos |
| Vitória | 25 abates na hora, ou maior `Kills` ao fim dos 6 min (`Empate` / `Sem vencedor` se ≤ 0) |
| Crédito de abate | último atacante nos últimos 8s (exceto auto-dano); K/D só pontua em `Playing` |

### HUD e controles

| Ação | Teclado / Mouse | Gamepad / Touch |
|------|-----------------|-----------------|
| Atirar (segurar = auto-fire) | Botão esquerdo (a bala sai do cano da arma) | `RT` / botão na tela |
| Granada de chiclete arco-íris | `G` ou botão **Granada** na barra | `ButtonX` |
| Cubo de velocidade azul | passar por cima (automático, 10s de boost) | passar por cima |
| Cubo de vida vermelho | passar por cima (cura 25% do máx, só se ferido) | passar por cima |
| Inspecionar munição (mostra por 2s) | `R` | `DPadUp` / botão de recarga |
| Selecionar arma | `1`–`6` ou clicar na barra do HUD | `LB` / `RB` ciclam |
| Trocar arma (ciclo) | **Botão direito** | `LB` / `RB` |
| Placar K/D (segurar) | `Tab` | `ButtonSelect` |

- **Barra de armas limpa**: só os botões, com atalho e nome curto dentro de cada slot (sem textos flutuantes), auto-escalando em telas estreitas
- Crosshair fica verde quando a superfície mirada ricochetea; aviso **"RECARREGANDO…"** quando o pente esvazia (recarga automática de 1,5s)
- A munição fica oculta por padrão (herança do TTK Testing); `R` inspeciona

---

## Stack

| Camada | Tecnologia |
| --- | --- |
| Plataforma | Roblox (placeId `108190588034738`) |
| Linguagem | Luau (`--!strict`) |
| Fonte de verdade | Arquivos `.luau` em `src/` + mapeamento Rojo (`default.project.json`) |
| Build | `rojo build` (validação de sintaxe; injeção no place via Studio MCP) |
| Servidor autoritativo | Tiros, efeitos, cubos, granadas, munição e fases 100% server-side |
| Efeitos visuais | Tracers como projéteis móveis, muzzle flash, faíscas, trail do boost, `BloomEffect`, vaga-lumes |
| Áudio | SFX por material (concreto/metal/pedra/madeira) via SurfaceAudioConfig |
| Testes | Suítes em Solo Play via runner real (`dev/*.luau`) + regressões automatizadas |
| Workflow | Studio MCP (injeção de `Source`, playtest, console, save no Team Create) |

---

## Estrutura

```text
src/
├── shared/   → ReplicatedStorage/BulletBounce
│   ├── Modules/   RicochetCalculator, WeaponConfig, SurfaceTags,
│   │              SurfaceAudioConfig, ArenaLayout, MatchConfig, WeaponVisuals
│   └── Shared/    Types
├── server/   → ServerScriptService/BulletBounce
│   ├── ServerMain.server.luau    bootstrap + remotes (6 RemoteEvents)
│   ├── ArenaBuilder.server.luau  garante a arena no runtime
│   ├── LifecycleService.luau     spawn, respawn, sem regen e mortes por vida
│   ├── MatchService.luau         fases FFA, K/D, kill feed e vitória
│   ├── ProjectileService.luau    simulação autoritativa de tiros
│   ├── WeaponService.luau        arma visual no Backpack a cada spawn
│   ├── GrenadeService.luau       granadas de chiclete arco-íris (física, slow/coating, dano)
│   ├── StatusEffectService.luau  Raio Encolhedor e Freeze (autoritativo, limpeza na morte)
│   ├── SpeedCubeService.luau     cubos azuis de velocidade no chão (10s, rastro, respawn)
│   ├── HealthCubeService.luau    cubos vermelhos de vida (cura 25%, teto, respawn)
│   └── AntiCheat.luau            validação server-side (cadência por arma, vivo)
├── character/ → StarterPlayer/StarterCharacterScripts
│   └── Health.server.luau        sobrescreve o regen padrão do Roblox
└── client/   → StarterPlayer/StarterPlayerScripts
    ├── BulletBounceClient.client.luau   orquestração do combate + atributos FFA
    └── Modules/   HudService, InputService, TracerService,
                   SurfaceAudioService, WeaponVisualService

place.rbxlx           place canônico (código + arena dos três corredores + decoração)
default.project.json  mapeamento Rojo
build/                saída do rojo build (ignorado no git)
graphify-out/         grafo de conhecimento do Graphify (ignorado no git)
dev/                  scripts de teste (greybox, balance-test, sprint4-test,
                      sprint4-concurrency-test, sprint5-test, sprint6-test,
                      sprint7-weapons-test, speed-cube-test, health-cube-test)
.skills/              skills do projeto (descobertas e fluxos)
.docs/                documentação de design + handoff de sessão
```

---

## Testes

Suítes de regressão rodam em **Solo Play** no Studio, como `Script` real em `ServerScriptService` (VM compartilhada com o `ServerMain`), publicando o resultado em um `StringValue` e limpando tudo antes de salvar:

| Suite | Escopo | Resultado |
| --- | --- | --- |
| `dev/sprint7-weapons-test.luau` | 6 armas, Encolhedor, Freeze, trocas, morte/respawn | **45/45** |
| `dev/health-cube-test.luau` | Cubos vermelhos + anti-regen (`authorizeHeal`) | **23/23** |
| `dev/speed-cube-test.luau` | Cubos azuis, boost de 10s, respawn | **28/28** |
| `dev/sprint6-test.luau` | Granada, cubos, tracers, vaga-lumes | 32/32 |
| `dev/sprint5-test.luau` | Armas visuais, mira convergente, arena | 72/72 |
| `dev/sprint4-test.luau` + `dev/sprint4-concurrency-test.luau` | FFA, fases, K/D, concorrência | 45/45 + 26/26 |

---

## Desenvolvimento

Pré-requisitos: [Rojo](https://rojo.space) 7.x, Roblox Studio.

```powershell
# validar sintaxe de tudo (NUNCA buildar direto em place.rbxlx: o place
# publicado tem link de nuvem — o build canônico sai em build/check.rbxlx)
rojo build --output build/check.rbxlx
```

O código entra no place **por injeção via Studio MCP** (não por `rojo build` sobre o arquivo): `execute_luau` (`Edit`) seta o `Source` de cada script (`Destroy` + recriar para limpar o cache de compilação), assa a arena com `ArenaLayout.build(workspace)` e `save_place`. Em runtime o `ArenaBuilder` só reconstrói se a arena não existir. Veja `.skills/studio-mcp-workflow/SKILL.md`, `.skills/sprint3-map-audio/SKILL.md` e `.skills/sprint5-weapon-visuals/SKILL.md` para os fluxos validados. Para o ciclo de vida e FFA, `.skills/sprint4-ffa/SKILL.md`; para armadilhas do Studio MCP / Luau (incl. `CanThrow` inexistente, `BloomEffect`, cache de `.Source`), `.skills/luau-gotchas/SKILL.md`.

Ciclo seguro com o place nuvem: parar Play → `save_place` → `close_place` → `rojo build` → reabrir. A publicação ao vivo é manual (Arquivo → Salvar na Roblox/Team Create).

---

## Licença

MIT — © 2026 Tiago de Abreu

---

## Créditos

Desenvolvido por **Tiago de Abreu**.

Inspirado na filosofia de alta letalidade do TTK Testing e construído com Roblox Studio + Rojo + Studio MCP.

[![GitHub](https://img.shields.io/badge/GitHub-%40devtiagoabreu-181717?logo=github)](https://github.com/devtiagoabreu) [![LinkedIn](https://img.shields.io/badge/LinkedIn-Tiago%20Abreu-0077B5?logo=linkedin)](https://linkedin.com/in/devtiagoabreu)
