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

local React = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("React"))
local ReactRoblox = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("ReactRoblox"))
local Network = require(ReplicatedStorage:WaitForChild("Network"))

local views = script.Parent.Parent
local hooks = views:WaitForChild("hooks")
local useBoltState = require(hooks:WaitForChild("useBoltState"))
local useBackInput = require(hooks:WaitForChild("useBackInput"))
local MonolithFace = require(script.Parent:WaitForChild("MonolithFace"))
local MonolithWindow = require(script.Parent:WaitForChild("MonolithWindow"))

local kindsFolder = script.Parent:WaitForChild("kinds")

local e = React.createElement

local TAG = "Monolith"
local PIXELS_PER_STUD = 50
local PROMPT_DISTANCE = 12
local PROMPT_HEIGHT = 3 -- studs above the slab's bottom: an avatar's chest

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

-- The prompt on a monolith's slab (made here, so it's this player's only).
local function Prompt(props: { slab: BasePart, text: string?, object: string, onTrigger: () -> (), onHidden: () -> () })
	local promptRef = React.useRef(nil :: ProximityPrompt?)
	local handlers = React.useRef({ trigger = props.onTrigger, hidden = props.onHidden })
	handlers.current = { trigger = props.onTrigger, hidden = props.onHidden }

	React.useEffect(function()
		-- On the front face, low down where the player is (not the slab's
		-- middle, which is far over their head).
		local spot = Instance.new("Attachment")
		spot.Name = "MonolithPrompt"
		spot.CFrame = CFrame.new(0, -props.slab.Size.Y / 2 + PROMPT_HEIGHT, -props.slab.Size.Z / 2)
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
	end, { props.slab })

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
	local window = nil
	for _, monolith in monoliths do
		local slab = monolith.PrimaryPart
		local kind = kindOf(tostring(monolith:GetAttribute("Kind")))
		if not slab or not kind then
			continue
		end
		local props = propsFor(monolith, slab)
		local key = monolith:GetFullName()
		faces[key] = e("SurfaceGui", {
			Adornee = slab,
			Face = Enum.NormalId.Front,
			SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud,
			PixelsPerStud = PIXELS_PER_STUD,
			LightInfluence = 0,
			ClipsDescendants = true,
			ResetOnSpawn = false,
			ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		}, {
			Face = e(MonolithFace, {
				number = monolith:GetAttribute("Number") :: number?,
				title = kind.title(props),
				userId = if kind.shared then nil else player.UserId,
			}, {
				Body = kind.face(props),
			}),
		})
		local prompt = kind.prompt(props)
		prompts[key] = e(Prompt, {
			slab = slab,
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
				onClose = props.closeWindow,
			}, {
				Content = kind.window(props),
			})
		end
	end

	return e(React.Fragment, nil, {
		Faces = ReactRoblox.createPortal(faces, folder),
		Prompts = e(React.Fragment, nil, prompts),
		Window = window,
	})
end

return Monoliths
