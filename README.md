# bullet-bounce

> Um FPS tático onde cada bala ricocheteia — você não mira no inimigo, mira na parede que leva até ele.

Jogo Roblox inspirado na filosofia de alta letalidade do TTK Testing, com uma camada
de quebra-cabeça balístico: toda bala reflete em superfícies duras com perda progressiva
de dano e velocidade.

Design completo em [`.docs/documentacao-inicial.md`](.docs/documentacao-inicial.md).

## Status

**Sprint 1 — Fundação (em andamento)**

- [x] Estrutura Rojo + módulos compartilhados
- [x] `RicochetCalculator` — reflexão vetorial + raycast iterativo (testado no Studio)
- [x] `WeaponConfig` — 4 armas (Corner, BankShot, Skipper, Mirror)
- [x] `ProjectileService` + `AntiCheat` — servidor autoritativo
- [x] Traçantes visíveis no cliente (disparo de teste com M1)
- [x] Greybox de teste com superfícies taggeadas
- [ ] Plugin Rojo no Studio para sync ao vivo
- [ ] Playtest completo

## Estrutura

```text
src/
├── shared/   → ReplicatedStorage/BulletBounce
│   ├── Modules/   RicochetCalculator, WeaponConfig, SurfaceTags
│   └── Shared/    Types
├── server/   → ServerScriptService/BulletBounce
│   ├── ServerMain.server.luau   bootstrap + remotes
│   ├── ProjectileService.luau   simulação autoritativa de tiros
│   └── AntiCheat.luau           validação server-side
└── client/   → StarterPlayer/StarterPlayerScripts
    └── BulletBounceClient.client.luau   teste: M1 atira, traçantes

place.rbxlx           place canônico (código + greybox)
default.project.json  mapeamento Rojo
build/                saída do rojo build (ignorado no git)
.skills/              skills do projeto (descobertas e fluxos)
.docs/                documentação de design
```

## Desenvolvimento

Pré-requisitos: [Rojo](https://rojo.space) 7.x, Roblox Studio.

```powershell
# validar sintaxe e buildar o place de teste
rojo build --output build\sprint1.rbxlx

# abrir no Studio (ou File > Open no Studio)
# place.rbxlx é o place canônico com a greybox de teste
```

Testes de física rodam via Studio MCP (`execute_luau` em contexto `Edit`) —
veja `.skills/studio-mcp-workflow/SKILL.md` para o fluxo validado.

## Convenções

- Commits: [Conventional Commits](https://www.conventionalcommits.org) (`feat:`, `fix:`, `docs:`...).
  Push em todo commit. A história do git documenta a evolução do jogo.
- Código Luau com `--!strict`.
- Superfícies: tags CollectionService `RicochetSurface` / `AbsorbSurface`.

## Licença

MIT — ver [LICENSE](LICENSE).
