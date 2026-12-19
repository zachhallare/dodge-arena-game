--!strict
-- Decides every hit and fall on the server from replicated character positions and the
-- pure hazard timeline. Never uses Touched events or anything the client reports.
--
-- Lag compensation: the server sees a character `run.rewind` seconds late (Roblox's own
-- buffering plus half the ping it measures itself), while the client draws hazards at the
-- current server time. So a hit is judged against where the hazards were that long ago,
-- which is where they were on the player's screen when the character stood there.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)
local Geometry = require(ReplicatedStorage.Shared.Geometry)
local Hazards = require(ReplicatedStorage.Shared.Hazards)
local Loader = require(ReplicatedStorage.Shared.Loader)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local ChamberBuilder = require(script.Parent.Parent.World.ChamberBuilder)
local RunTypes = require(script.Parent.Parent.RunTypes)

type Run = RunTypes.Run

local DamageService = { Name = "DamageService" }

local knockbackRemote: RemoteEvent
local SoloRunService: any

local L = Config.arenaSize()

local function bodyBox(root: BasePart, humanoid: Humanoid): Geometry.Box
	local p = root.Position
	local feet = p.Y - humanoid.HipHeight - root.Size.Y / 2
	local top = p.Y + Config.Damage.BodyHeadOffset
	local hw = Config.Damage.BodyHalfWidth
	return {
		minX = p.X - hw,
		maxX = p.X + hw,
		minY = feet,
		maxY = top,
		minZ = p.Z - hw,
		maxZ = p.Z + hw,
	}
end

-- Body box in the chamber's arena-local coordinates, to match the timeline.
local function toLocal(b: Geometry.Box, origin: Vector3): Geometry.Box
	return {
		minX = b.minX - origin.X,
		maxX = b.maxX - origin.X,
		minY = b.minY - origin.Y,
		maxY = b.maxY - origin.Y,
		minZ = b.minZ - origin.Z,
		maxZ = b.maxZ - origin.Z,
	}
end

local function knockDirection(hit: Hazards.Hit, localPos: Vector3): Vector3
	local knock = Vector3.new(hit.knockX, 0, hit.knockZ)
	local away = Vector3.new(localPos.X - hit.x, 0, localPos.Z - hit.z)
	local dir = if away.Magnitude > 0.1 then away.Unit + knock * 0.5 else knock
	dir = Vector3.new(dir.X, 0, dir.Z)
	return if dir.Magnitude > 0.01 then dir.Unit else Vector3.new(1, 0, 0)
end

function DamageService:Init()
	knockbackRemote = Remotes.get("Knockback")
end

function DamageService:Start()
	SoloRunService = Loader.get("SoloRunService")
end

-- `now` is the current server time (workspace:GetServerTimeNow()).
function DamageService:CheckRun(run: Run, now: number)
	local character = run.player.Character
	if not character then
		return
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not (root and root:IsA("BasePart") and humanoid) then
		return
	end
	local pos = root.Position

	-- Falling off ends the run at once
	local center = ChamberBuilder.center(run.chamber)
	local limit = L / 2 + Config.Damage.BoundsMargin
	if
		pos.Y < center.Y - Config.Damage.FallDepth
		or math.abs(pos.X - center.X) > limit
		or math.abs(pos.Z - center.Z) > limit
	then
		SoloRunService:EndRun(run, "Fell")
		return
	end

	-- Follow this player's ping smoothly, so one spike can't jump the rewind
	local target = Hazards.rewindSeconds(run.player:GetNetworkPing())
	run.rewind += (target - run.rewind) * Config.Lag.Smoothing

	if now < run.invulnUntil then
		return
	end
	-- Studio only: the workspace attribute DebugNoHits turns off hazard hits (falls still count)
	if RunService:IsStudio() and workspace:GetAttribute("DebugNoHits") == true then
		return
	end

	local hazard = run.hazard
	if not hazard then
		return
	end

	local origin = run.chamber.origin
	local hit = Hazards.hitAtTime(hazard.timeline, now - run.rewind, toLocal(bodyBox(root, humanoid), origin))
	if not hit then
		return
	end
	run.hearts -= 1
	run.invulnUntil = now + Config.Damage.IFrameSeconds
	run.player:SetAttribute("Hearts", run.hearts)
	run.player:SetAttribute("InvulnerableUntil", now + Config.Damage.IFrameSeconds)
	local lethal = run.hearts <= 0
	knockbackRemote:FireClient(
		run.player,
		knockDirection(hit, pos - origin),
		if lethal then Config.Damage.DeathKnockbackSpeed else Config.Damage.KnockbackSpeed,
		if lethal then Config.Damage.DeathKnockbackUp else Config.Damage.KnockbackUp
	)
	if lethal then
		SoloRunService:EndRun(run, "OutOfHearts")
	end
end

return DamageService
