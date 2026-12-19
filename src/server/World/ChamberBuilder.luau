--!strict
-- Builds and recycles one test chamber per slot. Chambers sit far apart on X so
-- they can never overlap; a slot's chamber is built once and reset between runs.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Waves = require(ReplicatedStorage.Shared.Waves)
local Theme = require(script.Parent.Theme)

export type TileState = "Normal" | "Flash" | "Gone"

export type Chamber = {
	slot: number,
	origin: Vector3, -- arena-local (0, 0, 0): floor-surface corner
	folder: Folder,
	hazards: Folder,
	tiles: { Part }, -- indexed by Waves.cellIndex
	tileState: { TileState },
}

local ChamberBuilder = {}

local N = Config.Chamber.GridSize
local TILE = Config.Chamber.TileSize
local L = N * TILE

local built: { [number]: Chamber } = {}
local inUse: { [number]: boolean } = {}

local function rootFolder(): Folder
	local f = workspace:FindFirstChild("Chambers")
	if f and f:IsA("Folder") then
		return f
	end
	local created = Instance.new("Folder")
	created.Name = "Chambers"
	created.Parent = workspace
	return created
end

function ChamberBuilder.originForSlot(slot: number): Vector3
	return Vector3.new(slot * Config.Chamber.Spacing - L / 2, Config.Chamber.Height, -L / 2)
end

function ChamberBuilder.toWorld(c: Chamber, x: number, y: number, z: number): Vector3
	return c.origin + Vector3.new(x, y, z)
end

function ChamberBuilder.center(c: Chamber): Vector3
	return c.origin + Vector3.new(L / 2, 0, L / 2)
end

local function build(slot: number): Chamber
	local origin = ChamberBuilder.originForSlot(slot)
	local folder = Instance.new("Folder")
	folder.Name = `Chamber_{slot}`

	local tiles: { Part } = {}
	local states: { TileState } = {}
	local thick = Config.Chamber.TileThickness
	local gap = Config.Chamber.TileGap
	for cz = 1, N do
		for cx = 1, N do
			local pos = origin + Vector3.new(Waves.cellCenter(cx), -thick / 2, Waves.cellCenter(cz))
			local ring = Waves.ringOf(cx, cz)
			local tile = Theme.part({
				name = `Tile_{cx}_{cz}`,
				size = Vector3.new(TILE - gap, thick, TILE - gap),
				cframe = CFrame.new(pos),
				color = if ring % 2 == 0 then Theme.Tile else Theme.Panel,
				parent = folder,
			})
			local i = Waves.cellIndex(cx, cz)
			tiles[i] = tile
			states[i] = "Normal"
		end
	end

	-- Neon trim under the floor edge, so the drop-off is easy to read
	local mid = origin + Vector3.new(L / 2, -thick - 0.3, L / 2)
	for i = 0, 3 do
		local rot = CFrame.Angles(0, math.rad(90 * i), 0)
		Theme.part({
			name = "EdgeTrim",
			size = Vector3.new(L + 1, 0.4, 0.6),
			cframe = CFrame.new(mid) * rot * CFrame.new(0, 0, -L / 2 - 0.3),
			color = Theme.Accent,
			material = Enum.Material.Neon,
			collide = false,
			parent = folder,
		})
	end

	-- Decorative frame: four tall glass pillars and an overhead light ring (no collision)
	local frameDist = L / 2 + 18
	for i = 0, 3 do
		local a = math.rad(45 + 90 * i)
		local p = mid + Vector3.new(math.cos(a) * frameDist, 0, math.sin(a) * frameDist)
		Theme.part({
			name = "Pillar",
			size = Vector3.new(3, 60, 3),
			cframe = CFrame.new(p + Vector3.new(0, 20, 0)),
			color = Theme.Glass,
			material = Enum.Material.Glass,
			transparency = 0.4,
			collide = false,
			parent = folder,
		})
		local cap = Theme.part({
			name = "PillarLight",
			size = Vector3.new(3.4, 1, 3.4),
			cframe = CFrame.new(p + Vector3.new(0, 30, 0)),
			color = Theme.Accent,
			material = Enum.Material.Neon,
			collide = false,
			parent = folder,
		})
		local light = Instance.new("PointLight")
		light.Range = 60
		light.Brightness = 1.5
		light.Color = Color3.new(1, 1, 1)
		light.Parent = cap
	end

	local hazards = Instance.new("Folder")
	hazards.Name = "Hazards"
	hazards.Parent = folder
	folder.Parent = rootFolder()

	return {
		slot = slot,
		origin = origin,
		folder = folder,
		hazards = hazards,
		tiles = tiles,
		tileState = states,
	}
end

function ChamberBuilder.setTile(c: Chamber, index: number, state: TileState, flashOn: boolean?)
	local tile = c.tiles[index]
	if not tile then
		return
	end
	c.tileState[index] = state
	if state == "Normal" then
		local cx = (index - 1) % N + 1
		local cz = (index - cx) // N + 1
		tile.Color = if Waves.ringOf(cx, cz) % 2 == 0 then Theme.Tile else Theme.Panel
		tile.Material = Enum.Material.SmoothPlastic
		tile.Transparency = 0
		tile.CanCollide = true
		tile.CanQuery = true
	elseif state == "Flash" then
		tile.Color = if flashOn then Theme.Warning else Theme.Danger
		tile.Material = Enum.Material.Neon
	else
		tile.Transparency = 1
		tile.CanCollide = false
		tile.CanQuery = false
	end
end

-- Get a free chamber (building it the first time a slot is used).
function ChamberBuilder.acquire(): Chamber?
	for slot = 1, Config.Chamber.MaxSlots do
		if not inUse[slot] then
			inUse[slot] = true
			local c = built[slot]
			if not c then
				c = build(slot)
				built[slot] = c
			end
			return c
		end
	end
	return nil
end

function ChamberBuilder.release(c: Chamber)
	for i in c.tiles do
		if c.tileState[i] ~= "Normal" then
			ChamberBuilder.setTile(c, i, "Normal")
		end
	end
	inUse[c.slot] = false
end

return ChamberBuilder
