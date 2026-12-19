--!strict
-- Shapes each run's chamber to match its timeline: rotating layouts (Open Square, Pillar
-- Room, Donut Ring, Islands), the room-change transition, crumbling rings and sinking
-- islands. The room's state is a pure function of the timeline (Hazards.floorAt), so the
-- server and every client agree on it; this service moves the real tile and pillar parts
-- (and the neon trim) to match. Players fall for real when a tile under them drops, and
-- DamageService ends the run when they do.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Hazards = require(ReplicatedStorage.Shared.Hazards)
local ChamberBuilder = require(script.Parent.Parent.World.ChamberBuilder)
local RunTypes = require(script.Parent.Parent.RunTypes)

type Run = RunTypes.Run

local ArenaService = { Name = "ArenaService" }

-- Called by HazardService every frame of a running run, before hits are judged.
function ArenaService:StepRun(run: Run, now: number)
	local state = run.hazard
	if not state then
		return
	end
	Hazards.floorAt(state.timeline, now, state.floor)
	ChamberBuilder.applyFloor(run.chamber, state.floor)
end

return ArenaService
