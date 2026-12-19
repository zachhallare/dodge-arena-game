--!strict
-- The timeline of a run: where every hazard is at any server time, its hit shape, and the
-- shape of the room itself. Pure Luau (no Roblox APIs). Clients draw hazards from it at the
-- current server time; the server judges hits from it rewound by each player's delay and
-- moves the floor and pillars by it. Both build it from the same seed and start time, and
-- Waves is deterministic, so they always agree.
--
-- Coordinates are arena-local, like Waves: the floor spans [0, L] on x and z, y = 0 is the floor.

local Config = require("./Config")
local Geometry = require("./Geometry")
local Layouts = require("./Layouts")
local Waves = require("./Waves")

export type Sphere = { x: number, y: number, z: number, r: number }

-- A rotating laser: a thick bar from (x1, z1) to (x2, z2) at height y.
export type Bar = { x1: number, z1: number, x2: number, z2: number, y: number, half: number, halfY: number }

export type Hit = {
	sphere: Sphere?,
	box: Geometry.Box?,
	bar: Bar?,
	x: number, -- hazard centre, used to push the player away from it
	y: number,
	z: number,
	knockX: number, -- push direction when there is no better one
	knockZ: number,
}

export type Timeline = {
	seed: number,
	start: number, -- server time when wave 1 began
	plans: { Waves.WavePlan }, -- generated on first use, then kept
	starts: { number }, -- starts[w] = server time wave w began; starts[#plans + 1] is known too
	cursor: number, -- last wave looked up (lookups are almost always the same or the next wave)
}

-- One floor tile's state. y is its offset from floor level (negative = sunk).
export type TileView = { y: number, visible: boolean, solid: boolean, flash: boolean, flashOn: boolean }

export type FloorView = {
	tiles: { TileView }, -- [cellIndex]
	pillars: { [number]: number }, -- pillar cell -> offset of its top from full height (0 = up)
	layout: Layouts.LayoutId, -- layout whose tile shapes (island reach) apply right now
	alarm: boolean, -- a room change is under way: alarm and red neon
	moving: number, -- 0..1 while the room is moving, -1 otherwise
}

local Hazards = {}

local N = Config.Chamber.GridSize
local L = Config.arenaSize()
local MID = L / 2
local SCALE = Config.Damage.HitboxScale

-- Shapes ---------------------------------------------------------------------

-- Where a Sweep laser's beam starts and ends along its length (the axis it doesn't travel
-- on), when its bar is at `p` on its travel axis. Pillars in the way cut the beam short.
function Hazards.laserSpan(e: Waves.Event, p: number): (number, number)
	local lo, hi = -2, L + 2
	if not e.layout then
		return lo, hi
	end
	local layout = Layouts.get(e.layout)
	local ph = Layouts.pillarHalf()
	local reach = ph + Config.Hazards.Laser.Thickness / 2
	local from = e.from or 1
	for _, i in layout.pillars do
		local cx = (i - 1) % N + 1
		local cz = (i - cx) // N + 1
		-- travel axis X: the bar spans z; a pillar blocks it if the bar is within its x range
		local along = Waves.cellCenter(if e.axis == "X" then cx else cz)
		local across = Waves.cellCenter(if e.axis == "X" then cz else cx)
		if math.abs(p - along) < reach then
			if from > 0 then
				hi = math.min(hi, across - ph)
			else
				lo = math.max(lo, across + ph)
			end
		end
	end
	return lo, math.max(lo, hi)
end

-- A Spin laser's beam from the pit edge outwards at `tau`: (x1, z1, x2, z2).
function Hazards.spinSegment(e: Waves.Event, tau: number): (number, number, number, number)
	local a = Waves.spinAngle(e, tau)
	local c, s = math.cos(a), math.sin(a)
	local r0, r1 = Waves.spinInner(), Waves.spinOuter(a)
	return MID + c * r0, MID + s * r0, MID + c * r1, MID + s * r1
end

