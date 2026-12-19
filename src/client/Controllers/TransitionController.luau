--!strict
-- "Blast door" transition that hides the teleport between lobby and chamber.
-- Visual only: the server still decides when a run starts and where the character is.
--   Pad step / Play Again -> doors close at once (before the server answers)
--   RunState Countdown    -> wait until the character is in the chamber, then open
--   End of death moment   -> doors close; RunState Results -> wait for the lobby, then open

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.Config)
local Ui = require(script.Parent.Parent.UI.Ui)

local TransitionController = { Name = "TransitionController" }

local player = Players.LocalPlayer
local T = Config.Transition

local gui: ScreenGui
local topDoor: Frame
local bottomDoor: Frame
local seam: Frame
local title: TextLabel
local subtitle: TextLabel

local closed = false
local token = 0 -- bumps on every close, so stale timers never open the doors early

local TOP_OPEN = UDim2.fromScale(0, -0.5)
local TOP_SHUT = UDim2.fromScale(0, 0)
local BOTTOM_OPEN = UDim2.fromScale(0, 1)
local BOTTOM_SHUT = UDim2.fromScale(0, 0.5)

local function tween(obj: Instance, seconds: number, props: { [string]: any }, style: Enum.EasingStyle?)
	TweenService:Create(obj, TweenInfo.new(seconds, style or Enum.EasingStyle.Quad, Enum.EasingDirection.Out), props)
		:Play()
end

local function door(name: string): Frame
	local f = Ui.frame({
		name = name,
		size = UDim2.fromScale(1, 0.5),
		color = Ui.Colors.Panel,
		parent = gui,
	})
	-- Hazard stripe along the door's inner edge.
	local stripe = Ui.frame({
		name = "Stripe",
		size = UDim2.new(1, 0, 0, 6),
		position = if name == "Top" then UDim2.new(0, 0, 1, -6) else UDim2.new(),
		color = Color3.fromRGB(255, 150, 40),
		parent = f,
	})
	stripe.ZIndex = 2
	return f
end

local function build()
	gui = Ui.screen("Transition", false)
	gui.DisplayOrder = 20
	gui.Enabled = false

	topDoor = door("Top")
	bottomDoor = door("Bottom")
	topDoor.Position = TOP_OPEN
	bottomDoor.Position = BOTTOM_OPEN

	seam = Ui.frame({
		name = "Seam",
		size = UDim2.fromOffset(0, 3),
		position = UDim2.fromScale(0.5, 0.5),
		anchor = Vector2.new(0.5, 0.5),
		color = Ui.Colors.Accent,
		parent = gui,
	})
	seam.ZIndex = 3

	title = Ui.label({
		name = "Title",
		text = "",
		size = UDim2.fromScale(0.8, 0.09),
		position = UDim2.new(0.5, 0, 0.5, -10),
		anchor = Vector2.new(0.5, 1),
		bold = true,
		maxText = 44,
		parent = gui,
	})
	subtitle = Ui.label({
		name = "Subtitle",
		text = "",
		size = UDim2.fromScale(0.6, 0.045),
		position = UDim2.new(0.5, 0, 0.5, 10),
		anchor = Vector2.new(0.5, 0),
		color = Ui.Colors.Muted,
		maxText = 22,
		parent = gui,
	})
	title.ZIndex = 4
	subtitle.ZIndex = 4
	title.TextTransparency = 1
	subtitle.TextTransparency = 1
end

-- Close the doors (or just relabel them if already closed). Returns this close's token.
local function close(text: string, sub: string): number
	token += 1
	title.Text = text
	subtitle.Text = sub
	if not closed then
		closed = true
		gui.Enabled = true
		tween(topDoor, T.CloseSeconds, { Position = TOP_SHUT }, Enum.EasingStyle.Back)
		tween(bottomDoor, T.CloseSeconds, { Position = BOTTOM_SHUT }, Enum.EasingStyle.Back)
		seam.Size = UDim2.fromOffset(0, 3)
		tween(seam, T.CloseSeconds * 1.5, { Size = UDim2.new(1, 0, 0, 3) })
		tween(title, T.CloseSeconds, { TextTransparency = 0 })
		tween(subtitle, T.CloseSeconds, { TextTransparency = 0 })
	end
	return token
end

local function open(myToken: number)
	if myToken ~= token or not closed then
		return
	end
	closed = false
	tween(title, T.OpenSeconds * 0.5, { TextTransparency = 1 })
	tween(subtitle, T.OpenSeconds * 0.5, { TextTransparency = 1 })
	tween(seam, T.OpenSeconds * 0.5, { Size = UDim2.fromOffset(0, 3) })
	tween(topDoor, T.OpenSeconds, { Position = TOP_OPEN }, Enum.EasingStyle.Quint)
	tween(bottomDoor, T.OpenSeconds, { Position = BOTTOM_OPEN }, Enum.EasingStyle.Quint)
	task.delay(T.OpenSeconds, function()
		if not closed then
			gui.Enabled = false
		end
	end)
end

local function rootY(): number?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root.Position.Y else nil
end

-- Hold the doors shut until `arrived()` is true (the teleport has replicated) and at least
-- MinHoldSeconds have passed, or MaxHoldSeconds run out. Then open.
local function openWhen(myToken: number, arrived: () -> boolean)
	task.spawn(function()
		local started = os.clock()
		while myToken == token do
			local held = os.clock() - started
			if (held >= T.MinHoldSeconds and arrived()) or held >= T.MaxHoldSeconds then
				open(myToken)
				return
			end
			task.wait()
		end
	end)
end

local function inChamber(): boolean
	local y = rootY()
	return y ~= nil and y > Config.Chamber.Height * 0.5
end

local function inLobby(): boolean
	local y = rootY()
	return y ~= nil and y < Config.Chamber.Height * 0.5
end

-- Called the moment the client asks for a run (pad step or Play Again). If the server never
-- starts one (rate limit, etc.) the doors open again after MaxHoldSeconds.
function TransitionController:Begin()
	local myToken = close("ENTERING TEST CHAMBER", "sealing chamber...")
	task.delay(T.MaxHoldSeconds, function()
		local state = player:GetAttribute("RunState")
		if state ~= "Countdown" and state ~= "Running" then
			open(myToken)
		end
	end)
end

function TransitionController:Init()
	build()
end

function TransitionController:Start()
	player:GetAttributeChangedSignal("RunState"):Connect(function()
		local state = player:GetAttribute("RunState")
		if state == "Countdown" then
			openWhen(close("ENTERING TEST CHAMBER", "test begins..."), inChamber)
		elseif state == "Dead" then
			-- Close just as the death moment ends, so the lobby teleport happens behind the doors.
			local deathTime = player:GetAttribute("DeathTime")
			local wait = Config.Run.DeathSeconds - T.CloseSeconds
			task.delay(math.max(0, wait), function()
				if player:GetAttribute("RunState") == "Dead" and player:GetAttribute("DeathTime") == deathTime then
					close("RETURNING TO LOBBY", "decontaminating...")
				end
			end)
		elseif state == "Results" then
			openWhen(close("RETURNING TO LOBBY", "decontaminating..."), inLobby)
		end
	end)
end

return TransitionController
