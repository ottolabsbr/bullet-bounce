# bullet-bounce

> Um FPS tático onde cada bala ricocheteia — você não mira no inimigo, mira na parede que leva até ele.

Jogo Roblox inspirado na filosofia de alta letalidade do TTK Testing, com uma camada
de quebra-cabeça balístico: toda bala reflete em superfícies duras com perda progressiva
de dano e velocidade.

Design completo em [`.docs/documentacao-inicial.md`](.docs/documentacao-inicial.md).

## Status

**Sprint 8 — Cubos vermelhos de vida + HUD limpo e Freeze (verificado no Studio: 45/45 + 23/23 + 28/28)**

- [x] **HUD e Freeze**: barra de armas com **só os 7 botões** (sem textos de dica atrás/acima), incluindo **Granada** clicável (`G`); `Canhão Balão` renomeado para **Freeze** (congela o alvo no lugar por 5s com bloco de gelo, `WalkSpeed`/`JumpPower` zerados e `LinearVelocity` travada, restaurando tudo ao expirar). Suite `dev/sprint7-weapons-test.luau` **45/45**, regressões **23/23** e **28/28**, console limpo.
- [x] Sprint 8 (`HealthCubeService` + `LifecycleService.authorizeHeal`):
  - **4 cubos vermelhos neon** menores que os azuis, inertes (`CanCollide/CanQuery/CanTouch = false` — balística intacta), espalhados pelo chão das três pistas sem sobrepor os cubos azuis.
  - Encostar num cubo **cura 25% do `MaxHealth`** (teto no máximo); quem já está com vida cheia **não consome** o cubo. Efeito visual de cura (flash + faíscas).
  - Após consumido, o cubo **reaparece em outro lugar** após 10s. Tudo autoritativo no servidor.
  - **Correção do anti-regen**: `LifecycleService` revertia qualquer aumento de `Health`, incluindo a cura; agora `authorizeHeal` autoriza exatamente a cura dos cubos e o clamp continua bloqueando aumentos não autorizados.
  - Testes em Solo Play: **23/23** (`dev/health-cube-test.luau`) e **28/28** (`dev/speed-cube-test.luau`, regressão dos cubos azuis), console limpo.
- [x] Sprint 7 — ShrinkRay (Raio Encolhedor) + FreezeGun (Freeze) + `StatusEffectService`, 6 armas (teclas `1`–`6`), suite focada 45/45.

**Sprint 6 — Atmosfera, granada de chiclete e cubos de velocidade (implementado e testado: 32/32 + 28/28)**

- [x] Sprint 6 (código e testes automatizados):
  - **Vaga-lumes na arena**: 12 emissores de partículas (textura built-in `sparkles`, sem asset externo) derivando pelas três pistas — hosts inertes/invisíveis, balística intacta.
  - **Granadas de chiclete arco-íris** (`GrenadeService` + remoto `RequestGrenade`): tecla `G` (ou `ButtonX`) arremessa uma granada elástica que quica e pinga gotas/manchas arco-íris pelo chão até estourar após 2,2s — flash + burst arco-íris + dano em área com falloff linear (20–85) + knockback; vítimas atingidas ficam **lentas e cobertas de chiclete arco-íris** por tempo limitado (efeito expira e devolve a velocidade original); abate creditado via `MatchService` ("Granada" no kill feed); cooldown de 4s validado no servidor; o atirador é imune à própria explosão.
  - **Cubos azuis de velocidade** (`SpeedCubeService`): **6 cubos neon azuis** espalhados pelo chão das três pistas (`CanCollide/CanQuery/CanTouch = false` — balística e física intactas). Encostar num cubo deixa o jogador **muito rápido (WalkSpeed 72, 4,5× os 16 base)** por **10 segundos**, deixando um **rastro azul** (trail + faíscas + brilho) para onde vai. Quem já está com boost não consome outro cubo; quando o efeito acaba (ou na morte/saída do jogador), o cubo **reaparece em um lugar diferente**, livre de paredes/obstáculos. Tudo autoritativo no servidor.
  - **Balas com personalidade por arma** (`WeaponConfig` + `TracerService`): Corner = esfera pequena/rápida, BankShot = padrão, Skipper = 5 pellets miúdos, Mirror = "bolt" cilíndrico longo e brilhante; largura e brilho do rastro por arma.
  - Testes em Solo Play: **32/32** (`dev/sprint6-test.luau`) e **28/28** (`dev/speed-cube-test.luau`, incluindo medição real de duração de ~10s).
- [ ] **Pendências**: publicação da atualização Sprint 6; playtest visual das armas (ajuste de `Grip`); modelos de armas reais do Creator Store (aguardando IDs — a busca anônima da API retorna lixo); `MaxPlayers = 12` no dashboard (aguardando aceite dos termos); capas do jogo (prompts prontos; geração por IA sem crédito).

**Sprint 5 — Armas visuais e polimento (implementado, testado 72/72 e publicado)**

