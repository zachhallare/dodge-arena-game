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

-- Distance from point (px, pz) to segment (x1, z1)-(x2, z2) on the XZ plane.
local function pointSegmentDistance(px: number, pz: number, x1: number, z1: number, x2: number, z2: number): number
	local dx, dz = x2 - x1, z2 - z1
	local len2 = dx * dx + dz * dz
	local k = if len2 > 0 then math.clamp(((px - x1) * dx + (pz - z1) * dz) / len2, 0, 1) else 0
	local qx, qz = x1 + dx * k - px, z1 + dz * k - pz
	return math.sqrt(qx * qx + qz * qz)
end

-- Distance from point (px, pz) to the box's XZ rectangle (0 inside).
local function pointRectDistance(px: number, pz: number, b: Box): number
	local dx = math.max(b.minX - px, 0, px - b.maxX)
	local dz = math.max(b.minZ - pz, 0, pz - b.maxZ)
	return math.sqrt(dx * dx + dz * dz)
end

-- True if the segment crosses the box's XZ rectangle (Liang-Barsky clipping).
local function segmentCrossesRect(x1: number, z1: number, x2: number, z2: number, b: Box): boolean
	local t0, t1 = 0, 1
	local dx, dz = x2 - x1, z2 - z1
	local p = { -dx, dx, -dz, dz }
	local q = { x1 - b.minX, b.maxX - x1, z1 - b.minZ, b.maxZ - z1 }
	for i = 1, 4 do
		if p[i] == 0 then
			if q[i] < 0 then
				return false
			end
		else
			local r = q[i] / p[i]
			if p[i] < 0 then
				t0 = math.max(t0, r)
			else
				t1 = math.min(t1, r)
			end
			if t0 > t1 then
				return false
			end
		end
	end
	return true
end

-- A thick horizontal bar (a rotating laser): segment (x1, z1)-(x2, z2) at height y, with
-- half-thickness `half` across and `halfY` up and down. True if it overlaps box `b`.
function Geometry.barOverlapsBox(
	x1: number,
	z1: number,
	x2: number,
	z2: number,
	y: number,
	half: number,
	halfY: number,
	b: Box
): boolean
	if y + halfY <= b.minY or y - halfY >= b.maxY then
		return false
	end
	if segmentCrossesRect(x1, z1, x2, z2, b) then
		return true
	end
	local d = math.min(
		pointRectDistance(x1, z1, b),
		pointRectDistance(x2, z2, b),
		pointSegmentDistance(b.minX, b.minZ, x1, z1, x2, z2),
		pointSegmentDistance(b.maxX, b.minZ, x1, z1, x2, z2),
		pointSegmentDistance(b.minX, b.maxZ, x1, z1, x2, z2),
		pointSegmentDistance(b.maxX, b.maxZ, x1, z1, x2, z2)
	)
	return d < half
end

return Geometry
