--!strict
-- Draws the local player's hazards from the run's timeline at the current server time,
-- using the seed, start time and chamber origin the server replicates as attributes.
-- The server judges hits from the same timeline, rewound by this player's delay, so what
-- the player sees here is what counts. Purely visual: nothing here decides a hit.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Hazards = require(ReplicatedStorage.Shared.Hazards)
local Waves = require(ReplicatedStorage.Shared.Waves)
local Config = require(ReplicatedStorage.Shared.Config)
local HazardPool = require(script.Parent.Parent.World.HazardPool)

local HazardView = { Name = "HazardView" }

type Shown = {
	kind: HazardPool.PoolKind,
	part: BasePart,
	shadow: BasePart?,
	frame: number, -- last frame this hazard was active
}

local player = Players.LocalPlayer
local folder: Folder

local timeline: Hazards.Timeline? = nil
local shown: { [Waves.Event]: Shown } = {}
local frozenAt: number? = nil
local frame = 0
local generating = false

local PARK = CFrame.new(0, -400, 0)
local ROTATE_Z = CFrame.Angles(0, math.rad(90), 0)

local function release(s: Shown)
	HazardPool.release(s.kind, s.part)
	if s.shadow then
		HazardPool.release("Shadow", s.shadow)
	end
end

local function clear()
	for _, s in shown do
		release(s)
	end
	table.clear(shown)
	timeline = nil
	frozenAt = nil
end

local function show(e: Waves.Event): Shown
	local kind: HazardPool.PoolKind = if e.kind == "Ball" then "Ball" elseif e.kind == "Laser" then "Laser" else "Block"
	local s: Shown = { kind = kind, part = HazardPool.acquire(kind, folder), frame = frame }
	if kind == "Block" then
		s.shadow = HazardPool.acquire("Shadow", folder)
	end
	shown[e] = s
	return s
end

local function setLength(part: BasePart, length: number)
	local size = part.Size
	if math.abs(size.Z - length) > 0.01 then
		part.Size = Vector3.new(size.X, size.Y, length)
	end
end

local function place(s: Shown, e: Waves.Event, tau: number, origin: Vector3)
	local x, y, z = Hazards.centerAt(e, tau)
	local pos = origin + Vector3.new(x, y, z)
	if e.kind == "Ball" then
		local r = Config.Hazards.Ball.Diameter / 2
		-- roll about the axis across the direction of travel
		local x2, z2 = Waves.ballPosition(e, tau + 0.05)
		local move = Vector3.new(x2 - x, 0, z2 - z)
		local spin = CFrame.identity
		if move.Magnitude > 1e-3 then
			spin = CFrame.fromAxisAngle(Vector3.new(0, 1, 0):Cross(move.Unit), Waves.ballDistance(e, tau) / r)
		end
		s.part.CFrame = CFrame.new(pos) * spin
	elseif e.kind == "Laser" then
		if e.path == "Spin" then
			local x1, z1, x2, z2 = Hazards.spinSegment(e, tau)
			local dir = Vector3.new(x2 - x1, 0, z2 - z1)
			setLength(s.part, dir.Magnitude)
			s.part.CFrame = CFrame.lookAt(pos, pos + dir)
		else
			local lo, hi = Hazards.laserSpan(e, Waves.laserPosition(e, tau))
			setLength(s.part, math.max(0.05, hi - lo))
			s.part.CFrame = if e.axis == "X" then CFrame.new(pos) else CFrame.new(pos) * ROTATE_Z
		end
	else
		s.part.CFrame = CFrame.new(pos)
		local shadow = s.shadow :: BasePart
		if Waves.blockState(e, tau) == "Warn" then
			shadow.Transparency = 0.25 + 0.35 * (0.5 + 0.5 * math.sin(tau * 12))
			shadow.CFrame = CFrame.new(origin + Vector3.new(x, 0.1, z))
		else
			shadow.CFrame = PARK
		end
	end
end

local function render()
	local state = player:GetAttribute("RunState")
	local seed = player:GetAttribute("HazardSeed")
	local start = player:GetAttribute("HazardStart")
	local origin = player:GetAttribute("ChamberOrigin")
	local live = state == "Running" or state == "Dead"
	if not (live and type(seed) == "number" and type(start) == "number" and typeof(origin) == "Vector3") then
		if timeline then
			clear()
		end
		return
	end

	local tl = timeline
	if not tl or tl.seed ~= seed or tl.start ~= start then
		clear()
		tl = Hazards.timeline(seed, start)
		timeline = tl
	end
	local t = workspace:GetServerTimeNow()
	if state == "Dead" then
		-- Freeze where the player saw them at the moment of death
		frozenAt = frozenAt or t
		t = frozenAt :: number
	end
	local timelineNow = tl :: Hazards.Timeline

	frame += 1
	local w, waveStart = Hazards.waveAt(timelineNow, t)
	for _, e in timelineNow.plans[w].events do
		local tau = t - waveStart - e.t
		if tau < 0 then
			break -- events are sorted by start time
		end
		if e.kind ~= "Crumble" and tau < Waves.lifetime(e) then
			local s = shown[e] or show(e)
			s.frame = frame
			place(s, e, tau, origin)
		end
	end
	for e, s in shown do
		if s.frame ~= frame then
			release(s)
			shown[e] = nil
		end
	end

	-- Build the next wave's plan ahead of time, off the frame that needs it
	if not generating and not Hazards.hasPlan(timelineNow, w + 1) then
		generating = true
		task.defer(function()
			if timeline == timelineNow then
				Hazards.plan(timelineNow, w + 1)
			end
			generating = false
		end)
	end
end

-- The live run's timeline and the server time it is drawn at; nil once the player has died.
function HazardView:Current(): (Hazards.Timeline?, number)
	if frozenAt then
		return nil, frozenAt
	end
	return timeline, workspace:GetServerTimeNow()
end

function HazardView:Init()
	HazardPool.init()
	folder = Instance.new("Folder")
	folder.Name = "LocalHazards"
	folder.Parent = workspace
end

function HazardView:Start()
	RunService.PreRender:Connect(render)
end

return HazardView
