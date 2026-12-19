--!strict
-- Unit tests for the pure shared modules. Run with: lune run test
local process = require("@lune/process")

local Config = require("../src/shared/Config")
local Waves = require("../src/shared/Waves")
local Geometry = require("../src/shared/Geometry")
local Hazards = require("../src/shared/Hazards")
local Layouts = require("../src/shared/Layouts")

local passed, failed = 0, 0

local function test(name: string, fn: () -> ())
	local ok, err = pcall(fn)
	if ok then
		passed += 1
	else
		failed += 1
		print(`  FAIL {name}: {err}`)
	end
end

local function expect(cond: boolean, msg: string)
	if not cond then
		error(msg, 2)
	end
end

-- Config sanity ----------------------------------------------------------------

test("wave durations: short opening waves, then 20-30 s", function()
	local w = Config.Waves
	expect(w.EarlyMinDuration <= w.EarlyMaxDuration, "early min > max")
	expect(w.EarlyMinDuration >= 15 and w.EarlyMaxDuration <= 20, "early waves outside 15-20")
	expect(w.MinDuration <= w.MaxDuration, "min > max")
	expect(w.MinDuration >= 20 and w.MaxDuration <= 30, "later waves outside 20-30")
	expect(w.EarlyWaves >= 1, "EarlyWaves < 1")
end)

test("death moment is a short visual pause", function()
	expect(Config.Run.DeathSeconds >= 1 and Config.Run.DeathSeconds <= 4, "DeathSeconds out of 1-4")
	expect(Config.Run.PadGraceSeconds < Config.Run.StartCooldownSeconds, "pad grace must end before the cooldown")
	local tr = Config.Transition
	expect(tr.CloseSeconds < Config.Run.DeathSeconds, "doors must close inside the death moment")
	expect(tr.MinHoldSeconds < tr.MaxHoldSeconds, "transition min hold >= max hold")
	expect(tr.CloseSeconds + tr.OpenSeconds < Config.Run.CountdownSeconds, "transition eats the countdown")
end)

test("hearts and i-frames", function()
	expect(Config.Player.Hearts == 3, "hearts should be 3")
	expect(Config.Damage.IFrameSeconds >= 0.75 and Config.Damage.IFrameSeconds <= 1.5, "i-frames not ~1 s")
end)

test("hitbox scale shrinks but does not vanish", function()
	local s = Config.Damage.HitboxScale
	expect(s > 0.5 and s <= 1, `HitboxScale {s} out of (0.5, 1]`)
end)

test("chambers never overlap", function()
	local reach = Config.arenaSize() + 2 * (Config.Damage.BoundsMargin + Config.Hazards.Ball.EdgeMargin)
	expect(Config.Chamber.Spacing > reach * 2, "spacing too small")
	expect(Config.Chamber.Spacing > Config.Lobby.RoomSize, "first chamber overlaps the lobby")
end)

test("pad resend is slower than the server cooldown", function()
	expect(Config.Run.PadResendSeconds > Config.Run.StartCooldownSeconds, "resends would always be rate-limited")
end)

test("lobby spawn is well away from the pad", function()
	local lb = Config.Lobby
	local dx, dz = lb.SpawnOffset.x - lb.PadOffset.x, lb.SpawnOffset.z - lb.PadOffset.z
	expect(math.sqrt(dx * dx + dz * dz) > lb.PadSize * 2, "spawn too close to the pad")
	expect(
		math.abs(lb.SpawnOffset.x) < lb.RoomSize / 2 - 4 and math.abs(lb.SpawnOffset.z) < lb.RoomSize / 2 - 4,
		"spawn outside room"
	)
end)

test("lasers are jumpable", function()
	local top = Config.Hazards.Laser.Height + Config.Hazards.Laser.Thickness / 2
	expect(top < Config.jumpHeight() * 0.5, `laser top {top} too high for jump {Config.jumpHeight()}`)
end)

test("centre safe zone survives every crumble", function()
	expect(Config.Floor.MinSafeSide >= 1, "MinSafeSide < 1")
	local most = 0
	for _, n in Config.Floor.RingsByLoop do
		most = math.max(most, n)
	end
	local remaining = Config.Chamber.GridSize - 2 * math.min(most, Config.maxCrumbleRings())
	expect(remaining >= Config.Floor.MinSafeSide, "crumble eats the safe zone")
end)

test("ball cannot be jumped over by accident and fits a lane", function()
	expect(Config.Hazards.Ball.Diameter < Config.Chamber.TileSize, "ball wider than a lane")
end)

-- Waves ------------------------------------------------------------------------

