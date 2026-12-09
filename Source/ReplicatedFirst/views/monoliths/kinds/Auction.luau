--!strict

--[[
	Auction monolith: the lot standing on it (AuctionsModel: the lot whose
	`monolith` is this model's Name; a live one first, else the latest that
	ended).

	Shared, not the player's own, and bare: no header, the cards are the
	whole face. The monolith is a drum (its "Base", a cylinder just tall
	enough for the cards) with an invisible face part (its PrimaryPart) on
	its front that turns round it to face whoever looks at it. Over the drum
	float the item (FloatingItem: its 3D model, bobbing and swaying) and
	the time left or how it ended (FloatingLabel).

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
local MonolithText = require(monoliths:WaitForChild("MonolithText"))
local WindowText = require(monoliths:WaitForChild("WindowText"))
local AuctionPreviews = require(monoliths:WaitForChild("AuctionPreviews"))
local AuctionRanking = require(monoliths:WaitForChild("AuctionRanking"))
local FloatingItem = require(monoliths:WaitForChild("FloatingItem"))
local FloatingLabel = require(monoliths:WaitForChild("FloatingLabel"))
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
local ITEM_HEIGHT = 3.2 -- studs over the drum's top: the item's centre
local LABEL_HEIGHT = 7.4 -- and the time's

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
Auction.turns = true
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

local CARD_INSET = 6 -- px each side: room for the card's border (drawn outside it)

local function Card(props: { y: number, height: number, children: any })
	return e("Frame", {
		Position = UDim2.fromOffset(CARD_INSET, props.y + CARD_INSET),
		Size = UDim2.new(1, -2 * CARD_INSET, 0, props.height),
		BackgroundColor3 = PANEL,
		BorderSizePixel = 0,
	}, {
		Corner = e("UICorner", { CornerRadius = UDim.new(0, 18) }),
		Stroke = e("UIStroke", { Color = Color3.fromRGB(200, 206, 216), Thickness = 3 }),
		Padding = e("UIPadding", {
			PaddingLeft = UDim.new(0, 16),
			PaddingRight = UDim.new(0, 16),
			PaddingTop = UDim.new(0, 10),
			PaddingBottom = UDim.new(0, 10),
		}),
		Body = e(React.Fragment, nil, props.children),
	})
end

local function Head(props: { userId: number, size: number, position: UDim2, z: number? })
	return e("ImageLabel", {
		Position = props.position,
		Size = UDim2.fromOffset(props.size, props.size),
		BackgroundColor3 = Color3.fromRGB(70, 80, 96),
		Image = `rbxthumb://type=AvatarHeadShot&id={props.userId}&w=48&h=48`,
		ZIndex = props.z or 1,
	}, {
		Corner = e("UICorner", { CornerRadius = UDim.new(0.5, 0) }),
		Stroke = e("UIStroke", { Color = PANEL, Thickness = 2 }),
	})
end

-- One bidder on the face: rank, face, name, a bar for the bid, the bid.
local function FaceRow(props: { y: number, rank: number, person: any, top: number, mine: boolean })
	local person = props.person
	local share = if props.top > 0 then math.clamp(person.amount / props.top, 0.04, 1) else 0
	return e("Frame", {
		Position = UDim2.fromOffset(0, props.y),
		Size = UDim2.new(1, 0, 0, 44),
		BackgroundColor3 = GREEN,
		BackgroundTransparency = if props.mine then 0.4 else 1,
		BorderSizePixel = 0,
	}, {
		Corner = e("UICorner", { CornerRadius = UDim.new(0, 10) }),
		Bar = e("Frame", {
			Position = UDim2.fromOffset(102, 34),
			Size = UDim2.new(share, -(102 + 86) * share, 0, 6), -- of the room between name and bid
			BackgroundColor3 = MEDALS[props.rank] or PAPER,
			BackgroundTransparency = 0.35,
			BorderSizePixel = 0,
		}, {
			Corner = e("UICorner", { CornerRadius = UDim.new(0.5, 0) }),
		}),
		Rank = e(MonolithText, {
			text = `#{props.rank}`,
			size = 26,
			weight = 900,
			color = MEDALS[props.rank] or PAPER,
			position = UDim2.fromOffset(4, 0),
			width = UDim.new(0, 56),
			height = 40,
		}),
		Head = e(Head, { userId = person.headId or person.userId, size = 34, position = UDim2.fromOffset(60, 3) }),
		Name = e(MonolithText, {
			text = if props.mine then `{person.name or "?"} (you)` else person.name or "?",
			size = 24,
			weight = 800,
			color = PAPER,
			position = UDim2.fromOffset(102, 0),
			width = UDim.new(1, -(102 + 86)),
			height = 34,
		}),
		Amount = e(MonolithText, {
			text = Tokens.grouped(person.amount),
			size = 26,
			weight = 900,
			color = PAPER,
			align = "right",
			position = UDim2.new(1, -86, 0, 0),
			width = UDim.new(0, 82),
			height = 40,
		}),
	})
end

function Auction.face(props: any): any
	local lot, mine = view(props)
	if not lot then
		return e(MonolithText, { text = "No auction here right now", size = 34, weight = 800, position = UDim2.fromOffset(0, 300), align = "center", wrap = true, height = 100 })
	end
	local phase = phaseOf(lot, props.now)
	local ended = phase == "ended"
	local userId = props.userId
	local leaders = lot.leaders or {}

	-- The crowd: copies, how many bid, a strip of their faces.
	local crowd: { [string]: any } = {
		Copies = e(MonolithText, {
			text = `{Tokens.grouped(lot.copies)} {if lot.copies == 1 then "copy" else "copies"} · the top {Tokens.grouped(lot.copies)} bids win`,
			size = 24,
			weight = 800,
			color = PAPER,
			align = "center",
			height = 32,
		}),
		Count = e(MonolithText, {
			text = if ended
				then `{Tokens.grouped(lot.bidders or 0)} bid · {Tokens.grouped(lot.winners or 0)} won`
				else `{Tokens.grouped(lot.bidders or 0)} bidding`,
			size = if ended then 26 else 34,
			weight = 900,
			color = PAPER,
			position = UDim2.fromOffset(0, 36),
			width = UDim.new(0.55, 0),
			height = 44,
		}),
	}
	local faces = {}
	for _, person in leaders do
		table.insert(faces, person)
	end
	for _, person in lot.recent or {} do
		table.insert(faces, person)
	end
	for index = 1, math.min(CROWD_FACES, #faces) do
		local person = faces[#faces - index + 1]
		crowd[`Face{index}`] = e(Head, {
			userId = person.headId or person.userId,
			size = 34,
			position = UDim2.new(1, -34 - (index - 1) * 22, 0, 41),
			z = CROWD_FACES - index + 1,
		})
	end

	-- The top bidders, the cut line, and the player's own row.
	local rows: { [string]: any } = {
		Heading = e(MonolithText, {
			text = if ended then "WINNERS" else "TOP BIDDERS",
			size = 24,
			weight = 900,
			color = PAPER,
			align = "center",
			height = 30,
		}),
	}
	local y = 34
	local shownMine = false
	for rank = 1, math.min(FACE_ROWS, #leaders) do
		local person = leaders[rank]
		local isMine = person.userId == userId
		shownMine = shownMine or isMine
		rows[`Row{rank}`] = e(FaceRow, { y = y, rank = rank, person = person, top = lot.top, mine = isMine })
		y += 46
		if rank == lot.copies and lot.bids > lot.copies then
			break
		end
	end
	local cutText = if lot.bids >= lot.copies
		then `#{Tokens.grouped(lot.copies)}: lowest bid that wins · {Tokens.grouped(lot.lowest)}`
		else `{Tokens.grouped(lot.copies - lot.bids)} {if lot.copies - lot.bids == 1 then "copy" else "copies"} still free · any bid wins one`
	rows.Cut = e("Frame", {
		Position = UDim2.fromOffset(0, y + 2),
		Size = UDim2.new(1, 0, 0, 34),
		BackgroundColor3 = Tokens.color.accent,
		BorderSizePixel = 0,
	}, {
		Corner = e("UICorner", { CornerRadius = UDim.new(0.5, 0) }),
		Text = e(MonolithText, { text = cutText, size = 20, weight = 900, align = "center", height = 34 }),
	})
	y += 42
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
		rows.You = e(MonolithText, {
			text = you,
			size = 22,
			weight = 800,
			color = if mine and mine.winning or (mine and mine.won) then Color3.fromRGB(120, 230, 160) else PAPER,
			align = "center",
			position = UDim2.fromOffset(0, y),
			height = 30,
			wrap = true,
		})
		y += 32
	end
	local boardHeight = y + 20

	-- The latest bids.
	local feed: { [string]: any } = {
		Heading = e(MonolithText, { text = "LATEST BIDS", size = 20, weight = 900, color = PAPER, transparency = 0.25, height = 26 }),
	}
	local recent = lot.recent or {}
	for index = 1, math.min(FEED_LINES, #recent) do
		local person = recent[index]
		feed[`Line{index}`] = e(MonolithText, {
			text = `{person.name or "?"} bid {Tokens.grouped(person.amount)} · {ago(props.now - (person.at or props.now))}`,
			size = 22,
			weight = 700,
			color = PAPER,
			position = UDim2.fromOffset(0, 26 + (index - 1) * 30),
			height = 30,
		})
	end
	local showFeed = not ended and #recent > 0
	local feedHeight = 26 + math.min(FEED_LINES, #recent) * 30 + 20

	local crowdHeight = 104
	local boardY = crowdHeight + 12
	local feedY = boardY + boardHeight + 12
	return e(React.Fragment, nil, {
		Crowd = e(Card, { y = 0, height = crowdHeight }, crowd),
		Board = e(Card, { y = boardY, height = boardHeight }, rows),
		Feed = if showFeed then e(Card, { y = feedY, height = feedHeight }, feed) else nil,
	})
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
