--!strict

--[[
	FloatingLabel

	Big text hanging in the air over a monolith ("TIME REMAINING" /
	"2h 11m 15s", "ENDED"), always facing the camera (a BillboardGui sized
	in studs, so it shrinks with distance like the world around it). Render
	it inside the Monoliths portal (PlayerGui), adorned to the slab.

	Props:
	  over       the part it hangs over (a slab, or a drum: see topOf)
	  height     studs from that part's top to the label's centre
	  caption    the small line above ("TIME REMAINING")
	  text       the big line
	  color?     the big line's colour (default ink)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local React = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("React"))

local views = script.Parent.Parent
local Tokens = require(views:WaitForChild("Tokens"))

local e = React.createElement

local INK = Color3.fromRGB(20, 20, 24)
local WIDTH, HEIGHT = 18, 4.6 -- studs
local MAX_DISTANCE = 150

-- Half an upright part's height (an upright cylinder's height is its X).
local function halfHeight(part: BasePart): number
	if part:IsA("Part") and part.Shape == Enum.PartType.Cylinder then
		return part.Size.X / 2
	end
	return part.Size.Y / 2
end

local function FloatingLabel(props: { over: BasePart, height: number, caption: string, text: string, color: Color3? })
	return e("BillboardGui", {
		Adornee = props.over,
		Size = UDim2.fromScale(WIDTH, HEIGHT),
		StudsOffsetWorldSpace = Vector3.new(0, halfHeight(props.over) + props.height, 0),
		LightInfluence = 0,
		MaxDistance = MAX_DISTANCE,
		ResetOnSpawn = false,
	}, {
		Caption = e("TextLabel", {
			Size = UDim2.fromScale(1, 0.26),
			BackgroundTransparency = 1,
			Text = props.caption,
			TextScaled = true,
			FontFace = Tokens.font(900),
			TextColor3 = INK,
		}),
		Text = e("TextLabel", {
			Position = UDim2.fromScale(0, 0.28),
			Size = UDim2.fromScale(1, 0.72),
			BackgroundTransparency = 1,
			Text = props.text,
			TextScaled = true,
			FontFace = Tokens.font(900),
			TextColor3 = props.color or INK,
		}),
	})
end

return FloatingLabel
