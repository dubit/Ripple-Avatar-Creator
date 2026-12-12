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

-- Where, in the part's own space, `height` studs over its top is. An
-- upright cylinder lies along its X axis (Roblox cylinders are on their
-- side by default), so its top is along X; anything else, along Y.
local function aboveTop(part: BasePart, height: number): Vector3
	if part:IsA("Part") and part.Shape == Enum.PartType.Cylinder then
		local up = if part.CFrame.RightVector.Y >= 0 then 1 else -1
		return Vector3.new(up * (part.Size.X / 2 + height), 0, 0)
	end
	local up = if part.CFrame.UpVector.Y >= 0 then 1 else -1
	return Vector3.new(0, up * (part.Size.Y / 2 + height), 0)
end

local function FloatingLabel(props: { over: BasePart, height: number, caption: string, text: string, color: Color3? })
	-- Hung from an attachment over the part's real top, so it stays over the
	-- middle as the part turns.
	local anchor, setAnchor = React.useState(nil :: Attachment?)
	React.useEffect(function()
		local attachment = Instance.new("Attachment")
		attachment.Name = "FloatingLabel"
		attachment.Position = aboveTop(props.over, props.height)
		attachment.Parent = props.over
		setAnchor(attachment)
		return function()
			attachment:Destroy()
		end
	end, { props.over, props.height } :: { any })
	if not anchor then
		return nil
	end
	return e("BillboardGui", {
		Adornee = anchor,
		Size = UDim2.fromScale(WIDTH, HEIGHT),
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
