--!strict
-- ArenaBuilder — o bootstrap do servidor para "The Three Lanes" (a arena).
--
-- 🎓 Este script é curto de propósito: ele só garante que a arena exista. Se o
-- place canônico já tem a arena "ASSADA" (vinda do Studio/Edit), nada é
-- reconstruído; caso contrário, ArenaLayout.build a cria em runtime — assim um
-- Rojo build novinho já fica jogável na hora.
--
-- É como uma porta de emergência: se o mapa já está lá, ótimo; se não está, ele
-- o monta para o jogo nunca abrir sem chão.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ArenaLayout = require(ReplicatedStorage.BulletBounce.Modules.ArenaLayout)

if workspace:FindFirstChild(ArenaLayout.NAME) == nil then
	ArenaLayout.build(workspace)
end

print("[BulletBounce] arena ready")
