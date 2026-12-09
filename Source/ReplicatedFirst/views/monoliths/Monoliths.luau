--!strict

--[[
	Monoliths

	Points and rewards live in the space (features/points-auctions): every
	Workspace model tagged `Monolith` shows the local player their own
	numbers on its face, and its proximity prompt does its one thing or opens
	a window. Nothing goes on the HUD (user, 2026-12-02).

	A monolith is a Model tagged `Monolith` with:
	  · a `Kind` attribute: which view it gets (kinds/<Kind>: ShareLink,
	    Invites, Tasks, Points, Auction)
	  · optionally a `Number` attribute: its place in the sequence ("#1")
	  · a PrimaryPart (the slab): its Front face gets the SurfaceGui, and the
	    prompt sits on that face at about chest height (PROMPT_HEIGHT above
	    the slab's bottom), where a player standing at it is looking
	An auction monolith shows the lot whose `monolith` is the model's Name.

	Faces are SurfaceGuis in the player's PlayerGui (a portal from this
	tree, adorned to the slab), so the same slab shows everyone their own
	numbers. Windows draw over the HUD inside its SkinRoot, and close on
	Back, on the close button, on tapping outside, or on walking away (the
	prompt going out of range).

	A kind module returns:
	  shared: boolean?             true: the monolith isn't the player's own
	                               (an auction), so its face has no name or
	                               face in the header
	  bare: boolean?               true: no header on the face (no number,
	                               title or player); the body fills it
	  promptHeight: number?        studs over the slab's bottom for the
	                               prompt (default PROMPT_HEIGHT)
	  turns: boolean?              true: the monolith turns (about the Y
	                               axis) to face this player; every part but
	                               one named "Base" turns, about the Base's
	                               centre (or the model's pivot)
	  above(props) -> element?     things floating over it (FloatingItem,
	                               FloatingLabel), drawn in the portal
	  windowSize: Vector2?         its window's size (design px), if not the
	                               standard one
	  boards(props) -> { { Shape } }?   the face as boards of FaceShapes
	                               (instead of face): wrapped round the
	                               cylinder Base of a monolith with a
	                               CurvedFace attribute, four round it
	                               (CurvedFace; spike), else the first drawn
	                               as ordinary UI
	  spin: number?                degrees a second the Base turns, steadily
	                               (the face turns with it; the prompt stays)
	  face(props) -> element       the face's body (MonolithFace adds the
	                               number, title and the player's name/face)
	  title(props) -> string       "Sean's points"
	  prompt(props) -> { text, run }?   what the prompt says and does (nil:
	                               no prompt); run gets props and may call
	                               props.openWindow()
	  window(props) -> element?    the window's content, if it has one
	props: { monolith, slab, userId, name, points, auctions, bids, now,
	         openWindow, closeWindow, windowOpen }
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local React = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("React"))
local ReactRoblox = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("ReactRoblox"))
local Network = require(ReplicatedStorage:WaitForChild("Network"))

local views = script.Parent.Parent
local hooks = views:WaitForChild("hooks")
local useBoltState = require(hooks:WaitForChild("useBoltState"))
local useBackInput = require(hooks:WaitForChild("useBackInput"))
local MonolithFace = require(script.Parent:WaitForChild("MonolithFace"))
local MonolithWindow = require(script.Parent:WaitForChild("MonolithWindow"))
local FaceShapes = require(script.Parent:WaitForChild("FaceShapes"))
local CurvedFace = require(script.Parent:WaitForChild("CurvedFace"))

local kindsFolder = script.Parent:WaitForChild("kinds")

local e = React.createElement

local TAG = "Monolith"
local PIXELS_PER_STUD = 50
local PROMPT_DISTANCE = 12
local PROMPT_HEIGHT = 3 -- studs above the slab's bottom: an avatar's chest
local TURN_RATE = 5 -- how fast a turning monolith catches up (per second)

local DEFAULT_POINTS = { ready = false, balance = 0, held = 0, available = 0, totals = {}, counts = {}, recent = {}, pages = 0 }
local DEFAULT_AUCTIONS = { lots = {} }
local DEFAULT_BIDS = { bids = {} }

local kindCache: { [string]: any } = {}
local function kindOf(name: string): any?
	if kindCache[name] == nil then
		local module = kindsFolder:FindFirstChild(name) -- optional: an unknown Kind shows nothing
		kindCache[name] = if module and module:IsA("ModuleScript") then require(module) :: any else false
	end
	return kindCache[name] or nil
end

-- The tagged monoliths in the Workspace, kept current as they stream in
-- and out.
local function useMonoliths(): { Model }
	local list, setList = React.useState({} :: { Model })
	React.useEffect(function()
		local function refresh()
			local found = {}
			for _, instance in CollectionService:GetTagged(TAG) do
				if instance:IsA("Model") and instance:IsDescendantOf(workspace) then
					table.insert(found, instance)
				end
			end
			setList(found)
		end
		refresh()
		local added = CollectionService:GetInstanceAddedSignal(TAG):Connect(refresh)
		local removed = CollectionService:GetInstanceRemovedSignal(TAG):Connect(refresh)
		return function()
			added:Disconnect()
			removed:Disconnect()
		end
	end, {})
	return list
end

-- Server time, ticking once a second (countdowns).
local function useNow(): number
	local now, setNow = React.useState(math.floor(workspace:GetServerTimeNow()))
	React.useEffect(function()
		local running = true
		task.spawn(function()
			while running do
				task.wait(1)
				if running then
					setNow(math.floor(workspace:GetServerTimeNow()))
				end
			end
		end)
		return function()
			running = false
		end
	end, {})
	return now
end

local function yawOf(direction: Vector3): number
	return math.atan2(-direction.X, -direction.Z)
end

-- Turns a monolith to face this player (locally: everyone sees it facing
-- them). Its parts go back where they were when it unmounts.
local function Turner(props: { monolith: Model })
	React.useEffect(function()
		local monolith = props.monolith
		-- The Base stays put, unless the face is painted on it (CurvedFace).
		local base = monolith:FindFirstChild("Base") -- optional
		local turnsBase = monolith:GetAttribute("CurvedFace") == true
		local centre = if base and base:IsA("BasePart") then base.Position else monolith:GetPivot().Position
		local pivot = CFrame.new(centre)
		local slab = monolith.PrimaryPart :: BasePart
		local parts: { [BasePart]: CFrame } = {}
		for _, part in monolith:GetDescendants() do
			if part:IsA("BasePart") and (part ~= base or turnsBase) then
				parts[part] = pivot:ToObjectSpace(part.CFrame)
			end
		end
		local home = yawOf(slab.CFrame.LookVector)
		local turned = 0 -- radians from home
		local connection = RunService.RenderStepped:Connect(function(dt: number)
			local character = Players.LocalPlayer.Character
			local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
			if not root then
				return
			end
			local flat = (root.Position - centre) * Vector3.new(1, 0, 1)
			if flat.Magnitude < 0.5 then
				return
			end
			-- The slab's front (its look vector) toward the player.
			local wanted = yawOf(flat) - home
			local gap = (wanted - turned + math.pi) % (2 * math.pi) - math.pi
			if math.abs(gap) < 1e-3 then
				return
			end
			turned += gap * (1 - math.exp(-TURN_RATE * dt))
			local turn = pivot * CFrame.Angles(0, turned, 0)
			for part, offset in parts do
				part.CFrame = turn * offset
			end
		end)
		return function()
			connection:Disconnect()
			for part, offset in parts do
				part.CFrame = pivot * offset
			end
		end
	end, { props.monolith })
	return nil
end

-- Spins a monolith's Base steadily about its own upright axis (locally).
local function Spinner(props: { base: BasePart, degreesPerSecond: number })
	React.useEffect(function()
		local base = props.base
		local home = base.CFrame
		local turned = 0
		local connection = RunService.RenderStepped:Connect(function(dt: number)
			turned = (turned + math.rad(props.degreesPerSecond) * dt) % (2 * math.pi)
			base.CFrame = CFrame.new(home.Position) * CFrame.Angles(0, turned, 0) * home.Rotation
		end)
		return function()
			connection:Disconnect()
			base.CFrame = home
		end
	end, { props.base, props.degreesPerSecond } :: { any })
	return nil
end

-- The prompt on a monolith's slab (made here, so it's this player's only).
local function Prompt(props: { slab: BasePart, height: number?, text: string?, object: string, onTrigger: () -> (), onHidden: () -> () })
	local promptRef = React.useRef(nil :: ProximityPrompt?)
	local handlers = React.useRef({ trigger = props.onTrigger, hidden = props.onHidden })
	handlers.current = { trigger = props.onTrigger, hidden = props.onHidden }

	React.useEffect(function()
		-- On the front face, low down where the player is (not the slab's
		-- middle, which is far over their head).
		local spot = Instance.new("Attachment")
		spot.Name = "MonolithPrompt"
		spot.CFrame = CFrame.new(0, -props.slab.Size.Y / 2 + (props.height or PROMPT_HEIGHT), -props.slab.Size.Z / 2)
		spot.Parent = props.slab
		local prompt = Instance.new("ProximityPrompt")
		prompt.Name = "MonolithPrompt"
		prompt.MaxActivationDistance = PROMPT_DISTANCE
		prompt.RequiresLineOfSight = false
		prompt.HoldDuration = 0
		prompt.Enabled = false
		local triggered = prompt.Triggered:Connect(function()
			handlers.current.trigger()
		end)
		local hidden = prompt.PromptHidden:Connect(function()
			handlers.current.hidden()
		end)
		prompt.Parent = spot
		promptRef.current = prompt
		return function()
			triggered:Disconnect()
			hidden:Disconnect()
			spot:Destroy()
		end
	end, { props.slab, props.height } :: { any })

	React.useEffect(function()
		local prompt = promptRef.current
		if prompt then
			prompt.ActionText = props.text or ""
			prompt.ObjectText = props.object
			prompt.Enabled = props.text ~= nil
		end
	end, { props.text, props.object } :: { any })

	return nil
end

local function Monoliths()
	local monoliths = useMonoliths()
	local now = useNow()
	local points = useBoltState(Network.State.Points, DEFAULT_POINTS :: any)
	local auctions = useBoltState(Network.State.Auctions, DEFAULT_AUCTIONS :: any)
	local bids = useBoltState(Network.State.Bids, DEFAULT_BIDS :: any)
	local open, setOpen = React.useState(nil :: Model?)

	local player = Players.LocalPlayer
	local folder = React.useMemo(function()
		local playerGui = player:WaitForChild("PlayerGui")
		local existing = playerGui:FindFirstChild("Monoliths")
		if existing then
			existing:Destroy()
		end
		local made = Instance.new("Folder")
		made.Name = "Monoliths"
		made.Parent = playerGui
		return made
	end, {})

	useBackInput(function(): boolean
		if open then
			setOpen(nil)
			return true
		end
		return false
	end)

	local function propsFor(monolith: Model, slab: BasePart): any
		return {
			monolith = monolith,
			slab = slab,
			userId = player.UserId,
			name = player.DisplayName,
			points = points,
			auctions = auctions,
			bids = (bids :: any).bids or {},
			now = now,
			windowOpen = open == monolith,
			openWindow = function()
				setOpen(monolith)
			end,
			closeWindow = function()
				setOpen(function(current: Model?)
					return if current == monolith then nil else current
				end)
			end,
		}
	end

	local faces = {}
	local prompts = {}
	local extras = {}
	local window = nil
	for _, monolith in monoliths do
		local slab = monolith.PrimaryPart
		local kind = kindOf(tostring(monolith:GetAttribute("Kind")))
		if not slab or not kind then
			continue
		end
		local props = propsFor(monolith, slab)
		local key = monolith:GetFullName()
		local boards = if kind.boards then kind.boards(props) else nil
		local face = if boards
			then e(FaceShapes.FlatFace, { shapes = boards[1] })
			else e(MonolithFace, {
				number = monolith:GetAttribute("Number") :: number?,
				title = kind.title(props),
				userId = if kind.shared then nil else player.UserId,
				bare = kind.bare,
			}, {
				Body = kind.face(props),
			})
		-- Spike: painted round a cylinder Base if the model asks.
		local drum = monolith:FindFirstChild("Base") -- optional
		if boards and monolith:GetAttribute("CurvedFace") == true and drum and drum:IsA("Part") and drum.Shape == Enum.PartType.Cylinder then
			-- The boards are the slab's size, as far down from the drum's top
			-- as the slab's top is (an upright cylinder's height is its X).
			local drumTop = drum.Position.Y + drum.Size.X / 2
			local slabTop = slab.Position.Y + slab.Size.Y / 2
			faces[key] = e(CurvedFace, {
				drum = drum,
				boards = boards,
				width = slab.Size.X * PIXELS_PER_STUD,
				height = slab.Size.Y * PIXELS_PER_STUD,
				top = (drumTop - slabTop) * PIXELS_PER_STUD,
				pixelsPerStud = PIXELS_PER_STUD,
			})
			if kind.spin then
				extras[key .. "/Spin"] = e(Spinner, { base = drum, degreesPerSecond = kind.spin })
			end
		else
			faces[key] = e("SurfaceGui", {
				Adornee = slab,
				Face = Enum.NormalId.Front,
				SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud,
				PixelsPerStud = PIXELS_PER_STUD,
				LightInfluence = 0,
				ClipsDescendants = true,
				ResetOnSpawn = false,
				ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
			}, { Face = face })
		end
		if kind.turns then
			extras[key .. "/Turn"] = e(Turner, { monolith = monolith })
		end
		if kind.above then
			faces[key .. "/Above"] = kind.above(props)
		end
		local prompt = kind.prompt(props)
		prompts[key] = e(Prompt, {
			slab = slab,
			height = kind.promptHeight,
			text = prompt and prompt.text or nil,
			object = kind.title(props),
			onTrigger = function()
				if prompt then
					prompt.run(props)
				end
			end,
			onHidden = props.closeWindow,
		})
		if open == monolith and kind.window then
			window = e(MonolithWindow, {
				title = kind.title(props),
				size = kind.windowSize,
				onClose = props.closeWindow,
			}, {
				Content = kind.window(props),
			})
		end
	end

	return e(React.Fragment, nil, {
		Faces = ReactRoblox.createPortal(faces, folder),
		Prompts = e(React.Fragment, nil, prompts),
		Turners = e(React.Fragment, nil, extras),
		Window = window,
	})
end

return Monoliths
