--!strict
-- Builds the lab lobby from code: room, spawn, and the Solo Pad.

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Theme = require(ReplicatedStorage.Shared.Theme)

local LobbyBuilder = {}

export type Lobby = {
	model: Model,
	pad: BasePart,
	spawn: SpawnLocation,
}

local function v(t: { x: number, y: number, z: number }): Vector3
	return Vector3.new(t.x, t.y, t.z)
end

function LobbyBuilder.build(): Lobby
	local existing = workspace:FindFirstChild("Lobby")
	if existing then
		existing:Destroy()
	end

	local model = Instance.new("Model")
	model.Name = "Lobby"

	local cfg = Config.Lobby
	local origin = v(cfg.Origin)
	local size = cfg.RoomSize
	local wallH = 26

	Theme.part({
		name = "Floor",
		size = Vector3.new(size, 2, size),
		cframe = CFrame.new(origin + Vector3.new(0, -1, 0)),
		color = Theme.Floor,
		parent = model,
	})

	-- Walls with a light strip each
	for i = 0, 3 do
		local rot = CFrame.Angles(0, math.rad(90 * i), 0)
		local base = CFrame.new(origin) * rot
		Theme.part({
			name = "Wall",
			size = Vector3.new(size, wallH, 2),
			cframe = base * CFrame.new(0, wallH / 2, -size / 2 - 1),
			color = Theme.Panel,
			parent = model,
		})
		Theme.part({
			name = "Strip",
			size = Vector3.new(size - 4, 0.6, 0.4),
			cframe = base * CFrame.new(0, 7, -size / 2 + 0.2),
			color = Theme.Accent,
			material = Enum.Material.Neon,
			collide = false,
			parent = model,
		})
		-- Panel seams
		for k = -3, 3 do
			Theme.part({
				name = "Seam",
				size = Vector3.new(0.4, wallH - 2, 0.3),
				cframe = base * CFrame.new(k * size / 8, wallH / 2, -size / 2 + 0.15),
				color = Theme.PanelDark,
				collide = false,
				parent = model,
			})
		end
	end

	-- Spawn across the room, facing the pad (characters face the spawn's look vector)
	local padPos = origin + Vector3.new(cfg.PadOffset.x, 0.5, cfg.PadOffset.z)
	local spawnPos = origin + Vector3.new(cfg.SpawnOffset.x, 0.5, cfg.SpawnOffset.z)
	local spawn = Instance.new("SpawnLocation")
	spawn.Name = "LobbySpawn"
	spawn.Anchored = true
	spawn.Size = Vector3.new(8, 1, 8)
	spawn.CFrame = CFrame.lookAt(spawnPos, Vector3.new(padPos.X, spawnPos.Y, padPos.Z))
	spawn.Color = Theme.PanelDark
	spawn.Material = Enum.Material.SmoothPlastic
	spawn.Duration = 0
	spawn.Neutral = true
	spawn.Parent = model

	-- Solo Pad
	Theme.part({
		name = "PadRim",
		size = Vector3.new(cfg.PadSize + 2, 0.8, cfg.PadSize + 2),
		cframe = CFrame.new(padPos - Vector3.new(0, 0.1, 0)),
		color = Theme.PanelDark,
		parent = model,
	})
	local pad = Theme.part({
		name = "SoloPad",
		size = Vector3.new(cfg.PadSize, 1, cfg.PadSize),
		cframe = CFrame.new(padPos),
		color = Theme.Accent,
		material = Enum.Material.Neon,
		parent = model,
	})

	local sign = Instance.new("BillboardGui")
	sign.Name = "PadSign"
	sign.Size = UDim2.fromScale(16, 5)
	sign.StudsOffsetWorldSpace = Vector3.new(0, 4, 0) -- below the wall light strip (y = 7)
	sign.AlwaysOnTop = false
	sign.MaxDistance = 120
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Text = "SOLO TEST\nstep on the pad"
	label.TextScaled = true
	label.Font = Enum.Font.GothamBold
	label.TextColor3 = Color3.new(1, 1, 1)
	label.TextStrokeTransparency = 0.4
	label.Parent = sign
	sign.Parent = pad

	local light = Instance.new("PointLight")
	light.Color = Theme.Accent
	light.Range = 16
	light.Brightness = 2
	light.Parent = pad

	model.Parent = workspace

	Lighting.Ambient = Color3.fromRGB(90, 96, 110)
	Lighting.OutdoorAmbient = Color3.fromRGB(110, 118, 130)
	Lighting.ClockTime = 20

	return { model = model, pad = pad, spawn = spawn }
end

return LobbyBuilder