-- Centre of a Ball, Laser or Block at `tau` seconds into its life.
function Hazards.centerAt(e: Waves.Event, tau: number): (number, number, number)
	if e.kind == "Ball" then
		local r = Config.Hazards.Ball.Diameter / 2
		local x, z = Waves.ballPosition(e, tau)
		local rise = Config.Arena.Donut.BallRiseSeconds
		if e.path == "Ring" and tau < rise then
			return x, r - 2 * r * (1 - tau / rise), z -- coming up out of the floor
		end
		return x, r, z
	elseif e.kind == "Laser" then
		local h = Config.Hazards.Laser.Height
		if e.path == "Spin" then
			local x1, z1, x2, z2 = Hazards.spinSegment(e, tau)
			return (x1 + x2) / 2, h, (z1 + z2) / 2
		end
		local p = Waves.laserPosition(e, tau)
		local lo, hi = Hazards.laserSpan(e, p)
		if e.axis == "X" then
			return p, h, (lo + hi) / 2
		end
		return (lo + hi) / 2, h, p
	end
	local _, bottom = Waves.blockState(e, tau)
	return Waves.cellCenter(e.cx or 1), bottom + Config.Hazards.Block.BlockHeight / 2, Waves.cellCenter(e.cz or 1)
end

local function knockOf(e: Waves.Event): (number, number)
	local d = e.dir or 1
	if e.axis == "X" then
		return d, 0
	elseif e.axis == "Z" then
		return 0, d
	end
	return 1, 0
end

-- Hit shape of an event `tau` seconds into its life, already shrunk by HitboxScale.
-- Nil when it can't hurt: not started, finished, a ball still rising, a block that isn't
-- falling, or a crumble.
function Hazards.hitAt(e: Waves.Event, tau: number): Hit?
	if tau < 0 or tau >= Waves.lifetime(e) or e.kind == "Crumble" then
		return nil
	end
	local x, y, z = Hazards.centerAt(e, tau)
	local kx, kz = knockOf(e)
	if e.kind == "Ball" then
		if e.path == "Ring" and tau < Config.Arena.Donut.BallRiseSeconds then
			return nil
		end
		local r = Config.Hazards.Ball.Diameter / 2 * SCALE
		return { sphere = { x = x, y = y, z = z, r = r }, x = x, y = y, z = z, knockX = kx, knockZ = kz }
	elseif e.kind == "Laser" then
		-- Only the thickness shrinks: the beam keeps its full length
		local half = Config.Hazards.Laser.Thickness / 2 * SCALE
		if e.path == "Spin" then
			local x1, z1, x2, z2 = Hazards.spinSegment(e, tau)
			-- push the player along the beam's motion: perpendicular to it
			local a = Waves.spinAngle(e, tau)
			local d = math.sign(e.omega :: number)
			local bar = { x1 = x1, z1 = z1, x2 = x2, z2 = z2, y = y, half = half, halfY = half }
			return { bar = bar, x = x, y = y, z = z, knockX = -math.sin(a) * d, knockZ = math.cos(a) * d }
		end
		local p = Waves.laserPosition(e, tau)
		local lo, hi = Hazards.laserSpan(e, p)
		local len = (hi - lo) / 2
		local box = if e.axis == "X"
			then Geometry.box(x, y, z, half, half, len)
			else Geometry.box(x, y, z, len, half, half)
		return { box = box, x = x, y = y, z = z, knockX = kx, knockZ = kz }
	end
	local bc = Config.Hazards.Block
	local phase = Waves.blockState(e, tau)
	local landedFor = tau - (e.warn or 0) - bc.FallSeconds
	if not (phase == "Fall" or (phase == "Linger" and landedFor < bc.HitAfterLandSeconds)) then
		return nil
	end
	local half = (Config.Chamber.TileSize - bc.Inset) / 2
	local box = Geometry.box(x, y, z, half * SCALE, bc.BlockHeight / 2 * SCALE, half * SCALE)
	return { box = box, x = x, y = y, z = z, knockX = kx, knockZ = kz }
end

