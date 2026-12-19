--!strict
-- Pre-made hazard parts, reused across waves and runs. Parked parts live in
-- ServerStorage; nothing is created or destroyed per wave once the pool is warm.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Theme = require(script.Parent.Theme)

export type PoolKind = "Ball" | "Laser" | "Block" | "Shadow"

local HazardPool = {}

local WARM: { [PoolKind]: number } = { Ball = 12, Laser = 4, Block = 12, Shadow = 12 }
local PARK = CFrame.new(0, -400, 0)

local free: { [PoolKind]: { BasePart } } = { Ball = {}, Laser = {}, Block = {}, Shadow = {} }
local parking: Folder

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
	parking = Instance.new("Folder")
	parking.Name = "HazardPool"
	parking.Parent = ServerStorage
	for kind, count in WARM do
		for _ = 1, count do
			local p = make(kind)
			p.Parent = parking
			table.insert(free[kind], p)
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
	part.Parent = parking
	table.insert(free[kind], part)
end

return HazardPool
