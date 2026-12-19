--!strict
-- Wave generator, hazard kinematics and the safe-path rule, for every arena layout.
-- Pure Luau (no Roblox APIs): the server and clients run it live, Lune tests run it offline.
--
-- Coordinates are arena-local: the floor spans [0, L] on x and z, where L = GridSize * TileSize.
-- Cells are 1-based (cx, cz). Ring 1 is the outermost ring of tiles.

local Config = require("./Config")
local Layouts = require("./Layouts")

export type Kind = "Ball" | "Laser" | "Block" | "Crumble"
export type Axis = "X" | "Z"
-- Ball: "Lane" rolls straight across (default), "Ring" circles a ring of tiles.
-- Laser: "Sweep" is a bar sweeping across (default), "Spin" rotates around the centre.
export type Path = "Lane" | "Ring" | "Sweep" | "Spin"

export type Event = {
	t: number, -- seconds after the wave starts
	kind: Kind,
	path: Path?,
	axis: Axis?, -- Lane ball / Sweep laser: the axis it travels along
	dir: number?, -- +1 or -1 (Ring ball and Spin laser: direction round the centre)
	lane: number?, -- Lane ball: lane index across the travel axis
	speed: number?, -- Ball / Sweep laser, studs per second
	travel: number?, -- Ball: distance it rolls before it stops (a pillar) or leaves
	ring: number?, -- Ring ball: ring it circles. Crumble: ring that falls
	start: number?, -- Ring ball: perimeter offset where it rises. Spin laser: start angle
	omega: number?, -- Spin laser: radians per second (signed)
	sweep: number?, -- Spin laser: radians swept
	from: number?, -- Sweep laser: +1 shines from the low end of the beam, -1 from the high end
	layout: Layouts.LayoutId?, -- Sweep laser: layout whose pillars block it
	cx: number?, -- Block cell
	cz: number?,
	warn: number?, -- Block shadow warning time
	island: number?, -- Crumble in Islands: island that sinks (and later rises)
}

export type WavePlan = {
	wave: number,
	seed: number,
	duration: number,
	intensity: number,
	layout: Layouts.LayoutId,
	change: boolean, -- the wave starts with a room change (hazards paused meanwhile)
	events: { Event },
}

-- rows[step][cellIndex] = number of hazards threatening it; kinds = the layout's cell kinds.
export type ThreatGrid = { rows: { { number } }, kinds: { number } }

local Waves = {}

local N = Config.Chamber.GridSize
local TILE = Config.Chamber.TileSize
local L = N * TILE
local MID = L / 2

-- Deterministic RNG (Park-Miller). Works the same in Roblox and Lune.
export type Rng = { state: number }

local function rngNew(seed: number): Rng
	local s = math.floor(math.abs(seed)) % 2147483646 + 1
	return { state = s }
end

local function rngNext(rng: Rng): number
	rng.state = (rng.state * 48271) % 2147483647
	return (rng.state - 1) / 2147483646
end

local function rngRange(rng: Rng, lo: number, hi: number): number
	return lo + (hi - lo) * rngNext(rng)
end

local function rngInt(rng: Rng, lo: number, hi: number): number
	return math.min(hi, lo + math.floor(rngNext(rng) * (hi - lo + 1)))
end

Waves.rngNew = rngNew
Waves.rngNext = rngNext

local function lerp(range: Config.Range, i: number): number
	return range.Start + (range.End - range.Start) * i
end

-- Difficulty ---------------------------------------------------------------

function Waves.intensity(wave: number): number
	return math.clamp((wave - 1) / Config.Waves.RampWaves, 0, 1)
end

function Waves.eventInterval(wave: number): number
	local base = lerp(Config.Waves.EventInterval, Waves.intensity(wave))
	local extra = math.max(0, wave - 1 - Config.Waves.RampWaves)
	return math.max(Config.Waves.MinEventInterval, base * Config.Waves.OverdriveIntervalScale ^ extra)
end

