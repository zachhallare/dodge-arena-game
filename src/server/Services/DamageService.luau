--!strict
-- Decides every hit and fall on the server from replicated character positions and
-- server-side hazard volumes. Never uses Touched events or anything the client reports.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Geometry = require(ReplicatedStorage.Shared.Geometry)
local Loader = require(ReplicatedStorage.Shared.Loader)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local ChamberBuilder = require(script.Parent.Parent.World.ChamberBuilder)
local RunTypes = require(script.Parent.Parent.RunTypes)

type Run = RunTypes.Run
type HitVolume = RunTypes.HitVolume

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

local function hits(volume: HitVolume, body: Geometry.Box): boolean
	local s = volume.sphere
	if s then
		return Geometry.sphereOverlapsBox(s.pos.X, s.pos.Y, s.pos.Z, s.radius, body)
	end
	local b = volume.box
	return b ~= nil and Geometry.boxesOverlap(b, body)
end

local function knockDirection(volume: HitVolume, rootPos: Vector3): Vector3
	local away = Vector3.new(rootPos.X - volume.source.X, 0, rootPos.Z - volume.source.Z)
	local dir = if away.Magnitude > 0.1 then away.Unit + volume.knock * 0.5 else volume.knock
	dir = Vector3.new(dir.X, 0, dir.Z)
	return if dir.Magnitude > 0.01 then dir.Unit else Vector3.new(1, 0, 0)
end

function DamageService:Init()
	knockbackRemote = Remotes.get("Knockback")
end

function DamageService:Start()
	SoloRunService = Loader.get("SoloRunService")
end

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

	if now < run.invulnUntil then
		return
	end

	local hazard = run.hazard
	if not hazard then
		return
	end
	local body = bodyBox(root, humanoid)
	for _, a in hazard.active do
		local volume = a.hit
		if volume and hits(volume, body) then
			run.hearts -= 1
			run.invulnUntil = now + Config.Damage.IFrameSeconds
			run.player:SetAttribute("Hearts", run.hearts)
			run.player:SetAttribute("InvulnerableUntil", workspace:GetServerTimeNow() + Config.Damage.IFrameSeconds)
			local lethal = run.hearts <= 0
			knockbackRemote:FireClient(
				run.player,
				knockDirection(volume, pos),
				if lethal then Config.Damage.DeathKnockbackSpeed else Config.Damage.KnockbackSpeed,
				if lethal then Config.Damage.DeathKnockbackUp else Config.Damage.KnockbackUp
			)
			if lethal then
				SoloRunService:EndRun(run, "OutOfHearts")
			end
			return
		end
	end
end

return DamageService
