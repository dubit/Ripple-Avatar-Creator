--!strict

--[[
	MonolithText

	A line (or block) of dark text on a monolith face, in the HUD's font.
	Props: text, size, weight?, height?, position?, width? (UDim, default
	full), wrap?, align? ("left" | "center" | "right"), transparency?,
	color?, rich?
	Sizes past 100 (Roblox's cap) are drawn at 100 and scaled up.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local React = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("React"))

local Tokens = require(script.Parent.Parent:WaitForChild("Tokens"))
local Palette = require(script.Parent:WaitForChild("Palette"))

local e = React.createElement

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
	local height = props.height or math.ceil(props.size * 1.25)
	-- Past 100 (TextSize's cap, TextScaled's too): draw at 100 in a box
	-- that much smaller, and scale the box up (UIScale grows it from its
	-- top-left, so it lands at the same place and size).
	local scale = math.max(props.size / 100, 1)
	return e("TextLabel", {
		Position = props.position or UDim2.new(),
		Size = UDim2.new(width.Scale / scale, width.Offset / scale, 0, height / scale),
		BackgroundTransparency = 1,
		Text = props.text,
		TextSize = props.size / scale,
		FontFace = Tokens.font(props.weight or 700),
		TextColor3 = props.color or Palette.INK,
		TextTransparency = props.transparency or 0,
		TextWrapped = props.wrap == true,
		TextXAlignment = ALIGN[props.align or "left"],
		TextYAlignment = Enum.TextYAlignment.Center,
		RichText = props.rich == true,
	}, {
		Scale = if scale > 1 then e("UIScale", { Scale = scale }) else nil,
	})
end

return MonolithText