local function samePlan(a: Waves.WavePlan, b: Waves.WavePlan): boolean
	if a.duration ~= b.duration or #a.events ~= #b.events then
		return false
	end
	for i, e in a.events do
		local f = b.events[i]
		if e.t ~= f.t or e.kind ~= f.kind or e.lane ~= f.lane or e.cx ~= f.cx then
			return false
		end
	end
	return true
end

test("same seed gives the same plan", function()
	expect(samePlan(Waves.generate(3, 12345), Waves.generate(3, 12345)), "not deterministic")
end)

test("different seeds give different plans", function()
	local differs = 0
	for seed = 1, 10 do
		if not samePlan(Waves.generate(3, seed), Waves.generate(3, seed + 1000)) then
			differs += 1
		end
	end
	expect(differs >= 9, `only {differs}/10 differ`)
end)

test("durations in range and events fit inside the wave", function()
	for seed = 1, 50 do
		for wave = 1, 12 do
			local p = Waves.generate(wave, seed)
			local lo, hi = Waves.durationRange(wave)
			expect(p.duration >= lo and p.duration <= hi, `wave {wave} duration {p.duration} outside {lo}-{hi}`)
			for _, e in p.events do
				expect(e.t >= 0 and e.t + Waves.lifetime(e) <= p.duration + 1e-6, `event overruns wave {wave}`)
			end
		end
	end
end)

test("wave 1 has two hazard types and wave 2 has all three", function()
	local function kinds(p: Waves.WavePlan): { [string]: boolean }
		local set = {}
		for _, e in p.events do
			set[e.kind] = true
		end
		return set
	end
	for seed = 1, 100 do
		local k1 = kinds(Waves.generate(1, seed))
		expect(k1.Ball and k1.Block, `seed {seed}: wave 1 missing a type`)
		local k2 = kinds(Waves.generate(2, seed))
		expect(k2.Ball and k2.Block and k2.Laser, `seed {seed}: wave 2 missing a type`)
	end
end)

test("every unlocked type appears in the first few seconds of a wave", function()
	for seed = 1, 50 do
		for wave = 1, 8 do
			local p = Waves.generate(wave, seed)
			local firstAt: { [string]: number } = {}
			for _, e in p.events do
				if e.kind ~= "Crumble" and not firstAt[e.kind] then
					firstAt[e.kind] = e.t
				end
			end
			for _, k in Waves.unlockedKinds(wave) do
				local at = firstAt[k]
				expect(at ~= nil and at <= 10, `seed {seed} wave {wave}: {k} first at {at}`)
			end
		end
	end
end)

test("opening minute is busier than before the retune", function()
	-- wave 1 should average at least one hazard every ~2 s of non-grace time
	local events, seconds = 0, 0
	for seed = 1, 50 do
		local p = Waves.generate(1, seed)
		events += #p.events
		seconds += p.duration - Config.Waves.GraceSeconds
	end
	expect(events / seconds >= 0.45, `wave 1 rate {events / seconds} per s`)
end)

test("intensity never decreases and interval never grows", function()
	for wave = 1, 30 do
		expect(Waves.intensity(wave + 1) >= Waves.intensity(wave), "intensity dropped")
		expect(Waves.eventInterval(wave + 1) <= Waves.eventInterval(wave), "interval grew")
	end
end)

test("later waves have more hazards than wave 1", function()
	local early, late = 0, 0
	for seed = 1, 30 do
		early += #Waves.generate(1, seed).events
		late += #Waves.generate(7, seed).events
	end
	expect(late > early * 1.5, `late {late} vs early {early}`)
end)

test("safe-path rule holds for 200 seeds x waves 1-15", function()
	for seed = 1, 200 do
		for wave = 1, 15 do
			local p = Waves.generate(wave, seed * 31)
			local ok, step = Waves.validate(p)
			expect(ok, `seed {seed} wave {wave} has no safe path at step {step}`)
		end
	end
end)

test("validate rejects a plan that floods every cell", function()
	local events: { Waves.Event } = {}
	for cz = 1, Config.Chamber.GridSize do
		for cx = 1, Config.Chamber.GridSize do
			table.insert(events, { t = 2, kind = "Block", cx = cx, cz = cz, warn = 1 })
		end
	end
	local plan: Waves.WavePlan =
		{ wave = 1, seed = 0, duration = 20, intensity = 0, layout = "Open", change = false, events = events }
	expect(not Waves.validate(plan), "flooded plan passed")
end)

