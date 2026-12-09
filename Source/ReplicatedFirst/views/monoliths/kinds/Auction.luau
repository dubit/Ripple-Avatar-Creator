--!strict

--[[
	Auction monolith: the lot standing on it (AuctionsModel: the lot whose
	`monolith` is this model's Name; a live one first, else the latest that
	ended).

	Shared, not the player's own, and bare: no header, the cards are the
	whole face. The monolith is a drum (its "Base", a cylinder just tall
	enough for the boards, with room under them for the prompt) that spins
	steadily (spin), with two boards wrapped round it four times, 1, 2, 1,
	2 (boards; CurvedFace): the leaderboard, and the rest. Its PrimaryPart
	is an invisible part on the drum's front the boards' size: it sets
	their size and height, and holds the prompt, which stays put. Over the
	drum float the item (FloatingItem: its 3D model, bobbing and swaying)
	and the time left or how it ended (FloatingLabel).

	The face is the race (user, 2026-12-09: a top-N that shows thousands
	bid and a few are in contention, as real people):
	  · copies and how many are bidding, with a strip of faces
	  · the top FACE_ROWS bidders (rank, face, name, a bar for the bid)
	  · the cut line: where the winning copies end, and the lowest bid
	    that's in
	  · the player's own row (rank and bid, or what it takes to get in)
	  · the latest bids, as they come
	The window (the prompt) has the bid or claim on the left and the full
	ranking, a page at a time, on the right (AuctionRanking).

	Phases (phaseOf): live; closing (the last snipeWindow seconds, when a
	bid extends it); finishing (past its finish, before a server has
	settled it and sent the result: usually seconds); ended. A cancelled lot
	isn't shown. In Studio a `Preview` attribute shows a made-up lot in a
	given state instead (AuctionPreviews).

	The prompt: Bid / Raise bid while it's live or closing, Claim once
	they've won, Results once it's ended otherwise; none while finishing.

	The suggested bid (a placeholder rule, to tune): the least that ranks,
	plus a margin that grows as the finish nears (a quarter of the spread
	between the top and lowest winning bids with over an hour left, half
	within the hour, all of it in the last ten minutes), never less than
	beats their own bid, and never more than they can bid.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local React = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("React"))
local Bolt = require(ReplicatedStorage:WaitForChild("Bolt"))
local PointsConfig = require(ReplicatedStorage:WaitForChild("Config"):WaitForChild("PointsConfig"))
local AuctionConfig = require(ReplicatedStorage:WaitForChild("Config"):WaitForChild("AuctionConfig"))

local monoliths = script.Parent.Parent
local views = monoliths.Parent
local WindowText = require(monoliths:WaitForChild("WindowText"))
local AuctionPreviews = require(monoliths:WaitForChild("AuctionPreviews"))
local AuctionRanking = require(monoliths:WaitForChild("AuctionRanking"))
local FloatingItem = require(monoliths:WaitForChild("FloatingItem"))
local FloatingLabel = require(monoliths:WaitForChild("FloatingLabel"))
local FaceShapes = require(monoliths:WaitForChild("FaceShapes"))
local Tokens = require(views:WaitForChild("Tokens"))
local Sounds = require(views:WaitForChild("Sounds"))
local useSkin = require(views:WaitForChild("hooks"):WaitForChild("useSkin"))
local PillButton = require(views:WaitForChild("components"):WaitForChild("PillButton"))
local NotificationsPrompt = require(views:WaitForChild("NotificationsPrompt"))

local e = React.createElement

local bidRemote = Bolt.RemoteFunction("AuctionBid")
local claimRemote = Bolt.RemoteFunction("AuctionClaim")

local GREEN = Color3.fromRGB(30, 140, 90)
local RED = Color3.fromRGB(180, 40, 60)
local PANEL = Color3.fromRGB(38, 46, 58) -- the face's dark cards
local PAPER = Color3.fromRGB(240, 242, 246) -- text on them
local MEDALS = { Color3.fromRGB(255, 204, 77), Color3.fromRGB(205, 214, 228), Color3.fromRGB(226, 152, 92) }

local FACE_ROWS = 5 -- top bidders on the face
local CROWD_FACES = 7 -- faces in the crowd strip
local FEED_LINES = 3 -- latest bids on the face
local ITEM_HEIGHT = 8 -- studs over the drum's top: the item's centre (it's FloatingItem's 13.5 studs)
local LABEL_HEIGHT = 17.5 -- and the time's

local REFUSALS: { [string]: string } = {
	closed = "This auction isn't taking bids.",
	ended = "This auction has ended.",
	["bad amount"] = "Bid a whole number of points.",
	raise = "Bid more than your current bid.",
	low = "That wouldn't win a copy.",
	points = `You don't have enough {PointsConfig.name} available.`,
	outbid = "Someone outbid that just now.",
	unavailable = "Couldn't reach the auction. Try again.",
	busy = "Slow down a moment, then try again.",
	["not won"] = "You didn't win this one.",
	["not here"] = "Stand by the auction to claim it.",
	gone = "This auction has closed.",
	["try again"] = "Roblox didn't answer. Try again.",
	["sold out"] = "There are no copies left to claim. Staff have been told.",
	claimed = "You've already claimed it.",
	preview = "This is a Studio preview, not a real auction, so it can't take bids or claims.",
}

local Auction = {}
Auction.shared = true
Auction.bare = true
Auction.spin = 12 -- degrees a second: the drum turns steadily, so everyone sees both boards
Auction.promptHeight = -0.5 -- studs from the boards' bottom: under them, near the floor
Auction.windowSize = Vector2.new(780, 500)

-- ===== The lot =====

-- The lot on this monolith, if any, from the server's lots.
local function realLot(props: any): any?
	local best = nil
	for _, lot in props.auctions.lots do
		if lot.monolith ~= props.monolith.Name or lot.state == "cancelled" then
			continue
		end
		if lot.state == "live" then
			return lot
		end
		if not best or lot.finishAt > best.finishAt then
			best = lot
		end
	end
	return best
end

-- The lot on this monolith and this player's bid on it (a Studio preview's
-- made-up ones if it has a Preview attribute).
local function view(props: any): (any?, any?)
	local preview = props.monolith:GetAttribute("Preview")
	if type(preview) == "string" and RunService:IsStudio() then
		local found, lot, mine = AuctionPreviews.get(preview, props.now)
		if found then
			return lot, mine
		end
		warn(`[Auction] {props.monolith:GetFullName()} has an unknown Preview "{preview}"`)
	end
	local lot = realLot(props)
	return lot, if lot then props.bids[lot.id] else nil
