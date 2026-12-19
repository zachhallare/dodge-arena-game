--!strict
-- Small UI helpers for phone-friendly screens: Scale sizes, safe-area ScreenGuis,
-- scaled text with limits, and buttons that never shrink below a comfortable tap size.

local Players = game:GetService("Players")

local Ui = {}

Ui.MIN_TAP = 52 -- px, minimum button height/width

Ui.Colors = {
	Panel = Color3.fromRGB(18, 24, 34),
	PanelStroke = Color3.fromRGB(60, 220, 255),
	Text = Color3.fromRGB(240, 246, 250),
	Muted = Color3.fromRGB(150, 170, 185),
	Accent = Color3.fromRGB(60, 220, 255),
	Danger = Color3.fromRGB(255, 70, 80),
	Gold = Color3.fromRGB(255, 205, 80),
	HeartOff = Color3.fromRGB(70, 78, 90),
}

function Ui.screen(name: string, safeArea: boolean?): ScreenGui
	local gui = Instance.new("ScreenGui")
	gui.Name = name
	gui.ResetOnSpawn = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	if safeArea == false then
		gui.ScreenInsets = Enum.ScreenInsets.None
		gui.IgnoreGuiInset = true
	else
		gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	end
	local player = Players.LocalPlayer
	gui.Parent = player:WaitForChild("PlayerGui")
	return gui
end

function Ui.corner(parent: GuiObject, scale: number?)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(scale or 0.15, 0)
	c.Parent = parent
end

function Ui.stroke(parent: GuiObject, color: Color3, thickness: number?)
	local s = Instance.new("UIStroke")
	s.Color = color
	s.Thickness = thickness or 2
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
end

function Ui.sizeLimit(parent: GuiObject, min: Vector2?, max: Vector2?)
	local c = Instance.new("UISizeConstraint")
	c.MinSize = min or Vector2.zero
	c.MaxSize = max or Vector2.new(math.huge, math.huge)
	c.Parent = parent
end

function Ui.frame(props: {
	name: string,
	size: UDim2,
	position: UDim2?,
	anchor: Vector2?,
	color: Color3?,
	transparency: number?,
	parent: Instance,
}): Frame
	local f = Instance.new("Frame")
	f.Name = props.name
	f.Size = props.size
	f.Position = props.position or UDim2.new()
	f.AnchorPoint = props.anchor or Vector2.zero
	f.BackgroundColor3 = props.color or Ui.Colors.Panel
	f.BackgroundTransparency = props.transparency or 0
	f.BorderSizePixel = 0
	f.Parent = props.parent
	return f
end

function Ui.label(props: {
	name: string,
	text: string,
	size: UDim2,
	position: UDim2?,
	anchor: Vector2?,
	color: Color3?,
	maxText: number?,
	bold: boolean?,
	align: Enum.TextXAlignment?,
	parent: Instance,
}): TextLabel
	local l = Instance.new("TextLabel")
	l.Name = props.name
	l.Text = props.text
	l.Size = props.size
	l.Position = props.position or UDim2.new()
	l.AnchorPoint = props.anchor or Vector2.zero
	l.BackgroundTransparency = 1
	l.TextColor3 = props.color or Ui.Colors.Text
	l.Font = if props.bold then Enum.Font.GothamBlack else Enum.Font.GothamMedium
	l.TextScaled = true
	l.TextXAlignment = props.align or Enum.TextXAlignment.Center
	local limit = Instance.new("UITextSizeConstraint")
	limit.MaxTextSize = props.maxText or 48
	limit.MinTextSize = 10
	limit.Parent = l
	l.Parent = props.parent
	return l
end

function Ui.button(props: {
	name: string,
	text: string,
	size: UDim2,
	position: UDim2?,
	anchor: Vector2?,
	color: Color3,
	textColor: Color3?,
	parent: Instance,
}): TextButton
	local b = Instance.new("TextButton")
	b.Name = props.name
	b.Text = props.text
	b.Size = props.size
	b.Position = props.position or UDim2.new()
	b.AnchorPoint = props.anchor or Vector2.zero
	b.BackgroundColor3 = props.color
	b.BorderSizePixel = 0
	b.AutoButtonColor = true
	b.TextColor3 = props.textColor or Color3.fromRGB(10, 16, 24)
	b.Font = Enum.Font.GothamBlack
	b.TextScaled = true
	Ui.corner(b, 0.25)
	Ui.sizeLimit(b, Vector2.new(Ui.MIN_TAP * 2, Ui.MIN_TAP))
	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0.18, 0)
	pad.PaddingBottom = UDim.new(0.18, 0)
	pad.PaddingLeft = UDim.new(0.06, 0)
	pad.PaddingRight = UDim.new(0.06, 0)
	pad.Parent = b
	local limit = Instance.new("UITextSizeConstraint")
	limit.MaxTextSize = 32
	limit.Parent = b
	b.Parent = props.parent
	return b
end

function Ui.formatTime(seconds: number): string
	seconds = math.max(0, seconds)
	local m = math.floor(seconds / 60)
	local s = seconds - m * 60
	return string.format("%d:%04.1f", m, s)
end

return Ui
