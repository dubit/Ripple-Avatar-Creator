--!strict

--[[
	FaceShapes

	A monolith face described as a flat list of shapes, in face pixels
	(0, 0 at the top left; 50 to the stud), so the same face can be drawn
	two ways:
	  FlatFace     ordinary UI on a SurfaceGui (Frames, TextLabels, images)
	  CurvedFace   wrapped round a cylinder: boxes painted into one image
	               on the drum, text and faces floating just over it

	Shapes, drawn in order (later on top):
	  box    { x, y, w, h, radius, color, transparency?, stroke? = { color, width } }
	         (the stroke is drawn outside the box, like a UIStroke)
	  text   { x, y, w, h, text, size, weight, color, align?, transparency? }
	         one line, vertically centred in its box
	  head   { x, y, size, userId }   a player's round headshot
	  image  { x, y, w, h, image, radius }   a picture (an item's thumbnail),
	         corners rounded by radius px
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local React = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("React"))

local views = script.Parent.Parent
local Tokens = require(views:WaitForChild("Tokens"))

local e = React.createElement

export type Stroke = { color: Color3, width: number }
export type Box = {
	kind: "box",
	x: number,
	y: number,
	w: number,
	h: number,
	radius: number,
	color: Color3,
	transparency: number?,
	stroke: Stroke?,
}
export type Text = {
	kind: "text",
	x: number,
	y: number,
	w: number,
	h: number,
	text: string,
	size: number,
	weight: number,
	color: Color3,
	align: ("left" | "center" | "right")?,
	transparency: number?,
}
export type Head = { kind: "head", x: number, y: number, size: number, userId: number }
export type Image = { kind: "image", x: number, y: number, w: number, h: number, image: string, radius: number }
export type Shape = Box | Text | Head | Image

local FaceShapes = {}

FaceShapes.HEAD_BACKGROUND = Color3.fromRGB(70, 80, 96)

local ALIGN = {
	left = Enum.TextXAlignment.Left,
	center = Enum.TextXAlignment.Center,
	right = Enum.TextXAlignment.Right,
}

function FaceShapes.headImage(userId: number): string
	return `rbxthumb://type=AvatarHeadShot&id={userId}&w=48&h=48`
end

-- The shapes as ordinary UI (fills its parent; one face pixel per pixel).
function FaceShapes.FlatFace(props: { shapes: { Shape } })
	local children: { [string]: any } = {}
	for index, shape in props.shapes do
		local key = `S{index}`
		if shape.kind == "box" then
			local box = shape :: Box
			children[key] = e("Frame", {
				Position = UDim2.fromOffset(box.x, box.y),
				Size = UDim2.fromOffset(box.w, box.h),
				BackgroundColor3 = box.color,
				BackgroundTransparency = box.transparency or 0,
				BorderSizePixel = 0,
				ZIndex = index,
			}, {
				Corner = e("UICorner", { CornerRadius = UDim.new(0, box.radius) }),
				Stroke = if box.stroke then e("UIStroke", { Color = box.stroke.color, Thickness = box.stroke.width }) else nil,
			})
		elseif shape.kind == "text" then
			local text = shape :: Text
			children[key] = e("TextLabel", {
				Position = UDim2.fromOffset(text.x, text.y),
				Size = UDim2.fromOffset(text.w, text.h),
				BackgroundTransparency = 1,
				Text = text.text,
				TextSize = text.size,
				FontFace = Tokens.font(text.weight),
				TextColor3 = text.color,
				TextTransparency = text.transparency or 0,
				TextXAlignment = ALIGN[text.align or "left"],
				ZIndex = index,
			})
		elseif shape.kind == "image" then
			local image = shape :: Image
			children[key] = e("ImageLabel", {
				Position = UDim2.fromOffset(image.x, image.y),
				Size = UDim2.fromOffset(image.w, image.h),
				BackgroundTransparency = 1,
				Image = image.image,
				ZIndex = index,
			}, {
				Corner = e("UICorner", { CornerRadius = UDim.new(0, image.radius) }),
			})
		else
			local head = shape :: Head
			children[key] = e("ImageLabel", {
				Position = UDim2.fromOffset(head.x, head.y),
				Size = UDim2.fromOffset(head.size, head.size),
				BackgroundColor3 = FaceShapes.HEAD_BACKGROUND,
				Image = FaceShapes.headImage(head.userId),
				ZIndex = index,
			}, {
				Corner = e("UICorner", { CornerRadius = UDim.new(0.5, 0) }),
			})
		end
	end
	return e("Frame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 }, children)
end

return FaceShapes
