--!strict

--[[
	WrappedFace (spike, 2026-12-09)

	A monolith face bent round the front of its cylinder base, since Roblox
	draws a SurfaceGui flat (and, on an upright cylinder, turned on its
	side). The face is cut into `strips` thin vertical slices; each slice
	is a flat, invisible part touching the drum at its own angle, and its
	SurfaceGui draws the whole face but clips to that slice. Side by side
	they make one picture spanning `degrees` of the drum.

	No seams: every slice is a whole number of pixels, and each strip is
	BLEED pixels wider on both sides than its slice, drawing its
	neighbours' edge pixels too, so the strips overlap instead of meeting
	edge to edge (where the renderer leaves a hairline).

	At the joins, bright flat colours (the orange cut bar) still show faint
	lines close up: Roblox smooths every SurfaceGui's outermost pixel, and
	overlapping more, or staggering the strips in depth, didn't hide it
	(tried 2026-12-09). More strips make the lines finer.

	The strips follow the slab (the invisible face part in front of the
	drum, which Monoliths turns to face the player), so the picture turns
	with it. The face is `width` x `height` pixels: the arc's length by the
	slab's height, at pixelsPerStud.

	Turned on per monolith by a `WrapDegrees` attribute (e.g. 90) on a
	model with a cylinder named "Base"; `WrapStrips` sets the slices
	(default 16). Without them, Monoliths draws the flat face as before.

	Props:
	  slab, drum (the cylinder), degrees, strips, pixelsPerStud
	  children: the face (drawn once per strip)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local React = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("React"))

local e = React.createElement

local LIFT = 0.03 -- studs off the drum's surface
local BLEED = 3 -- pixels each strip overlaps its neighbours, either side

type Props = {
	slab: BasePart,
	drum: BasePart,
	degrees: number,
	strips: number,
	pixelsPerStud: number,
	children: any,
}

-- The drum's radius (an upright cylinder: its Y and Z are the diameter).
local function radiusOf(drum: BasePart): number
	return math.min(drum.Size.Y, drum.Size.Z) / 2
end

local function WrappedFace(props: Props)
	local parts, setParts = React.useState({} :: { BasePart })
	local radius = radiusOf(props.drum)
	local arc = math.rad(props.degrees)
	local count = math.max(1, math.floor(props.strips))
	local slice = arc / count
	local chord = 2 * (radius + LIFT) * math.sin(slice / 2)
	local height = props.slab.Size.Y
	-- Whole pixels per slice (a fraction leaves a seam where slices meet).
	local sliceWidth = math.floor(radius * arc * props.pixelsPerStud / count)
	local width = sliceWidth * count -- the face's pixels across
	local pixelsHigh = math.floor(height * props.pixelsPerStud)
	-- Each strip, with its overlap: the part grows by the same share.
	local stripWidth = chord * (sliceWidth + 2 * BLEED) / sliceWidth

	React.useEffect(function()
		local folder = Instance.new("Folder")
		folder.Name = "WrappedFace"
		-- Where each strip sits, from the slab: the drum's axis is behind
		-- the slab (it touches the drum's front), each strip turned about it.
		local behind = ((props.slab.Position - props.drum.Position) * Vector3.new(1, 0, 1)).Magnitude
		local offsets: { CFrame } = {}
		local made: { BasePart } = {}
		for index = 1, count do
			local angle = -arc / 2 + (index - 0.5) * slice
			offsets[index] = CFrame.new(0, 0, behind) * CFrame.Angles(0, angle, 0) * CFrame.new(0, 0, -(radius + LIFT))
			local part = Instance.new("Part")
			part.Name = `Strip{index}`
			part.Anchored = true
			part.CanCollide = false
			part.CanQuery = false
			part.CanTouch = false
			part.CastShadow = false
			part.Transparency = 1
			part.Size = Vector3.new(stripWidth, height, 0.05)
			part.CFrame = props.slab.CFrame * offsets[index]
			part.Parent = folder
			made[index] = part
		end
		folder.Parent = workspace
		setParts(made)
		local last = props.slab.CFrame
		local connection = RunService.RenderStepped:Connect(function()
			local now = props.slab.CFrame
			if now == last then
				return
			end
			last = now
			for index, part in made do
				part.CFrame = now * offsets[index]
			end
		end)
		return function()
			connection:Disconnect()
			folder:Destroy()
		end
	end, { props.slab, props.drum, props.degrees, count, stripWidth } :: { any })

	local guis: { [string]: any } = {}
	for index, part in parts do
		-- Left to right as seen from the front: strip 1 is the left slice.
		guis[`Strip{index}`] = e("SurfaceGui", {
			Adornee = part,
			Face = Enum.NormalId.Front,
			SizingMode = Enum.SurfaceGuiSizingMode.FixedSize,
			CanvasSize = Vector2.new(sliceWidth + 2 * BLEED, pixelsHigh),
			LightInfluence = 0,
			ClipsDescendants = true,
			ResetOnSpawn = false,
			ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		}, {
			Whole = e("Frame", {
				Position = UDim2.fromOffset(BLEED - (index - 1) * sliceWidth, 0),
				Size = UDim2.fromOffset(width, pixelsHigh),
				BackgroundTransparency = 1,
			}, props.children),
		})
	end
	return e(React.Fragment, nil, guis)
end

return WrappedFace