test("validate rejects a moving wall the player cannot escape", function()
	-- Balls in every lane on X at once: nowhere to stand.
	local events: { Waves.Event } = {}
	for lane = 1, Config.Chamber.GridSize do
		table.insert(events, { t = 2, kind = "Ball", axis = "X", dir = 1, lane = lane, speed = 20 })
	end
	local plan: Waves.WavePlan =
		{ wave = 1, seed = 0, duration = 20, intensity = 0, layout = "Open", change = false, events = events }
	expect(not Waves.validate(plan), "ball wall passed")
end)

test("lasers never remove safe cells", function()
	local plan: Waves.WavePlan = {
		wave = 1,
		seed = 0,
		duration = 20,
		intensity = 0,
		layout = "Open",
		change = false,
		events = { { t = 1, kind = "Laser", axis = "X", dir = 1, speed = 10 } },
	}
	local grid = Waves.buildGrid(plan)
	for _, row in grid.rows do
		for _, v in row do
			expect(v == 0, "laser marked a cell")
		end
	end
end)

test("crumble never breaks the centre safe zone", function()
	local maxRing = 0
	for seed = 1, 20 do
		for wave = 1, 20 do
			local p = Waves.generate(wave, seed)
			for _, e in p.events do
				if e.kind == "Crumble" and e.ring then
					maxRing = math.max(maxRing, e.ring :: number)
				end
			end
		end
	end
	local remaining = Config.Chamber.GridSize - 2 * maxRing
	expect(remaining >= Config.Floor.MinSafeSide, `only {remaining} tiles left`)
end)

test("blocks never target crumbled tiles", function()
	for seed = 1, 30 do
		for wave = 1, 12 do
			local p = Waves.generate(wave, seed)
			local crumbled = 0
			for _, e in p.events do
				if e.kind == "Crumble" and e.ring then
					crumbled = math.max(crumbled, e.ring :: number)
				elseif e.kind == "Block" then
					expect(Waves.ringOf(e.cx :: number, e.cz :: number) > crumbled, "block on crumbled tile")
				end
			end
		end
	end
end)

-- Geometry ---------------------------------------------------------------------

test("box overlap", function()
	local a = Geometry.box(0, 0, 0, 1, 1, 1)
	expect(Geometry.boxesOverlap(a, Geometry.box(1.5, 0, 0, 1, 1, 1)), "should overlap")
	expect(not Geometry.boxesOverlap(a, Geometry.box(3, 0, 0, 1, 1, 1)), "should not overlap")
end)

test("sphere vs box", function()
	local b = Geometry.box(0, 0, 0, 1, 1, 1)
	expect(Geometry.sphereOverlapsBox(2.5, 0, 0, 2, b), "should hit")
	expect(not Geometry.sphereOverlapsBox(3.5, 0, 0, 2, b), "should miss")
end)

test("scaleBox shrinks a near miss into a miss", function()
	local hazard = Geometry.box(0, 0, 0, 4, 4, 4)
	local body = Geometry.box(4.5, 0, 0, 1, 1, 1)
	expect(Geometry.boxesOverlap(hazard, body), "full size should graze")
	expect(not Geometry.boxesOverlap(Geometry.scaleBox(hazard, 0.8), body), "scaled should miss")
end)

-- Hazard timeline and lag compensation ---------------------------------------

local function ballEvent(t: number): Waves.Event
	return { t = t, kind = "Ball", axis = "X", dir = 1, lane = 5, speed = 20 }
end

local function soloPlan(events: { Waves.Event }): Waves.WavePlan
	return { wave = 1, seed = 1, duration = 30, intensity = 0, layout = "Open", change = false, events = events }
end

-- Player body box standing on the floor at arena-local (x, z), like DamageService builds it.
local function bodyAt(x: number, z: number): Geometry.Box
	local hw = Config.Damage.BodyHalfWidth
	return { minX = x - hw, maxX = x + hw, minY = 0, maxY = 5, minZ = z - hw, maxZ = z + hw }
end

test("hit shapes follow the Waves kinematics, shrunk by HitboxScale", function()
	local e = ballEvent(0)
	local hit = Hazards.hitAt(e, 1) :: Hazards.Hit
	local x, z = Waves.ballPosition(e, 1)
	local s = hit.sphere :: Hazards.Sphere
	expect(math.abs(s.x - x) < 1e-9 and math.abs(s.z - z) < 1e-9, "ball centre off its lane")
	expect(
		math.abs(s.r - Config.Hazards.Ball.Diameter / 2 * Config.Damage.HitboxScale) < 1e-9,
		"ball radius not scaled"
	)
	expect(Hazards.hitAt(e, -0.01) == nil, "ball hurts before it starts")
	expect(Hazards.hitAt(e, Waves.lifetime(e)) == nil, "ball hurts after it ends")
end)

