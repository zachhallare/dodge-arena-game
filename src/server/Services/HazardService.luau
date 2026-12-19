--!strict
-- Spawns and moves every hazard on the server from the wave plan, using pooled parts.
-- After moving a run's hazards each frame it asks DamageService to judge hits.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)
local Geometry = require(ReplicatedStorage.Shared.Geometry)
local Loader = require(ReplicatedStorage.Shared.Loader)
local Waves = require(ReplicatedStorage.Shared.Waves)
local ChamberBuilder = require(script.Parent.Parent.World.ChamberBuilder)
local HazardPool = require(script.Parent.Parent.World.HazardPool)
local RunTypes = require(script.Parent.Parent.RunTypes)

type Run = RunTypes.Run
type ActiveHazard = RunTypes.ActiveHazard
type HazardState = RunTypes.HazardState

local HazardService = { Name = "HazardService" }

local N = Config.Chamber.GridSize
local L = Config.arenaSize()
local SCALE = Config.Damage.HitboxScale
local FLASH_TOGGLE = 0.2
local BLOCK_HIT_AFTER_LAND = 0.15

local rng = Random.new()

local function axisVector(e: Waves.Event): Vector3
	local d = e.dir :: number
	return if e.axis == "X" then Vector3.new(d, 0, 0) else Vector3.new(0, 0, d)
end

local function spawnHazard(run: Run, e: Waves.Event, now: number): ActiveHazard
	local chamber = run.chamber
	local a: ActiveHazard = { event = e, startedAt = now }
	if e.kind == "Ball" then
		a.part = HazardPool.acquire("Ball", chamber.hazards)
	elseif e.kind == "Laser" then
		a.part = HazardPool.acquire("Laser", chamber.hazards)
	elseif e.kind == "Block" then
		a.part = HazardPool.acquire("Block", chamber.hazards)
		a.shadow = HazardPool.acquire("Shadow", chamber.hazards)
	else
		local tiles = {}
		for cz = 1, N do
			for cx = 1, N do
				if Waves.ringOf(cx, cz) == e.ring then
					table.insert(tiles, Waves.cellIndex(cx, cz))
				end
			end
		end
		a.tiles = tiles
	end
	return a
end

local function releaseHazard(a: ActiveHazard)
	local kind = a.event.kind
	if a.part and (kind == "Ball" or kind == "Laser" or kind == "Block") then
		HazardPool.release(kind, a.part)
	end
	if a.shadow then
		HazardPool.release("Shadow", a.shadow)
	end
	a.part, a.shadow, a.hit = nil, nil, nil
end

-- Move one hazard to `tau` seconds into its life and refresh its hit volume.
local function updateHazard(run: Run, a: ActiveHazard, tau: number)
	local e = a.event
	local c = run.chamber
	if e.kind == "Ball" then
		local r = Config.Hazards.Ball.Diameter / 2
		local x, z = Waves.ballPosition(e, tau)
		local pos = ChamberBuilder.toWorld(c, x, r, z)
		local dist = (e.speed :: number) * tau
		local angle = dist / r
		local spin = if e.axis == "X"
			then CFrame.Angles(0, 0, -(e.dir :: number) * angle)
			else CFrame.Angles((e.dir :: number) * angle, 0, 0)
		local part = a.part :: BasePart
		part.CFrame = CFrame.new(pos) * spin
		a.hit = { sphere = { pos = pos, radius = r * SCALE }, knock = axisVector(e), source = pos }
	elseif e.kind == "Laser" then
		local lc = Config.Hazards.Laser
		local p = Waves.laserPosition(e, tau)
		local half = lc.Thickness / 2
		local pos, box
		if e.axis == "X" then
			pos = ChamberBuilder.toWorld(c, p, lc.Height, L / 2)
			box = Geometry.box(pos.X, pos.Y, pos.Z, half * SCALE, half * SCALE, L / 2 + 2)
		else
			pos = ChamberBuilder.toWorld(c, L / 2, lc.Height, p)
			box = Geometry.box(pos.X, pos.Y, pos.Z, L / 2 + 2, half * SCALE, half * SCALE)
		end
		local part = a.part :: BasePart
		part.CFrame = if e.axis == "X" then CFrame.new(pos) else CFrame.new(pos) * CFrame.Angles(0, math.rad(90), 0)
		a.hit = { box = box, knock = axisVector(e), source = pos }
	elseif e.kind == "Block" then
		local bc = Config.Hazards.Block
		local phase, bottom = Waves.blockState(e, tau)
		local x, z = Waves.cellCenter(e.cx :: number), Waves.cellCenter(e.cz :: number)
		local pos = ChamberBuilder.toWorld(c, x, bottom + bc.BlockHeight / 2, z)
		local part = a.part :: BasePart
		local shadow = a.shadow :: BasePart
		part.CFrame = CFrame.new(pos)
		if phase == "Warn" then
			local pulse = 0.25 + 0.35 * (0.5 + 0.5 * math.sin(tau * 12))
			shadow.Transparency = pulse
			shadow.CFrame = CFrame.new(ChamberBuilder.toWorld(c, x, 0.1, z))
		else
			shadow.CFrame = CFrame.new(0, -400, 0)
		end
		local lingerTau = tau - (e.warn :: number) - bc.FallSeconds
		if phase == "Fall" or (phase == "Linger" and lingerTau < BLOCK_HIT_AFTER_LAND) then
			local size = part.Size
			local box = Geometry.box(pos.X, pos.Y, pos.Z, size.X / 2, size.Y / 2, size.Z / 2)
			a.hit = { box = Geometry.scaleBox(box, SCALE), knock = Vector3.new(1, 0, 0), source = pos }
		else
			a.hit = nil
		end
	else
		-- Crumble: flash the ring, then drop it for the rest of the run
		local tiles = a.tiles :: { number }
		if tau < Config.Floor.FlashSeconds then
			local on = math.floor(tau / FLASH_TOGGLE) % 2 == 0
			for _, i in tiles do
				ChamberBuilder.setTile(c, i, "Flash", on)
			end
		end
	end
