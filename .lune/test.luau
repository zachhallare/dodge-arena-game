--!strict
-- Unit tests for the pure shared modules. Run with: lune run test
local process = require("@lune/process")

local Config = require("../src/shared/Config")
local Waves = require("../src/shared/Waves")
local Geometry = require("../src/shared/Geometry")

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
	local remaining = Config.Chamber.GridSize - 2 * math.min(#Config.Floor.CrumbleSchedule, Config.maxCrumbleRings())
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
		{ wave = 1, seed = 0, duration = 20, intensity = 0, startCrumbled = 0, events = events }
	expect(not Waves.validate(plan), "flooded plan passed")
end)

test("validate rejects a moving wall the player cannot escape", function()
	-- Balls in every lane on X at once: nowhere to stand.
	local events: { Waves.Event } = {}
	for lane = 1, Config.Chamber.GridSize do
		table.insert(events, { t = 2, kind = "Ball", axis = "X", dir = 1, lane = lane, speed = 20 })
	end
	local plan: Waves.WavePlan =
		{ wave = 1, seed = 0, duration = 20, intensity = 0, startCrumbled = 0, events = events }
	expect(not Waves.validate(plan), "ball wall passed")
end)

test("lasers never remove safe cells", function()
	local plan: Waves.WavePlan = {
		wave = 1,
		seed = 0,
		duration = 20,
		intensity = 0,
		startCrumbled = 0,
		events = { { t = 1, kind = "Laser", axis = "X", dir = 1, speed = 10 } },
	}
	local grid = Waves.buildGrid(plan)
	for _, row in grid do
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
			maxRing = math.max(maxRing, p.startCrumbled)
			for _, e in p.events do
				if e.kind == "Crumble" then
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
			local crumbled = p.startCrumbled
			for _, e in p.events do
				if e.kind == "Crumble" then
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

print(`{passed} passed, {failed} failed`)
if failed > 0 then
	process.exit(1)
end