test("laser hit zone shrinks only in thickness", function()
	local e: Waves.Event = { t = 0, kind = "Laser", axis = "Z", dir = 1, speed = 15 }
	local b = (Hazards.hitAt(e, 1) :: Hazards.Hit).box :: Geometry.Box
	local half = Config.Hazards.Laser.Thickness / 2 * Config.Damage.HitboxScale
	expect(math.abs((b.maxZ - b.minZ) / 2 - half) < 1e-9, "laser thickness not scaled")
	expect(b.maxX - b.minX >= Config.arenaSize(), "laser must span the arena")
end)

test("blocks hurt only while falling and just after landing", function()
	local bc = Config.Hazards.Block
	local e: Waves.Event = { t = 0, kind = "Block", cx = 5, cz = 5, warn = 1 }
	expect(Hazards.hitAt(e, 0.5) == nil, "warning shadow should not hurt")
	expect(Hazards.hitAt(e, 1 + bc.FallSeconds / 2) ~= nil, "falling block should hurt")
	expect(Hazards.hitAt(e, 1 + bc.FallSeconds + bc.HitAfterLandSeconds / 2) ~= nil, "just landed should hurt")
	expect(Hazards.hitAt(e, 1 + bc.FallSeconds + bc.HitAfterLandSeconds + 0.05) == nil, "resting block should not hurt")
	expect(Hazards.hitAt({ t = 0, kind = "Crumble", ring = 1 }, 1) == nil, "crumble is not a hit shape")
end)

