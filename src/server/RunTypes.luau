--!strict
-- Shared server-side types for a run. Phase 2's RoundService will reuse HazardState
-- with a run that holds many players.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Geometry = require(ReplicatedStorage.Shared.Geometry)
local Waves = require(ReplicatedStorage.Shared.Waves)
local ChamberBuilder = require(script.Parent.World.ChamberBuilder)

-- Current hit volume of an active hazard (already shrunk by HitboxScale).
export type HitVolume = {
	sphere: { pos: Vector3, radius: number }?,
	box: Geometry.Box?,
	knock: Vector3, -- unit push direction when there is no better one
	source: Vector3, -- hazard centre, used to push the player away from it
}

export type ActiveHazard = {
	event: Waves.Event,
	startedAt: number, -- os.clock() when the event began
	part: BasePart?,
	shadow: BasePart?,
	hit: HitVolume?, -- nil when this hazard cannot hurt right now
	tiles: { number }?, -- Crumble: tile indices in the ring
}

export type HazardState = {
	seed: number,
	wave: number,
	plan: Waves.WavePlan,
	waveStart: number, -- os.clock()
	nextEvent: number,
	active: { ActiveHazard },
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
	invulnUntil: number,
	hazard: HazardState?,
	result: RunResult?, -- set at the moment of death
}

return {}
