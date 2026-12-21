--!strict

--[[
	Auction monolith: the lot standing on it (AuctionsModel: the lot whose
	`monolith` is this model's Name; a live one first, else the latest that
	ended).

	Shared, not the player's own, and bare: no header, the cards are the
	whole face. The monolith is a drum (its "Base", a cylinder just tall
	enough for the boards, with room under them for the prompts) that
	spins steadily (spin), with three sides (slots; boards, CurvedFace):
	the bidding (copies, how many bid, the latest bids), the top bidders,
	and the item (its picture, kind, name, maker, description; whether
	the player owns it). Each side has its own prompt under it, turning
	with it (sides): Bid (or Raise bid, Claim, Results), See bidders (See
	winners), Wear (tries it on; no window). Its PrimaryPart is an
	invisible part on the drum's front the boards' size: it sets their
	size and height. Over the drum float the item (FloatingItem: its 3D
	model, bobbing and swaying) and the time left or how it ended
	(FloatingLabel).

	The face is the race (user, 2026-12-09: a top-N that shows thousands
	bid and a few are in contention, as real people):
	  · copies and how many are bidding, with a strip of faces
	  · the top FACE_ROWS bidders (rank, face, name, a bar for the bid)
	  · the cut line: where the winning copies end, and the lowest bid
	    that's in
	  · the player's own row (rank and bid, or what it takes to get in)
	  · the latest bids, as they come
	The window has three tabs, opening on the one for the side whose prompt
	opened it: Bid (the bid, claim or result, and the race in numbers), Top
	bidders (the full ranking, a page at a time: AuctionRanking) and Item
	(what it is, and Wear).

	Before its lot opens (the drum stamped Waiting: its item isn't minted
	yet, AuctionService), the drum shows "Bidding opens soon" with the
	copies, the item, and COMING SOON over it; no prompts.

	Phases (phaseOf): live; closing (the last snipeWindow seconds, when a
	bid extends it); finishing (past its finish, before a server has
	settled it and sent the result: usually seconds); ended. A cancelled lot
	isn't shown. In Studio a `Preview` attribute shows a made-up lot in a
	given state instead (AuctionPreviews).

	The bidding side's prompt: Bid / Raise bid while it's live or closing,
	Claim once they've won, Results once it's ended otherwise; none while
	finishing (nor the bidders'). The item's: Wear, always.

	The suggested bid (a placeholder rule, to tune): the least that ranks,
	plus a margin that grows as the finish nears (a quarter of the spread
	between the top and lowest winning bids with over an hour left, half
	within the hour, all of it in the last ten minutes), never less than
	beats their own bid, never under SUGGEST_AT_LEAST (unless that's more
	than they have and what they have still wins), and never more than
	they can bid.
]]

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local React = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("React"))
local Bolt = require(ReplicatedStorage:WaitForChild("Bolt"))
local Network = require(ReplicatedStorage:WaitForChild("Network"))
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
local PillTabs = require(views:WaitForChild("components"):WaitForChild("PillTabs"))
local Slider = require(views:WaitForChild("components"):WaitForChild("Slider"))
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
-- How long after its finish a lot's bids are kept (AuctionService's
-- expiryOf): after that a player's losing bid can't be looked up, so the
-- result can't say they didn't bid.
local BIDS_KEPT = 7 * 86400
-- The suggested bid is never less than this (user, 2026-12-21), unless
-- the player has less and it would still win a copy.
local SUGGEST_AT_LEAST = 50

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
Auction.spin = 12 -- degrees a second: the drum turns steadily, so everyone sees every side
Auction.slots = 3 -- sides: bidding, top bidders, the item
Auction.promptHeight = -0.5 -- studs from the boards' bottom: under them, near the floor
Auction.windowSize = Vector2.new(780, 540)

-- ===== The item =====

-- Its kind, as a person would say it.
local KINDS: { [string]: string } = {
	HairAccessory = "Hair",
	ShirtAccessory = "Shirt",
	TShirtAccessory = "T-shirt",
	SweaterAccessory = "Sweater",
	JacketAccessory = "Jacket",
	PantsAccessory = "Pants",
	ShortsAccessory = "Shorts",
	DressSkirtAccessory = "Dress / skirt",
	TShirt = "T-shirt",
	DynamicHead = "Head",
}