test("timeline waves run back to back and match the generator", function()
	local tl = Hazards.timeline(1234, 100)
	expect(Hazards.waveAt(tl, 50) == 1, "before the start is wave 1")
	local d1 = Waves.generate(1, 1234).duration
	local w, ws = Hazards.waveAt(tl, 100 + d1 - 0.001)
	expect(w == 1 and ws == 100, "end of wave 1")
	w, ws = Hazards.waveAt(tl, 100 + d1)
	expect(w == 2 and math.abs(ws - (100 + d1)) < 1e-9, "wave 2 starts when wave 1 ends")
	local far = Hazards.waveAt(tl, 100 + 400)
	expect(far >= 10, "waves keep coming")
	expect(Hazards.waveAt(tl, 100 + d1 + 0.5) == 2, "looking back after looking ahead")
	local again = Hazards.timeline(1234, 100)
	local p1, p2 = Hazards.plan(tl, 3), Hazards.plan(again, 3)
	expect(#p1.events == #p2.events and p1.duration == p2.duration, "same seed must give the same timeline")
end)

test("rewind is the buffering delay plus half the ping, capped", function()
	local lag = Config.Lag
	expect(math.abs(Hazards.rewindSeconds(0) - lag.BaseDelaySeconds) < 1e-9, "no ping")
	expect(math.abs(Hazards.rewindSeconds(0.1) - (lag.BaseDelaySeconds + 0.05)) < 1e-9, "100 ms ping")
	expect(Hazards.rewindSeconds(5) == lag.MaxRewindSeconds, "huge ping must be capped")
	expect(Hazards.rewindSeconds(-1) == lag.BaseDelaySeconds, "negative ping ignored")
	expect(lag.MaxRewindSeconds >= Hazards.rewindSeconds(0.2) - 1e-9, "cap must cover 200 ms round trip")
	expect(lag.MaxRewindSeconds <= 0.5, "cap too generous")
end)

test("a dodge that was clean on screen is not a hit after rewinding", function()
	-- The player was standing in the lane and stepped out just as the ball arrived.
	-- The server's (late) view still has them in the lane, but the ball is already past.
	local plan = soloPlan({ ballEvent(0) })
	local e = plan.events[1]
	local speed = e.speed :: number
	local px = 36
	local arrive = (px + Config.Hazards.Ball.EdgeMargin) / speed -- ball centre reaches px
	local laneZ = Waves.cellCenter(e.lane :: number)
	local body = bodyAt(px, laneZ)
	-- What the player saw at `arrive - 0.3`: ball still well short of them, so no hit
	expect(Hazards.hitInPlan(plan, 0, arrive - 0.3, body) == nil, "ball should still be short")
	-- Without rewind the server would compare that old position against the ball "now"
	expect(Hazards.hitInPlan(plan, 0, arrive, body) ~= nil, "unrewound check would hit")
	expect(Hazards.hitInPlan(plan, 0, arrive, bodyAt(px, laneZ + Config.Chamber.TileSize)) == nil, "next lane is safe")
end)

-- Arenas: layouts and room changes --------------------------------------------

local N = Config.Chamber.GridSize
local TILE = Config.Chamber.TileSize

local function cellOf(i: number): (number, number)
	local cx = (i - 1) % N + 1
	return cx, (i - cx) // N + 1
end

-- First wave of the run that changes to `id`, or nil if it isn't in the order.
local function firstWaveOf(id: Layouts.LayoutId): number?
	for w = 2, 40 do
		if Layouts.forWave(w) == id and Layouts.changesAt(w) then
			return w
		end
	end
	return nil
end

test("layouts follow the configured order, two waves each, and loop", function()
	local order = Config.Arena.Order
	expect(Config.Arena.WavesPerLayout >= 1, "WavesPerLayout < 1")
	expect(order[1] == "Open", "runs must start in the Open Square")
	for w = 1, 4 * #order * Config.Arena.WavesPerLayout do
		local turn = math.floor((w - 1) / Config.Arena.WavesPerLayout)
		expect(Layouts.forWave(w) == order[turn % #order + 1], `wave {w} has the wrong layout`)
		local first = (w - 1) % Config.Arena.WavesPerLayout == 0
		expect(Layouts.changesAt(w) == (w > 1 and first and #order > 1), `wave {w} room change flag wrong`)
	end
end)

test("every layout has enough floor, a safe centre and sensible data", function()
	for _, l in Layouts.all() do
		local solid = 0
		for i = 1, N * N do
			if Layouts.isSolid(l, i) then
				solid += 1
			end
			expect(not (l.isPillar[i] and l.kinds[i] ~= Layouts.VOID), `{l.id}: pillar cell is walkable`)
		end
		expect(solid >= 20, `{l.id}: only {solid} solid cells`)
		expect(#l.ballLanes > 0 or #l.ballRings > 0, `{l.id}: balls have nowhere to roll`)
		for _, lane in l.ballLanes do
			expect(lane >= 1 and lane <= N, `{l.id}: bad lane {lane}`)
		end
		expect(N - 2 * l.crumbleRings >= Config.Floor.MinSafeSide, `{l.id}: crumble eats the safe zone`)
	end
end)

test("pillar room: pillars are cover you can't stand on, and crumbling never reaches them", function()
	local l = Layouts.get("Pillars")
	expect(#l.pillars >= 3, "too few pillars to hide behind")
	expect(Config.Arena.Pillars.Height > Config.jumpHeight() + 6, "a player could stand on a pillar")
	for _, i in l.pillars do
		local cx, cz = cellOf(i)
		expect(Waves.ringOf(cx, cz) > l.crumbleRings, "a pillar sits on a ring that can crumble")
	end
end)

test("pillars stop balls: no threat and no hit behind a pillar", function()
	local l = Layouts.get("Pillars")
	-- Lane 3 along X from the low side hits the pillar at (3, 3)
	local e: Waves.Event = {
		t = 0,
		kind = "Ball",
		path = "Lane",
		axis = "X",
		dir = 1,
		lane = 3,
		speed = 20,
		travel = Waves.laneTravel(l, "X", 1, 3),
	}
	expect((e.travel :: number) < Config.arenaSize(), "ball should stop early")
	local plan: Waves.WavePlan =
		{ wave = 1, seed = 0, duration = 20, intensity = 0, layout = "Pillars", change = false, events = { e } }
	local grid = Waves.buildGrid(plan)
	for _, row in grid.rows do
		for cx = 4, N do
			expect(row[Waves.cellIndex(cx, 3)] == 0, `cell {cx},3 behind the pillar was threatened`)
		end
	end
	expect(
		grid.rows[3][Waves.cellIndex(1, 3)] > 0 or grid.rows[2][Waves.cellIndex(1, 3)] > 0,
		"lane before the pillar should be threatened"
	)
	local behind = bodyAt(Waves.cellCenter(5), Waves.cellCenter(3))
	for tau = 0, Waves.lifetime(e), 0.05 do
		local hit = Hazards.hitAt(e, tau)
		expect(not (hit and Hazards.overlaps(hit, behind)), "ball hit a player behind the pillar")
	end
end)

test("pillars block lasers: cover behind a pillar, a hit in front", function()
	-- Laser sweeping along X, shining from low z towards high z, passing the pillar at (3, 3)
	local e: Waves.Event =
		{ t = 0, kind = "Laser", path = "Sweep", axis = "X", dir = 1, speed = 10, from = 1, layout = "Pillars" }
	local px = Waves.cellCenter(3)
	local tau = (px + Config.Hazards.Laser.EdgeMargin) / 10 -- bar right on the pillar's column
	local hit = Hazards.hitAt(e, tau) :: Hazards.Hit
	expect(Hazards.overlaps(hit, bodyAt(px, Waves.cellCenter(1))), "player in front of the pillar should be hit")
	expect(not Hazards.overlaps(hit, bodyAt(px, Waves.cellCenter(5))), "player behind the pillar should be safe")
	local open = Hazards.hitAt({ t = 0, kind = "Laser", axis = "X", dir = 1, speed = 10 }, tau) :: Hazards.Hit
	expect(Hazards.overlaps(open, bodyAt(px, Waves.cellCenter(5))), "without pillars the beam spans the arena")
end)

test("room change: hazards wait, vanishing tiles flash then drop, new floor rises", function()
	local w = firstWaveOf("Pillars") :: number
	expect(w ~= nil, "Pillar Room is not in the order")
	local tl = Hazards.timeline(99, 0)
	local plan = Hazards.plan(tl, w)
	local start = tl.starts[w]
	expect(plan.change, "first Pillar Room wave should change the room")
	for _, e in plan.events do
		expect(e.t >= Config.roomChangeSeconds(), `hazard at {e.t} s during the room change`)
	end
	local view = Hazards.newFloorView()
	local pillar = Layouts.get("Pillars").pillars[1]
	Hazards.floorAt(tl, start + 0.1, view)
	expect(view.alarm and view.moving < 0, "should be in the warning phase")
	expect(view.tiles[pillar].flash and view.tiles[pillar].solid, "pillar cell should flash and still hold you")
	Hazards.floorAt(tl, start + Config.Arena.FlashSeconds + 0.05, view)
	expect(not view.tiles[pillar].solid, "pillar cell's tile should drop when the room moves")
	expect(view.moving >= 0 and view.moving < 1, "room should be moving")
	Hazards.floorAt(tl, start + Config.roomChangeSeconds() + 0.05, view)
	expect(not view.alarm and view.pillars[pillar] == 0, "pillar should be fully up after the change")
	for i = 1, N * N do
		local t = view.tiles[i]
		if Layouts.isSolid(Layouts.get("Pillars"), i) then
			expect(t.solid and t.y == 0 and t.visible, `tile {i} should be back after the change`)
		end
	end
end)

test("room change: every vanishing tile is a short walk from floor that stays", function()
	-- From each tile that will drop, walk over the old floor to a tile both layouts keep.
	local budget = Config.Player.WalkSpeed * Config.Arena.FlashSeconds * 0.6
	local order = { "Open", "Pillars", "Donut", "Islands" }
	for k, id in order do
		local old = Layouts.get(id :: Layouts.LayoutId)
		local new = Layouts.get(order[k % #order + 1] :: Layouts.LayoutId)
		for i = 1, N * N do
			if Layouts.isSolid(old, i) and not Layouts.isSolid(new, i) then
				local dist = { [i] = 0 }
				local queue = { i }
				local found: number? = nil
				while #queue > 0 and not found do
					local c = table.remove(queue, 1) :: number
					if Layouts.isSolid(new, c) then
						found = dist[c]
						break
					end
					local cx, cz = cellOf(c)
					for _, d in { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } } do
						local x, z = cx + d[1], cz + d[2]
						local j = Waves.cellIndex(x, z)
						if x >= 1 and x <= N and z >= 1 and z <= N and dist[j] == nil and Layouts.isSolid(old, j) then
							dist[j] = dist[c] + 1
							table.insert(queue, j)
						end
					end
				end
				expect(found ~= nil, `{old.id} -> {new.id}: tile {i} is stranded`)
				expect(
					(found :: number) * TILE <= budget,
					`{old.id} -> {new.id}: tile {i} is {found} tiles from safety`
				)
			end
		end
	end
end)

test("rising floor can't be used until the room settles", function()
	local w = firstWaveOf("Open")
	if not w then
		return
	end
	local plan = Waves.generate(w, 5)
	local grid = Waves.buildGrid(plan)
	-- a cell missing before the change that is floor in the Open Square
	local before = Waves.floorBefore(w)
	local rising: number? = nil
	for i = 1, N * N do
		if not before[i] then
			rising = i
			break
		end
	end
	expect(rising ~= nil, "nothing rises when the Open Square comes back")
	local cell = rising :: number
	local settle = math.ceil(Config.roomChangeSeconds() / Config.SafePath.StepSeconds)
	expect(grid.rows[1][cell] > 0 and grid.rows[settle][cell] > 0, "rising tile counted as safe")
end)

test("crumbling happens only in the last wave of a layout and resets at the change", function()
	for w = 1, 24 do
		local n = Waves.crumbleRingsFor(w)
		if not Layouts.isLastWaveOfTurn(w) then
			expect(n == 0, `wave {w} crumbles mid-turn`)
		end
		expect(n <= Layouts.get(Layouts.forWave(w)).crumbleRings, `wave {w} crumbles too much`)
	end
	local w = firstWaveOf("Pillars") :: number
	local before = Waves.floorBefore(w)
	expect(Waves.crumbleRingsFor(w - 1) > 0, "the Open Square should crumble before the first change")
	expect(not before[Waves.cellIndex(1, 1)], "crumbled ring should be missing before the change")
	local tl = Hazards.timeline(7, 0)
	Hazards.plan(tl, w)
	local view = Hazards.newFloorView()
	Hazards.floorAt(tl, tl.starts[w] + Config.roomChangeSeconds() + 0.1, view)
	expect(view.tiles[Waves.cellIndex(1, 1)].solid, "crumbled ring should come back with the new room")
end)

test("blocks only target open floor in every layout", function()
	for seed = 1, 25 do
		for wave = 1, 16 do
			local p = Waves.generate(wave, seed)
			local l = Layouts.get(p.layout)
			for _, e in p.events do
				if e.kind == "Block" then
					expect(
						Layouts.isSolid(l, Waves.cellIndex(e.cx :: number, e.cz :: number)),
						`{p.layout}: block on a hole`
					)
				end
			end
		end
	end
end)

test("donut ring: centre is a pit, balls circle the ring both ways on solid floor", function()
	local l = Layouts.get("Donut")
	expect(not Layouts.isSolid(l, Waves.cellIndex(5, 5)), "centre should be a pit")
	expect(#l.ballLanes == 0 and #l.ballRings > 0 and l.spinLasers, "donut hazards misconfigured")
	local dirs = {}
	for seed = 1, 20 do
		for wave = 1, 18 do
			local p = if Layouts.forWave(wave) == "Donut" then Waves.generate(wave, seed) else nil
			if p then
				for _, e in p.events do
					if e.kind == "Ball" then
						expect(e.path == "Ring", "donut ball should circle a ring")
						dirs[e.dir :: number] = true
						for tau = 0, Waves.lifetime(e), 0.25 do
							local x, z = Waves.ballPosition(e, tau)
							local cx, cz = math.floor(x / TILE) + 1, math.floor(z / TILE) + 1
							expect(Layouts.isSolid(l, Waves.cellIndex(cx, cz)), "ring ball left the ring")
						end
					elseif e.kind == "Laser" then
						expect(e.path == "Spin", "donut laser should spin")
					end
				end
			end
		end
	end
	expect(dirs[1] and dirs[-1], "ring balls should roll both ways")
end)

test("ring balls are harmless while rising, spinning lasers hit what they sweep", function()
	local ball: Waves.Event =
		{ t = 0, kind = "Ball", path = "Ring", ring = 1, dir = 1, start = 0, speed = 12, travel = 100 }
	expect(Hazards.hitAt(ball, Config.Arena.Donut.BallRiseSeconds * 0.5) == nil, "rising ball hurt")
	expect(Hazards.hitAt(ball, Config.Arena.Donut.BallRiseSeconds + 0.1) ~= nil, "rolling ball should hurt")
	local L = Config.arenaSize()
	local laser: Waves.Event =
		{ t = 0, kind = "Laser", path = "Spin", dir = 1, start = 0, omega = 0.5, sweep = math.pi }
	local hit = Hazards.hitAt(laser, 0) :: Hazards.Hit
	-- angle 0 points along +x from the centre: a player on ring 1 at the +x side is in the beam
	expect(Hazards.overlaps(hit, bodyAt(L - 4, L / 2)), "beam should hit the player it points at")
	expect(not Hazards.overlaps(hit, bodyAt(4, L / 2)), "beam only reaches outwards on one side")
	expect(not Hazards.overlaps(hit, bodyAt(L / 2, L - 4)), "player a quarter turn away is safe")
	local later = Hazards.hitAt(laser, math.pi / 2 / 0.5) :: Hazards.Hit
	expect(Hazards.overlaps(later, bodyAt(L / 2, L - 4)), "beam should reach them after a quarter turn")
end)

test("islands: gaps are short jumps, islands connect only through gaps", function()
	local l = Layouts.get("Islands")
	local gap = Config.Arena.Islands.Gap
	expect(gap <= Config.jumpDistance() * 0.6, `gap {gap} is more than about half a jump`)
	expect(gap >= 2, "gap too small to notice")
	expect(#l.islands >= 4 and #l.islands <= 5, "should have 4-5 islands")
	-- the tiles really leave a Gap-wide hole: edge of one island to edge of the next
	local a = Waves.cellIndex(5, 2) -- north island, next to the gap at (5, 3)
	local _, _, _, reachA = Layouts.extents(l, a)
	local b = Waves.cellIndex(5, 4) -- centre island, other side of that gap
	local _, _, reachB, _ = Layouts.extents(l, b)
	local inner = TILE - Config.Chamber.TileGap
	local edgeA = Waves.cellCenter(2) + inner / 2 + reachA
	local edgeB = Waves.cellCenter(4) - inner / 2 - reachB
	expect(math.abs((edgeB - edgeA) - gap) < 1e-6, `gap measures {edgeB - edgeA}`)
	-- every island touches a gap cell that leads to the centre island
	for id, cells in l.islands do
		if id ~= l.centerIsland then
			local touches = false
			for _, i in cells do
				local cx, cz = cellOf(i)
				for _, d in { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } } do
					local x, z = cx + d[1], cz + d[2]
					if
						x >= 1
						and x <= N
						and z >= 1
						and z <= N
						and l.kinds[Waves.cellIndex(x, z)] == Layouts.TRANSIT
					then
						touches = true
					end
				end
			end
			expect(touches, `island {id} is cut off`)
		end
	end
end)

test("islands: the safe path jumps gaps but never stands in one", function()
	local l = Layouts.get("Islands")
	-- threaten the whole centre island: anyone there must jump to an outer island
	local plan: Waves.WavePlan =
		{ wave = 1, seed = 0, duration = 4, intensity = 0, layout = "Islands", change = false, events = {} }
	local grid = Waves.buildGrid(plan)
	local ok = Waves.hasSafePath(grid)
	expect(ok, "an empty islands wave must be safe")
	for s = 3, #grid.rows do
		for _, i in l.islands[l.centerIsland] do
			grid.rows[s][i] += 1
		end
	end
	expect(Waves.hasSafePath(grid), "players should escape the centre over a gap")
	-- now threaten every outer island too: gaps alone must not count as safe ground
	for s = 3, #grid.rows do
		for id, cells in l.islands do
			if id ~= l.centerIsland then
				for _, i in cells do
					grid.rows[s][i] += 1
				end
			end
		end
	end
	expect(not Waves.hasSafePath(grid), "standing in a gap counted as safe")
end)

test("islands: one outer island sinks at a time, then rises; the centre never sinks", function()
	local l = Layouts.get("Islands")
	local sinks = 0
	for seed = 1, 20 do
		for wave = 1, 24 do
			if Layouts.forWave(wave) == "Islands" then
				local p = Waves.generate(wave, seed)
				local active: { Waves.Event } = {}
				for _, e in p.events do
					if e.kind == "Crumble" then
						expect(e.island ~= nil and e.ring == nil, "islands should sink whole islands, not rings")
						expect(e.island ~= l.centerIsland, "the centre island sank")
						expect(e.t + Waves.lifetime(e) <= p.duration, "island still down when the wave ends")
						for _, other in active do
							expect(e.t >= other.t + Waves.lifetime(other), "two islands down at once")
						end
						table.insert(active, e)
						sinks += 1
					elseif e.kind == "Ball" then
						expect(table.find(l.ballLanes, e.lane :: number) ~= nil, "ball outside the island lanes")
					end
				end
			end
		end
	end
	expect(sinks > 0, "islands never sank")
	-- the floor view: flash, down, back up
	local tl = Hazards.timeline(3, 0)
	local w = 0
	for i = 1, 24 do
		if Layouts.forWave(i) == "Islands" then
			w = i
			break
		end
	end
	local p = Hazards.plan(tl, w)
	local sink: Waves.Event? = nil
	for _, e in p.events do
		if e.kind == "Crumble" then
			sink = e
			break
		end
	end
	if sink then
		local cell = l.islands[sink.island :: number][1]
		local view = Hazards.newFloorView()
		local at = tl.starts[w] + sink.t
		Hazards.floorAt(tl, at + 0.1, view)
		expect(view.tiles[cell].flash and view.tiles[cell].solid, "sinking island should flash first")
		Hazards.floorAt(tl, at + Config.Floor.FlashSeconds + Config.Floor.SinkSeconds + 0.1, view)
		expect(not view.tiles[cell].solid, "island should be down")
		Hazards.floorAt(tl, at + Waves.lifetime(sink) + 0.1, view)
		expect(view.tiles[cell].solid and view.tiles[cell].y == 0, "island should be back up")
	end
end)

print(`{passed} passed, {failed} failed`)
if failed > 0 then
	process.exit(1)
end
