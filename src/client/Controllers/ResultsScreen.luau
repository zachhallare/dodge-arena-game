--!strict
-- Results after a run: survival time, session best, wave reached, Play Again.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Loader = require(ReplicatedStorage.Shared.Loader)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Ui = require(script.Parent.Parent.UI.Ui)

local ResultsScreen = { Name = "ResultsScreen" }

local player = Players.LocalPlayer

local panel: Frame
local titleLabel: TextLabel
local timeLabel: TextLabel
local bestLabel: TextLabel
local waveLabel: TextLabel
local playAgain: TextButton
local close: TextButton

local REASONS: { [string]: string } = {
	Fell = "YOU FELL",
	OutOfHearts = "OUT OF HEARTS",
	Reset = "TEST ABORTED",
}

local function build()
	local gui = Ui.screen("Results")
	gui.DisplayOrder = 5

	panel = Ui.frame({
		name = "Panel",
		size = UDim2.fromScale(0.72, 0.62),
		position = UDim2.fromScale(0.5, 0.5),
		anchor = Vector2.new(0.5, 0.5),
		transparency = 0.08,
		parent = gui,
	})
	Ui.corner(panel, 0.08)
	Ui.stroke(panel, Ui.Colors.PanelStroke, 3)
	Ui.sizeLimit(panel, Vector2.new(280, 250), Vector2.new(480, 380))
	panel.Visible = false

	titleLabel = Ui.label({
		name = "Title",
		text = "TEST COMPLETE",
		size = UDim2.fromScale(0.9, 0.14),
		position = UDim2.fromScale(0.5, 0.05),
		anchor = Vector2.new(0.5, 0),
		color = Ui.Colors.Danger,
		bold = true,
		maxText = 34,
		parent = panel,
	})
	timeLabel = Ui.label({
		name = "Time",
		text = "0:00.0",
		size = UDim2.fromScale(0.9, 0.22),
		position = UDim2.fromScale(0.5, 0.21),
		anchor = Vector2.new(0.5, 0),
		bold = true,
		maxText = 64,
		parent = panel,
	})
	bestLabel = Ui.label({
		name = "Best",
		text = "Best this session: 0:00.0",
		size = UDim2.fromScale(0.9, 0.1),
		position = UDim2.fromScale(0.5, 0.45),
		anchor = Vector2.new(0.5, 0),
		color = Ui.Colors.Gold,
		maxText = 26,
		parent = panel,
	})
	waveLabel = Ui.label({
		name = "Wave",
		text = "Reached wave 1",
		size = UDim2.fromScale(0.9, 0.09),
		position = UDim2.fromScale(0.5, 0.56),
		anchor = Vector2.new(0.5, 0),
		color = Ui.Colors.Muted,
		maxText = 22,
		parent = panel,
	})

	playAgain = Ui.button({
		name = "PlayAgain",
		text = "PLAY AGAIN",
		size = UDim2.fromScale(0.5, 0.2),
		position = UDim2.fromScale(0.05, 0.74),
		color = Ui.Colors.Accent,
		parent = panel,
	})
	close = Ui.button({
		name = "Close",
		text = "LOBBY",
		size = UDim2.fromScale(0.34, 0.2),
		position = UDim2.fromScale(0.95, 0.74),
		anchor = Vector2.new(1, 0),
		color = Color3.fromRGB(70, 80, 96),
		textColor = Ui.Colors.Text,
		parent = panel,
	})
end

local function show(survived: number, best: number, wave: number, isNewBest: boolean, reason: string)
	titleLabel.Text = REASONS[reason] or "TEST COMPLETE"
	timeLabel.Text = Ui.formatTime(survived)
	bestLabel.Text = if isNewBest then `NEW BEST! {Ui.formatTime(best)}` else `Best this session: {Ui.formatTime(best)}`
	waveLabel.Text = `Reached wave {wave}`
	panel.Visible = true
end

function ResultsScreen:Init()
	build()
end

function ResultsScreen:Start()
	local startRun = Remotes.get("StartRun")
	Remotes.get("RunEnded").OnClientEvent:Connect(show)

	playAgain.Activated:Connect(function()
		panel.Visible = false
		Loader.get("TransitionController"):Begin()
		startRun:FireServer()
	end)
	close.Activated:Connect(function()
		panel.Visible = false
	end)
	player:GetAttributeChangedSignal("RunState"):Connect(function()
		local state = player:GetAttribute("RunState")
		if state == "Countdown" or state == "Running" or state == "Dead" then
			panel.Visible = false
		end
	end)
end

return ResultsScreen
