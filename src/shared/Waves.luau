--!strict
-- Wave generator, hazard kinematics and the safe-path rule.
-- Pure Luau (no Roblox APIs): the server runs it live, Lune tests run it offline.
--
-- Coordinates are arena-local: the floor spans [0, L] on x and z, where L = GridSize * TileSize.
-- Cells are 1-based (cx, cz). Ring 1 is the outermost ring of tiles.

local Config = require("./Config")

export type Kind = "Ball" | "Laser" | "Block" | "Crumble"
export type Axis = "X" | "Z"

export type Event = {
	t: number, -- seconds after the wave starts
	kind: Kind,
	axis: Axis?, -- Ball/Laser: the axis it travels along
	dir: number?, -- Ball/Laser: +1 or -1
	lane: number?, -- Ball: lane index across the travel axis
	speed: number?, -- Ball/Laser
	cx: number?, -- Block cell
	cz: number?,
	warn: number?, -- Block shadow warning time
	ring: number?, -- Crumble ring
}

export type WavePlan = {
	wave: number,
	seed: number,
	duration: number,
	intensity: number,
	startCrumbled: number, -- rings already crumbled when this wave starts
	events: { Event },
}

export type ThreatGrid = { { number } } -- [step][cellIndex] = number of hazards threatening it

local Waves = {}

local N = Config.Chamber.GridSize
local TILE = Config.Chamber.TileSize
local L = N * TILE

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

-- Number of rings that have finished crumbling before `wave` starts.
function Waves.crumbledBefore(wave: number): number
	local count = 0
	for ring, startWave in Config.Floor.CrumbleSchedule do
		if ring <= Config.maxCrumbleRings() and startWave < wave then
			count = ring
		end
	end
	return count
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

local function travelStart(dir: number, margin: number): number
	return if dir > 0 then -margin else L + margin
end

function Waves.lifetime(e: Event): number
	if e.kind == "Ball" then
		return (L + 2 * Config.Hazards.Ball.EdgeMargin) / (e.speed :: number)
	elseif e.kind == "Laser" then
		return (L + 2 * Config.Hazards.Laser.EdgeMargin) / (e.speed :: number)
	elseif e.kind == "Block" then
		local b = Config.Hazards.Block
		return (e.warn :: number) + b.FallSeconds + b.LingerSeconds
	else
		return Config.Floor.FlashSeconds
	end
end

-- Ball centre (x, z) at `tau` seconds after the event starts.
function Waves.ballPosition(e: Event, tau: number): (number, number)
	local along = travelStart(e.dir :: number, Config.Hazards.Ball.EdgeMargin)
		+ (e.dir :: number) * (e.speed :: number) * tau
	local across = Waves.cellCenter(e.lane :: number)
	if e.axis == "X" then
		return along, across
	end
	return across, along
end

-- Laser coordinate on its travel axis at `tau`.
function Waves.laserPosition(e: Event, tau: number): number
	return travelStart(e.dir :: number, Config.Hazards.Laser.EdgeMargin) + (e.dir :: number) * (e.speed :: number) * tau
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

-- Safe-path rule -------------------------------------------------------------

local function stepCount(duration: number): number
	return math.ceil(duration / Config.SafePath.StepSeconds)
end

function Waves.newGrid(duration: number): ThreatGrid
	local grid: ThreatGrid = {}
	for s = 1, stepCount(duration) do
		grid[s] = table.create(N * N, 0)
	end
	return grid
end

local function mark(grid: ThreatGrid, s: number, cx: number, cz: number, sign: number)
	local row = grid[s]
	if row and cx >= 1 and cx <= N and cz >= 1 and cz <= N then
		local i = Waves.cellIndex(cx, cz)
		row[i] += sign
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

-- Add (sign = 1) or remove (sign = -1) the cells an event threatens.
-- Step s covers the time window [(s-1)*dt, s*dt].
function Waves.applyThreats(grid: ThreatGrid, e: Event, sign: number)
	local dt = Config.SafePath.StepSeconds
	local steps = #grid
	local life = Waves.lifetime(e)

	for s = 1, steps do
		local t0, t1 = (s - 1) * dt, s * dt
		if e.kind == "Crumble" then
			-- unsafe from the moment the flash starts, for the rest of the wave
			if t1 > e.t then
				markRing(grid, s, e.ring :: number, sign)
			end
		elseif t1 > e.t and t0 < e.t + life then
			local a, b = math.max(t0, e.t) - e.t, math.min(t1, e.t + life) - e.t
			if e.kind == "Ball" then
				local reach = Config.Hazards.Ball.Diameter / 2 + Config.Damage.BodyHalfWidth
				local x0, z0 = Waves.ballPosition(e, a)
				local x1, z1 = Waves.ballPosition(e, b)
				local p0, p1
				if e.axis == "X" then
					p0, p1 = math.min(x0, x1) - reach, math.max(x0, x1) + reach
				else
					p0, p1 = math.min(z0, z1) - reach, math.max(z0, z1) + reach
				end
				for c = 1, N do
					local lo, hi = (c - 1) * TILE, c * TILE
					if hi > p0 and lo < p1 then
						if e.axis == "X" then
							mark(grid, s, c, e.lane :: number, sign)
						else
							mark(grid, s, e.lane :: number, c, sign)
						end
					end
				end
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

function Waves.buildGrid(plan: WavePlan): ThreatGrid
	local grid = Waves.newGrid(plan.duration)
	for s = 1, #grid do
		for ring = 1, plan.startCrumbled do
			markRing(grid, s, ring, 1)
		end
	end
	for _, e in plan.events do
		Waves.applyThreats(grid, e, 1)
	end
	return grid
