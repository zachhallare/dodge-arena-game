--!strict
-- Sends "start run" intent while the local character stands on the Solo Pad.
-- This is only a request: the server re-checks position, state and rate limit.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)
local Loader = require(ReplicatedStorage.Shared.Loader)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Ui = require(script.Parent.Parent.UI.Ui)

local LobbyController = { Name = "LobbyController" }

local player = Players.LocalPlayer
-- While idle on the pad, intent is re-sent every Config.Run.PadResendSeconds. That covers
-- spawning on the pad and requests the server rejected (e.g. character still loading).

local hint: TextLabel

function LobbyController:Init()
	local gui = Ui.screen("LobbyHint")
	-- Bottom centre, so it never covers the pad's floating label from the default camera.
	hint = Ui.label({
		name = "Hint",
		text = "Step on the glowing pad to start a test",
		size = UDim2.fromScale(0.46, 0.06),
		position = UDim2.new(0.5, 0, 1, -10),
		anchor = Vector2.new(0.5, 1),
		maxText = 26,
		bold = true,
		parent = gui,
	})
	hint.TextStrokeTransparency = 0.3
	Ui.sizeLimit(hint, Vector2.new(200, 24), Vector2.new(460, 40))
end

function LobbyController:Start()
	local startRun = Remotes.get("StartRun")
	local lastSent = -math.huge

	RunService.Heartbeat:Connect(function()
		local state = player:GetAttribute("RunState")
		local idle = state ~= "Countdown" and state ~= "Running" and state ~= "Dead"
		hint.Visible = idle

		local lobby = workspace:FindFirstChild("Lobby")
		local pad = lobby and lobby:FindFirstChild("SoloPad")
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if not (idle and pad and pad:IsA("BasePart") and root and root:IsA("BasePart")) then
			return
		end

		local half = Config.Lobby.PadSize / 2
		local p, c = root.Position, pad.Position
		local onPad = math.abs(p.X - c.X) <= half
			and math.abs(p.Z - c.Z) <= half
			and p.Y - c.Y < Config.Lobby.PadCheckHeight

		local now = os.clock()
		if onPad and now - lastSent >= Config.Run.PadResendSeconds then
			lastSent = now
			Loader.get("TransitionController"):Begin()
			startRun:FireServer()
		end
	end)
end

return LobbyController
