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

## 12. `Vector3.Unit` produz NaN/Inf em vetores zero ou muito pequenos (Sprint 4)

`Vector3.zero.Unit` é `(nan, nan, nan)` e `Vector3.new(1e-20, 0, 1e-20).Unit` é
`(inf, nan, inf)` (underflow de float32 na magnitude). Pior: `NaN < 1e-6` é
**falso**, então `if v.Magnitude < 1e-6` não protege contra NaN. Sempre valide
componente a componente (`x == x` e `x ~= math.huge`) e normalize com módulo em
float64 (`math.sqrt(x*x + y*y + z*z)`). Ver `RicochetCalculator.safeUnitWithMinLen`.

## 13. `CharacterAdded` pode vir com `character.Parent == nil` e morte pré-spawn trava HP (Sprint 4)

No `LoadCharacterAsync` (`CharacterAutoLoads = false`), `CharacterAdded` dispara
antes de `character.Parent` ser atribuído e com `Humanoid` já existente. Não
rejeite o hook por `Parent == nil`. E matar o Humanoid nessa janela pode deixar
`Health = -9900` em `Running` para sempre (sem `Died`): ouça também
`HealthChanged <= 0` / `StateChanged(Dead)` e force `ChangeState(Dead)` no
tratamento de fim de vida. Veja `.skills/sprint4-ffa/SKILL.md`.

## 14. `execute_luau` do Studio MCP roda em VM isolada (Sprint 4)

`execute_luau` (`datamodel_type = "Server"` ou `"Client"`) usa cache de módulos e
`_G` **próprios**: `require(LifecycleService)` ou ler `_G.BulletBounce` dentro de
`execute_luau` NÃO enxerga o estado do jogo em Play! Para testar/inspecionar
módulos vivos, crie um `Script` real em `ServerScriptService` durante Play e
troque resultados via `StringValue` em `ReplicatedStorage`. Além disso, num Play
local um `Script` não tem permissão para setar `LocalScript.Source`
(`PluginOrOpenCloud`). Sinais (`Died`, `HealthChanged`) são deferred: após
`TakeDamage(10000)` síncrono o `Health` só zera na retomada deferred.

## Verificação rápida antes de commitar

```
rojo build --output build\check.rbxlx   # parseia tudo; erro de sintaxe aparece aqui
```