function Hazards.overlaps(hit: Hit, body: Geometry.Box): boolean
	local s = hit.sphere
	if s then
		return Geometry.sphereOverlapsBox(s.x, s.y, s.z, s.r, body)
	end
	local bar = hit.bar
	if bar then
		return Geometry.barOverlapsBox(bar.x1, bar.z1, bar.x2, bar.z2, bar.y, bar.half, bar.halfY, body)
	end
	local b = hit.box
	return b ~= nil and Geometry.boxesOverlap(b, body)
end

-- First hazard of `plan` (which began at `waveStart`) that overlaps `body` at `time`.
function Hazards.hitInPlan(plan: Waves.WavePlan, waveStart: number, time: number, body: Geometry.Box): Hit?
	for _, e in plan.events do
		local tau = time - waveStart - e.t
		if tau < 0 then
			break -- events are sorted by start time
		end
		local hit = Hazards.hitAt(e, tau)
		if hit and Hazards.overlaps(hit, body) then
			return hit
		end
	end
	return nil
end

-- Timeline -------------------------------------------------------------------

function Hazards.timeline(seed: number, start: number): Timeline
	return { seed = seed, start = start, plans = {}, starts = { start }, cursor = 1 }
end

-- Plan for wave `w`, generating it (and any earlier ones) the first time.
function Hazards.plan(tl: Timeline, w: number): Waves.WavePlan
	for i = #tl.plans + 1, w do
		local p = Waves.generate(i, tl.seed)
		tl.plans[i] = p
		tl.starts[i + 1] = tl.starts[i] + p.duration
	end
	return tl.plans[w]
end

-- True if wave `w`'s plan already exists (clients generate the next one ahead of time).
function Hazards.hasPlan(tl: Timeline, w: number): boolean
	return tl.plans[w] ~= nil
end

-- The wave running at `time` (wave 1 before the run starts) and the time it began.
-- Waves run back to back, so timing stays continuous across wave boundaries.
function Hazards.waveAt(tl: Timeline, time: number): (number, number)
	local w = tl.cursor
	while w > 1 and time < tl.starts[w] do
		w -= 1
	end
	Hazards.plan(tl, w)
	while time >= tl.starts[w + 1] do
		w += 1
		Hazards.plan(tl, w)
	end
	tl.cursor = w
	return w, tl.starts[w]
end

-- First hazard overlapping `body` at `time`, or nil. Events never outlast their wave,
-- so only the wave running at `time` needs checking.
function Hazards.hitAtTime(tl: Timeline, time: number, body: Geometry.Box): Hit?
	local w, waveStart = Hazards.waveAt(tl, time)
	return Hazards.hitInPlan(tl.plans[w], waveStart, time, body)
end

-- The room -------------------------------------------------------------------

local ringCells: { { number } } = {}
for cz = 1, N do
	for cx = 1, N do
		local r = Waves.ringOf(cx, cz)
		ringCells[r] = ringCells[r] or {}
		table.insert(ringCells[r], Waves.cellIndex(cx, cz))
	end
end

-- Every cell that holds a pillar in some layout (the chamber builds one pillar part for each).
local pillarCells: { number } = {}
for _, layout in Layouts.all() do
	for _, i in layout.pillars do
		if not table.find(pillarCells, i) then
			table.insert(pillarCells, i)
		end
	end
end

function Hazards.pillarCells(): { number }
	return pillarCells
end

function Hazards.newFloorView(): FloorView
	local tiles = {}
	for i = 1, N * N do
		tiles[i] = { y = 0, visible = true, solid = true, flash = false, flashOn = false }
	end
	local pillars = {}
	for _, i in pillarCells do
		pillars[i] = -Config.Arena.Pillars.Height
	end
	return { tiles = tiles, pillars = pillars, layout = "Open", alarm = false, moving = -1 }
end

local function smooth(k: number): number
	k = math.clamp(k, 0, 1)
	return k * k * (3 - 2 * k)
end

local function flashPhase(rel: number): boolean
	return math.floor(rel / Config.Floor.FlashToggleSeconds) % 2 == 0
end

local function set(t: TileView, y: number, visible: boolean, solid: boolean, flash: boolean, flashOn: boolean)
	t.y, t.visible, t.solid, t.flash, t.flashOn = y, visible, solid, flash, flashOn
end

