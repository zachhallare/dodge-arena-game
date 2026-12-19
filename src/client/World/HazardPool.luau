--!strict
-- Client-side hazard parts, reused across waves and runs. Parked parts sit outside the
-- world (no parent); nothing is created or destroyed per wave once the pool is warm.
-- Only this client sees them: HazardView draws them from the run's timeline.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Theme = require(ReplicatedStorage.Shared.Theme)

export type PoolKind = "Ball" | "Laser" | "Block" | "Shadow"

local HazardPool = {}

local WARM: { [PoolKind]: number } = { Ball = 12, Laser = 4, Block = 12, Shadow = 12 }
local PARK = CFrame.new(0, -400, 0)

local free: { [PoolKind]: { BasePart } } = { Ball = {}, Laser = {}, Block = {}, Shadow = {} }

local function make(kind: PoolKind): BasePart
	local tile = Config.Chamber.TileSize
	local L = Config.arenaSize()
	if kind == "Ball" then
		local d = Config.Hazards.Ball.Diameter
		return Theme.part({
			name = "Ball",
			size = Vector3.new(d, d, d),
			cframe = PARK,
			color = Theme.Ball,
			material = Enum.Material.Metal,
			shape = Enum.PartType.Ball,
			collide = false,
		})
	elseif kind == "Laser" then
		local th = Config.Hazards.Laser.Thickness
		local beam = Theme.part({
			name = "Laser",
			size = Vector3.new(th, th, L + 4),
			cframe = PARK,
			color = Theme.Laser,
			material = Enum.Material.Neon,
			collide = false,
		})
		local light = Instance.new("PointLight")
		light.Color = Theme.Laser
		light.Range = 10
		light.Parent = beam
		return beam
	elseif kind == "Block" then
		local s = tile - Config.Hazards.Block.Inset
		return Theme.part({
			name = "Block",
			size = Vector3.new(s, Config.Hazards.Block.BlockHeight, s),
			cframe = PARK,
			color = Theme.Block,
			material = Enum.Material.DiamondPlate,
			collide = true,
		})
	end
	local s = tile - Config.Hazards.Block.Inset
	return Theme.part({
		name = "Shadow",
		size = Vector3.new(s, 0.2, s),
		cframe = PARK,
		color = Theme.Shadow,
		transparency = 0.5,
		collide = false,
	})
end

function HazardPool.init()
	for kind, count in WARM do
		for _ = 1, count do
			table.insert(free[kind], make(kind))
		end
	end
end

function HazardPool.acquire(kind: PoolKind, parent: Instance): BasePart
	local list = free[kind]
	local p = table.remove(list)
	if not p then
		p = make(kind)
	end
	local part = p :: BasePart
	part.Parent = parent
	return part
end

function HazardPool.release(kind: PoolKind, part: BasePart)
	part.CFrame = PARK
	part.Parent = nil
	table.insert(free[kind], part)
end

return HazardPool
