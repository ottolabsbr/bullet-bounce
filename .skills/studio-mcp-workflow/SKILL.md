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
  `Start-Sleep` para aguardar entre chamadas do MCP. Nem `import("fs")` existe:
  passe o conteúdo de `dev/*.luau` direto na string `code`.

## Mapa e áudio (Sprint 3, 24/12/2026)

- Para assar a arena no `place.rbxlx`: `rojo build --output place.rbxlx` →
  `open_place` → `execute_luau` (`Edit`) chamando
  `require(ReplicatedStorage.BulletBounce.Modules.ArenaLayout).build(workspace)`
  → `save_place` → `start_stop_play(true)` → `get_console_output`.
- Logo após `close_place`, um `open_place` imediato falha com
  `GetPlaceInfoFailure: Does not meet open place requirements` / `Place is not open`.
  Aguarde ~3s (`Start-Sleep`), chame `list_roblox_studios` para pegar o novo
  `studio_id` e só então `open_place`.
- `insert_asset` com `assetType: "Audio"` revela se o ID do Creator Store é
  `Sound` legado ou Audio API moderna: todos os SFX gratuitos deste projeto
  retornaram `className: "Sound"`.
- `sound.Ended:Once(cleanup)` + `task.delay(5, cleanup)` é suficiente para não
  acumular `Part` âncora nem `Sound`; confirme com `search_game_tree` em
  `SoundService` e com um listener `DescendantAdded` gravando em `_G` do
  contexto `Client` (cada `datamodel_type` roda em VM separada).
- `screen_capture` retorna a imagem, mas se o modelo não aceitar image input,
  valide o mapa por contagem de tags/partes e console limpo.
