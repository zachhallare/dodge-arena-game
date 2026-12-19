--!strict
-- The chamber's floor layouts, as data. Pure Luau (no Roblox APIs), so Lune tests can check
-- every layout. Waves uses them to place hazards and run the safe-path rule; the server and
-- clients use them to shape the room.
--
-- Cells use the same 1-based (cx, cz) grid and Waves.cellIndex numbering as the rest of the game.
-- Each cell is one of:
--   SOLID    floor you can stand on
--   TRANSIT  a short gap between islands: you can jump over it but never stand in it
--   VOID     no floor (a pit, the space around islands, or a pillar)

local Config = require("./Config")

export type LayoutId = "Open" | "Pillars" | "Donut" | "Islands"

export type Layout = {
	id: LayoutId,
	name: string, -- shown to the player at a room change
	kinds: { number }, -- [cellIndex] SOLID, TRANSIT or VOID
	pillars: { number }, -- cell indices holding a pillar
	isPillar: { [number]: boolean },
	islands: { { number } }, -- island id -> its cell indices (Islands only)
	islandOf: { number }, -- [cellIndex] island id, 0 when not on an island
	centerIsland: number, -- island id that never sinks (0 when there are no islands)
	ballLanes: { number }, -- lanes straight-rolling balls may use (empty: balls go round rings)
	ballRings: { number }, -- rings balls circle instead (Donut)
	spinLasers: boolean, -- lasers rotate around the centre instead of sweeping across
	crumbleRings: number, -- most outer rings that may crumble in this layout
	sinks: boolean, -- the crumble hazard sinks whole islands instead of rings
}

local Layouts = {}

Layouts.VOID = 0
Layouts.SOLID = 1
Layouts.TRANSIT = 2

local N = Config.Chamber.GridSize
local TILE = Config.Chamber.TileSize

local function index(cx: number, cz: number): number
	return (cz - 1) * N + cx
end

local function ringOf(cx: number, cz: number): number
	return math.min(cx, cz, N - cx + 1, N - cz + 1)
end

local function allLanes(): { number }
	local lanes = {}
	for i = 1, N do
		table.insert(lanes, i)
	end
	return lanes
end

local function blank(id: LayoutId, name: string): Layout
	return {
		id = id,
		name = name,
		kinds = table.create(N * N, Layouts.SOLID),
		pillars = {},
		isPillar = {},
		islands = {},
		islandOf = table.create(N * N, 0),
		centerIsland = 0,
		ballLanes = allLanes(),
		ballRings = {},
		spinLasers = false,
		crumbleRings = Config.maxCrumbleRings(),
		sinks = false,
	}
end

local function buildOpen(): Layout
	return blank("Open", "Open Square")
end

local function buildPillars(): Layout
	local l = blank("Pillars", "Pillar Room")
	local innermostPillarRing = math.huge
	for _, c in Config.Arena.Pillars.Cells do
		local i = index(c[1], c[2])
		l.kinds[i] = Layouts.VOID
		l.isPillar[i] = true
		table.insert(l.pillars, i)
		innermostPillarRing = math.min(innermostPillarRing, ringOf(c[1], c[2]))
	end
	-- Crumbling must never reach a pillar's ring, so the floor around pillars stays whole
	l.crumbleRings = math.min(Config.maxCrumbleRings(), innermostPillarRing - 1)
	return l
end

local function buildDonut(): Layout
	local l = blank("Donut", "Donut Ring")
	local walkRings = (N - Config.Arena.Donut.PitSide) / 2
	for cz = 1, N do
		for cx = 1, N do
			if ringOf(cx, cz) > walkRings then
				l.kinds[index(cx, cz)] = Layouts.VOID
			end
		end
	end
	l.ballLanes = {}
	for r = 1, walkRings do
		table.insert(l.ballRings, r)
	end
	l.spinLasers = true
	l.crumbleRings = 0
	return l
end