-- Outer rings that crumble during `wave` (in the last wave of a layout's turn).
function Waves.crumbleRingsFor(wave: number): number
	if not Layouts.isLastWaveOfTurn(wave) then
		return 0
	end
	local byLoop = Config.Floor.RingsByLoop
	local n = byLoop[math.min(Layouts.loopOf(wave), #byLoop)]
	return math.min(n, Layouts.get(Layouts.forWave(wave)).crumbleRings)
end

-- Geometry helpers -----------------------------------------------------------

function Waves.ringOf(cx: number, cz: number): number
	return math.min(cx, cz, N - cx + 1, N - cz + 1)
end

function Waves.cellIndex(cx: number, cz: number): number
	return (cz - 1) * N + cx
end

function Waves.cellCenter(c: number): number
	return (c - 0.5) * TILE
end

-- Solid floor cells at the end of the wave before `wave`: the previous layout minus the
-- rings that crumbled in it. This is what a room change starts from.
function Waves.floorBefore(wave: number): { boolean }
	local solid = table.create(N * N, false)
	if wave <= 1 then
		for i = 1, N * N do
			solid[i] = Layouts.isSolid(Layouts.get("Open"), i)
		end
		return solid
	end
	local prev = Layouts.get(Layouts.forWave(wave - 1))
	local crumbled = Waves.crumbleRingsFor(wave - 1)
	for cz = 1, N do
		for cx = 1, N do
			local i = Waves.cellIndex(cx, cz)
			solid[i] = Layouts.isSolid(prev, i) and Waves.ringOf(cx, cz) > crumbled
		end
	end
	return solid
end

local function travelStart(dir: number, margin: number): number
	return if dir > 0 then -margin else L + margin
end

-- Kinematics ---------------------------------------------------------------------

function Waves.ringHalf(ring: number): number
	return MID - (ring - 0.5) * TILE
end

function Waves.ringPerimeter(ring: number): number
	return 8 * Waves.ringHalf(ring)
end

-- Point `u` studs along ring `ring`'s midline, from its low-x low-z corner heading +x.
local function ringPoint(ring: number, u: number): (number, number)
	local h = Waves.ringHalf(ring)
	u = u % (8 * h)
	if u < 2 * h then
		return MID - h + u, MID - h
	elseif u < 4 * h then
		return MID + h, MID - h + (u - 2 * h)
	elseif u < 6 * h then
		return MID + h - (u - 4 * h), MID + h
	end
	return MID - h, MID + h - (u - 6 * h)
end

-- Distance a ball has rolled `tau` seconds into its life (Ring balls rise first).
function Waves.ballDistance(e: Event, tau: number): number
	if e.path == "Ring" then
		return math.max(0, tau - Config.Arena.Donut.BallRiseSeconds) * (e.speed :: number)
	end
	return tau * (e.speed :: number)
end

-- Ball centre (x, z) at `tau` seconds after the event starts.
function Waves.ballPosition(e: Event, tau: number): (number, number)
	if e.path == "Ring" then
		return ringPoint(e.ring :: number, (e.start :: number) + (e.dir :: number) * Waves.ballDistance(e, tau))
	end
	local along = travelStart(e.dir :: number, Config.Hazards.Ball.EdgeMargin)
		+ (e.dir :: number) * Waves.ballDistance(e, tau)
	local across = Waves.cellCenter(e.lane :: number)
	if e.axis == "X" then
		return along, across
	end
	return across, along
end

-- Distance a Lane ball rolls in `layout`: across the arena, or up to the first pillar in its lane.
function Waves.laneTravel(layout: Layouts.Layout, axis: Axis, dir: number, lane: number): number
	local r = Config.Hazards.Ball.Diameter / 2
	local margin = Config.Hazards.Ball.EdgeMargin
	local ph = Layouts.pillarHalf()
	for k = 1, N do
		local c = if dir > 0 then k else N - k + 1
		local i = if axis == "X" then Waves.cellIndex(c, lane) else Waves.cellIndex(lane, c)
		if layout.isPillar[i] then
			if dir > 0 then
				return (Waves.cellCenter(c) - ph - r) + margin
			end
			return (L + margin) - (Waves.cellCenter(c) + ph + r)
		end
	end
	return L + 2 * margin
end

-- Laser coordinate on its travel axis at `tau` (Sweep lasers).
function Waves.laserPosition(e: Event, tau: number): number
	return travelStart(e.dir :: number, Config.Hazards.Laser.EdgeMargin) + (e.dir :: number) * (e.speed :: number) * tau
end

-- Spin laser angle (radians, around the arena centre) at `tau`.
function Waves.spinAngle(e: Event, tau: number): number
	return (e.start :: number) + (e.omega :: number) * tau
end

-- A spin laser runs from the pit edge out to just past the floor's edge at `angle`.
function Waves.spinInner(): number
	return Config.Arena.Donut.PitSide * TILE / 2
end

function Waves.spinOuter(angle: number): number
	return (MID + 1) / math.max(math.abs(math.cos(angle)), math.abs(math.sin(angle)))
end

export type BlockPhase = "Warn" | "Fall" | "Linger" | "Done"

-- Block phase and the height of its bottom face above the floor at `tau`.
function Waves.blockState(e: Event, tau: number): (BlockPhase, number)
	local b = Config.Hazards.Block
	local warn = e.warn :: number
	if tau < warn then
		return "Warn", b.DropHeight
	elseif tau < warn + b.FallSeconds then
		local k = (tau - warn) / b.FallSeconds
		return "Fall", b.DropHeight * (1 - k * k)
	elseif tau < warn + b.FallSeconds + b.LingerSeconds then
		return "Linger", 0
	end
	return "Done", 0
end

-- Seconds an island stays affected by a sink: warning flash, sunk, rising.
function Waves.sinkLifetime(): number
	local isl = Config.Arena.Islands
	return Config.Floor.FlashSeconds + isl.SunkSeconds + isl.RiseSeconds
end

function Waves.lifetime(e: Event): number
	if e.kind == "Ball" then
		local speed = e.speed :: number
		if e.path == "Ring" then
			return Config.Arena.Donut.BallRiseSeconds + (e.travel :: number) / speed
		end
		return (e.travel or (L + 2 * Config.Hazards.Ball.EdgeMargin)) / speed
	elseif e.kind == "Laser" then
		if e.path == "Spin" then
			return (e.sweep :: number) / math.abs(e.omega :: number)
		end
		return (L + 2 * Config.Hazards.Laser.EdgeMargin) / (e.speed :: number)
	elseif e.kind == "Block" then
		local b = Config.Hazards.Block
		return (e.warn :: number) + b.FallSeconds + b.LingerSeconds
	elseif e.island then
		return Waves.sinkLifetime()
	end
	return Config.Floor.FlashSeconds
end

-- Safe-path rule -------------------------------------------------------------

local function stepCount(duration: number): number
	return math.ceil(duration / Config.SafePath.StepSeconds)
end

function Waves.newGrid(duration: number, layout: Layouts.Layout?): ThreatGrid
	local rows = {}
	for s = 1, stepCount(duration) do
		rows[s] = table.create(N * N, 0)
	end
	return { rows = rows, kinds = (layout or Layouts.get("Open")).kinds }
end

local function markIndex(grid: ThreatGrid, s: number, i: number, sign: number)
	local row = grid.rows[s]
	if row then
		row[i] += sign
	end
end

local function mark(grid: ThreatGrid, s: number, cx: number, cz: number, sign: number)
	if cx >= 1 and cx <= N and cz >= 1 and cz <= N then
		markIndex(grid, s, Waves.cellIndex(cx, cz), sign)
	end
end

local function markRing(grid: ThreatGrid, s: number, ring: number, sign: number)
	for cz = 1, N do
		for cx = 1, N do
			if Waves.ringOf(cx, cz) == ring then
				mark(grid, s, cx, cz, sign)
			end
		end
	end
end

-- Mark every cell within `reach` of the ball's centre while it moves from tau a to tau b.
local function markBallSweep(grid: ThreatGrid, s: number, e: Event, a: number, b: number, sign: number)
	local reach = Config.Hazards.Ball.Diameter / 2 + Config.Damage.BodyHalfWidth
	local samples = math.max(1, math.ceil((e.speed :: number) * (b - a)))
	for k = 0, samples do
		local x, z = Waves.ballPosition(e, a + (b - a) * k / samples)
		local x0 = math.max(1, math.floor((x - reach) / TILE) + 1)
		local x1 = math.min(N, math.floor((x + reach) / TILE) + 1)
		local z0 = math.max(1, math.floor((z - reach) / TILE) + 1)
		local z1 = math.min(N, math.floor((z + reach) / TILE) + 1)
		for cz = z0, z1 do
			for cx = x0, x1 do
				local dx = math.max((cx - 1) * TILE - x, 0, x - cx * TILE)
				local dz = math.max((cz - 1) * TILE - z, 0, z - cz * TILE)
				if dx * dx + dz * dz < reach * reach then
					mark(grid, s, cx, cz, sign)
				end
			end
		end
	end
end

-- Add (sign = 1) or remove (sign = -1) the cells an event threatens.
-- Step s covers the time window [(s-1)*dt, s*dt].
function Waves.applyThreats(grid: ThreatGrid, e: Event, sign: number, layout: Layouts.Layout?)
	local dt = Config.SafePath.StepSeconds
	local life = Waves.lifetime(e)

	for s = 1, #grid.rows do
		local t0, t1 = (s - 1) * dt, s * dt
		if e.kind == "Crumble" and e.island then
			-- the whole island is unsafe from the warning until it has risen again
			if t1 > e.t and t0 < e.t + life then
				for _, i in (layout or Layouts.get("Islands")).islands[e.island] do
					markIndex(grid, s, i, sign)
				end
			end
		elseif e.kind == "Crumble" then
			-- unsafe from the moment the flash starts, for the rest of the wave
			if t1 > e.t then
				markRing(grid, s, e.ring :: number, sign)
			end
		elseif t1 > e.t and t0 < e.t + life then
			local a, b = math.max(t0, e.t) - e.t, math.min(t1, e.t + life) - e.t
			if e.kind == "Ball" then
				markBallSweep(grid, s, e, a, b, sign)
			elseif e.kind == "Block" then
				-- dangerous from the start of the fall until it is removed
				if b > (e.warn :: number) then
					mark(grid, s, e.cx :: number, e.cz :: number, sign)
				end
			end
			-- Lasers are always below jump height, so they never remove a safe cell.
		end
	end
end

-- Threats that come from the room itself: cells rising at a room change can't be used
-- until they have finished moving.
local function markRoomChange(grid: ThreatGrid, plan: WavePlan)
	if not plan.change then
		return
	end
	local old = Waves.floorBefore(plan.wave)
	local new = Layouts.get(plan.layout)
	local ready = Config.roomChangeSeconds()
	local dt = Config.SafePath.StepSeconds
	for i = 1, N * N do
		if Layouts.isSolid(new, i) and not old[i] then
			for s = 1, #grid.rows do
				if (s - 1) * dt < ready then
					markIndex(grid, s, i, 1)
				end
			end
		end
	end
end

function Waves.buildGrid(plan: WavePlan): ThreatGrid
	local layout = Layouts.get(plan.layout)
	local grid = Waves.newGrid(plan.duration, layout)
	markRoomChange(grid, plan)
	for _, e in plan.events do
		Waves.applyThreats(grid, e, 1, layout)
	end
	return grid
end

-- Cells the player can cross per step at walk speed (at least 1).
function Waves.moveCellsPerStep(): number
	return math.max(1, math.floor(Config.Player.WalkSpeed * Config.SafePath.StepSeconds / TILE))
end

-- True if, starting anywhere safe, the player can always stand on a safe solid cell while
-- moving at most moveCellsPerStep() cells per step through safe cells. Island gaps (TRANSIT
-- cells) can be crossed with a jump: you can pass through one but never stay in it or go
-- from one gap straight into another. Returns false and the first failing step otherwise.
-- Optional cache: cache[s] is the reachable set after step s, so a new event that
-- starts at step k only needs steps k.. re-checked.
export type ReachCache = { { boolean } }

local TOTAL = N * N
local MIN_REACH = Config.SafePath.MinReachableCells
local SOLID = Layouts.SOLID

local function firstStepOf(e: Event): number
	return math.max(1, math.floor(e.t / Config.SafePath.StepSeconds) + 1)
end

function Waves.hasSafePath(grid: ThreatGrid, cache: ReachCache?, fromStep: number?): (boolean, number?)
	local rows, kinds = grid.rows, grid.kinds
	local first = rows[1]
	if not first then
		return true, nil
	end
	local store: ReachCache = cache or {}
	local start = fromStep or 1

	if start <= 1 or not store[start - 1] then
		start = 1
		local reach = store[1] or table.create(TOTAL, false)
		local count = 0
		for i = 1, TOTAL do
			local ok = first[i] == 0 and kinds[i] == SOLID
			reach[i] = ok
			if ok then
				count += 1
			end
		end
		store[1] = reach
		if count < MIN_REACH then
			return false, 1
		end
		start = 2
	end

	local moves = Waves.moveCellsPerStep()
	local scratchA: { boolean } = table.create(TOTAL, false)
	local scratchB: { boolean } = table.create(TOTAL, false)
	for s = start, #rows do
		local row = rows[s]
		local src = store[s - 1]
		local out = store[s] or table.create(TOTAL, false)
		store[s] = out
		local count = 0
		for m = 1, moves do
			local dst = if m == moves then out elseif m % 2 == 1 then scratchA else scratchB
			count = 0
			local i = 0
			for cz = 1, N do
				for cx = 1, N do
					i += 1
					local kind = kinds[i]
					local ok = false
					if row[i] == 0 and kind ~= Layouts.VOID then
						if kind == SOLID then
							-- stay, or arrive from a solid neighbour or across a gap
							ok = src[i]
								or (cx > 1 and src[i - 1])
								or (cx < N and src[i + 1])
								or (cz > 1 and src[i - N])
								or (cz < N and src[i + N])
						else
							-- mid-jump over a gap: only straight from a solid neighbour
							ok = (cx > 1 and src[i - 1] and kinds[i - 1] == SOLID)
								or (cx < N and src[i + 1] and kinds[i + 1] == SOLID)
								or (cz > 1 and src[i - N] and kinds[i - N] == SOLID)
								or (cz < N and src[i + N] and kinds[i + N] == SOLID)
						end
					end
					dst[i] = ok
					if ok and kind == SOLID then
						count += 1
					end
				end
			end
			src = dst
		end
		if count < MIN_REACH then
			return false, s
		end
	end
	return true, nil
end

function Waves.validate(plan: WavePlan): (boolean, number?)
	return Waves.hasSafePath(Waves.buildGrid(plan))
end

-- Generator --------------------------------------------------------------------

-- Hazard kinds available on `wave`, in a fixed order.
function Waves.unlockedKinds(wave: number): { Kind }
	local u = Config.Waves.Unlock
	local kinds: { Kind } = {}
	if wave >= u.Ball then
		local kBall: Kind = "Ball"
		table.insert(kinds, kBall)
	end
	if wave >= u.Block then
		local kBlock: Kind = "Block"
		table.insert(kinds, kBlock)
	end
	if wave >= u.Laser then
		local kLaser: Kind = "Laser"
		table.insert(kinds, kLaser)
	end
	return kinds
end

local function weightOf(kind: Kind): number
	local w = Config.Waves.Weights
	if kind == "Ball" then
		return w.Ball
	elseif kind == "Block" then
		return w.Block
	end
	return w.Laser
end

local function pickKind(rng: Rng, wave: number): Kind
	local kinds = Waves.unlockedKinds(wave)
	local total = 0
	for _, k in kinds do
		total += weightOf(k)
	end
	local roll = rngNext(rng) * total
	for _, k in kinds do
		roll -= weightOf(k)
		if roll <= 0 then
			return k
		end
	end
	return kinds[#kinds]
end

-- Duration range for a wave: shorter opening waves, then the normal range.
function Waves.durationRange(wave: number): (number, number)
	local cfg = Config.Waves
	if wave <= cfg.EarlyWaves then
		return cfg.EarlyMinDuration, cfg.EarlyMaxDuration
	end
	return cfg.MinDuration, cfg.MaxDuration
end

-- Cells a falling block may target at time t: solid, not on a crumbled ring, and not on an
-- island that is sinking at any point of the block's life.
local function blockCells(layout: Layouts.Layout, plan: WavePlan, crumbled: number, t: number, life: number): { number }
	local sinking: { [number]: boolean } = {}
	for _, e in plan.events do
		if e.kind == "Crumble" and e.island and e.t < t + life and t < e.t + Waves.lifetime(e) then
			sinking[e.island] = true
		end
	end
	local cells = {}
	for cz = 1, N do
		for cx = 1, N do
			local i = Waves.cellIndex(cx, cz)
			if Layouts.isSolid(layout, i) and Waves.ringOf(cx, cz) > crumbled and not sinking[layout.islandOf[i]] then
				table.insert(cells, i)
			end
		end
	end
	return cells
end

local function makeEvent(
	rng: Rng,
	t: number,
	plan: WavePlan,
	layout: Layouts.Layout,
	crumbled: number,
	forced: Kind?
): Event?
	local i = plan.intensity
	local kind = forced or pickKind(rng, plan.wave)
	local axis: Axis = if rngNext(rng) < 0.5 then "X" else "Z"
	local dir = if rngNext(rng) < 0.5 then 1 else -1
	if kind == "Ball" then
		local speed = lerp(Config.Hazards.Ball.Speed, i) * rngRange(rng, 0.9, 1.1)
		if #layout.ballRings > 0 then
			local ring = layout.ballRings[rngInt(rng, 1, #layout.ballRings)]
			local perimeter = Waves.ringPerimeter(ring)
			return {
				t = t,
				kind = "Ball",
				path = "Ring",
				ring = ring,
				dir = dir,
				start = rngRange(rng, 0, perimeter),
				speed = speed,
				travel = perimeter * Config.Arena.Donut.BallLapFraction,
			}
		end
		local lane = layout.ballLanes[rngInt(rng, 1, #layout.ballLanes)]
		return {
			t = t,
			kind = "Ball",
			path = "Lane",
			axis = axis,
			dir = dir,
			lane = lane,
			speed = speed,
			travel = Waves.laneTravel(layout, axis, dir, lane),
		}
	elseif kind == "Laser" then
		if layout.spinLasers then
			local d = Config.Arena.Donut
			local tip = lerp(d.LaserTipSpeed, i) * rngRange(rng, 0.9, 1.1)
			return {
				t = t,
				kind = "Laser",
				path = "Spin",
				dir = dir,
				start = rngRange(rng, 0, 2 * math.pi),
				omega = dir * tip / MID,
				sweep = 2 * math.pi * d.LaserTurns,
			}
		end
		return {
			t = t,
			kind = "Laser",
			path = "Sweep",
			axis = axis,
			dir = dir,
			speed = lerp(Config.Hazards.Laser.Speed, i) * rngRange(rng, 0.9, 1.1),
			from = if rngNext(rng) < 0.5 then 1 else -1,
			layout = if #layout.pillars > 0 then layout.id else nil,
		}
	end
	local warn = lerp(Config.Hazards.Block.Warn, i)
	local b = Config.Hazards.Block
	local cells = blockCells(layout, plan, crumbled, t, warn + b.FallSeconds + b.LingerSeconds)
	if #cells == 0 then
		return nil
	end
	local cell = cells[rngInt(rng, 1, #cells)]
	local cx = (cell - 1) % N + 1
	return { t = t, kind = "Block", cx = cx, cz = (cell - cx) // N + 1, warn = warn }
end

-- Build the plan for one wave. The same (wave, seed) always gives the same plan,
-- and the returned plan always passes Waves.validate.
function Waves.generate(wave: number, seed: number): WavePlan
	local rng = rngNew(seed * 7919 + wave * 104729)
	local cfg = Config.Waves
	local layoutId = Layouts.forWave(wave)
	local layout = Layouts.get(layoutId)
	local plan: WavePlan = {
		wave = wave,
		seed = seed,
		duration = rngRange(rng, Waves.durationRange(wave)),
		intensity = Waves.intensity(wave),
		layout = layoutId,
		change = Layouts.changesAt(wave),
		events = {},
	}

	local grid = Waves.buildGrid(plan)
	-- Hazards start after the quiet grace time, or after the room has finished changing
	local begin = if plan.change then Config.roomChangeSeconds() else cfg.GraceSeconds

	-- Incremental safe-path checks: reach[s] stays valid up to `validUpTo`.
	local reach: ReachCache = {}
	local validUpTo = 0
	local function tryAdd(e: Event): boolean
		Waves.applyThreats(grid, e, 1, layout)
		local from = math.min(firstStepOf(e), validUpTo + 1)
		local ok = Waves.hasSafePath(grid, reach, from)
		if ok then
			validUpTo = #grid.rows
			table.insert(plan.events, e)
			return true
		end
		validUpTo = math.max(0, from - 1)
		Waves.applyThreats(grid, e, -1, layout)
		return false
	end

	-- Room hazards first (crumbling rings, sinking islands), so others fit around them.
	local crumbled = 0
	for ring = 1, Waves.crumbleRingsFor(wave) do
		if tryAdd({ t = begin, kind = "Crumble", ring = ring }) then
			crumbled = ring
		end
	end
	if layout.sinks then
		local isl = Config.Arena.Islands
		local last = 0
		local t = begin + isl.SinkInterval / 3
		while t + Waves.sinkLifetime() <= plan.duration do
			local choices = {}
			for id = 1, #layout.islands do
				if id ~= layout.centerIsland and id ~= last then
					table.insert(choices, id)
				end
			end
			local id = choices[rngInt(rng, 1, #choices)]
			if tryAdd({ t = t, kind = "Crumble", island = id }) then
				last = id
			end
			t += isl.SinkInterval
		end
	end

	-- Opening rotation: every unlocked kind is placed once (in a random order) before
	-- free weighted picks begin, so each hazard type shows up early in every wave.
	local pending = Waves.unlockedKinds(wave)
	for k = #pending, 2, -1 do
		local j = rngInt(rng, 1, k)
		pending[k], pending[j] = pending[j], pending[k]
	end

	local interval = Waves.eventInterval(wave)
	local burst = math.floor(lerp(cfg.BurstCount, plan.intensity) + 0.5)
	local t = begin
	while true do
		t += interval * rngRange(rng, 0.75, 1.25)
		if t >= plan.duration then
			break
		end
		local count = rngInt(rng, 1, burst)
		for _ = 1, count do
			for attempt = 1, cfg.MaxAttemptsPerEvent do
				-- Force the next pending kind for the first half of the attempts
				local forced: Kind? = if attempt <= cfg.MaxAttemptsPerEvent / 2 then pending[1] else nil
				local e = makeEvent(rng, t, plan, layout, crumbled, forced)
				if e and t + Waves.lifetime(e) <= plan.duration and tryAdd(e) then
					local idx = table.find(pending, e.kind)
					if idx then
						table.remove(pending, idx)
					end
					break
				end
			end
		end
	end

	table.sort(plan.events, function(a: Event, b: Event)
		return a.t < b.t
	end)
	return plan
end

return Waves