local function hide(t: TileView)
	set(t, -Config.Arena.DropDepth, false, false, false, false)
end

-- A tile hit by a crumbling ring or a sinking island, `rel` seconds after the warning began.
local function crumbleTile(t: TileView, rel: number, rises: boolean)
	local flash = Config.Floor.FlashSeconds
	local depth = Config.Arena.DropDepth
	if rel < flash then
		set(t, 0, true, true, true, flashPhase(rel))
		return
	end
	local down = rel - flash
	local isl = Config.Arena.Islands
	if not rises or down < isl.SunkSeconds then
		local k = math.min(1, down / Config.Floor.SinkSeconds)
		set(t, -k * depth, k < 1, false, false, false)
	elseif down < isl.SunkSeconds + isl.RiseSeconds then
		local k = smooth((down - isl.SunkSeconds) / isl.RiseSeconds)
		set(t, -(1 - k) * depth, true, true, false, false)
	end
	-- after rising, the tile keeps its normal solid state
end

-- Fill `out` with the room's state at `time`: every tile and pillar, the alarm and how far
-- a room change has moved. The server moves the real parts to match; clients play the
-- alarm, rumble and camera shake from it.
function Hazards.floorAt(tl: Timeline, time: number, out: FloorView)
	local w, waveStart = Hazards.waveAt(tl, time)
	local tau = time - waveStart
	local plan = tl.plans[w]
	local new = Layouts.get(plan.layout)
	local depth = Config.Arena.DropDepth
	local height = Config.Arena.Pillars.Height
	out.layout = plan.layout
	out.alarm = false
	out.moving = -1

	if plan.change and tau < Config.roomChangeSeconds() then
		local old = Waves.floorBefore(w)
		local oldLayout = Layouts.get(Layouts.forWave(w - 1))
		out.alarm = true
		if tau < Config.Arena.FlashSeconds then
			-- Warning: tiles that will vanish flash; nothing has moved yet
			local on = flashPhase(tau)
			for i, t in out.tiles do
				if old[i] then
					set(t, 0, true, true, not Layouts.isSolid(new, i), on)
				else
					hide(t)
				end
			end
			for _, i in pillarCells do
				out.pillars[i] = if oldLayout.isPillar[i] then 0 else -height
			end
			out.layout = oldLayout.id
			return
		end
		local k = smooth((tau - Config.Arena.FlashSeconds) / Config.Arena.MoveSeconds)
		out.moving = k
		for i, t in out.tiles do
			local was, now = old[i], Layouts.isSolid(new, i)
			if was and now then
				set(t, 0, true, true, false, false)
			elseif was then
				set(t, -k * depth, k < 1, false, false, false) -- drops away at once
			elseif now then
				set(t, -(1 - k) * depth, true, true, false, false)
			else
				hide(t)
			end
		end
		for _, i in pillarCells do
			local was, now = oldLayout.isPillar[i], new.isPillar[i]
			out.pillars[i] = if was and now
				then 0
				elseif was then -k * height
				elseif now then -(1 - k) * height
				else -height
		end
		return
	end

	for i, t in out.tiles do
		if Layouts.isSolid(new, i) then
			set(t, 0, true, true, false, false)
		else
			hide(t)
		end
	end
	for _, i in pillarCells do
		out.pillars[i] = if new.isPillar[i] then 0 else -height
	end
	for _, e in plan.events do
		local rel = tau - e.t
		if rel < 0 then
			break -- events are sorted by start time
		end
		if e.kind == "Crumble" then
			local cells = if e.island then new.islands[e.island] else ringCells[e.ring :: number]
			for _, i in cells do
				if Layouts.isSolid(new, i) then
					crumbleTile(out.tiles[i], rel, e.island ~= nil)
				end
			end
		end
	end
end

-- Lag compensation -----------------------------------------------------------

-- How far back the server judges hits for a player with this round-trip ping (seconds).
function Hazards.rewindSeconds(roundTrip: number): number
	local lag = Config.Lag
	return math.clamp(lag.BaseDelaySeconds + math.max(0, roundTrip) / 2, 0, lag.MaxRewindSeconds)
end

return Hazards
