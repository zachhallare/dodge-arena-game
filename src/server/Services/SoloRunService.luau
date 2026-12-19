--!strict
-- Owns solo runs: validates StartRun intent, allocates a chamber, runs the countdown,
-- keeps the authoritative timer, ends runs and reports results.
--
-- Player attributes (read-only for clients):
--   RunState            "Idle" | "Countdown" | "Running" | "Dead" | "Results"
--   DeathTime           survival seconds, decided by the server at the moment of death
--   DeathReason         "Fell" | "OutOfHearts"
--   CountdownEndsAt     server time (workspace:GetServerTimeNow())
--   RunStartedAt        server time
--   Hearts, Wave        numbers
--   InvulnerableUntil   server time
--   HazardSeed, HazardStart, ChamberOrigin   set by HazardService so clients can draw hazards

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Loader = require(ReplicatedStorage.Shared.Loader)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local ChamberBuilder = require(script.Parent.Parent.World.ChamberBuilder)
local LobbyBuilder = require(script.Parent.Parent.World.LobbyBuilder)
local RunTypes = require(script.Parent.Parent.RunTypes)

type Run = RunTypes.Run

export type EndReason = "Fell" | "OutOfHearts" | "Reset" | "Left"

local SoloRunService = { Name = "SoloRunService" }

local runs: { [Player]: Run } = {}
local lastRequest: { [Player]: number } = {}
local resultsAt: { [Player]: number } = {}
local sessionBest: { [Player]: number } = {}
local waitingForPad: { [Player]: boolean } = {}

local lobby: LobbyBuilder.Lobby
local runEndedRemote: RemoteEvent
local HazardService: any

local function getAlive(player: Player): (Model?, Humanoid?, BasePart?)
	local character = player.Character
	if not character then
		return nil, nil, nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart")
	if humanoid and humanoid.Health > 0 and root and root:IsA("BasePart") then
		return character, humanoid, root
	end
	return nil, nil, nil
end

local function setMovement(humanoid: Humanoid, enabled: boolean)
	humanoid.UseJumpPower = true
	humanoid.WalkSpeed = if enabled then Config.Player.WalkSpeed else 0
	humanoid.JumpPower = if enabled then Config.Player.JumpPower else 0
end

local function isOnPad(root: BasePart): boolean
	local cfg = Config.Lobby
	local pad = lobby.pad.Position
	local half = cfg.PadSize / 2 + cfg.PadMargin
	local p = root.Position
	local padTop = pad.Y + lobby.pad.Size.Y / 2
	return math.abs(p.X - pad.X) <= half
		and math.abs(p.Z - pad.Z) <= half
		and p.Y >= padTop
		and p.Y <= padTop + cfg.PadCheckHeight
end

local function setState(player: Player, state: string)
	player:SetAttribute("RunState", state)
end

local function beginRunning(run: Run)
	if run.state ~= "Countdown" or runs[run.player] ~= run then
		return
	end
	local _, humanoid = getAlive(run.player)
	if not humanoid then
		SoloRunService:EndRun(run, "Reset")
		return
	end
	run.state = "Running"
	run.startedAt = os.clock()
	HazardService:BeginRun(run) -- sets the hazard attributes before clients see "Running"
	run.player:SetAttribute("RunStartedAt", workspace:GetServerTimeNow())
	setState(run.player, "Running")
	setMovement(humanoid, true)
end

local function onStartRun(player: Player)
	local now = os.clock()
	local last = lastRequest[player]
	if last and now - last < Config.Run.StartCooldownSeconds then
		return
	end
	lastRequest[player] = now

	if runs[player] then
		return
	end
	local character, humanoid, root = getAlive(player)
	if not (character and humanoid and root) then
		return
	end
	local shownAt = resultsAt[player]
	local playAgain = shownAt ~= nil and now - shownAt <= Config.Run.PlayAgainWindowSeconds
	if not (isOnPad(root) or playAgain) then
		-- The server sees the character a few tenths of a second late, so a request sent the
		-- moment the client touches the pad usually arrives "early". Keep checking the
		-- server-side position for a short grace window before rejecting.
		if waitingForPad[player] then
			return
		end
		waitingForPad[player] = true
		local deadline = os.clock() + Config.Run.PadGraceSeconds
		local onPad = false
		while os.clock() < deadline and player.Parent do
			task.wait()
			if runs[player] then
				break
			end
			character, humanoid, root = getAlive(player)
			if not (character and humanoid and root) then
				break
			end
			if isOnPad(root) then
				onPad = true
				break
			end
		end
		waitingForPad[player] = nil
		if not (onPad and character and humanoid and root) or runs[player] or not player.Parent then
			return
		end
	end

	character, humanoid, root = getAlive(player)
	if not (character and humanoid and root) then
		return
	end

	local chamber = ChamberBuilder.acquire()
	if not chamber then
		warn("[SoloRunService] no free chamber slots")
		return
	end
	resultsAt[player] = nil

	local run: Run = {
		player = player,
		chamber = chamber,
		state = "Countdown",
		startedAt = 0,
		hearts = Config.Player.Hearts,
		invulnUntil = 0,
		rewind = Config.Lag.BaseDelaySeconds,
		hazard = nil,
	}
	runs[player] = run

	player:SetAttribute("Hearts", run.hearts)
	player:SetAttribute("Wave", 1)
	player:SetAttribute("RunStartedAt", nil)
	player:SetAttribute("CountdownEndsAt", workspace:GetServerTimeNow() + Config.Run.CountdownSeconds)
	setState(player, "Countdown")

	setMovement(humanoid, false)
	root.AssemblyLinearVelocity = Vector3.zero
	character:PivotTo(CFrame.new(ChamberBuilder.center(chamber) + Vector3.new(0, 4, 0)))

	task.delay(Config.Run.CountdownSeconds, beginRunning, run)
