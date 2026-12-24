---
name: luau-gotchas
description: Pegadinhas de sintaxe Luau encontradas neste projeto — erros que travam o load de módulos no Roblox Studio. Use antes de escrever qualquer .luau neste repo.
version: 0.1.0
author: ottolabsbr
tags: [roblox, luau, studio]
---

# Luau Gotchas (descobertas em Bullet Bounce)

Erros reais encontrados ao codar este projeto. Cada item custou um ciclo de debug.

## 1. Luau NÃO tem comentários de bloco `/* */`

`/** ... */` e `/* ... */` são **erro de parse** — o módulo falha ao carregar
com a mensagem genérica `Requested module experienced an error while loading`
(sem dizer a linha!). Só valem:

- `-- comentário de linha`
- `--[[ comentário longo ]]`

Sintoma clássico: `require()` do módulo falha, mas o source parece correto.
Descoberto em `src/shared/Shared/Types.luau` (doc de campo de tipo).

## 2. Eventos: use `:` não `.`

`Players.PlayerAdded.connect(fn)` passa `fn` como `self` — quebra em runtime.
Correto: `Players.PlayerAdded:Connect(fn)`.

## 3. `tick()` está deprecado

Use `os.clock()` para cadência/cooldowns no servidor.

## 4. `RaycastParams` não aceita sintaxe de tabela inline

Errado (syntax de doc, não Luau):

```luau
RaycastParams.new() { FilterType = ... }
```

Correto:

```luau
local params = RaycastParams.new()
params.FilterType = Enum.RaycastFilterType.Exclude
params.FilterDescendantsInstances = list
```

## 5. Tipos de array: `{ T }`

Luau usa `{ TrajectorySegment }` como tipo de array (não `Array<T>`).
Funciona, mas só em type annotations — confunda com tabela vazia `{}`.

## 6. Erro de require é genérico

`Requested module experienced an error while loading` não traz causa.
Estratégia de debug: `pcall(require, ...)` módulo por módulo para isolar
qual falha, depois `script_read` no source sincronizado no Studio.

## 7. `script` vs irmãos no Rojo (Sprint 2)

Em `src/client/BulletBounceClient.client.luau`, `Modules/` é **irmão** do
LocalScript depois do build Rojo. `script:WaitForChild("Modules")` dá
`Infinite yield`; o correto é `script.Parent:WaitForChild("Modules")`.

## 8. KeyCodes de gamepad (Sprint 2)

Nomes válidos em `Enum.KeyCode`: `ButtonR2`, `DPadUp`, `ButtonL1`,
`ButtonR1`. **Não** existem `ButtonRt2` nem `ButtonDpadUp` (erro em runtime
no `InputBinding`).

## 9. `UDim2.X` é `UDim`, não número (Sprint 2)

`UDim2.fromOffset(x, y)` exige `number`. Se uma spec guarda `position` como
`UDim2`, `spec.position.X` é `UDim` e estoura `invalid argument #1 (UDim
expected, got number)`. Guarde `dx`/`dy` numéricos nas specs de UI.

## 10. `task.delay(t, obj:Destroy)` não parseia (Sprint 3)

Referência de método solta é erro de parse no `execute_luau`: envolva sempre
em função: `task.delay(0.5, function() obj:Destroy() end)`.

## 11. `SoundService.DefaultListenerLocation` em runtime (Sprint 3)

Escrever esta propriedade de um LocalScript lança
`The current thread cannot write 'DefaultListenerLocation' (lacking capability PluginOrOpenCloud)`.
Configure no Studio (`Edit`, via MCP) ou use `pcall` e o listener padrão.

## Verificação rápida antes de commitar

```
rojo build --output build\check.rbxlx   # parseia tudo; erro de sintaxe aparece aqui
```
