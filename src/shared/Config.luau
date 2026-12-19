--!strict
-- Every tunable number for Survive the Lab lives here.
-- Pure data: no Roblox APIs, so Lune tests can require it directly.

export type Range = { Start: number, End: number }

local Config = {}

Config.Player = {
	WalkSpeed = 16,
	JumpPower = 50,
	Gravity = 196.2, -- workspace.Gravity default; used to compute jump height
	Hearts = 3,
}

Config.Run = {
	CountdownSeconds = 3,
	StartCooldownSeconds = 2, -- server ignores StartRun requests closer together than this
	PadResendSeconds = 2.5, -- client re-sends intent this often while standing on the pad (> cooldown)
	PlayAgainWindowSeconds = 60, -- Play Again works from anywhere for this long after a run
	PadGraceSeconds = 0.6, -- server keeps re-checking the pad this long (its view of the player lags)
	DeathSeconds = 2.5, -- visual "death moment" in the chamber before the lobby and results
}

-- Client-only "blast door" transition that covers teleports between lobby and chamber.
Config.Transition = {
	CloseSeconds = 0.3, -- doors slide shut
	OpenSeconds = 0.45, -- doors slide open
	MinHoldSeconds = 0.35, -- stay shut at least this long after the teleport (covers the camera snap)
	MaxHoldSeconds = 2.5, -- open anyway if the server never answers or the new position never arrives
}

Config.Lobby = {
	Origin = { x = 0, y = 0, z = 0 },
	RoomSize = 80,
	PadOffset = { x = 0, z = -22 }, -- pad position relative to lobby origin
	SpawnOffset = { x = 0, z = 22 }, -- across the room from the pad, with open floor behind for the camera
	PadSize = 10,
	PadCheckHeight = 8, -- studs above the pad the root may be and still count as "on it"
	PadMargin = 1, -- extra tolerance around the pad edge (server check)
}

Config.Chamber = {
	GridSize = 9, -- tiles per side
	TileSize = 8, -- studs per tile
	TileGap = 0.3,
	TileThickness = 2,
	Height = 100, -- Y of the chamber floor surface
	Spacing = 400, -- distance between chamber slots along X
	MaxSlots = 64,
}

Config.Floor = {
	-- Outer rings crumble in the last wave of a layout's turn (ring 1 = outermost) and come
	-- back at the next room change. Entry n = rings that crumble on the nth trip round the
	-- layout order; later trips use the last entry. Capped per layout (Layouts.crumbleRings).
	RingsByLoop = { 1, 2, 3 },
	FlashSeconds = 2.5, -- warning flash before a ring crumbles or an island sinks
	SinkSeconds = 0.6, -- a crumbling tile slides down out of sight this fast
	FlashToggleSeconds = 0.2, -- warning tiles swap colour this often
	MinSafeSide = 3, -- the centre square of at least this many tiles never crumbles
}

-- Rotating arenas: the chamber reshapes in place every WavesPerLayout waves, in Order.
Config.Arena = {
	WavesPerLayout = 2,
	Order = { "Open", "Pillars", "Donut", "Islands" },
	-- Room change: hazards pause for FlashSeconds + MoveSeconds at the start of the wave.
	FlashSeconds = 2.5, -- tiles that will vanish flash red, alarm sounds
	MoveSeconds = 1.5, -- tiles sink or rise and pillars slide, with a rumble and camera shake
	DropDepth = 30, -- studs a tile travels below the floor when it sinks
	ShakeStuds = 0.35, -- camera shake strength while the room moves
	Pillars = {
		-- Cells (cx, cz) holding a pillar. Pillars block movement, balls and lasers.
		Cells = { { 3, 3 }, { 7, 3 }, { 3, 7 }, { 7, 7 }, { 5, 5 } },
		Height = 14, -- well above jump height, so nobody can stand on one
		Inset = 0.6, -- pillar side = TileSize - Inset
	},
	Donut = {
		PitSide = 3, -- tiles across the death pit in the centre (odd)
		BallLapFraction = 0.5, -- a ring ball travels this fraction of a lap
		BallRiseSeconds = 0.8, -- it rises out of the floor first (harmless while rising)
		LaserTipSpeed = { Start = 11, End = 18 } :: Range, -- studs/s at the arena edge
		LaserTurns = 0.5, -- a spinning laser sweeps this fraction of a full turn
	},
	Islands = {
		EdgeDepth = 2, -- tiles deep for each outer island; the centre island fills the middle
		Gap = 4, -- studs between islands (about half a running jump)
		SinkInterval = 9, -- seconds between island sinks within a wave
		SunkSeconds = 5, -- how long a sunk island stays down before it rises again
		RiseSeconds = 1.5,
	},
}

