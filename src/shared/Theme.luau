--!strict
-- Original clean-lab look: white/grey panels, cyan light strips, hazard orange/red.

local Theme = {
	Panel = Color3.fromRGB(226, 230, 235),
	PanelDark = Color3.fromRGB(150, 158, 168),
	Floor = Color3.fromRGB(196, 202, 210),
	Tile = Color3.fromRGB(214, 220, 226),
	TileEdge = Color3.fromRGB(70, 210, 230),
	Accent = Color3.fromRGB(60, 220, 255),
	Warning = Color3.fromRGB(255, 150, 40),
	Danger = Color3.fromRGB(255, 60, 70),
	Ball = Color3.fromRGB(255, 120, 40),
	Laser = Color3.fromRGB(255, 40, 80),
	Block = Color3.fromRGB(90, 96, 110),
	Shadow = Color3.fromRGB(20, 20, 30),
	Glass = Color3.fromRGB(170, 230, 255),
}

function Theme.part(props: {
	name: string,
	size: Vector3,
	cframe: CFrame,
	color: Color3,
	material: Enum.Material?,
	shape: Enum.PartType?,
	transparency: number?,
	collide: boolean?,
	parent: Instance?,
}): Part
	local p = Instance.new("Part")
	p.Name = props.name
	p.Anchored = true
	p.Size = props.size
	p.CFrame = props.cframe
	p.Color = props.color
	p.Material = props.material or Enum.Material.SmoothPlastic
	if props.shape then
		p.Shape = props.shape
	end
	p.Transparency = props.transparency or 0
	p.CanCollide = if props.collide == nil then true else props.collide
	p.CanTouch = false
	p.CanQuery = props.collide ~= false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = props.parent
	return p
end

return Theme