local function buildIslands(): Layout
	local l = blank("Islands", "Islands")
	local depth = Config.Arena.Islands.EdgeDepth
	local gapA, gapB = depth + 1, N - depth -- the gap rows/columns around the centre island
	local function inCentre(c: number): boolean
		return c > gapA and c < gapB
	end
	-- 1 = centre, 2 = north (low z), 3 = south, 4 = west (low x), 5 = east
	local function islandAt(cx: number, cz: number): number
		if inCentre(cx) and inCentre(cz) then
			return 1
		elseif inCentre(cx) and cz < gapA then
			return 2
		elseif inCentre(cx) and cz > gapB then
			return 3
		elseif inCentre(cz) and cx < gapA then
			return 4
		elseif inCentre(cz) and cx > gapB then
			return 5
		end
		return 0
	end
	for id = 1, 5 do
		l.islands[id] = {}
	end
	for cz = 1, N do
		for cx = 1, N do
			local i = index(cx, cz)
			local id = islandAt(cx, cz)
			if id > 0 then
				l.islandOf[i] = id
				table.insert(l.islands[id], i)
			elseif (inCentre(cx) and (cz == gapA or cz == gapB)) or (inCentre(cz) and (cx == gapA or cx == gapB)) then
				l.kinds[i] = Layouts.TRANSIT
			else
				l.kinds[i] = Layouts.VOID
			end
		end
	end
	l.centerIsland = 1
	l.ballLanes = {}
	for c = gapA + 1, gapB - 1 do
		table.insert(l.ballLanes, c) -- lanes through the centre cross, over the short gaps
	end
	l.crumbleRings = 0
	l.sinks = true
	return l
end

local byId: { [LayoutId]: Layout } = {
	Open = buildOpen(),
	Pillars = buildPillars(),
	Donut = buildDonut(),
	Islands = buildIslands(),
}

function Layouts.get(id: LayoutId): Layout
	return byId[id]
end

function Layouts.all(): { Layout }
	return { byId.Open, byId.Pillars, byId.Donut, byId.Islands }
end

-- The layout's turn that `wave` falls in (1 for the first WavesPerLayout waves, and so on).
local function turnOf(wave: number): number
	return math.floor((wave - 1) / Config.Arena.WavesPerLayout) + 1
end

function Layouts.forWave(wave: number): LayoutId
	local order = Config.Arena.Order
	return order[(turnOf(wave) - 1) % #order + 1] :: LayoutId
end

-- True if `wave` starts with a room change (the layout differs from the wave before).
function Layouts.changesAt(wave: number): boolean
	return wave > 1 and Layouts.forWave(wave) ~= Layouts.forWave(wave - 1)
end

-- True for the last wave of a layout's turn (when its outer rings crumble).
function Layouts.isLastWaveOfTurn(wave: number): boolean
	return wave % Config.Arena.WavesPerLayout == 0
end

-- How many times the order has come round by `wave` (1 on the first trip).
function Layouts.loopOf(wave: number): number
	return math.floor((turnOf(wave) - 1) / #Config.Arena.Order) + 1
end

function Layouts.isSolid(l: Layout, i: number): boolean
	return l.kinds[i] == Layouts.SOLID
end

-- Half the side of a pillar (studs).
function Layouts.pillarHalf(): number
	return (TILE - Config.Arena.Pillars.Inset) / 2
end

-- How far an island tile reaches into a neighbouring gap (studs), so gaps are Config.Arena.Islands.Gap wide.
function Layouts.gapReach(): number
	return (TILE + Config.Chamber.TileGap - Config.Arena.Islands.Gap) / 2
end

-- Extra studs a tile extends past its cell on each side: (minX, maxX, minZ, maxZ).
-- Island tiles next to a gap reach into it; everything else is 0.
function Layouts.extents(l: Layout, i: number): (number, number, number, number)
	if l.kinds[i] ~= Layouts.SOLID then
		return 0, 0, 0, 0
	end
	local cx = (i - 1) % N + 1
	local cz = (i - cx) // N + 1
	local reach = Layouts.gapReach()
	local function transit(x: number, z: number): boolean
		return x >= 1 and x <= N and z >= 1 and z <= N and l.kinds[index(x, z)] == Layouts.TRANSIT
	end
	return if transit(cx - 1, cz) then reach else 0,
		if transit(cx + 1, cz) then reach else 0,
		if transit(cx, cz - 1) then reach else 0,
		if transit(cx, cz + 1) then reach else 0
end

return Layouts
