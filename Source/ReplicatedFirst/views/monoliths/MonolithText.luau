--!strict

--[[
	MonolithText

	A line (or block) of dark text on a monolith face, in the HUD's font.
	Props: text, size, weight?, height?, position?, width? (UDim, default
	full), wrap?, align? ("left" | "center" | "right"), transparency?,
	color?, rich?
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local React = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("React"))

local Tokens = require(script.Parent.Parent:WaitForChild("Tokens"))

local e = React.createElement

local INK = Color3.fromRGB(26, 26, 30)

local ALIGN = {
	left = Enum.TextXAlignment.Left,
	center = Enum.TextXAlignment.Center,
	right = Enum.TextXAlignment.Right,
}

export type Props = {
	text: string,
	size: number,
	weight: number?,
	height: number?,
	position: UDim2?,
	width: UDim?,
	wrap: boolean?,
	align: ("left" | "center" | "right")?,
	transparency: number?,
	color: Color3?,
	rich: boolean?,
}

local function MonolithText(props: Props)
	local width = props.width or UDim.new(1, 0)
	return e("TextLabel", {
		Position = props.position or UDim2.new(),
		Size = UDim2.new(width.Scale, width.Offset, 0, props.height or math.ceil(props.size * 1.25)),
		BackgroundTransparency = 1,
		Text = props.text,
		TextSize = props.size,
		FontFace = Tokens.font(props.weight or 700),
		TextColor3 = props.color or INK,
		TextTransparency = props.transparency or 0,
		TextWrapped = props.wrap == true,
		TextXAlignment = ALIGN[props.align or "left"],
		TextYAlignment = Enum.TextYAlignment.Center,
		RichText = props.rich == true,
	})
end

return MonolithText
