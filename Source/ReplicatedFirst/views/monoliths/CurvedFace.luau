--!strict

--[[
	CurvedFace (spike, 2026-12-09; renders nothing in the React tree)

	Boards (FaceShapes lists) wrapped round a cylinder with no seams, in
	`slots` evenly spaced slots round the drum (default 4: 90 degrees
	apart), cycling through the boards (two boards in four slots go 1, 2,
	1, 2; three in three, one each).

	A SurfaceGui can't bend (Roblox draws it flat), but a decal on a
	cylinder's side does: a side face covers 90 degrees of the drum, mapped
	like a picture projected out from the axis onto the box face (across the
	face, tan(angle) is even; measured 2026-12-09, on the Front face). So:
	  · each slot has a shell: a clear cylinder just over the drum, turned
	    so its Front face is that slot, with a Decal showing the board's
	    EditableImage (the image's X runs down the drum, its Y across it from
	    the viewer's right). Boards' boxes (cards, bars) are painted there,
	    pixel by pixel with smooth edges, only when they change.
	  · text and faces float just over the shells, each face and each word
	    on its own small flat part touching the curve (small enough that the
	    flatness hardly shows, with clear backgrounds, so nothing to seam),
	    placed where it falls in its whole line (TextService measures, all
	    at once, cached), so words space as they would in one label.

	Everything follows the drum, which can turn (Monoliths spins it). The
	drum must be an upright cylinder (its height is its X). A board is
	`width` x `height` face pixels at pixelsPerStud; its top is `top` px
	below the drum's top; it must fit 90 degrees (width / pixelsPerStud <=
	the quarter arc). Slots are placed by Drum (so Monoliths' prompts can
	follow them too).

	Needs EditableImage: in a published game, Experience Settings ⟩
	Security ⟩ Allow Mesh / Image APIs. If it can't make one, it says so
	(warn) and draws nothing.

	Props: drum, boards, width, height, top, pixelsPerStud, slots?
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local AssetService = game:GetService("AssetService")
local TextService = game:GetService("TextService")

local React = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("React"))

local views = script.Parent.Parent
local Tokens = require(views:WaitForChild("Tokens"))
local FaceShapes = require(script.Parent:WaitForChild("FaceShapes"))
local Drum = require(script.Parent:WaitForChild("Drum"))

type Shape = FaceShapes.Shape

local IMAGE = Vector2.new(448, 512) -- X: down the drum; Y: across one slot's 90 degrees
local SLOTS = 4 -- by default
-- Studs: the shells off the drum. A cylinder is faceted, and a shell
-- turned other than a quarter (three slots: 120 degrees) has its facets
-- out of step with the drum's, whose corners then poke through in stripes
-- unless the shell clears them (r(1 - cos(half a facet)): ~0.06 here).
local SHELL_LIFT = 0.1
local LIFT = 0.04 -- studs: words and faces off the drum
local WORD_PAD = 4 -- px of clear space round each chunk's part
-- Most letters on one flat part. Splitting words keeps long ones on the
-- curve, but Roblox leaves a visible gap between the pieces of a split
-- word (their positions measure exactly right; it's the rendering), so
-- words stay whole: a long name stands a little off the curve at its ends,
-- seen only from a sharp angle (tried 5, 2026-12-09).
local CHUNK = 64

type Props = {
	drum: BasePart,
	boards: { { Shape } },
	width: number,
	height: number,
	top: number,
	pixelsPerStud: number,
	slots: number?,
}

-- ===== Painting the boxes =====

-- Signed distance from (px, py) to a rounded box (negative inside).
local function distance(box: any, px: number, py: number): number
	local hw, hh = box.w / 2, box.h / 2
	local r = math.min(box.radius, hw, hh)
	local qx = math.abs(px - (box.x + hw)) - (hw - r)
	local qy = math.abs(py - (box.y + hh)) - (hh - r)
	local outside = math.sqrt(math.max(qx, 0) ^ 2 + math.max(qy, 0) ^ 2)
	return outside + math.min(math.max(qx, qy), 0) - r
end

-- Over: paint colour c at alpha a onto pixel i.
local function blend(pixels: buffer, i: number, c: Color3, a: number)
	if a <= 0 then
		return
	end
	local da = buffer.readu8(pixels, i + 3) / 255
	local outA = a + da * (1 - a)
	local function mix(channel: number, offset: number)
		local d = buffer.readu8(pixels, i + offset) / 255
		local v = (channel * a + d * da * (1 - a)) / outA
		buffer.writeu8(pixels, i + offset, math.clamp(math.floor(v * 255 + 0.5), 0, 255))
	end
	mix(c.R, 0)
	mix(c.G, 1)
	mix(c.B, 2)
	buffer.writeu8(pixels, i + 3, math.clamp(math.floor(outA * 255 + 0.5), 0, 255))
end

-- Face pixel coordinates for each image row and column (the image's Y is
-- across the drum, from the viewer's right; its X is down the drum).
local function mapping(props: Props, radius: number, drumHeight: number): ({ number }, { number })
	local across = {} -- image y -> face x
	for y = 0, IMAGE.Y - 1 do
		local angle = math.atan(1 - 2 * (y + 0.5) / IMAGE.Y)
		across[y] = props.width / 2 + angle * radius * props.pixelsPerStud
	end
	local down = {} -- image x -> face y
	for x = 0, IMAGE.X - 1 do
		down[x] = (x + 0.5) / IMAGE.X * drumHeight * props.pixelsPerStud - props.top
	end
	return across, down
end

local function paint(props: Props, boxes: { any }, radius: number, drumHeight: number): buffer
	local pixels = buffer.create(IMAGE.X * IMAGE.Y * 4)
	local across, down = mapping(props, radius, drumHeight)
	for _, box in boxes do
		local stroke = box.stroke
		local reach = (if stroke then stroke.width else 0) + 1.5
		local alpha = 1 - (box.transparency or 0)
		local rows, columns = {}, {}
		for y = 0, IMAGE.Y - 1 do
			local fx = across[y]
			if fx >= box.x - reach and fx <= box.x + box.w + reach then
				table.insert(rows, y)
			end
		end
		for x = 0, IMAGE.X - 1 do
			local fy = down[x]
			if fy >= box.y - reach and fy <= box.y + box.h + reach then
				table.insert(columns, x)
			end
		end
		for _, y in rows do
			local fx = across[y]
			for _, x in columns do
				local d = distance(box, fx, down[x])
				local i = (y * IMAGE.X + x) * 4
				if stroke then
					blend(pixels, i, stroke.color, math.clamp(stroke.width + 0.5 - d, 0, 1) * (1 - math.clamp(0.5 - d, 0, 1)))
				end
				blend(pixels, i, box.color, alpha * math.clamp(0.5 - d, 0, 1))
			end
		end
	end
	return pixels
end

-- ===== Words and faces over the drum =====

local widths: { [string]: number } = {}

local function keyOf(text: string, size: number, weight: number): string
	return `{size}/{weight}/{text}`
end

local function measure(text: string, size: number, weight: number): number
	local params = Instance.new("GetTextBoundsParams")
	params.Text = text
	params.Font = Tokens.font(weight)
	params.Size = size
	params.Width = 100000
	local ok, bounds = pcall(function()
		return TextService:GetTextBoundsAsync(params)
	end)
	if not ok then
		warn(`[CurvedFace] couldn't measure "{text}": {bounds}`)
		return #text * size * 0.55
	end
	return bounds.X
end

-- Measures every { text, size, weight } not yet known, all at once.
local function measureAll(wanted: { { any } })
	local pending = 0
	local asked: { [string]: boolean } = {}
	for _, request in wanted do
		local key = keyOf(request[1], request[2], request[3])
		if widths[key] == nil and not asked[key] then
			asked[key] = true
			pending += 1
			task.spawn(function()
				widths[key] = measure(request[1], request[2], request[3])
				pending -= 1
			end)
		end
	end
	while pending > 0 do
		task.wait()
	end
end

local function widthOf(text: string, size: number, weight: number): number
	return widths[keyOf(text, size, weight)] or 0
end

-- A line's chunks: { piece, through, before? }: the line up to the
-- chunk's end, and, for a chunk inside a word, the line up to its start
-- (its true start, kerning and all; a word's first chunk starts after a
-- space, which measuring would drop, so it's placed by its end instead).
-- At most CHUNK letters per chunk.
local function chunksOf(line: string): { { string } }
	local chunks = {}
	for start, word in string.gmatch(line, "()(%S+)") do
		local count = utf8.len(word) or #word
		local first = 1
		while first <= count do
			local last = math.min(count, first + CHUNK - 1)
			local from = utf8.offset(word, first) :: number
			local to = (utf8.offset(word, last + 1) or (#word + 1)) - 1
			local finish = (start :: number) + to - 1
			local begins = (start :: number) + from - 1
			table.insert(chunks, {
				string.sub(word, from, to),
				string.sub(line, 1, finish),
				if first > 1 then string.sub(line, 1, begins - 1) else nil,
			} :: any)
			first = last + 1
		end
	end
	return chunks
end

-- A piece floating on the drum: where (face px), how big, and what.
type Piece = {
	cx: number,
	cy: number,
	w: number,
	h: number,
	lift: number,
	text: any?,
	image: string?,
	radius: number?, -- px corners; nil: round (a face)
}

local function piecesOf(shapes: { Shape }): { Piece }
	-- Measure everything first, all at once.
	local wanted = {}
	local chunked: { [number]: { { string } } } = {}
	for index, shape in shapes do
		if shape.kind == "text" then
			local text = shape :: FaceShapes.Text
			chunked[index] = chunksOf(text.text)
			table.insert(wanted, { text.text, text.size, text.weight })
			for _, chunk in chunked[index] do
				table.insert(wanted, { chunk[1], text.size, text.weight })
				table.insert(wanted, { chunk[2], text.size, text.weight })
				if chunk[3] then
					table.insert(wanted, { chunk[3], text.size, text.weight })
				end
			end
		end
	end
	measureAll(wanted)

	local pieces: { Piece } = {}
	local heads = 0
	for index, shape in shapes do
		if shape.kind == "text" then
			local text = shape :: FaceShapes.Text
			local total = widthOf(text.text, text.size, text.weight)
			local left = if text.align == "center"
				then text.x + (text.w - total) / 2
				elseif text.align == "right" then text.x + text.w - total
				else text.x
			-- Each chunk where it falls in the whole line: the line up to its
			-- end, less the chunk.
			for _, chunk in chunked[index] do
				local own = widthOf(chunk[1], text.size, text.weight)
				local from = if chunk[3]
					then widthOf(chunk[3], text.size, text.weight)
					else widthOf(chunk[2], text.size, text.weight) - own
				table.insert(pieces, {
					cx = left + from + own / 2,
					cy = text.y + text.h / 2,
					w = own + 2 * WORD_PAD,
					h = text.h,
					lift = LIFT,
					text = { word = chunk[1], size = text.size, weight = text.weight, color = text.color, transparency = text.transparency or 0 },
				})
			end
		elseif shape.kind == "head" then
			local head = shape :: FaceShapes.Head
			heads += 1
			table.insert(pieces, {
				cx = head.x + head.size / 2,
				cy = head.y + head.size / 2,
				w = head.size,
				h = head.size,
				lift = LIFT + heads * 0.004, -- overlapping faces mustn't fight
				image = FaceShapes.headImage(head.userId),
			})
		elseif shape.kind == "image" then
			local image = shape :: FaceShapes.Image
			table.insert(pieces, {
				cx = image.x + image.w / 2,
				cy = image.y + image.h / 2,
				w = image.w,
				h = image.h,
				lift = LIFT,
				image = image.image,
				radius = image.radius,
			})
		end
	end
	return pieces
end

type Made = { part: BasePart, gui: SurfaceGui, label: TextLabel, image: ImageLabel, corner: UICorner }

local function make(folder: Instance, guis: Instance): Made
	local part = Instance.new("Part")
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Transparency = 1
	part.Parent = folder
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
	gui.LightInfluence = 0
	gui.ResetOnSpawn = false
	gui.Adornee = part
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Parent = gui
	local image = Instance.new("ImageLabel")
	image.Size = UDim2.fromScale(1, 1)
	image.BackgroundColor3 = FaceShapes.HEAD_BACKGROUND
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.5, 0)
	corner.Parent = image
	image.Parent = gui
	gui.Parent = guis
	return { part = part, gui = gui, label = label, image = image, corner = corner }
end

local function dress(made: Made, piece: Piece, pixelsPerStud: number)
	made.part.Size = Vector3.new(piece.w / pixelsPerStud, piece.h / pixelsPerStud, 0.05)
	made.gui.CanvasSize = Vector2.new(math.ceil(piece.w), math.ceil(piece.h))
	local text = piece.text
	made.label.Visible = text ~= nil
	made.image.Visible = piece.image ~= nil
	if text then
		made.label.Text = text.word
		made.label.TextSize = text.size
		made.label.FontFace = Tokens.font(text.weight)
		made.label.TextColor3 = text.color
		made.label.TextTransparency = text.transparency
	end
	if piece.image then
		made.image.Image = piece.image
		-- A face: round, on a backing; a picture: its own corners, clear.
		made.corner.CornerRadius = if piece.radius then UDim.new(0, piece.radius) else UDim.new(0.5, 0)
		made.image.BackgroundTransparency = if piece.radius then 1 else 0
	end
end

-- ===== The component =====

local function boxesOf(shapes: { Shape }): ({ any }, string)
	local boxes, keys = {}, {}
	for _, shape in shapes do
		if shape.kind == "box" then
			local box = shape :: any
			table.insert(boxes, box)
			local stroke = box.stroke
			table.insert(keys, `{box.x},{box.y},{box.w},{box.h},{box.radius},{box.color:ToHex()},{box.transparency or 0},{if stroke then stroke.color:ToHex() .. stroke.width else ""}`)
		end
	end
	return boxes, table.concat(keys, ";")
end

local function radiusOf(drum: BasePart): number
	return math.min(drum.Size.Y, drum.Size.Z) / 2
end

local axisOf = Drum.axisOf

-- A slot's turn from the drum's front, and its shell's place on the axis
-- (Front face out of the slot; X up, like the drum).
local slotTurn = Drum.slotTurn
local UPRIGHT = CFrame.Angles(0, 0, math.pi / 2)

local function CurvedFace(props: Props)
	local state = React.useRef(nil :: any)
	local boardCount = #props.boards
	local slots = props.slots or SLOTS

	-- Set up once per drum: an image per board, a shell per slot, the
	-- pieces' homes.
	React.useEffect(function()
		local drum = props.drum
		local images: { EditableImage } = {}
		for index = 1, boardCount do
			local ok, image = pcall(function()
				return AssetService:CreateEditableImage({ Size = IMAGE })
			end)
			if not ok then
				warn(`[CurvedFace] can't make an EditableImage for {drum:GetFullName()} (is Allow Mesh / Image APIs on?): {image}`)
				for _, made in images do
					made:Destroy()
				end
				return nil
			end
			images[index] = image
		end
		local folder = Instance.new("Folder")
		folder.Name = "CurvedFace"
		folder.Parent = workspace
		local guis = Instance.new("Folder")
		guis.Name = "CurvedFace"
		guis.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
		-- The shells: clear cylinders just over the drum, one per slot,
		-- each showing its board on its Front face (the 90 degrees measured).
		local shells: { BasePart } = {}
		for slot = 1, slots do
			local shell = Instance.new("Part")
			shell.Name = `Shell{slot}`
			shell.Shape = Enum.PartType.Cylinder
			shell.Anchored = true
			shell.CanCollide = false
			shell.CanQuery = false
			shell.CanTouch = false
			shell.CastShadow = false
			shell.Transparency = 1
			shell.Size = Vector3.new(drum.Size.X, drum.Size.Y + 2 * SHELL_LIFT, drum.Size.Z + 2 * SHELL_LIFT)
			local decal = Instance.new("Decal")
			decal.Face = Enum.NormalId.Front
			decal.TextureContent = Content.fromObject(images[(slot - 1) % boardCount + 1])
			decal.Parent = shell
			shell.Parent = folder
			shells[slot] = shell
		end
		local current = {
			images = images,
			painted = {} :: { [number]: string },
			made = {} :: { Made },
			offsets = {} :: { CFrame },
			slots = {} :: { number }, -- each piece's slot
			shown = {} :: { [number]: boolean }, -- slots facing the camera
			folder = folder,
			guis = guis,
			last = nil :: CFrame?,
			latest = nil :: any,
		}
		state.current = current
		local connection = RunService.RenderStepped:Connect(function()
			local now = drum.CFrame
			local camera = workspace.CurrentCamera
			-- Only the slots facing the camera draw their words and faces
			-- (the others are round the back: no need for hundreds of them).
			local axis = axisOf(drum)
			local toCamera = (camera.CFrame.Position - drum.Position) * Vector3.new(1, 0, 1)
			local changed = false
			for slot = 1, slots do
				local out = (axis * slotTurn(slot, slots)).LookVector
				local facing = toCamera.Magnitude < 1e-3 or out:Dot(toCamera.Unit) > -0.2
				if current.shown[slot] ~= facing then
					current.shown[slot] = facing
					changed = true
				end
			end
			if changed then
				for index, made in current.made do
					made.gui.Enabled = current.shown[current.slots[index]] == true
				end
			end
			if current.last == now then
				return
			end
			current.last = now
			for slot, shell in shells do
				shell.CFrame = axis * slotTurn(slot, slots) * UPRIGHT
			end
			for index, made in current.made do
				local offset = current.offsets[index]
				if offset and made.gui.Enabled then
					made.part.CFrame = axis * offset
				end
			end
		end)
		return function()
			connection:Disconnect()
			state.current = nil
			folder:Destroy()
			guis:Destroy()
			for _, image in images do
				image:Destroy()
			end
		end
	end, { props.drum, boardCount, slots } :: { any })

	-- Every change: repaint boards whose boxes changed; place the words and
	-- faces of every slot.
	React.useEffect(function()
		local current = state.current
		if not current then
			return
		end
		local drum = props.drum
		local radius = radiusOf(drum)
		local drumHeight = drum.Size.X
		for index, board in props.boards do
			local boxes, key = boxesOf(board)
			if key ~= current.painted[index] then
				current.painted[index] = key
				current.images[index]:WritePixelsBuffer(Vector2.zero, IMAGE, paint(props, boxes, radius, drumHeight))
			end
		end
		local boards = props.boards
		current.latest = boards
		task.spawn(function()
			local perBoard = {}
			for index, board in boards do
				perBoard[index] = piecesOf(board) -- may yield (measuring text)
			end
			if state.current ~= current or current.latest ~= boards then
				return
			end
			local pps = props.pixelsPerStud
			local count = 0
			for slot = 1, slots do
				for _, piece in perBoard[(slot - 1) % #boards + 1] do
					count += 1
					local made = current.made[count] or make(current.folder, current.guis)
					current.made[count] = made
					dress(made, piece, pps)
					current.slots[count] = slot
					made.gui.Enabled = current.shown[slot] == true
					local angle = (piece.cx - props.width / 2) / (radius * pps)
					local up = drumHeight / 2 - (props.top + piece.cy) / pps
					current.offsets[count] = slotTurn(slot, slots) * CFrame.Angles(0, angle, 0) * CFrame.new(0, up, -(radius + SHELL_LIFT + piece.lift))
				end
			end
			for index = #current.made, count + 1, -1 do
				current.made[index].part:Destroy()
				current.made[index].gui:Destroy()
				current.made[index] = nil
				current.offsets[index] = nil
				current.slots[index] = nil
			end
			current.last = nil -- place them on the next frame
		end)
		return nil
	end, { props.boards, props.drum, slots } :: { any })

	return nil
end

return CurvedFace
