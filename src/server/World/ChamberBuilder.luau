--!strict
-- Builds and recycles one test chamber per slot. Chambers sit far apart on X so
-- they can never overlap; a slot's chamber is built once and reset between runs.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Hazards = require(ReplicatedStorage.Shared.Hazards)
local Layouts = require(ReplicatedStorage.Shared.Layouts)
local Theme = require(ReplicatedStorage.Shared.Theme)
local Waves = require(ReplicatedStorage.Shared.Waves)

-- What a tile part currently shows, so only changes are written to it.
type Applied = {
	y: number,
	visible: boolean,
	solid: boolean,
	flash: boolean,
	flashOn: boolean,
	shape: Layouts.LayoutId,
}

export type Chamber = {
	slot: number,
	origin: Vector3, -- arena-local (0, 0, 0): floor-surface corner
	folder: Folder,
	tiles: { Part }, -- indexed by Waves.cellIndex
	applied: { Applied },
	pillars: { [number]: Part }, -- cover pillars by cell index (raised or sunk per layout)
	pillarY: { [number]: number },
	trim: { Part }, -- neon strips that turn red during a room change
	alarm: boolean,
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
	local applied: { Applied } = {}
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
			applied[i] = { y = 0, visible = true, solid = true, flash = false, flashOn = false, shape = "Open" }
		end
	end

	-- Neon trim under the floor edge, so the drop-off is easy to read
	local mid = origin + Vector3.new(L / 2, -thick - 0.3, L / 2)
	local trim: { Part } = {}
	for i = 0, 3 do
		local rot = CFrame.Angles(0, math.rad(90 * i), 0)
		trim[i + 1] = Theme.part({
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

	-- Cover pillars: one per cell that holds a pillar in any layout, parked below the floor
	local pillars: { [number]: Part } = {}
	local pillarY: { [number]: number } = {}
	local side = Layouts.pillarHalf() * 2
	local height = Config.Arena.Pillars.Height
	for _, i in Hazards.pillarCells() do
		local cx = (i - 1) % N + 1
		local cz = (i - cx) // N + 1
		local pillar = Theme.part({
			name = `CoverPillar_{cx}_{cz}`,
			size = Vector3.new(side, height, side),
			cframe = CFrame.new(origin + Vector3.new(Waves.cellCenter(cx), -height / 2, Waves.cellCenter(cz))),
			color = Theme.PanelDark,
			material = Enum.Material.Metal,
			transparency = 1,
			collide = false,
			parent = folder,
		})
		-- a glowing band near the top makes pillars easy to read from any angle
		local band = Theme.part({
			name = "Band",
			size = Vector3.new(side + 0.2, 0.6, side + 0.2),
			cframe = pillar.CFrame * CFrame.new(0, height / 2 - 1.5, 0),
			color = Theme.Accent,
			material = Enum.Material.Neon,
			transparency = 1,
			collide = false,
			parent = pillar,
		})
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = pillar
		weld.Part1 = band
		weld.Parent = band
		band.Anchored = false
		band.Massless = true
		pillars[i] = pillar
		pillarY[i] = -height
	end

	folder.Parent = rootFolder()

	return {
		slot = slot,
		origin = origin,
		folder = folder,
		tiles = tiles,
		applied = applied,
		pillars = pillars,
		pillarY = pillarY,
		trim = trim,
		alarm = false,
	}
end

local function baseColor(i: number): Color3
	local cx = (i - 1) % N + 1
	local cz = (i - cx) // N + 1
	return if Waves.ringOf(cx, cz) % 2 == 0 then Theme.Tile else Theme.Panel
end

local function placeTile(c: Chamber, i: number, y: number, shape: Layouts.LayoutId)
	local tile = c.tiles[i]
	local cx = (i - 1) % N + 1
	local cz = (i - cx) // N + 1
	local minX, maxX, minZ, maxZ = Layouts.extents(Layouts.get(shape), i)
	local thick = Config.Chamber.TileThickness
	local inner = TILE - Config.Chamber.TileGap
	tile.Size = Vector3.new(inner + minX + maxX, thick, inner + minZ + maxZ)
	tile.CFrame = CFrame.new(
		c.origin
			+ Vector3.new(
				Waves.cellCenter(cx) + (maxX - minX) / 2,
				y - thick / 2,
				Waves.cellCenter(cz) + (maxZ - minZ) / 2
			)
	)
end

-- Make the chamber's parts match `view` (from Hazards.floorAt). Writes only what changed.
function ChamberBuilder.applyFloor(c: Chamber, view: Hazards.FloorView)
	for i, want in view.tiles do
		local have = c.applied[i]
		local tile = c.tiles[i]
		local shape = if want.visible then view.layout else have.shape
		if have.y ~= want.y or have.shape ~= shape then
			placeTile(c, i, want.y, shape)
			have.y, have.shape = want.y, shape
		end
		if have.visible ~= want.visible then
			tile.Transparency = if want.visible then 0 else 1
			have.visible = want.visible
		end
		if have.solid ~= want.solid then
			tile.CanCollide = want.solid
			tile.CanQuery = want.solid
			have.solid = want.solid
		end
		if have.flash ~= want.flash or (want.flash and have.flashOn ~= want.flashOn) then
			if want.flash then
				tile.Color = if want.flashOn then Theme.Danger else Theme.Warning
				tile.Material = Enum.Material.Neon
			else
				tile.Color = baseColor(i)
				tile.Material = Enum.Material.SmoothPlastic
			end
			have.flash, have.flashOn = want.flash, want.flashOn
		end
	end

	local height = Config.Arena.Pillars.Height
	for i, pillar in c.pillars do
		local y = view.pillars[i] or -height
		if c.pillarY[i] ~= y then
			local wasHidden = c.pillarY[i] <= -height
			local hidden = y <= -height
			local cx = (i - 1) % N + 1
			local cz = (i - cx) // N + 1
			pillar.CFrame =
				CFrame.new(c.origin + Vector3.new(Waves.cellCenter(cx), y + height / 2, Waves.cellCenter(cz)))
			if wasHidden ~= hidden then
				pillar.Transparency = if hidden then 1 else 0
				pillar.CanCollide = not hidden
				pillar.CanQuery = not hidden
				local band = pillar:FindFirstChild("Band")
				if band and band:IsA("BasePart") then
					band.Transparency = pillar.Transparency
				end
			end
			c.pillarY[i] = y
		end
	end

	if c.alarm ~= view.alarm then
		c.alarm = view.alarm
		for _, strip in c.trim do
			strip.Color = if view.alarm then Theme.Danger else Theme.Accent
		end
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

-- Back to the Open Square, ready for the next run.
function ChamberBuilder.release(c: Chamber)
	ChamberBuilder.applyFloor(c, Hazards.newFloorView())
	inUse[c.slot] = false
end

return ChamberBuilder
