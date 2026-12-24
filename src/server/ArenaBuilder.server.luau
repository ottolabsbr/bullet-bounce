--!strict
-- ArenaBuilder — server bootstrap for "The Three Lanes".
--
-- If the canonical place already has the baked arena (from Studio/Edit),
-- nothing is rebuilt; otherwise ArenaLayout.build creates it at runtime so a
-- fresh Rojo build is immediately playable.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ArenaLayout = require(ReplicatedStorage.BulletBounce.Modules.ArenaLayout)

if workspace:FindFirstChild(ArenaLayout.NAME) == nil then
	ArenaLayout.build(workspace)
end

print("[BulletBounce] arena ready")
