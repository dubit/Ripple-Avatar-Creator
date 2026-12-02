--!strict

--[[
	WindowText

	Text in a monolith window: white, the HUD's font, wrapped, at a scaled
	size (ShadowText is single-line and measured; windows need blocks).
	Props: text, style (Tokens.TypeStyle), position?, height? (design px),
	width? (UDim, default full), transparency?, align?, color?, rich?
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local React = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("React"))

local views = script.Parent.Parent
local Tokens = require(views:WaitForChild("Tokens"))
local useSkin = require(views:WaitForChild("hooks"):WaitForChild("useSkin"))

local e = React.createElement

local ALIGN = {
	left = Enum.TextXAlignment.Left,
	center = Enum.TextXAlignment.Center,
	right = Enum.TextXAlignment.Right,
}

local function WindowText(props: {
	text: string,
	style: { size: number, weight: number },
	position: UDim2?,
	height: number?,
	width: UDim?,
	transparency: number?,
	align: ("left" | "center" | "right")?,
	color: Color3?,
	rich: boolean?,
	layoutOrder: number?,
})
	local skin = useSkin()
	local width = props.width or UDim.new(1, 0)
	return e("TextLabel", {
		Position = props.position or UDim2.new(),
		Size = UDim2.new(width.Scale, width.Offset, 0, skin.px(props.height or math.ceil(props.style.size * 1.4))),
		BackgroundTransparency = 1,
		Text = props.text,
		TextSize = skin.px(props.style.size),
		FontFace = Tokens.font(props.style.weight),
		TextColor3 = props.color or Tokens.color.white,
		TextTransparency = props.transparency or 0,
		TextWrapped = true,
		TextXAlignment = ALIGN[props.align or "left"],
		TextYAlignment = Enum.TextYAlignment.Top,
		RichText = props.rich == true,
		LayoutOrder = props.layoutOrder,
	})
end

return WindowText