end

-- Cells the player can cross per step at walk speed (at least 1).
function Waves.moveCellsPerStep(): number
	return math.max(1, math.floor(Config.Player.WalkSpeed * Config.SafePath.StepSeconds / TILE))
end

-- True if, starting anywhere safe, the player can always stand on a safe cell
-- while moving at most moveCellsPerStep() cells per step through safe cells.
-- Returns false and the first failing step otherwise.
-- Optional cache: cache[s] is the reachable set after step s, so a new event that
-- starts at step k only needs steps k.. re-checked.
export type ReachCache = { { boolean } }

local TOTAL = N * N
local MIN_REACH = Config.SafePath.MinReachableCells

local function firstStepOf(e: Event): number
	return math.max(1, math.floor(e.t / Config.SafePath.StepSeconds) + 1)
end

function Waves.hasSafePath(grid: ThreatGrid, cache: ReachCache?, fromStep: number?): (boolean, number?)
	local first = grid[1]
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
			local ok = first[i] == 0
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
	for s = start, #grid do
		local row = grid[s]
		local prev = store[s - 1]
		local out = store[s] or table.create(TOTAL, false)
		store[s] = out
		local src = prev
		local count = 0
		for m = 1, moves do
			local dst = if m == moves then out elseif m % 2 == 1 then scratchA else scratchB
			count = 0
			local i = 0
			for cz = 1, N do
				for cx = 1, N do
					i += 1
					local ok = false
					if row[i] == 0 then
						ok = src[i]
							or (cx > 1 and src[i - 1])
							or (cx < N and src[i + 1])
							or (cz > 1 and src[i - N])
							or (cz < N and src[i + N])
					end
					dst[i] = ok
					if ok then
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

local function makeEvent(rng: Rng, t: number, wave: number, crumbledNow: number, forced: Kind?): Event
	local i = Waves.intensity(wave)
	local kind = forced or pickKind(rng, wave)
	local axis: Axis = if rngNext(rng) < 0.5 then "X" else "Z"
	local dir = if rngNext(rng) < 0.5 then 1 else -1
	if kind == "Ball" then
		return {
			t = t,
			kind = "Ball",
			axis = axis,
			dir = dir,
			lane = rngInt(rng, 1, N),
			speed = lerp(Config.Hazards.Ball.Speed, i) * rngRange(rng, 0.9, 1.1),
		}
	elseif kind == "Laser" then
		return {
			t = t,
			kind = "Laser",
			axis = axis,
			dir = dir,
			speed = lerp(Config.Hazards.Laser.Speed, i) * rngRange(rng, 0.9, 1.1),
		}
	end
	-- Block on a tile that is not crumbled (or crumbling) right now
	local lo, hi = 1 + crumbledNow, N - crumbledNow
	return {
		t = t,
		kind = "Block",
		cx = rngInt(rng, lo, hi),
		cz = rngInt(rng, lo, hi),
		warn = lerp(Config.Hazards.Block.Warn, i),
	}
end

-- Build the plan for one wave. The same (wave, seed) always gives the same plan,
-- and the returned plan always passes Waves.validate.
function Waves.generate(wave: number, seed: number): WavePlan
	local rng = rngNew(seed * 7919 + wave * 104729)
	local cfg = Config.Waves
	local plan: WavePlan = {
		wave = wave,
		seed = seed,
		duration = rngRange(rng, Waves.durationRange(wave)),
		intensity = Waves.intensity(wave),
		startCrumbled = Waves.crumbledBefore(wave),
		events = {},
	}

	local grid = Waves.buildGrid(plan)
	local crumbledNow = plan.startCrumbled

	-- Scheduled ring crumbles first, so other hazards are fitted around them.
	for ring, startWave in Config.Floor.CrumbleSchedule do
		if startWave == wave and ring <= Config.maxCrumbleRings() then
			local e: Event = { t = cfg.GraceSeconds, kind = "Crumble", ring = ring }
			Waves.applyThreats(grid, e, 1)
			if Waves.hasSafePath(grid) then
				table.insert(plan.events, e)
				crumbledNow = math.max(crumbledNow, ring)
			else
				Waves.applyThreats(grid, e, -1)
			end
		end
	end

	-- Incremental safe-path checks: reach[s] stays valid up to `validUpTo`.
	local reach: ReachCache = {}
	local validUpTo = 0
	local function tryAdd(e: Event): boolean
		Waves.applyThreats(grid, e, 1)
		local from = math.min(firstStepOf(e), validUpTo + 1)
		local ok = Waves.hasSafePath(grid, reach, from)
		if ok then
			validUpTo = #grid
			table.insert(plan.events, e)
			return true
		end
		validUpTo = math.max(0, from - 1)
		Waves.applyThreats(grid, e, -1)
		return false
	end

	-- Opening rotation: every unlocked kind is placed once (in a random order) before
	-- free weighted picks begin, so each hazard type shows up early in every wave.
	local pending = Waves.unlockedKinds(wave)
	for i = #pending, 2, -1 do
		local j = rngInt(rng, 1, i)
		pending[i], pending[j] = pending[j], pending[i]
	end

	local interval = Waves.eventInterval(wave)
	local burst = math.floor(lerp(cfg.BurstCount, plan.intensity) + 0.5)
	local t = cfg.GraceSeconds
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
				local e = makeEvent(rng, t, wave, crumbledNow, forced)
				if t + Waves.lifetime(e) <= plan.duration and tryAdd(e) then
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
