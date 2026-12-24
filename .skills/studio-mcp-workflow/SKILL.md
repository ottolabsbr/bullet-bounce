---
name: studio-mcp-workflow
description: Fluxo de trabalho verificado Roblox Studio + Studio MCP + Rojo neste projeto — como abrir place, testar, salvar e o que armadilha existir. Use antes de qualquer operação no Studio.
version: 0.1.0
author: ottolabsbr
tags: [roblox, studio, mcp, rojo]
---

# Studio MCP Workflow (Bullet Bounce)

Fluxo validado ponta a ponta neste repo em 23/12/2026.

## Conexão (Windows)

- O comando oficial é `cmd.exe /c cd /d %LOCALAPPDATA%\Roblox && .\mcp.bat`.
- **Não** chame `StudioMCP.exe` diretamente com wrapper próprio: o proxy
  recusa a conexão WebSocket com `401 no_auth_header` sem o handshake do
  `mcp.bat` (diretório de trabalho importa).
- O MCP só lista ferramentas com um place aberto? Não — `tools/list` funciona
  na start page, mas quase toda ferramenta exige place aberto.
- Fechar/reabrir place **muda o `studio_id`**: sempre chame
  `list_roblox_studios` de novo depois.

## Ciclo de iteração (sem plugin Rojo ainda)

1. Edita os arquivos em `src/`.
2. `rojo build --output build\sprint1.rbxlx` (valida sintaxe de tudo).
3. `close_place` → se pedir save, `save_place` primeiro (o prompt bloqueia
   por 60s e trava o close).
4. `open_place` com o `file_path` do build.
5. `execute_luau` (`datamodel_type: "Edit"`) para criar geometria/testar.
6. `save_place` para gravar no arquivo.

## execute_luau

- `Edit` muta o place de verdade (persiste). `Server`/`Client` somam ao
  parar o playtest.
- `ChangeHistoryService:TryBeginRecording` pode falhar com "Invalid
  recording identifier" se algo já está gravando — envolva em pcall.
- O erro de um `require` que falha é genérico ("experienced an error while
  loading"): isolé com pcall módulo a módulo.
- Vector3 NÃO tem `FormatVector` — formate na mão.

## Convenções do place

- Greybox de teste: Model `GreyboxSprint1` no Workspace.
- Tags: `RicochetSurface` (concreto/metal/pedra) e `AbsorbSurface`
  (madeira/terra) via CollectionService.
- Place canônico do repo: `place.rbxlx` (cópia do build salvo).

## Testes de física já verificados (23/12/2026)

- `reflect`: ângulo de incidência = reflexão; head-on reflete de volta;
  paralelo à superfície NÃO ricocheteia (reta nil ou segue reto).
- `computeBounce`: madeira absorve (bounces=0); piso/metal ricocheteiam;
  segmentos consecutivos conectados (gap < 0.2 studs); máximos respeitados.
- `applyBouncePenalties`: 2 quiques em 100 dmg → 64; Mirror mantém speed
  no primeiro quique.

## Playtest de combate (Sprint 2, 24/12/2026)

- Sempre `get_console_output` após `start_stop_play(true)`: os bugs de
  `WaitForChild`, `UDim2` e `Enum.KeyCode` aparecem só em runtime do cliente.
- `execute_luau` roda em VM separada por `datamodel_type` (`Server`/`Client`):
  estado de módulos (ex.: `AntiCheat`) não é compartilhado entre contextos
  nem com `_G` do Edit. Teste fluxoreal disparando `RequestFire` no **Client**.
- Cadência é `fireRate * 0.9`; em testes de dreno de pente espere `> fireRate`
  entre tiros ou o servidor rejeita com `cadence` e a conta não fecha.
- Ao fechar place após playtest, `close_place` pode travar no prompt de save:
  chame `save_place` antes de tentar de novo.
- No Code Mode (`execute`), `setTimeout` não existe: use `shell` com
  `Start-Sleep` para aguardar entre chamadas do MCP.