local function kindOf(typeName: string?): string
	if not typeName then
		return "Item"
	end
	if KINDS[typeName] then
		return KINDS[typeName]
	end
	-- "FaceAccessory" -> "Face accessory"
	local spaced = string.gsub(typeName, "(%l)(%u)", "%1 %2")
	return string.upper(string.sub(spaced, 1, 1)) .. string.lower(string.sub(spaced, 2))
end

-- What Roblox says about an item (description, maker) and whether this
-- player owns it: asked once per item and kept (a failure is asked again
-- after RETRY seconds).
local RETRY = 30
local details: { [number]: any } = {}

local function detailsOf(assetId: number): any
	local known = details[assetId]
	if known and not (known.failed and os.clock() - known.at > RETRY) then
		return known
	end
	details[assetId] = { loading = true }
	task.spawn(function()
		local ok, info = pcall(function()
			return MarketplaceService:GetProductInfoAsync(assetId, Enum.InfoType.Asset)
		end)
		local ownsOk, owns = pcall(function()
			return MarketplaceService:PlayerOwnsAsset(Players.LocalPlayer, assetId)
		end)
		if ok and type(info) == "table" then
			details[assetId] = {
				name = info.Name,
				description = info.Description or "",
				creator = if type(info.Creator) == "table" then info.Creator.Name else nil,
				owned = ownsOk and owns == true,
			}
		else
			warn(`[Auction] couldn't get item {assetId}'s details: {info}`)
			details[assetId] = { failed = true, at = os.clock(), owned = ownsOk and owns == true }
		end
	end)
	return details[assetId]
end

local function thumbnailOf(assetId: number, size: number): string
	return `rbxthumb://type=Asset&id={assetId}&w={size}&h={size}`
end

-- Tries it on (like a pick from a ring: replacing the same kind).
local function wear(lot: any)
	Sounds.play("tryOn")
	Network.Intent.Avatar:FireServer(Network.Actions.Avatar.TryOn, { targetId = lot.assetId, kind = "Asset" }, { replaceSameType = true })
end

-- ===== The lot =====

-- The lot on this drum, if any: the one the server stamped it with
-- (LotId, from its AssetId, Copies and Finish: AuctionService).
local function realLot(props: any): any?
	local lotId = props.monolith:GetAttribute("LotId")
	local lot = if type(lotId) == "string" then props.auctions.lots[lotId] else nil
	return if lot and lot.state ~= "cancelled" then lot else nil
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

-- A drum waiting for its item to be minted (AuctionService stamps it
-- Waiting): the item, as far as the client can tell, else nil.
local function waitingOf(props: any): any?
	local assetId = props.monolith:GetAttribute("AssetId")
	if not props.monolith:GetAttribute("Waiting") or type(assetId) ~= "number" then
		return nil
	end
	local copies = props.monolith:GetAttribute("Copies")
	return { assetId = assetId, name = detailsOf(assetId).name or "", copies = if type(copies) == "number" then copies else nil }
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
	-- Never under SUGGEST_AT_LEAST, unless they have less and what they
	-- have would win a copy now (the floor still applies).
	suggested = math.max(suggested, SUGGEST_AT_LEAST)
	return math.max(floor, math.min(suggested, spendableOf(available, mine)))
end

-- Where they stand, for the face's last line and the window.
local function standing(phase: Phase, mine: any?): (string, Color3?)
	if phase == "ended" then
		if mine and mine.won then
			return if mine.claimed then "You won · claimed" else "You won! Claim it here", GREEN
		end
		return if hasBid(mine) then `Your bid {Tokens.grouped(mine.amount)} didn't win` else "", nil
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
	local lot = view(props) or waitingOf(props)
	return if lot and lot.name ~= "" then lot.name else "Auction"
end

function Auction.above(props: any): any
	local lot, mine = view(props)
	if not lot then
		if not waitingOf(props) then
			return nil
		end
		local drum = props.monolith:FindFirstChild("Base") -- optional
		local over = if drum and drum:IsA("BasePart") then drum else props.slab
		return e(FloatingLabel, { over = over, height = LABEL_HEIGHT, caption = "COMING SOON", text = "Bidding opens soon" })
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

