--!strict

--[[
	MonolithFace

	The frame every monolith face shares (placeholder look, after Mall R&D's
	numbered slabs; the user will redesign them): the sequence number, the
	player's face and the title ("Sean's points"), then the kind's body.
	Drawn on a SurfaceGui at 50 pixels per stud, so a 10 x 23 slab is
	500 x 1150; sizes here are those pixels.

	Props: number?, title, userId?, bare?; children: the body (fills below
	the header). bare: no header at all, the body fills the face. No userId (a shared monolith, like an auction): no face, and
	the title takes the whole row.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local React = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("React"))

local MonolithText = require(script.Parent:WaitForChild("MonolithText"))

local e = React.createElement

local HEAD = 96

local function MonolithFace(props: { number: number?, title: string, userId: number?, bare: boolean?, children: any })
	if props.bare then
		return e("Frame", {
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
		}, props.children)
	end
	local inset = if props.userId then HEAD + 20 else 0
	-- With no number, the header moves up to the top.
	local top = if props.number then 104 else 0
	return e("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
	}, {
		Padding = e("UIPadding", {
			PaddingTop = UDim.new(0, 40),
			PaddingBottom = UDim.new(0, 40),
			PaddingLeft = UDim.new(0, 36),
			PaddingRight = UDim.new(0, 36),
		}),
		Number = if props.number
			then e(MonolithText, { text = `#{props.number}`, size = 72, weight = 900, height = 84 })
			else nil,
		Head = props.userId and e("ImageLabel", {
			Position = UDim2.fromOffset(0, top),
			Size = UDim2.fromOffset(HEAD, HEAD),
			BackgroundColor3 = Color3.fromRGB(235, 238, 244),
			Image = `rbxthumb://type=AvatarHeadShot&id={props.userId}&w=150&h=150`,
		}, {
			Corner = e("UICorner", { CornerRadius = UDim.new(0.5, 0) }),
		}),
		Title = e(MonolithText, {
			text = props.title,
			size = 40,
			weight = 900,
			position = UDim2.fromOffset(inset, top),
			width = UDim.new(1, -inset),
			height = HEAD,
			wrap = true,
		}),
		Body = e("Frame", {
			Position = UDim2.fromOffset(0, top + HEAD + 60),
			Size = UDim2.new(1, 0, 1, -(top + HEAD + 60)),
			BackgroundTransparency = 1,
		}, props.children),
	})
end

return MonolithFace