end

function SoloRunService:Init()
	lobby = LobbyBuilder.build()
	runEndedRemote = Remotes.get("RunEnded")
	Remotes.get("Knockback")
	Remotes.get("StartRun").OnServerEvent:Connect(onStartRun)
end

function SoloRunService:Start()
	HazardService = Loader.get("HazardService")

	local function onCharacter(character: Model)
		local humanoid = character:WaitForChild("Humanoid", 10)
		if humanoid and humanoid:IsA("Humanoid") then
			setMovement(humanoid, true)
		end
	end

	local function onPlayer(player: Player)
		setState(player, "Idle")
		player.CharacterAdded:Connect(function(character)
			onCharacter(character)
		end)
		player.CharacterRemoving:Connect(function()
			local run = runs[player]
			if run then
				SoloRunService:EndRun(run, "Reset")
			end
		end)
		if player.Character then
			onCharacter(player.Character)
		end
	end

	Players.PlayerAdded:Connect(onPlayer)
	for _, p in Players:GetPlayers() do
		task.spawn(onPlayer, p)
	end
	Players.PlayerRemoving:Connect(function(player)
		local run = runs[player]
		if run then
			SoloRunService:EndRun(run, "Left")
		end
		lastRequest[player] = nil
		resultsAt[player] = nil
		sessionBest[player] = nil
	end)
end

function SoloRunService:GetRuns(): { [Player]: Run }
	return runs
end

-- Clean up a run. With a result, the player goes back to the lobby and sees results;
-- without one (they left), only the chamber and hazards are released.
local function finishRun(run: Run, result: RunTypes.RunResult?)
	if run.state == "Ended" then
		return
	end
	local player = run.player
	run.state = "Ended"
	if runs[player] == run then
		runs[player] = nil
	end
	HazardService:StopRun(run)
	ChamberBuilder.release(run.chamber)
	if not result then
		return
	end

	local character, humanoid = getAlive(player)
	if character and humanoid then
		setMovement(humanoid, true)
		local root = character:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") then
			root.Anchored = false
			root.AssemblyLinearVelocity = Vector3.zero
		end
		character:PivotTo(lobby.spawn.CFrame + Vector3.new(0, 4, 0))
	end

	resultsAt[player] = os.clock()
	setState(player, "Results")
	runEndedRemote:FireClient(player, result.survived, result.best, result.wave, result.isNewBest, result.reason)
end

-- The server decides the death and the final time right here. Deaths in a running
-- run (fall, out of hearts) then get a short visual death moment before cleanup.
function SoloRunService:EndRun(run: Run, reason: EndReason)
	if run.state == "Ended" then
		return
	end
	if run.state == "Dying" then
		-- Already dead: leaving or resetting just skips the rest of the death moment
		finishRun(run, if reason == "Left" then nil else run.result)
		return
	end

	local player = run.player
	local wasRunning = run.state == "Running"
	local survived = if wasRunning then os.clock() - run.startedAt else 0
	local wave = if run.hazard then run.hazard.wave else 1

	if reason == "Left" then
		finishRun(run, nil)
		return
	end

	local best = sessionBest[player] or 0
	local isNewBest = survived > best
	if isNewBest then
		best = survived
		sessionBest[player] = best
	end
	local result: RunTypes.RunResult =
		{ survived = survived, best = best, wave = wave, isNewBest = isNewBest, reason = reason }

	if not wasRunning or reason == "Reset" then
		finishRun(run, result)
		return
	end

	-- Death moment: hazards freeze (HazardView stops their clock at "Dead"), the
	-- player can't move, and the client shows the banner. Purely visual.
	run.state = "Dying"
	run.result = result
	player:SetAttribute("DeathTime", survived)
	player:SetAttribute("DeathReason", reason)
	setState(player, "Dead")

	local character, humanoid = getAlive(player)
	if character and humanoid then
		setMovement(humanoid, false)
		local root = character:FindFirstChild("HumanoidRootPart")
		if reason == "Fell" and root and root:IsA("BasePart") then
			-- Freeze mid-fall so the character doesn't drop out of the world
			root.AssemblyLinearVelocity = Vector3.zero
			root.Anchored = true
		end
	end

	task.delay(Config.Run.DeathSeconds, function()
		if run.state == "Dying" then
			finishRun(run, run.result)
		end
	end)
end

return SoloRunService
