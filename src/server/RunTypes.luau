--!strict
-- Shared server-side types for a run. Phase 2's RoundService will reuse HazardState
-- with a run that holds many players.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Hazards = require(ReplicatedStorage.Shared.Hazards)
local ChamberBuilder = require(script.Parent.World.ChamberBuilder)

-- Hazards are not parts on the server: it judges hits from the pure timeline
-- (Hazards.luau), and each client draws them from the same timeline.
export type HazardState = {
	seed: number,
	timeline: Hazards.Timeline,
	wave: number, -- wave running now (for the HUD and results)
	floor: Hazards.FloorView, -- scratch for the room's state each frame (ArenaService)
}

-- Dying: the server has already decided the death and final time; the run is only
-- kept for the visual death moment (hazards frozen) before cleanup.
export type RunState = "Countdown" | "Running" | "Dying" | "Ended"

export type RunResult = {
	survived: number,
	best: number,
	wave: number,
	isNewBest: boolean,
	reason: string,
}

export type Run = {
	player: Player,
	chamber: ChamberBuilder.Chamber,
	state: RunState,
	startedAt: number, -- os.clock() when Running began
	hearts: number,
	invulnUntil: number, -- server time
	rewind: number, -- seconds the server rewinds hazards when judging this player (smoothed)
	hazard: HazardState?,
	result: RunResult?, -- set at the moment of death
}

return {}