end

type Phase = "live" | "closing" | "finishing" | "ended"

local function phaseOf(lot: any, now: number): Phase
	if lot.state ~= "live" then
		return "ended"
	end
	local left = lot.finishAt - now
	if left <= 0 then
		return "finishing"
	end
	return if left <= AuctionConfig.snipeWindow then "closing" else "live"
end

local function bidding(phase: Phase): boolean
	return phase == "live" or phase == "closing"
end

local function hasBid(mine: any?): boolean
	return mine ~= nil and mine.amount > 0
end

local function countdown(seconds: number): string
	if seconds <= 0 then
		return "Ended"
	end
	local d = seconds // 86400
	local h = (seconds % 86400) // 3600
	local m = (seconds % 3600) // 60
	local s = seconds % 60
	if d > 0 then
		return `{d}d {h}h {m}m`
	elseif h > 0 then
		return `{h}h {m}m {s}s`
	end
	return `{m}m {s}s`
end

local function ago(seconds: number): string
	if seconds < 60 then
		return `{math.max(0, seconds)}s ago`
	elseif seconds < 3600 then
		return `{seconds // 60}m ago`
	end
	return `{seconds // 3600}h ago`
end

-- The least they can bid: what ranks, and more than their own bid.
local function floorOf(lot: any, mine: any?): number
	return if hasBid(mine) then math.max(lot.minimum, mine.amount + 1) else lot.minimum
end

-- The most they can bid: what's available, plus their own bid's hold if
-- it's still winning (a raise only holds the difference).
local function spendableOf(available: number, mine: any?): number
	return available + (if mine and mine.winning then mine.amount else 0)