Config.Waves = {
	MinDuration = 20,
	MaxDuration = 30,
	-- The first EarlyWaves waves are shorter, so the opening minute ramps quickly.
	EarlyWaves = 3,
	EarlyMinDuration = 15,
	EarlyMaxDuration = 20,
	GraceSeconds = 1.5, -- quiet time at the start of each wave
	RampWaves = 5, -- intensity goes from 0 at wave 1 to 1 at wave 1 + RampWaves
	EventInterval = { Start = 1.6, End = 0.9 } :: Range,
	BurstCount = { Start = 1, End = 3 } :: Range,
	OverdriveIntervalScale = 0.92, -- after the ramp, each extra wave shortens the interval by this factor
	MinEventInterval = 0.45,
	Unlock = { Ball = 1, Block = 1, Laser = 2 }, -- two types from wave 1, the third from wave 2
	-- The first events of every wave cycle through all unlocked types, so each one shows up early.
	Weights = { Ball = 4, Block = 4, Laser = 2 },
	MaxAttemptsPerEvent = 6,
}

Config.Hazards = {
	Ball = {
		Diameter = 6,
		Speed = { Start = 18, End = 30 } :: Range,
		EdgeMargin = 6, -- spawn this far outside the arena edge
	},
	Laser = {
		Height = 1.2, -- centre height above the floor
		Thickness = 0.5,
		Speed = { Start = 11, End = 20 } :: Range,
		EdgeMargin = 4,
	},
	Block = {
		Inset = 0.6, -- block footprint = TileSize - Inset
		BlockHeight = 6,
		DropHeight = 40,
		FallSeconds = 0.5,
		Warn = { Start = 1.3, End = 0.75 } :: Range,
		LingerSeconds = 1.2,
		HitAfterLandSeconds = 0.15, -- a landed block still hurts this long, then it is just an obstacle
	},
}

Config.Damage = {
	IFrameSeconds = 1,
	-- Hit zones are this fraction of each hazard's visible size. The server sees players
	-- 0.1-0.3 s late on mobile data, so a slightly smaller hit zone keeps near-dodges fair.
	HitboxScale = 0.8,
	FallDepth = 8, -- run ends when the root is this far below the floor
	BoundsMargin = 10, -- or this far outside the arena edge
	KnockbackSpeed = 38,
	KnockbackUp = 22,
	DeathKnockbackSpeed = 45, -- the final hit throws the character harder
	DeathKnockbackUp = 38,
	BodyHalfWidth = 1, -- server body box around the root part
	BodyHeadOffset = 2.5, -- top of the body box above the root centre
}

-- Lag compensation. Clients draw hazards at the current server time, but the server sees
-- each character late. So the server judges hits against hazards rewound by that delay:
--   rewind = BaseDelaySeconds + round-trip ping / 2, capped at MaxRewindSeconds.
Config.Lag = {
	BaseDelaySeconds = 0.17, -- Roblox's own character buffering (measured: median 0.167 s with no lag)
	MaxRewindSeconds = 0.4, -- cap, so a very laggy connection can't dodge much by being late
	Smoothing = 0.05, -- per server frame: how fast the rewind follows ping changes
}

Config.Audio = {
	-- Ships with the Roblox client, so no upload is needed.
	DeathSound = "rbxasset://sounds/electronicpingshort.wav",
	DeathVolume = 0.8,
	-- Pro Sound Effects clips from the Creator Store, free for any experience.
	AlarmSound = "rbxassetid://9118781307", -- sci-fi siren during a room change
	AlarmVolume = 0.5,
	RumbleSound = "rbxassetid://9116623943", -- heavy metal drag while the room moves
	RumbleVolume = 0.9,
}

Config.SafePath = {
	StepSeconds = 0.5,
	MinReachableCells = 1,
}

-- Derived helpers -----------------------------------------------------------

function Config.arenaSize(): number
	return Config.Chamber.GridSize * Config.Chamber.TileSize
end

function Config.jumpHeight(): number
	local v = Config.Player.JumpPower
	return v * v / (2 * Config.Player.Gravity)
end

function Config.maxCrumbleRings(): number
	return math.floor((Config.Chamber.GridSize - Config.Floor.MinSafeSide) / 2)
end

-- Seconds hazards stay paused at the start of a wave that changes the room.
function Config.roomChangeSeconds(): number
	return Config.Arena.FlashSeconds + Config.Arena.MoveSeconds
end

-- Horizontal distance of a jump at walk speed (studs).
function Config.jumpDistance(): number
	return Config.Player.WalkSpeed * 2 * Config.Player.JumpPower / Config.Player.Gravity
end

return Config