end

local function finishHazard(run: Run, a: ActiveHazard)
	if a.event.kind == "Crumble" then
		for _, i in a.tiles :: { number } do
			ChamberBuilder.setTile(run.chamber, i, "Gone")
		end
	end
	releaseHazard(a)
end

local function newPlan(state: HazardState)
	state.plan = Waves.generate(state.wave, state.seed)
	state.nextEvent = 1
end

function HazardService:Init()
	HazardPool.init()
end

function HazardService:Start()
	local SoloRunService = Loader.get("SoloRunService")
	local DamageService = Loader.get("DamageService")
	RunService.Heartbeat:Connect(function()
		local now = os.clock()
		for _, run: Run in SoloRunService:GetRuns() do
			if run.state == "Running" and run.hazard then
				HazardService:StepRun(run, now)
				if run.state == "Running" then
					DamageService:CheckRun(run, now)
				end
			end
		end
	end)
end

function HazardService:BeginRun(run: Run)
	local seed = rng:NextInteger(1, 2 ^ 30)
	local state: HazardState = {
		seed = seed,
		wave = 1,
		plan = Waves.generate(1, seed),
		waveStart = os.clock(),
		nextEvent = 1,
		active = {},
	}
	run.hazard = state
	run.player:SetAttribute("Wave", 1)
end

function HazardService:StepRun(run: Run, now: number)
	local state = run.hazard :: HazardState

	-- Advance waves (keeps timing continuous across wave boundaries)
	while now - state.waveStart >= state.plan.duration do
		state.waveStart += state.plan.duration
		state.wave += 1
		newPlan(state)
		run.player:SetAttribute("Wave", state.wave)
	end

	-- Spawn due events
	local elapsed = now - state.waveStart
	local events = state.plan.events
	while state.nextEvent <= #events and events[state.nextEvent].t <= elapsed do
		local e = events[state.nextEvent]
		table.insert(state.active, spawnHazard(run, e, state.waveStart + e.t))
		state.nextEvent += 1
	end

	-- Move or retire active hazards
	local i = 1
	while i <= #state.active do
		local a = state.active[i]
		local tau = now - a.startedAt
		if tau >= Waves.lifetime(a.event) then
			finishHazard(run, a)
			table.remove(state.active, i)
		else
			updateHazard(run, a, tau)
			i += 1
		end
	end
end

function HazardService:StopRun(run: Run)
	local state = run.hazard
	if not state then
		return
	end
	for _, a in state.active do
		releaseHazard(a)
	end
	table.clear(state.active)
	run.hazard = nil
end

return HazardService
