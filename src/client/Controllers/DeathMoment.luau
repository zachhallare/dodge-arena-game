--!strict
-- The short visual death moment before the results screen: a big "TEST FAILED"
-- banner with the server-decided survival time, a topple, and a short sound.
-- The server has already decided the death and the time; nothing here counts.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.Config)
local Ui = require(script.Parent.Parent.UI.Ui)

local DeathMoment = { Name = "DeathMoment" }

local player = Players.LocalPlayer

local banner: Frame
local bannerScale: UIScale
local titleLabel: TextLabel
local timeLabel: TextLabel
local reasonLabel: TextLabel
local audioPlayer: AudioPlayer

local REASONS: { [string]: string } = {
	Fell = "You fell out of the chamber",
	OutOfHearts = "Out of hearts",
}

local function build()
	local gui = Ui.screen("DeathMoment")
	gui.DisplayOrder = 4

	banner = Ui.frame({
		name = "Banner",
		size = UDim2.fromScale(0.8, 0.34),
		position = UDim2.fromScale(0.5, 0.45),
		anchor = Vector2.new(0.5, 0.5),
		transparency = 0.15,
		parent = gui,
	})
	Ui.corner(banner, 0.12)
	Ui.stroke(banner, Ui.Colors.Danger, 3)
	Ui.sizeLimit(banner, Vector2.new(260, 120), Vector2.new(620, 230))
	banner.Visible = false
	bannerScale = Instance.new("UIScale")
	bannerScale.Parent = banner

	titleLabel = Ui.label({
		name = "Title",
		text = "TEST FAILED",
		size = UDim2.fromScale(0.92, 0.46),
		position = UDim2.fromScale(0.5, 0.06),
		anchor = Vector2.new(0.5, 0),
		color = Ui.Colors.Danger,
		bold = true,
		maxText = 72,
		parent = banner,
	})
	timeLabel = Ui.label({
		name = "Time",
		text = "Survived 0:00.0",
		size = UDim2.fromScale(0.9, 0.26),
		position = UDim2.fromScale(0.5, 0.52),
		anchor = Vector2.new(0.5, 0),
		bold = true,
		maxText = 36,
		parent = banner,
	})
	reasonLabel = Ui.label({
		name = "Reason",
		text = "",
		size = UDim2.fromScale(0.9, 0.15),
		position = UDim2.fromScale(0.5, 0.8),
		anchor = Vector2.new(0.5, 0),
		color = Ui.Colors.Muted,
		maxText = 22,
		parent = banner,
	})

	-- 2D sound through the Audio API: AudioPlayer -> Wire -> AudioDeviceOutput
	audioPlayer = Instance.new("AudioPlayer")
	audioPlayer.Name = "DeathSound"
	audioPlayer.Asset = Config.Audio.DeathSound
	audioPlayer.Volume = Config.Audio.DeathVolume
	audioPlayer.Parent = gui
	local output = Instance.new("AudioDeviceOutput")
	output.Parent = gui
	local wire = Instance.new("Wire")
	wire.SourceInstance = audioPlayer
	wire.TargetInstance = output
	wire.Parent = gui
end

local function humanoid(): Humanoid?
	local character = player.Character
	return character and character:FindFirstChildOfClass("Humanoid")
end

local function show()
	local survived = player:GetAttribute("DeathTime")
	local reason = player:GetAttribute("DeathReason")
	timeLabel.Text = `Survived {Ui.formatTime(if type(survived) == "number" then survived else 0)}`
	reasonLabel.Text = if type(reason) == "string" then REASONS[reason] or "" else ""

	banner.Visible = true
	bannerScale.Scale = 1.4
	titleLabel.TextTransparency = 1
	TweenService:Create(bannerScale, TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
		Scale = 1,
	}):Play()
	TweenService:Create(titleLabel, TweenInfo.new(0.2), { TextTransparency = 0 }):Play()

	audioPlayer.TimePosition = 0
	audioPlayer:Play()

	-- Topple the character on the final hit (falls are frozen in place by the server)
	local hum = humanoid()
	if hum and reason == "OutOfHearts" then
		hum.PlatformStand = true
		local root = hum.RootPart
		if root then
			root.AssemblyAngularVelocity = Vector3.new(math.random(-6, 6), 0, math.random(-6, 6))
		end
	end
end

local function hide()
	banner.Visible = false
	local hum = humanoid()
	if hum then
		hum.PlatformStand = false
	end
end

function DeathMoment:Init()
	build()
end

function DeathMoment:Start()
	player:GetAttributeChangedSignal("RunState"):Connect(function()
		if player:GetAttribute("RunState") == "Dead" then
			show()
		elseif banner.Visible then
			hide()
		end
	end)
end

return DeathMoment
