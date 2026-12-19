--!strict
-- Pure overlap tests used by the server for hit detection (and by Lune tests).
-- Points and boxes are plain numbers so this runs outside Roblox too.

export type Box = {
	minX: number,
	minY: number,
	minZ: number,
	maxX: number,
	maxY: number,
	maxZ: number,
}

local Geometry = {}

function Geometry.box(cx: number, cy: number, cz: number, hx: number, hy: number, hz: number): Box
	return {
		minX = cx - hx,
		minY = cy - hy,
		minZ = cz - hz,
		maxX = cx + hx,
		maxY = cy + hy,
		maxZ = cz + hz,
	}
end

-- Shrink (or grow) a box around its centre by `scale`.
function Geometry.scaleBox(b: Box, scale: number): Box
	local cx, cy, cz = (b.minX + b.maxX) / 2, (b.minY + b.maxY) / 2, (b.minZ + b.maxZ) / 2
	local hx, hy, hz = (b.maxX - b.minX) / 2, (b.maxY - b.minY) / 2, (b.maxZ - b.minZ) / 2
	return Geometry.box(cx, cy, cz, hx * scale, hy * scale, hz * scale)
end

function Geometry.boxesOverlap(a: Box, b: Box): boolean
	return a.minX < b.maxX
		and a.maxX > b.minX
		and a.minY < b.maxY
		and a.maxY > b.minY
		and a.minZ < b.maxZ
		and a.maxZ > b.minZ
end

function Geometry.sphereOverlapsBox(px: number, py: number, pz: number, r: number, b: Box): boolean
	local qx = math.clamp(px, b.minX, b.maxX)
	local qy = math.clamp(py, b.minY, b.maxY)
	local qz = math.clamp(pz, b.minZ, b.maxZ)
	local dx, dy, dz = px - qx, py - qy, pz - qz
	return dx * dx + dy * dy + dz * dz < r * r
end

function Geometry.pointInRect(px: number, pz: number, cx: number, cz: number, halfX: number, halfZ: number): boolean
	return math.abs(px - cx) <= halfX and math.abs(pz - cz) <= halfZ
end

return Geometry
