# bullet-bounce

> Um FPS tático onde cada bala ricocheteia — você não mira no inimigo, mira na parede que leva até ele.

Jogo Roblox inspirado na filosofia de alta letalidade do TTK Testing, com uma camada
de quebra-cabeça balístico: toda bala reflete em superfícies duras com perda progressiva
de dano e velocidade.

Design completo em [`.docs/documentacao-inicial.md`](.docs/documentacao-inicial.md).

## Status

**Sprint 4 — Modos e Lançamento (FFA implementado e testado; publicação pendente de login)**

- [x] Sprint 1 — Fundação: Rojo, `RicochetCalculator`, `WeaponConfig`, `ProjectileService` + `AntiCheat`, traçantes
- [x] Sprint 2 — Combate: HUD dinâmico, munição autoritativa, recarga automática, feedback de dano, controles teclado/mouse/touch/gamepad
- [x] Sprint 3 — Mapa e Polimento: arena "The Three Lanes" com superfícies taggeadas, sons distintos por material e validação de balanceamento (1–2 tiros por kill)
- [x] Sprint 4 (código e testes automatizados):
  - Modo FFA até **12 jogadores** (`MatchConfig.MAX_PLAYERS`), todas as armas liberadas.
  - Ciclo de vida manual (`LifecycleService`): spawn seguro longe de inimigos, respawn em **3s**, **sem regeneração de vida e sem escudo**, pentes cheios a cada vida.
  - Placar **K/D** (`leaderstats` + placar próprio em `Tab`), kill feed e condição de vitória (25 abates ou maior pontuação no fim do tempo).
  - Anti-cheat reforçado (cadência por arma, jogador vivo obrigatório, munição exata sob 2400 chamadas concorrentes, spam real de remotos com `NaN`/`Inf`, throttle de warnings).
  - Testes automatizados em Solo Play: **45/45** (`dev/sprint4-test.luau`) e **26/26** (`dev/sprint4-concurrency-test.luau`), zero erros de script no console.
- [ ] **Playtest multiplayer real (múltiplos clientes) e publicação no Roblox** — bloqueado apenas pelo login da conta no Roblox Studio (`PlaceId = 0`, Studio sem autenticação). Depois de logar: rodar `StudioTestService:ExecuteMultiplayerTestAsync`, publicar o `place.rbxlx` e ajustar `MaxPlayers = 12` / `PreferredPlayers = 12` no Creator Dashboard.

## Regras do Modo FFA (Quick Play)

| Item | Valor |
|------|-------|
| Jogadores | até 12 (mínimo 1 para playtest solo) |
| Fases | Intermission 10s → Playing 6 min → Results 12s |
| Vida / escudo | 100 HP, **sem regen**, sem `ForceField` / escudo de spawn |
| Respawn | 3s após a morte, em `SpawnLocation` seguro distante de inimigos vivos |
| Armas | `Corner`, `BankShot`, `Skipper`, `Mirror` — todas desbloqueadas (teclas `1`–`4`) |
| Vitória | 25 abates (`SCORE_LIMIT`) na hora, ou maior `Kills` ao fim dos 6 min (`Empate` / `Sem vencedor` se ≤ 0) |
| Crédito de abate | último atacante nos últimos 8s (exceto auto-dano); K/D só pontua em `Playing` |

### Controles

| Ação | Teclado / Mouse | Gamepad / Touch |
|------|-----------------|-----------------|
| Atirar | Botão esquerdo | `RT` / botão na tela |
| Inspecionar munição (mostra por 2s) | `R` | `DPadUp` / botão de recarga |
| Selecionar arma | `1` `2` `3` `4` | `LB` / `RB` ciclam |
| Placar K/D (segurar) | `Tab` | `ButtonSelect` |

A recarga é **automática** no servidor quando o pente esvazia (1,5s). A munição fica oculta por padrão (herança do TTK Testing).

## Estrutura

```text
src/
├── shared/   → ReplicatedStorage/BulletBounce
│   ├── Modules/   RicochetCalculator, WeaponConfig, SurfaceTags,
│   │              SurfaceAudioConfig, ArenaLayout, MatchConfig
│   └── Shared/    Types
├── server/   → ServerScriptService/BulletBounce
│   ├── ServerMain.server.luau    bootstrap + remotes (6 RemoteEvents)
│   ├── ArenaBuilder.server.luau  garante a arena no runtime
│   ├── LifecycleService.luau     spawn, respawn, sem regen e mortes por vida
│   ├── MatchService.luau         fases FFA, K/D, kill feed e vitória
│   ├── ProjectileService.luau    simulação autoritativa de tiros
│   └── AntiCheat.luau            validação server-side (cadência por arma, vivo)
├── character/ → StarterPlayer/StarterCharacterScripts
│   └── Health.server.luau        sobrescreve o regen padrão do Roblox
└── client/   → StarterPlayer/StarterPlayerScripts
    ├── BulletBounceClient.client.luau   orquestração do combate + atributos FFA
    └── Modules/   HudService, InputService, TracerService, SurfaceAudioService

place.rbxlx           place canônico (código + arena dos três corredores)
default.project.json  mapeamento Rojo
build/                saída do rojo build (ignorado no git)
dev/                  scripts de teste (greybox, balance-test, sprint4-test, sprint4-concurrency-test)
.skills/              skills do projeto (descobertas e fluxos)
.docs/                documentação de design
```

## Desenvolvimento

Pré-requisitos: [Rojo](https://rojo.space) 7.x, Roblox Studio.

```powershell
# validar sintaxe e buildar o place canônico
rojo build --output place.rbxlx
```

O mapa é assado no `place.rbxlx` via Studio MCP (`Edit`) chamando
`ArenaLayout.build(workspace)`; em runtime `ArenaBuilder` só reconstrói se a
arena não existir. Veja `.skills/studio-mcp-workflow/SKILL.md` e
`.skills/sprint3-map-audio/SKILL.md` para o fluxo validado. Para o ciclo de vida,
FFA, placar e testes de concorrência, veja `.skills/sprint4-ffa/SKILL.md` (e
`.skills/luau-gotchas/SKILL.md` para armadilhas do Studio MCP / Luau).

## Convenções

- Commits: [Conventional Commits](https://www.conventionalcommits.org) (`feat:`, `fix:`, `docs:`...).
  Push em todo commit. A história do git documenta a evolução do jogo.
- Código Luau com `--!strict`.
- Superfícies: tags CollectionService `RicochetSurface` / `AbsorbSurface` /
  `MirrorSurface` (visual, não balístico).

## Licença

MIT — ver [LICENSE](LICENSE).
