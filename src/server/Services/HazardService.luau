--!strict
-- Owns each run's hazard timeline. Hazards are not parts on the server: clients draw them
-- from the replicated seed and start time (HazardView), and DamageService judges hits from
-- the same pure timeline. Each frame this service advances the wave, has ArenaService shape
-- the room (tiles and pillars are real server parts), then has DamageService judge hits.
--
-- Studio only: set the workspace attribute DebugStartWave (a number) before starting a run to
-- begin at that wave, for testing later rooms.
--
-- Player attributes it sets (read by HazardView):
--   HazardSeed     number, the run's wave seed
--   HazardStart    server time when wave 1 began
--   ChamberOrigin  Vector3, arena-local (0, 0, 0) of the run's chamber

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Hazards = require(ReplicatedStorage.Shared.Hazards)
local Loader = require(ReplicatedStorage.Shared.Loader)
local RunTypes = require(script.Parent.Parent.RunTypes)

type Run = RunTypes.Run
type HazardState = RunTypes.HazardState

local HazardService = { Name = "HazardService" }

local rng = Random.new()

function HazardService:Start()
	local SoloRunService = Loader.get("SoloRunService")
	local DamageService = Loader.get("DamageService")
	local ArenaService = Loader.get("ArenaService")
	RunService.Heartbeat:Connect(function()
		local now = workspace:GetServerTimeNow()
		for _, run: Run in SoloRunService:GetRuns() do
			if run.state == "Running" and run.hazard then
				HazardService:StepRun(run, now)
				ArenaService:StepRun(run, now)
				if run.state == "Running" then
					DamageService:CheckRun(run, now)
				end
			end
		end
	end)
end

-- Called before the client is told the run is Running, so the attributes arrive first.
function HazardService:BeginRun(run: Run)
	local seed = rng:NextInteger(1, 2 ^ 30)
	local start = workspace:GetServerTimeNow()
	local debugWave = workspace:GetAttribute("DebugStartWave")
	if RunService:IsStudio() and type(debugWave) == "number" and debugWave > 1 then
		-- shift the start into the past so the run opens at that wave
		local probe = Hazards.timeline(seed, 0)
		Hazards.plan(probe, math.floor(debugWave) - 1)
		start -= probe.starts[math.floor(debugWave)]
	end
	run.hazard = {
		seed = seed,
		timeline = Hazards.timeline(seed, start),
		wave = 1,
		floor = Hazards.newFloorView(),
	}
	local player = run.player
	player:SetAttribute("ChamberOrigin", run.chamber.origin)
	player:SetAttribute("HazardSeed", seed)
	player:SetAttribute("HazardStart", start)
	player:SetAttribute("Wave", 1)
end

function HazardService:StepRun(run: Run, now: number)
	local state = run.hazard :: HazardState
	local w = Hazards.waveAt(state.timeline, now)
	if w ~= state.wave then
		state.wave = w
		run.player:SetAttribute("Wave", w)
	end
end

function HazardService:StopRun(run: Run)
	if not run.hazard then
		return
	end
	run.hazard = nil
	local player = run.player
	player:SetAttribute("HazardSeed", nil)
	player:SetAttribute("HazardStart", nil)
end

return HazardService