- [x] Sprint 1 — Fundação: Rojo, `RicochetCalculator`, `WeaponConfig`, `ProjectileService` + `AntiCheat`, traçantes
- [x] Sprint 2 — Combate: HUD dinâmico, munição autoritativa, recarga automática, feedback de dano, controles teclado/mouse/touch/gamepad
- [x] Sprint 3 — Mapa e Polimento: arena "The Three Lanes" com superfícies taggeadas, sons distintos por material e validação de balanceamento (1–2 tiros por kill)
- [x] Sprint 4 — Modos e Lançamento: FFA até **12 jogadores**, ciclo de vida manual (spawn seguro, respawn 3s, sem regen/escudo), placar K/D + kill feed + vitória (25 abates ou tempo), anti-cheat reforçado. Testes: **45/45** + **26/26**. **Publicado em 28/12/2026** (`PlaceId = 108190588034738`, `UniverseId = 10796416562`, jogo: https://www.roblox.com/games/108190588034738).
- [x] Sprint 5 (código e testes automatizados):
  - **Armas visuais**: 4 Tools estilizadas construídas em código (`WeaponVisuals`), 100% inertes (`CanQuery/CanCollide/CanTouch = false` — a balística é intacta), com `Muzzle` como origem dos tiros. O servidor as entrega no Backpack a cada spawn (`WeaponService`); o cliente equipa a arma atual (`WeaponVisualService`), inclusive após respawn — e os outros players a veem na mão do atirador.
  - **A bala sai da arma**: a origem do tiro agora é o cano (não a câmera) e os tracers viraram **projétil móvel com rastro curto** que apaga gradualmente a partir da arma (`TracerService` reescrito), com muzzle flash, faísca de impacto e faíscas de quique.
  - **Troca de arma**: teclas `1`–`4`, **botão direito do mouse** (cicla), gamepad `LB`/`RB` e **barra de seleção visível** no HUD (4 slots clicáveis, arma atual em destaque).
  - **Polimento visual da arena**: 53 peças decorativas inertes (faixas de pista, acabamentos, 6 luminárias de teto com luz, listras de perigo nas zonas de absorb, bandas nos painéis de ricochete, brilho nos spawns) + `BloomEffect`. Tags, colisões e raycasts idênticos aos Sprints 3–4.
  - Testes em Solo Play: **72/72** (`dev/sprint5-test.luau`), console limpo.
- [ ] **Pendências finas**: publicar a atualização do Sprint 5 no Roblox; ajustar `MaxPlayers = 12` / `PreferredPlayers = 12` no Creator Dashboard; renomear a experiência para "Bullet Bounce" (hoje "Experiência sem título"); ajuste fino do `Grip` das armas com playtest visual; playtest multiplayer real (múltiplos clientes).

## Regras do Modo FFA (Quick Play)

| Item | Valor |
|------|-------|
| Jogadores | até 12 (mínimo 1 para playtest solo) |
| Fases | Intermission 10s → Playing 6 min → Results 12s |
| Vida / escudo | 100 HP, **sem regen**, sem `ForceField` / escudo de spawn |
| Respawn | 3s após a morte, em `SpawnLocation` seguro distante de inimigos vivos |
| Armas | `Corner`, `BankShot`, `Skipper`, `Mirror`, `Encolhedor`, `Freeze` — todas desbloqueadas (teclas `1`–`6`) |
| Vitória | 25 abates (`SCORE_LIMIT`) na hora, ou maior `Kills` ao fim dos 6 min (`Empate` / `Sem vencedor` se ≤ 0) |
| Crédito de abate | último atacante nos últimos 8s (exceto auto-dano); K/D só pontua em `Playing` |

### Controles

| Ação | Teclado / Mouse | Gamepad / Touch |
|------|-----------------|-----------------|
| Atirar | Botão esquerdo (a bala sai do cano da arma) | `RT` / botão na tela |
| Granada de chiclete arco-íris | `G` ou botão **Granada** na barra | `ButtonX` |
| Cubo de velocidade azul | passar por cima (automático, 10s de boost) | passar por cima |
| Cubo de vida vermelho | passar por cima (cura 25% do máx, só se ferido) | passar por cima |
| Inspecionar munição (mostra por 2s) | `R` | `DPadUp` / botão de recarga |
| Selecionar arma | `1`–`6` ou clicar na barra do HUD | `LB` / `RB` ciclam |
| Trocar arma (cliclo) | **Botão direito** | `LB` / `RB` |
| Placar K/D (segurar) | `Tab` | `ButtonSelect` |

A recarga é **automática** no servidor quando o pente esvazia (1,5s). A munição fica oculta por padrão (herança do TTK Testing).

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
                      sprint7-weapons-test, speed-cube-test,
                      health-cube-test)
.skills/              skills do projeto (descobertas e fluxos)
.docs/                documentação de design
```

## Desenvolvimento

Pré-requisitos: [Rojo](https://rojo.space) 7.x, Roblox Studio.

```powershell
# validar sintaxe de tudo (NUNCA buildar direto em place.rbxlx: o place
# publicado tem link de nuvem — o build canônico sai em build/check.rbxlx)
rojo build --output build/check.rbxlx
```

O código entra no `place.rbxlx` **por injeção via Studio MCP** (não por
`rojo build` sobre o arquivo): `execute_luau` (`Edit`) seta o `Source` de cada
script/instância (source em UTF-8 hex; se a instância já existia, `Destroy` +
recriar para limpar o cache de compilação), assar a arena novamente com
`ArenaLayout.build(workspace)` e `save_place`. Em runtime `ArenaBuilder` só
reconstrói se a arena não existir. Veja
`.skills/studio-mcp-workflow/SKILL.md`, `.skills/sprint3-map-audio/SKILL.md` e
`.skills/sprint5-weapon-visuals/SKILL.md` para os fluxos validados. Para o
ciclo de vida e FFA, `.skills/sprint4-ffa/SKILL.md`; para armadilhas do Studio
MCP / Luau (incl. `CanThrow` inexistente, `BloomEffect`, cache de `.Source`),
`.skills/luau-gotchas/SKILL.md`.

## Convenções

- Commits: [Conventional Commits](https://www.conventionalcommits.org) (`feat:`, `fix:`, `docs:`...).
  Push em todo commit. A história do git documenta a evolução do jogo.
- Código Luau com `--!strict`.
- Superfícies: tags CollectionService `RicochetSurface` / `AbsorbSurface` /
  `MirrorSurface` (visual, não balístico).

## Licença

MIT — ver [LICENSE](LICENSE).