end

function Auction.suggest(lot: any, available: number, now: number, mine: any?): number
	local floor = floorOf(lot, mine)
	local spread = math.max(1, lot.top - lot.lowest)
	local left = lot.finishAt - now
	local share = if left > 3600 then 0.25 elseif left > 600 then 0.5 else 1
	local suggested = lot.minimum + math.ceil(spread * share)
	if lot.bids < lot.copies then
		suggested = math.ceil(lot.lowest * 0.5 + spread * share)
	end
	return math.max(floor, math.min(suggested, spendableOf(available, mine)))
end

-- Where they stand, for the face's last line and the window.
local function standing(phase: Phase, mine: any?): (string, Color3?)
	if phase == "ended" then
		if mine and mine.won then
			return if mine.claimed then "You won · claimed" else "You won! Claim it here", GREEN
		end
		return if hasBid(mine) then "Your bid didn't win" else "", nil
	end
	if phase == "finishing" then
		return if hasBid(mine) then "Picking the winners…" else "", nil
	end
	if not hasBid(mine) then
		return "No bid from you yet", nil
	end
	return `Your bid {Tokens.grouped(mine.amount)} · ` .. (if mine.winning then "winning" else "outbid"), if mine.winning then GREEN else RED
end

-- ===== Over the monolith =====

function Auction.title(props: any): string
	local lot = view(props)
	return if lot then lot.name else "Auction"
end

function Auction.above(props: any): any
	local lot, mine = view(props)
	if not lot then
		return nil
	end
	local phase = phaseOf(lot, props.now)
	local caption, text, color = "TIME REMAINING", countdown(lot.finishAt - props.now), nil
	if phase == "closing" then
		caption, color = "FINAL MINUTES", RED
	elseif phase == "finishing" then
		caption, text = "AUCTION ENDING", "Picking winners…"
	elseif phase == "ended" then
		caption, text = "AUCTION CLOSED", "Ended"
		if mine and mine.won then
			text, color = if mine.claimed then "You won" else "You won!", GREEN
		end
	end
	-- Over the drum (the Base), or the slab if there's none.
	local drum = props.monolith:FindFirstChild("Base") -- optional
	local over = if drum and drum:IsA("BasePart") then drum else props.slab
	return e(React.Fragment, nil, {
		Item = if lot.typeName
			then e(FloatingItem, { slab = props.slab, over = over, assetId = lot.assetId, typeName = lot.typeName, height = ITEM_HEIGHT })
			else nil,
		Time = e(FloatingLabel, { over = over, height = LABEL_HEIGHT, caption = caption, text = text, color = color }),
	})
end

-- ===== The face =====

