--!strict
-- Room-change effects for the local player: alarm siren and a banner naming the next room
-- while tiles flash, then a rumble and light camera shake while the room moves. Reads the
-- same pure timeline HazardView draws from, so the effects line up with the server moving
-- the real tiles and pillars. Purely cosmetic.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)
local Hazards = require(ReplicatedStorage.Shared.Hazards)
local Layouts = require(ReplicatedStorage.Shared.Layouts)
local Loader = require(ReplicatedStorage.Shared.Loader)
local Ui = require(script.Parent.Parent.UI.Ui)

local ArenaFx = { Name = "ArenaFx" }

local view = Hazards.newFloorView()
local alarm: AudioPlayer
local rumble: AudioPlayer
local banner: TextLabel
local shakeOffset = CFrame.identity

local function sound(name: string, asset: string, volume: number, parent: Instance): AudioPlayer
	local p = Instance.new("AudioPlayer")
	p.Name = name
	p.Asset = asset
	p.Volume = volume
	p.Looping = true
	p.Parent = parent
	local output = Instance.new("AudioDeviceOutput")
	output.Parent = p
	local wire = Instance.new("Wire")
	wire.SourceInstance = p
	wire.TargetInstance = output
	wire.Parent = p
	return p
end

local function setPlaying(p: AudioPlayer, on: boolean)
	if on and not p.IsPlaying then
		p.TimePosition = 0
		p:Play()
	elseif not on and p.IsPlaying then
		p:Stop()
	end
end

function ArenaFx:Init()
	local gui = Ui.screen("ArenaFx")
	banner = Ui.label({
		name = "RoomBanner",
		text = "",
		size = UDim2.fromScale(0.8, 0.07),
		position = UDim2.fromScale(0.5, 0.2),
		anchor = Vector2.new(0.5, 0.5),
		color = Ui.Colors.Danger,
		bold = true,
		maxText = 40,
		parent = gui,
	})
	banner.Visible = false
	alarm = sound("RoomAlarm", Config.Audio.AlarmSound, Config.Audio.AlarmVolume, gui)
	rumble = sound("RoomRumble", Config.Audio.RumbleSound, Config.Audio.RumbleVolume, gui)
end

function ArenaFx:Start()
	local HazardView = Loader.get("HazardView")
	local camera = workspace.CurrentCamera

	-- Undo last frame's shake before the camera scripts update, add a new one after
	RunService:BindToRenderStep("ArenaFxUnshake", Enum.RenderPriority.Camera.Value - 1, function()
		if shakeOffset ~= CFrame.identity then
			camera.CFrame = camera.CFrame * shakeOffset:Inverse()
			shakeOffset = CFrame.identity
		end
	end)
	RunService:BindToRenderStep("ArenaFx", Enum.RenderPriority.Camera.Value + 1, function()
		local tl, now = HazardView:Current()
		if not tl then
			setPlaying(alarm, false)
			setPlaying(rumble, false)
			banner.Visible = false
			return
		end
		Hazards.floorAt(tl, now, view)
		local w = Hazards.waveAt(tl, now)
		setPlaying(alarm, view.alarm)
		setPlaying(rumble, view.moving >= 0)
		banner.Visible = view.alarm
		if view.alarm then
			banner.Text = `ROOM CHANGE: {string.upper(Layouts.get(Layouts.forWave(w)).name)}`
		end
		if view.moving >= 0 then
			-- strongest mid-move, easing in and out
			local s = Config.Arena.ShakeStuds * math.sin(view.moving * math.pi)
			local t = os.clock() * 40
			shakeOffset = CFrame.new(math.noise(t, 0) * s, math.noise(0, t) * s, 0)
			camera.CFrame = camera.CFrame * shakeOffset
		end
	end)
end

return ArenaFx
