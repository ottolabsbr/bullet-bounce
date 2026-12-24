-- Greybox de teste do Sprint 1 (docs secao 4). Idempotente: rode apos cada
-- rojo build + open_place para restaurar a geometria de testes.
-- Uso: colar o conteudo em execute_luau (datamodel_type = Edit).
local CollectionService = game:GetService("CollectionService")

local old = workspace:FindFirstChild("GreyboxSprint1")
if old then
	old:Destroy()
end

local greybox = Instance.new("Model")
greybox.Name = "GreyboxSprint1"
greybox.Parent = workspace

local function makePart(name, size, position, material, tag)
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = CFrame.new(position)
	part.Anchored = true
	part.Material = material
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = greybox
	if tag then
		CollectionService:AddTag(part, tag)
	end
	return part
end

makePart("Floor", Vector3.new(80, 1, 80), Vector3.new(0, -0.5, 0), Enum.Material.Concrete, "RicochetSurface")
makePart("BackWall", Vector3.new(80, 12, 1), Vector3.new(0, 6, 40), Enum.Material.Concrete, "RicochetSurface")
makePart("SideWall", Vector3.new(1, 12, 80), Vector3.new(-40, 6, 0), Enum.Material.CorrodedMetal, "RicochetSurface")
makePart("WoodCrate", Vector3.new(6, 6, 6), Vector3.new(0, 3, 0), Enum.Material.WoodPlanks, "AbsorbSurface")
makePart("Pillar", Vector3.new(2, 10, 2), Vector3.new(15, 5, 20), Enum.Material.Concrete, "RicochetSurface")

return string.format(
	"greybox: %d RicochetSurface, %d AbsorbSurface",
	#CollectionService:GetTagged("RicochetSurface"),
	#CollectionService:GetTagged("AbsorbSurface")
)