-- The face is boards of shapes (FaceShapes), in face pixels: FACE_WIDTH
-- across and BOARD_HEIGHT down (the slab's 10 x 6.8 studs), wrapped round
-- the drum (or the first drawn flat).
local FACE_WIDTH = 500
local BOARD_HEIGHT = 340
local ROW = 40 -- a bidder's row
local CARD_INSET = 6 -- px each side: room for the card's border (drawn outside it)
local CARD_PAD_X, CARD_PAD_Y = 16, 10
local CARD_STROKE = { color = Color3.fromRGB(200, 206, 216), width = 3 }
local YOU_GREEN = Color3.fromRGB(120, 230, 160)

type Shape = FaceShapes.Shape

local function text(list: { Shape }, x: number, y: number, w: number, h: number, value: string, size: number, weight: number, color: Color3, align: ("left" | "center" | "right")?, transparency: number?)
	table.insert(list, { kind = "text", x = x, y = y, w = w, h = h, text = value, size = size, weight = weight, color = color, align = align, transparency = transparency } :: any)
end

local function box(list: { Shape }, x: number, y: number, w: number, h: number, radius: number, color: Color3, transparency: number?, stroke: any?)
	table.insert(list, { kind = "box", x = x, y = y, w = w, h = h, radius = radius, color = color, transparency = transparency, stroke = stroke } :: any)
end

-- A dark card at y, `height` tall; returns its content's left, top, width.
local function card(list: { Shape }, y: number, height: number): (number, number, number)
	box(list, CARD_INSET, y + CARD_INSET, FACE_WIDTH - 2 * CARD_INSET, height, 18, PANEL, nil, CARD_STROKE)
	return CARD_INSET + CARD_PAD_X, y + CARD_INSET + CARD_PAD_Y, FACE_WIDTH - 2 * (CARD_INSET + CARD_PAD_X)
end

-- One bidder: rank, face, name, a bar for the bid, the bid.
local function faceRow(list: { Shape }, x: number, y: number, w: number, rank: number, person: any, top: number, mine: boolean)
	if mine then
		box(list, x, y, w, ROW - 2, 10, GREEN, 0.4)
	end
	local share = if top > 0 then math.clamp(person.amount / top, 0.04, 1) else 0
	local room = w - 102 - 86 -- between the name's start and the bid
	box(list, x + 102, y + ROW - 10, math.max(6, room * share), 5, 2.5, MEDALS[rank] or PAPER, 0.35)
	text(list, x + 4, y, 56, ROW - 4, `#{rank}`, 24, 900, MEDALS[rank] or PAPER)
	table.insert(list, { kind = "head", x = x + 62, y = y + 3, size = 30, userId = person.headId or person.userId } :: any)
	text(list, x + 102, y, room, ROW - 10, if mine then `{person.name or "?"} (you)` else person.name or "?", 22, 800, PAPER)
	text(list, x + w - 86, y, 82, ROW - 4, Tokens.grouped(person.amount), 24, 900, PAPER, "right")
end

-- Moves every shape down by dy (to centre a board's content).
local function shift(list: { Shape }, dy: number): { Shape }
	for _, shape in list do
		(shape :: any).y += dy
	end
	return list
end

-- The leaderboard: the top bidders (or winners), the cut line, and the
-- player's own row when they're not in it.
local function leaderboard(props: any, lot: any, mine: any?, ended: boolean): ({ Shape }, number)
	local list: { Shape } = {}
	local rows: { Shape } = {}
	local leaders = lot.leaders or {}
	local x, y, w = CARD_INSET + CARD_PAD_X, CARD_INSET + CARD_PAD_Y, FACE_WIDTH - 2 * (CARD_INSET + CARD_PAD_X)
	local top = y
	text(rows, x, y, w, 30, if ended then "WINNERS" else "TOP BIDDERS", 24, 900, PAPER, "center")
	y += 34
	local shownMine = false
	for rank = 1, math.min(FACE_ROWS, #leaders) do
		local person = leaders[rank]
		local isMine = person.userId == props.userId
		shownMine = shownMine or isMine
		faceRow(rows, x, y, w, rank, person, lot.top, isMine)
		y += ROW
		if rank == lot.copies and lot.bids > lot.copies then
			break
		end
	end
	local cutText = if lot.bids >= lot.copies
		then `#{Tokens.grouped(lot.copies)}: lowest bid that wins · {Tokens.grouped(lot.lowest)}`
		else `{Tokens.grouped(lot.copies - lot.bids)} {if lot.copies - lot.bids == 1 then "copy" else "copies"} still free · any bid wins one`
	box(rows, x, y + 2, w, 34, 17, Tokens.color.accent)
	text(rows, x, y + 2, w, 34, cutText, 20, 900, Color3.fromRGB(26, 26, 30), "center")
	y += 40
	local you = nil
	if not shownMine then
		if hasBid(mine) and (mine.rank or 0) > 0 then
			you = `You · #{Tokens.grouped(mine.rank)} · {Tokens.grouped(mine.amount)}` .. (if ended then " · won" else " · winning")
		elseif hasBid(mine) then
			you = if ended then `You · {Tokens.grouped(mine.amount)} · not in the top` else `You · {Tokens.grouped(mine.amount)} · outbid: {Tokens.grouped(floorOf(lot, mine))}+ gets back in`
		elseif not ended then
			you = `You · {Tokens.grouped(lot.minimum)}+ wins a copy · you have {Tokens.grouped(props.points.available)}`
		end
	end
	if you then
		text(rows, x, y, w, 30, you, 22, 800, if mine and (mine.winning or mine.won) then YOU_GREEN else PAPER, "center")
		y += 32
	end
	local height = (y - top) + CARD_PAD_Y * 2
	card(list, 0, height)
	table.move(rows, 1, #rows, #list + 1, list)
	return list, height + CARD_INSET * 2
end

-- The rest: copies, how many bid and a strip of their faces; the latest bids.
local function info(props: any, lot: any, ended: boolean): ({ Shape }, number)
	local list: { Shape } = {}
	local crowdHeight = 104
	local x, y, w = card(list, 0, crowdHeight)
	text(list, x, y, w, 32, `{Tokens.grouped(lot.copies)} {if lot.copies == 1 then "copy" else "copies"} · the top {Tokens.grouped(lot.copies)} bids win`, 24, 800, PAPER, "center")
	text(
		list,
		x,
		y + 36,
		w * 0.55,
		44,
		if ended then `{Tokens.grouped(lot.bidders or 0)} bid · {Tokens.grouped(lot.winners or 0)} won` else `{Tokens.grouped(lot.bidders or 0)} bidding`,
		if ended then 26 else 34,
		900,
		PAPER
	)
	local faces = {}
	for _, person in lot.leaders or {} do
		table.insert(faces, person)
	end
	for _, person in lot.recent or {} do
		table.insert(faces, person)
	end
	-- Right to left, overlapping; the rightmost on top (drawn last).
	for index = math.min(CROWD_FACES, #faces), 1, -1 do
		local person = faces[#faces - index + 1]
		local fx = x + w - 34 - (index - 1) * 22
		box(list, fx - 2, y + 39, 38, 38, 19, PANEL)
		table.insert(list, { kind = "head", x = fx, y = y + 41, size = 34, userId = person.headId or person.userId } :: any)
	end
	local height = crowdHeight + CARD_INSET * 2
	local recent = lot.recent or {}
	if not ended and #recent > 0 then
		local lines = math.min(FEED_LINES, #recent)
		local feedHeight = 26 + lines * 30 + 20
		x, y, w = card(list, crowdHeight + 12, feedHeight)
		text(list, x, y, w, 26, "LATEST BIDS", 20, 900, PAPER, nil, 0.25)
		for index = 1, lines do
			local person = recent[index]
			text(list, x, y + 26 + (index - 1) * 30, w, 30, `{person.name or "?"} bid {Tokens.grouped(person.amount)} · {ago(props.now - (person.at or props.now))}`, 22, 700, PAPER)
		end
		height = crowdHeight + 12 + feedHeight + CARD_INSET * 2
	end
	return list, height
end

-- Two boards, each BOARD_HEIGHT tall with its content centred: the
-- leaderboard, and the rest (CurvedFace puts them round the drum 1, 2, 1, 2).
function Auction.boards(props: any): { { Shape } }
	local lot, mine = view(props)
	if not lot then
		local list: { Shape } = {}
		text(list, 0, BOARD_HEIGHT / 2 - 30, FACE_WIDTH, 60, "No auction here right now", 34, 800, Color3.fromRGB(26, 26, 30), "center")
		return { list }
	end
	local ended = phaseOf(lot, props.now) == "ended"
	local first, firstHeight = leaderboard(props, lot, mine, ended)
	local second, secondHeight = info(props, lot, ended)
	return {
		shift(first, math.max(0, (BOARD_HEIGHT - firstHeight) / 2)),
		shift(second, math.max(0, (BOARD_HEIGHT - secondHeight) / 2)),
	}
end

-- ===== The prompt =====

function Auction.prompt(props: any): any
	local lot, mine = view(props)
	if not lot then
		return nil
	end
	local phase = phaseOf(lot, props.now)
	if bidding(phase) then
		return { text = if hasBid(mine) then "Raise bid" else "Bid", run = props.openWindow }
	end
	if phase == "ended" then
		return { text = if mine and mine.won and not mine.claimed then "Claim" else "Results", run = props.openWindow }
	end
	return nil
end

-- ===== The window =====

local function BidPanel(props: any)
	local skin = useSkin()
	local lot, mine = view(props)
	local available = props.points.available
	local suggested = if lot then Auction.suggest(lot, available, props.now, mine) else 1
	local text, setText = React.useState(tostring(suggested))
	local busy, setBusy = React.useState(false)
	local message, setMessage = React.useState(nil :: string?)
	if not lot then
		return nil
	end
	local status, statusColor = standing(phaseOf(lot, props.now), mine)

	local function place()
		local amount = tonumber(text)
		if not amount or busy then
			setMessage(REFUSALS["bad amount"])
			return
		end
		if lot.preview then
			setMessage(REFUSALS.preview)
			return
		end
		setBusy(true)
		setMessage(nil)
		task.spawn(function()
			local ok, answer = pcall(function()
				return bidRemote:InvokeServer(lot.id, math.floor(amount))
			end)
			setBusy(false)
			if ok and type(answer) == "table" and answer.ok then
				Sounds.play("confirm")
				setMessage(`Bid placed: {Tokens.grouped(math.floor(amount))}. Your points are held while it's winning.`)
				-- So we can tell them if they're outbid or win after leaving.
				task.delay(1.5, NotificationsPrompt.ask)
			else
				Sounds.play("error")
				local why = if ok and type(answer) == "table" then answer.error else "unavailable"
				local line = REFUSALS[why or ""] or REFUSALS.unavailable
				if type(answer) == "table" and type(answer.minimum) == "number" then
					line ..= ` At least {Tokens.grouped(answer.minimum)}.`
					setText(tostring(answer.minimum))
				end
				setMessage(line)
			end
		end)
	end

	return e(React.Fragment, nil, {
		Clock = e(WindowText, {
			text = `Ends in {countdown(lot.finishAt - props.now)}`,
			style = Tokens.type.sectionLabel,
			height = 22,
		}),
		Standing = e(WindowText, {
			text = status,
			style = Tokens.type.meta,
			color = if statusColor == GREEN then Tokens.color.accentSoft else nil,
			position = UDim2.fromOffset(0, skin.px(26)),
			height = 20,
		}),
		Yours = e(WindowText, {
			text = `You can bid up to {Tokens.grouped(spendableOf(available, mine))} {PointsConfig.name}`,
			style = Tokens.type.meta,
			transparency = Tokens.alpha.textSoft,
			position = UDim2.fromOffset(0, skin.px(50)),
			height = 20,
		}),
		Amount = e("Frame", {
			Position = UDim2.fromOffset(0, skin.px(82)),
			Size = UDim2.new(1, 0, 0, skin.px(56)),
			BackgroundColor3 = Tokens.color.inputWell,
			BorderSizePixel = 0,
		}, {
			Corner = e("UICorner", { CornerRadius = UDim.new(0, skin.px(14)) }),
			Box = e("TextBox", {
				Size = UDim2.new(1, -skin.px(24), 1, 0),
				Position = UDim2.fromOffset(skin.px(12), 0),
				BackgroundTransparency = 1,
				ClearTextOnFocus = false,
				Text = text,
				PlaceholderText = "Your bid",
				TextSize = skin.px(22),
				FontFace = Tokens.font(900),
				TextColor3 = Tokens.color.white,
				TextXAlignment = Enum.TextXAlignment.Left,
				[React.Change.Text] = function(box: TextBox)
					local digits = string.gsub(box.Text, "%D", "")
					if digits ~= box.Text then
						box.Text = digits
					end
					setText(digits)
				end,
			}),
		}),
		Suggestion = e(WindowText, {
			text = `Suggested: {Tokens.grouped(suggested)}. Winners pay their own bid; ties go to the earlier bid.`,
			style = Tokens.type.hint,
			transparency = Tokens.alpha.textQuiet,
			position = UDim2.fromOffset(0, skin.px(146)),
			height = 40,
		}),
		Message = if message
			then e(WindowText, { text = message, style = Tokens.type.meta, position = UDim2.fromOffset(0, skin.px(192)), height = 80 })
			else nil,
		Bid = e(PillButton, {
			variant = "pill",
			size = 48,
			width = 180,
			label = if hasBid(mine) then "Raise bid" else "Bid",
			active = true,
			loading = busy,
			position = UDim2.new(0, 0, 1, -skin.px(48)),
			onActivated = place,
		}),
	})
end

local function ClaimPanel(props: any)
	local skin = useSkin()
	local busy, setBusy = React.useState(false)
	local message, setMessage = React.useState(nil :: string?)
	local lot, mine = view(props)
	if not lot then
		return nil
	end
	local function claim()
		if busy then
			return
		end
		if lot.preview then
			setMessage(REFUSALS.preview)
			return
		end
		setBusy(true)
		setMessage(nil)
		task.spawn(function()
			local ok, answer = pcall(function()
				return claimRemote:InvokeServer(lot.id)
			end)
			setBusy(false)
			if ok and type(answer) == "table" and answer.ok then
				setMessage(if answer.owned then "You already own it: it's yours." else "Confirm in Roblox's prompt to add it to your inventory.")
			else
				Sounds.play("error")
				local why = if ok and type(answer) == "table" then answer.error else "try again"
				setMessage(REFUSALS[why or ""] or REFUSALS["try again"])
			end
		end)
	end
	return e(React.Fragment, nil, {
		Won = e(WindowText, {
			text = `You won a copy of {lot.name} for {Tokens.grouped(mine and mine.amount or 0)} {PointsConfig.name}.`,
			style = Tokens.type.bodyStrong,
			height = 60,
		}),
		Hint = e(WindowText, {
			text = "Claiming opens Roblox's prompt; the item is free to you there.",
			style = Tokens.type.meta,
			transparency = Tokens.alpha.textSoft,
			position = UDim2.fromOffset(0, skin.px(64)),
			height = 50,
		}),
		Message = if message
			then e(WindowText, { text = message, style = Tokens.type.meta, position = UDim2.fromOffset(0, skin.px(130)), height = 80 })
			else nil,
		Claim = e(PillButton, {
			variant = "pill",
			size = 48,
			width = 180,
			label = "Claim",
			active = true,
			loading = busy,
			position = UDim2.new(0, 0, 1, -skin.px(48)),
			onActivated = claim,
		}),
	})
end

local function ResultPanel(props: any)
	local lot, mine = view(props)
	if not lot then
		return nil
	end
	local status = standing(phaseOf(lot, props.now), mine)
	return e(React.Fragment, nil, {
		Ended = e(WindowText, {
			text = "This auction has ended.",
			style = Tokens.type.bodyStrong,
			height = 24,
		}),
		Standing = e(WindowText, {
			text = if status ~= "" then status else "You didn't bid on this one.",
			style = Tokens.type.meta,
			transparency = Tokens.alpha.textSoft,
			position = UDim2.fromOffset(0, 28),
			height = 40,
		}),
	})
end

local function AuctionWindow(props: any)
	local skin = useSkin()
	local lot, mine = view(props)
	if not lot then
		return nil
	end
	local phase = phaseOf(lot, props.now)
	local left = if bidding(phase)
		then e(BidPanel, props)
		elseif phase == "ended" and mine and mine.won and not mine.claimed then e(ClaimPanel, props)
		elseif phase == "ended" then e(ResultPanel, props)
		else nil
	return e(React.Fragment, nil, {
		Left = e("Frame", {
			Size = UDim2.new(0, skin.px(300), 1, 0),
			BackgroundTransparency = 1,
		}, { Panel = left }),
		Divider = e("Frame", {
			Position = UDim2.fromOffset(skin.px(318), 0),
			Size = UDim2.new(0, skin.px(1), 1, 0),
			BackgroundColor3 = Tokens.color.white,
			BackgroundTransparency = 0.85,
			BorderSizePixel = 0,
		}),
		Right = e("Frame", {
			Position = UDim2.fromOffset(skin.px(336), 0),
			Size = UDim2.new(1, -skin.px(336), 1, 0),
			BackgroundTransparency = 1,
		}, {
			Ranking = e(AuctionRanking, { lot = lot, userId = props.userId }),
		}),
	})
end

function Auction.window(props: any): any
	local lot = view(props)
	if not lot or phaseOf(lot, props.now) == "finishing" then
		return nil -- finishing: no window (the prompt has gone)
	end
	return e(AuctionWindow, props)
end

return Auction