-- Lines of at most `width` px at `size` (an estimate: text on the drum is
-- one line per shape), at most maxLines, the last ending "…" if cut.
-- A letter's average width, in ems, generously (measured on the drum,
-- 2026-12-10: 0.52 overran by a tenth at 20 px, weight 600).
local function glyphOf(weight: number): number
	return if weight >= 800 then 0.7 else 0.62
end
local function wrap(value: string, size: number, weight: number, width: number, maxLines: number): { string }
	local perLine = math.max(4, math.floor(width / (size * glyphOf(weight))))
	local lines: { string } = {}
	local line = ""
	local cut = false
	for word in string.gmatch(value, "%S+") do
		if (utf8.len(word) or #word) > perLine then
			word = string.sub(word, 1, utf8.offset(word, perLine - 1) :: number - 1) .. "…"
		end
		local candidate = if line == "" then word else `{line} {word}`
		if (utf8.len(candidate) or #candidate) <= perLine then
			line = candidate
		elseif #lines + 1 < maxLines then
			table.insert(lines, line)
			line = word
		else
			cut = true
			break
		end
	end
	if line ~= "" then
		if cut then
			while (utf8.len(line) or #line) > perLine - 1 do
				line = string.match(line, "^(.*)%s%S+$") or string.sub(line, 1, perLine - 2)
			end
			line ..= "…"
		end
		table.insert(lines, line)
	end
	return lines
end

-- The item: its picture, kind, name, maker and description, and whether
-- the player owns it.
local THUMB = 120
local function itemBoard(lot: any): ({ Shape }, number)
	local list: { Shape } = {}
	local rows: { Shape } = {}
	local known = detailsOf(lot.assetId)
	local x, y, w = CARD_INSET + CARD_PAD_X, CARD_INSET + CARD_PAD_Y + 4, FACE_WIDTH - 2 * (CARD_INSET + CARD_PAD_X)
	local top = y
	box(rows, x, y, THUMB, THUMB, 16, Color3.fromRGB(58, 68, 84))
	table.insert(rows, { kind = "image", x = x, y = y, w = THUMB, h = THUMB, image = thumbnailOf(lot.assetId, 150), radius = 16 } :: any)
	local rx, rw = x + THUMB + 16, w - THUMB - 16
	local ry = y
	text(rows, rx, ry, rw, 24, string.upper(kindOf(lot.typeName)), 18, 900, Tokens.color.accent)
	ry += 26
	for _, line in wrap(lot.name, 28, 900, rw, 2) do
		text(rows, rx, ry, rw, 34, line, 28, 900, PAPER)
		ry += 34
	end
	if known.creator then
		text(rows, rx, ry, rw, 26, `by {known.creator}`, 20, 700, PAPER, nil, 0.3)
		ry += 26
	end
	if known.owned then
		text(rows, rx, ry, rw, 26, "You own this", 20, 800, YOU_GREEN)
		ry += 26
	end
	y = math.max(y + THUMB, ry) + 12
	local description = if known.loading
		then "Loading…"
		elseif known.failed then "Couldn't load this item's details."
		-- Links dropped: one long word stands off the drum's curve (CurvedFace
		-- keeps words whole), and they can't be followed from a drum anyway.
		else (string.gsub((string.gsub(known.description, "https?://%S+", "")), "%s+", " "))
	for _, line in wrap(description, 20, 600, w, 4) do
		text(rows, x, y, w, 26, line, 20, 600, PAPER, nil, 0.15)
		y += 26
	end
	local height = (y - top) + CARD_PAD_Y * 2 + 4
	card(list, 0, height)
	table.move(rows, 1, #rows, #list + 1, list)
	return list, height + CARD_INSET * 2
end

-- Three boards, each BOARD_HEIGHT tall with its content centred: the
-- bidding, the top bidders, the item (one per side of the drum).
function Auction.boards(props: any): { { Shape } }
	local lot, mine = view(props)
	if not lot then
		local soon = waitingOf(props)
		if soon then
			-- Opening soon: a card saying so, and the item.
			local list: { Shape } = {}
			local x, y, w = card(list, 0, 150)
			text(list, x, y + 4, w, 50, "BIDDING OPENS SOON", 36, 900, PAPER, "center")
			if soon.copies then
				text(list, x, y + 64, w, 34, `{Tokens.grouped(soon.copies)} {if soon.copies == 1 then "copy" else "copies"} · the top {Tokens.grouped(soon.copies)} bids win`, 24, 800, PAPER, "center", 0.15)
			end
			local item, height = itemBoard(soon)
			return { shift(list, (BOARD_HEIGHT - 150 - CARD_INSET * 2) / 2), shift(item, math.max(0, (BOARD_HEIGHT - height) / 2)) }
		end
		local list: { Shape } = {}
		text(list, 0, BOARD_HEIGHT / 2 - 30, FACE_WIDTH, 60, "No auction here right now", 34, 800, Color3.fromRGB(26, 26, 30), "center")
		return { list }
	end
	local ended = phaseOf(lot, props.now) == "ended"
	local boards = {}
	for _, made in { { info(props, lot, ended) }, { leaderboard(props, lot, mine, ended) }, { itemBoard(lot) } } do
		table.insert(boards, shift(made[1], math.max(0, (BOARD_HEIGHT - made[2]) / 2)))
	end
	return boards
end

-- ===== The prompt =====

function Auction.prompt(props: any): any
	local lot, mine = view(props)
	if not lot then
		return nil
	end
	local phase = phaseOf(lot, props.now)
	if bidding(phase) then
		return {
			text = if hasBid(mine) then "Raise bid" else "Bid",
			run = function()
				props.openWindow()
			end,
		}
	end
	if phase == "ended" then
		return {
			text = if mine and mine.won and not mine.claimed then "Claim" else "Results",
			run = function()
				props.openWindow()
			end,
		}
	end
	return nil
end

-- A prompt per side (as boards): the bidding's opens the window at the
-- bid, the bidders' at the ranking; the item's tries it on.
function Auction.sides(props: any): { any }
	local lot = view(props)
	if not lot then
		return { false }
	end
	local phase = phaseOf(lot, props.now)
	local main = Auction.prompt(props)
	return {
		if main
			then {
				text = main.text,
				run = function()
					props.openWindow("bid")
				end,
			}
			else false,
		if phase == "finishing"
			then false
			else {
				text = if phase == "ended" then "See winners" else "See bidders",
				run = function()
					props.openWindow("bidders")
				end,
			},
		{
			text = "Wear",
			run = function()
				wear(lot)
			end,
		},
	}
end

-- ===== The window =====

-- The bid (#16): their balance, big; a slider from the least that's a
-- valid bid to the most they can bid, with − and + either side for single
-- steps (and gamepad); and a typed override clamped to the same range. Only bids the server should
-- take can be sent (it still checks: someone may have outbid them since).
-- When the least valid bid is more than they can spend, no slider: what
-- they need, and where to earn it.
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
	local raising = hasBid(mine)
	local least = floorOf(lot, mine)
	local most = spendableOf(available, mine)
	local canBid = most >= least
	local typed = tonumber(text)
	local amount = math.clamp(math.floor(typed or least), least, math.max(least, most))

	-- Why the typed amount was moved (shown until they change it).
	local hint
	if typed and typed > most then
		hint = if raising
			then `Max {Tokens.grouped(most)}: your points plus your current bid.`
			else `Max {Tokens.grouped(most)}: that's all your {PointsConfig.name}.`
	elseif typed and typed < least then
		hint = if raising and least == mine.amount + 1
			then `At least {Tokens.grouped(least)}, to beat your bid.`
			elseif lot.bids >= lot.copies then `At least {Tokens.grouped(least)}, to beat the lowest winning bid.`
			else `At least {Tokens.grouped(least)}.`
	else
		hint = `Suggested: {Tokens.grouped(suggested)}. Winners pay their own bid; ties go to the earlier bid.`
	end

	local function choose(value: number)
		setText(tostring(math.clamp(math.floor(value), least, most)))
		setMessage(nil)
	end

	local function place()
		if busy or not canBid then
			return
		end
		if lot.preview then
			setMessage(REFUSALS.preview)
			return
		end
		setText(tostring(amount))
		setBusy(true)
		setMessage(nil)
		task.spawn(function()
			local ok, answer = pcall(function()
				return bidRemote:InvokeServer(lot.id, amount)
			end)
			setBusy(false)
			if ok and type(answer) == "table" and answer.ok then
				Sounds.play("confirm")
				setMessage(`Bid placed: {Tokens.grouped(amount)}. Your points are held while it's winning.`)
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

	-- Their balance first, big (user, 2026-12-21: it has to be obvious
	-- what they can spend).
	local children: { [string]: any } = {
		BalanceLabel = e(WindowText, {
			text = "YOUR BALANCE",
			style = Tokens.type.sectionLabel,
			transparency = Tokens.alpha.textSoft,
			height = 16,
		}),
		-- The number is the biggest thing on the tab, in the accent colour.
		Balance = e(WindowText, {
			text = `<font size="{skin.px(40)}" color="#{Tokens.color.accent:ToHex()}">{Tokens.grouped(available)}</font> {PointsConfig.name}`,
			style = { size = 20, weight = 900 },
			rich = true,
			position = UDim2.fromOffset(0, skin.px(16)),
			height = 46,
		}),
		-- How to get more (user, 2026-12-21), from the economy's own numbers.
		Earn = e(WindowText, {
			text = `Earn more: +{PointsConfig.sources.referral.amount} for each new player you invite, +{PointsConfig.sources.purchase.perRobux} for every Robux you spend on items here.`,
			style = Tokens.type.hint,
			transparency = Tokens.alpha.textSoft,
			position = UDim2.fromOffset(0, skin.px(62)),
			height = 32,
		}),
		Clock = e(WindowText, {
			text = `Ends in {countdown(lot.finishAt - props.now)}`,
			style = Tokens.type.sectionLabel,
			position = UDim2.fromOffset(0, skin.px(100)),
			height = 22,
		}),
		Standing = e(WindowText, {
			text = status,
			style = Tokens.type.meta,
			color = if statusColor == GREEN then Tokens.color.accentSoft else nil,
			position = UDim2.fromOffset(0, skin.px(124)),
			height = 20,
		}),
	}

	if not canBid then
		local short = least - most
		children.Need = e(WindowText, {
			text = if most <= 0 and not raising
				then `You need {PointsConfig.name} to bid. Earn some at the Tasks monolith.`
				else `You need {Tokens.grouped(short)} more {PointsConfig.name} to {if raising then "raise your bid" else "bid"}. Earn more at the Tasks monolith.`,
			style = Tokens.type.bodyStrong,
			position = UDim2.fromOffset(0, skin.px(156)),
			height = 72,
		})
		children.Message = if message
			then e(WindowText, { text = message, style = Tokens.type.meta, position = UDim2.fromOffset(0, skin.px(238)), height = 80 })
			else nil
		return e(React.Fragment, nil, children)
	end

	children.Range = e(WindowText, {
		text = if least == most
			then `You can bid {Tokens.grouped(least)} {PointsConfig.name}`
			else `You can bid {Tokens.grouped(least)} to {Tokens.grouped(most)} {PointsConfig.name}`,
		style = Tokens.type.meta,
		transparency = Tokens.alpha.textSoft,
		position = UDim2.fromOffset(0, skin.px(148)),
		height = 20,
	})
	children.Amount = e("Frame", {
		Position = UDim2.fromOffset(0, skin.px(174)),
		Size = UDim2.new(1, 0, 0, skin.px(48)),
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
			-- Typed out of range: snaps to it once they're done typing.
			[React.Event.FocusLost] = function()
				setText(tostring(amount))
			end,
		}),
	})
	-- The slider, with − and + either side for single steps (and gamepad).
	if most > least then
		local function nudge(by: number, name: string, x: UDim): any
			return e(PillButton, {
				variant = "pill",
				size = 32,
				width = 40,
				label = name,
				position = UDim2.new(x, UDim.new(0, 0)),
				anchorPoint = if x.Scale > 0 then Vector2.new(1, 0) else nil,
				onActivated = function()
					choose(amount + by)
				end,
			})
		end
		children.Slide = e("Frame", {
			Position = UDim2.fromOffset(0, skin.px(230)),
			Size = UDim2.new(1, 0, 0, skin.px(32)),
			BackgroundTransparency = 1,
		}, {
			Less = nudge(-1, "−", UDim.new(0, 0)),
			Track = e("Frame", {
				Position = UDim2.fromOffset(skin.px(48), 0),
				Size = UDim2.new(1, -skin.px(96), 1, 0),
				BackgroundTransparency = 1,
			}, {
				Slider = e(Slider, {
					value = amount,
					min = least,
					max = most,
					step = 1,
					onChange = choose,
					onCommit = choose,
				}),
			}),
			More = nudge(1, "+", UDim.new(1, 0)),
		})
	end
	-- The hint's row also carries the answer to their last bid, when there is one.
	children.Hint = e(WindowText, {
		text = message or hint,
		style = if message then Tokens.type.meta else Tokens.type.hint,
		transparency = if message then nil else Tokens.alpha.textQuiet,
		position = UDim2.fromOffset(0, skin.px(270)),
		height = 40,
	})
	children.Bid = e(PillButton, {
		variant = "pill",
		size = 48,
		width = 240,
		label = if raising then `Raise bid to {Tokens.grouped(amount)}` else `Bid {Tokens.grouped(amount)}`,
		active = true,
		loading = busy,
		position = UDim2.new(0, 0, 1, -skin.px(48)),
		onActivated = place,
	})
	return e(React.Fragment, nil, children)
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
				setMessage(if answer.test
					then "Test claim recorded. Nothing was added to your inventory."
					elseif answer.owned then "You already own it: it's yours."
					else "Confirm in Roblox's prompt to add it to your inventory.")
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
	if status ~= "" and hasBid(mine) and not mine.won then
		status ..= `. Its {PointsConfig.name} are back in your balance.`
	elseif status == "" and props.now < lot.finishAt + BIDS_KEPT then
		status = "You didn't bid on this one."
	end
	return e(React.Fragment, nil, {
		Ended = e(WindowText, {
			text = "This auction has ended.",
			style = Tokens.type.bodyStrong,
			height = 24,
		}),
		Standing = e(WindowText, {
			text = status,
			style = Tokens.type.meta,
			transparency = Tokens.alpha.textSoft,
			position = UDim2.fromOffset(0, 28),
			height = 40,
		}),
	})
end

-- The race in numbers (beside the bid): what the bidding side shows.
local function SummaryPanel(props: any)
	local skin = useSkin()
	local lot = view(props)
	if not lot then
		return nil
	end
	local ended = phaseOf(lot, props.now) == "ended"
	local children: { [string]: any } = {}
	local y = 0
	local function line(key: string, value: string, style: any, height: number, transparency: number?)
		children[key] = e(WindowText, {
			text = value,
			style = style,
			transparency = transparency,
			position = UDim2.fromOffset(0, skin.px(y)),
			height = height,
		})
		y += height + 6
	end
	line("Copies", `{Tokens.grouped(lot.copies)} {if lot.copies == 1 then "copy" else "copies"} · the top {Tokens.grouped(lot.copies)} bids win`, Tokens.type.bodyStrong, 20)
	line("Bidders", if ended then `{Tokens.grouped(lot.bidders or 0)} bid · {Tokens.grouped(lot.winners or 0)} won` else `{Tokens.grouped(lot.bidders or 0)} bidding`, Tokens.type.panelTitle, 24)
	if lot.bids > 0 then
		line("Top", `Top bid {Tokens.grouped(lot.top)} · lowest that wins {Tokens.grouped(lot.lowest)}`, Tokens.type.meta, 18, Tokens.alpha.textSoft)
	end
	local recent = lot.recent or {}
	if not ended and #recent > 0 then
		y += 10
		line("Latest", "LATEST BIDS", Tokens.type.sectionLabel, 18, Tokens.alpha.textSoft)
		for index = 1, math.min(6, #recent) do
			local person = recent[index]
			line(`Recent{index}`, `{person.name or "?"} bid {Tokens.grouped(person.amount)} · {ago(props.now - (person.at or props.now))}`, Tokens.type.meta, 18)
		end
	end
	return e(React.Fragment, nil, children)
end

-- The item: its picture, kind, name, maker, description; Wear.
local function ItemPanel(props: any)
	local skin = useSkin()
	local lot = view(props)
	if not lot then
		return nil
	end
	local known = detailsOf(lot.assetId)
	local description = if known.loading
		then "Loading…"
		elseif known.failed then "Couldn't load this item's details."
		elseif known.description == "" then "No description."
		else known.description
	local maker = if known.creator then `by {known.creator}` else ""
	if known.owned then
		maker ..= (if maker ~= "" then " · " else "") .. "You own this"
	end
	return e(React.Fragment, nil, {
		Picture = e("ImageLabel", {
			Size = UDim2.fromOffset(skin.px(240), skin.px(240)),
			BackgroundColor3 = Tokens.color.white,
			BackgroundTransparency = 0.92,
			Image = thumbnailOf(lot.assetId, 420),
		}, {
			Corner = e("UICorner", { CornerRadius = UDim.new(0, skin.px(18)) }),
		}),
		Wear = e(PillButton, {
			variant = "pill",
			size = 48,
			width = 240,
			icon = "checkroom",
			label = "Wear",
			active = true,
			position = UDim2.new(0, 0, 1, -skin.px(48)),
			onActivated = function()
				wear(lot)
			end,
		}),
		Words = e("Frame", {
			Position = UDim2.fromOffset(skin.px(264), 0),
			Size = UDim2.new(1, -skin.px(264), 1, 0),
			BackgroundTransparency = 1,
		}, {
			Kind = e(WindowText, {
				text = string.upper(kindOf(lot.typeName)),
				style = Tokens.type.sectionLabel,
				color = Tokens.color.accent,
				height = 18,
			}),
			Name = e(WindowText, {
				text = lot.name,
				style = { size = 22, weight = 900 },
				position = UDim2.fromOffset(0, skin.px(24)),
				height = 56,
			}),
			Maker = e(WindowText, {
				text = maker,
				style = Tokens.type.meta,
				transparency = Tokens.alpha.textSoft,
				position = UDim2.fromOffset(0, skin.px(84)),
				height = 18,
			}),
			-- What winning gets you over Wear (QA, 2026-12-11: "what's the
			-- point, when anyone can wear it?").
			Keep = e(WindowText, {
				text = "Win it to keep it: it goes in your Roblox inventory, to wear anywhere on Roblox. Wear only tries it on here.",
				style = Tokens.type.bodyStrong,
				position = UDim2.fromOffset(0, skin.px(112)),
				height = 50,
			}),
			Description = e(WindowText, {
				text = description,
				style = Tokens.type.hint,
				position = UDim2.fromOffset(0, skin.px(172)),
				height = 184,
			}),
		}),
	})
end

local function AuctionWindow(props: any)
	local skin = useSkin()
	local tab, setTab = React.useState(props.windowTab or "bid")
	-- Each opening goes to the tab of the side that opened it.
	React.useEffect(function()
		setTab(props.windowTab or "bid")
	end, { props.windowOpened })
	local lot, mine = view(props)
	if not lot then
		return nil
	end
	local phase = phaseOf(lot, props.now)
	local claimable = phase == "ended" and mine and mine.won and not mine.claimed
	local tabs = {
		{ id = "bid", label = if bidding(phase) then "Bid" elseif claimable then "Claim" else "Results", icon = "toll" },
		{ id = "bidders", label = if phase == "ended" then "Winners" else "Top bidders", icon = "star" },
		{ id = "item", label = "Item", icon = "checkroom" },
	}
	local body
	if tab == "bidders" then
		body = e(AuctionRanking, { lot = lot, userId = props.userId })
	elseif tab == "item" then
		body = e(ItemPanel, props)
	else
		local left = if bidding(phase)
			then e(BidPanel, props)
			elseif claimable then e(ClaimPanel, props)
			elseif phase == "ended" then e(ResultPanel, props)
			else nil
		body = e(React.Fragment, nil, {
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
			}, { Summary = e(SummaryPanel, props) }),
		})
	end
	return e(React.Fragment, nil, {
		Tabs = e(PillTabs, {
			tabs = tabs,
			activeId = tab,
			onSelect = setTab,
			tabWidth = 180,
			height = 44,
		}),
		Body = e("Frame", {
			Position = UDim2.fromOffset(0, skin.px(60)),
			Size = UDim2.new(1, 0, 1, -skin.px(60)),
			BackgroundTransparency = 1,
		}, { [tab] = body }),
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
