--!strict
-- In-run HUD: survival time, hearts, wave, 3-2-1 countdown, hit flash, i-frame blink.
-- Reads only server-set player attributes; also applies server-sent knockback.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.Config)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Ui = require(script.Parent.Parent.UI.Ui)

local HudController = { Name = "HudController" }

local player = Players.LocalPlayer

local bar: Frame
local timeLabel: TextLabel
local waveLabel: TextLabel
local hearts: { TextLabel } = {}
local countdown: TextLabel
local flash: Frame
local goUntil = 0
local CAMERA_SNAP_DELAY = 0.25

local function attr(name: string): any
	return player:GetAttribute(name)
end

local function build()
	local gui = Ui.screen("Hud")

	bar = Ui.frame({
		name = "TopBar",
		size = UDim2.fromScale(0.92, 0.11), -- capped at 560 px wide; wide enough in portrait
		position = UDim2.new(0.5, 0, 0, 6),
		anchor = Vector2.new(0.5, 0),
		transparency = 0.25,
		parent = gui,
	})
	Ui.corner(bar, 0.3)
	Ui.stroke(bar, Ui.Colors.PanelStroke, 2)
	Ui.sizeLimit(bar, Vector2.new(280, 46), Vector2.new(560, 80))

	waveLabel = Ui.label({
		name = "Wave",
		text = "WAVE 1",
		size = UDim2.fromScale(0.28, 0.7),
		position = UDim2.fromScale(0.03, 0.15),
		color = Ui.Colors.Accent,
		bold = true,
		maxText = 28,
		align = Enum.TextXAlignment.Left,
		parent = bar,
	})
	timeLabel = Ui.label({
		name = "Time",
		text = "0:00.0",
		size = UDim2.fromScale(0.36, 0.8),
		position = UDim2.fromScale(0.5, 0.1),
		anchor = Vector2.new(0.5, 0),
		bold = true,
		maxText = 40,
		parent = bar,
	})
	local heartRow = Ui.frame({
		name = "Hearts",
		size = UDim2.fromScale(0.28, 0.7),
		position = UDim2.fromScale(0.97, 0.15),
		anchor = Vector2.new(1, 0),
		transparency = 1,
		parent = bar,
	})
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = heartRow
	for i = 1, Config.Player.Hearts do
		local h = Ui.label({
			name = `Heart{i}`,
			text = "♥",
			size = UDim2.fromScale(1 / Config.Player.Hearts, 1),
			color = Ui.Colors.Danger,
			bold = true,
			maxText = 34,
			parent = heartRow,
		})
		h.LayoutOrder = i
		hearts[i] = h
	end

	countdown = Ui.label({
		name = "Countdown",
		text = "",
		size = UDim2.fromScale(0.5, 0.3),
		position = UDim2.fromScale(0.5, 0.42),
		anchor = Vector2.new(0.5, 0.5),
		bold = true,
		maxText = 140,
		parent = gui,
	})
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 3
	stroke.Color = Color3.fromRGB(10, 16, 24)
	stroke.Parent = countdown

	local flashGui = Ui.screen("HitFlash", false)
	flash = Ui.frame({
		name = "Flash",
		size = UDim2.fromScale(1, 1),
		color = Ui.Colors.Danger,
		transparency = 1,
		parent = flashGui,
	})
	flash.Active = false
end

local function setHearts(n: number)
	for i, h in hearts do
		h.TextColor3 = if i <= n then Ui.Colors.Danger else Ui.Colors.HeartOff
	end
end

local function flashHit()
	flash.BackgroundTransparency = 0.55
	TweenService:Create(flash, TweenInfo.new(0.4), { BackgroundTransparency = 1 }):Play()
end

local function setBlink(visible: boolean)
	local character = player.Character
	if not character then
		return
	end
	for _, d in character:GetDescendants() do
		if d:IsA("BasePart") and d.Name ~= "HumanoidRootPart" then
			d.LocalTransparencyModifier = if visible then 0 else 0.6
		end
	end
end

-- Put the camera behind the character after a teleport, so it never ends up facing a wall.
local function snapCameraBehind()
	local camera = workspace.CurrentCamera
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not (camera and root and root:IsA("BasePart")) then
		return
	end
	local look = root.CFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	flat = if flat.Magnitude > 0.01 then flat.Unit else Vector3.new(0, 0, -1)
	local eye = root.Position - flat * 12 + Vector3.new(0, 5, 0)
	camera.CFrame = CFrame.lookAt(eye, root.Position + Vector3.new(0, 1.5, 0))
end

local function onKnockback(dir: Vector3, speed: number, up: number)
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		root.AssemblyLinearVelocity = Vector3.new(dir.X * speed, up, dir.Z * speed)
	end
end

function HudController:Init()
	build()
end

function HudController:Start()
	local lastHearts = Config.Player.Hearts
	local blinking = false

	player:GetAttributeChangedSignal("Hearts"):Connect(function()
		local n = attr("Hearts") or Config.Player.Hearts
		setHearts(n)
		if n < lastHearts then
			flashHit()
		end
		lastHearts = n
	end)
	player:GetAttributeChangedSignal("RunState"):Connect(function()
		local state = attr("RunState")
		if state == "Running" then
			goUntil = os.clock() + 0.7
		elseif state == "Countdown" or state == "Results" then
			-- The server just teleported us. The attribute can arrive before the new
			-- position does, so wait a moment before snapping the camera.
			task.delay(CAMERA_SNAP_DELAY, snapCameraBehind)
		end
	end)
	Remotes.get("Knockback").OnClientEvent:Connect(onKnockback)

	RunService.RenderStepped:Connect(function()
		local state = attr("RunState")
		local now = workspace:GetServerTimeNow()
		local inRun = state == "Countdown" or state == "Running" or state == "Dead"
		bar.Visible = inRun

		if state == "Countdown" then
			local left = (attr("CountdownEndsAt") or now) - now
			countdown.Text = tostring(math.max(1, math.ceil(left)))
			countdown.TextColor3 = Ui.Colors.Text
			timeLabel.Text = Ui.formatTime(0)
			setHearts(attr("Hearts") or Config.Player.Hearts)
		elseif state == "Running" and os.clock() < goUntil then
			countdown.Text = "GO!"
			countdown.TextColor3 = Ui.Colors.Accent
		else
			countdown.Text = ""
		end

		if state == "Running" then
			local started = attr("RunStartedAt")
			if started then
				timeLabel.Text = Ui.formatTime(now - started)
			end
		elseif state == "Dead" then
			-- Freeze on the final time the server decided at the moment of death
			timeLabel.Text = Ui.formatTime(attr("DeathTime") or 0)
		end
		waveLabel.Text = `WAVE {attr("Wave") or 1}`

		local invuln = state == "Running" and now < (attr("InvulnerableUntil") or 0)
		if invuln then
			blinking = true
			setBlink(math.floor(os.clock() * 10) % 2 == 0)
		elseif blinking then
			blinking = false
			setBlink(true)
		end
	end)
end

return HudController
