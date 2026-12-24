# bullet-bounce

> Um FPS tático onde cada bala ricocheteia — você não mira no inimigo, mira na parede que leva até ele.

Jogo Roblox inspirado na filosofia de alta letalidade do TTK Testing, com uma camada
de quebra-cabeça balístico: toda bala reflete em superfícies duras com perda progressiva
de dano e velocidade.

Design completo em [`.docs/documentacao-inicial.md`](.docs/documentacao-inicial.md).

## Status

**Sprint 3 — Mapa e Polimento (concluído)**

- [x] Sprint 1 — Fundação: Rojo, `RicochetCalculator`, `WeaponConfig`, `ProjectileService` + `AntiCheat`, traçantes
- [x] Sprint 2 — Combate: HUD dinâmico, munição autoritativa, recarga automática, feedback de dano, controles teclado/mouse/touch/gamepad
- [x] Sprint 3 — Mapa e Polimento: arena "The Three Lanes" com superfícies taggeadas, sons distintos por material e validação de balanceamento (1–2 tiros por kill)
- [ ] Playtest multiplayer completo e polimento visual final

## Estrutura

```text
src/
├── shared/   → ReplicatedStorage/BulletBounce
│   ├── Modules/   RicochetCalculator, WeaponConfig, SurfaceTags,
│   │              SurfaceAudioConfig, ArenaLayout
│   └── Shared/    Types
├── server/   → ServerScriptService/BulletBounce
│   ├── ServerMain.server.luau    bootstrap + remotes
│   ├── ArenaBuilder.server.luau  garante a arena no runtime
│   ├── ProjectileService.luau    simulação autoritativa de tiros
│   └── AntiCheat.luau            validação server-side
└── client/   → StarterPlayer/StarterPlayerScripts
    ├── BulletBounceClient.client.luau   orquestração do combate
    └── Modules/   HudService, InputService, TracerService, SurfaceAudioService

place.rbxlx           place canônico (código + arena dos três corredores)
default.project.json  mapeamento Rojo
build/                saída do rojo build (ignorado no git)
dev/                  scripts de teste (greybox, balance-test)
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
`.skills/sprint3-map-audio/SKILL.md` para o fluxo validado.

## Convenções

- Commits: [Conventional Commits](https://www.conventionalcommits.org) (`feat:`, `fix:`, `docs:`...).
  Push em todo commit. A história do git documenta a evolução do jogo.
- Código Luau com `--!strict`.
- Superfícies: tags CollectionService `RicochetSurface` / `AbsorbSurface` /
  `MirrorSurface` (visual, não balístico).

## Licença

MIT — ver [LICENSE](LICENSE).
