--!strict

--[[
	AuctionRanking

	The auction window's full list of bids, best first, a page at a time
	(AuctionsController "AuctionRanking"; an ended lot lists its winners).
	Each row: rank, the bidder's face and name, their bid. A line marks
	where the winning copies end ("Top 50 win"), the player's own row is
	highlighted, and "Find me" jumps to their page. It re-asks every
	REFRESH seconds while open, so it follows the bidding.

	Props:
	  lot        the lot's view (AuctionsModel; a preview's made-up one)
	  userId     the player
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local React = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("React"))
local Bolt = require(ReplicatedStorage:WaitForChild("Bolt"))

local monoliths = script.Parent
local views = monoliths.Parent
local WindowText = require(monoliths:WaitForChild("WindowText"))
local AuctionPreviews = require(monoliths:WaitForChild("AuctionPreviews"))
local Tokens = require(views:WaitForChild("Tokens"))
local useSkin = require(views:WaitForChild("hooks"):WaitForChild("useSkin"))
local PillButton = require(views:WaitForChild("components"):WaitForChild("PillButton"))

local e = React.createElement

local rankingRemote = Bolt.RemoteFunction("AuctionRanking")

local REFRESH = 5 -- seconds
local PAGE_SIZE = 20 -- AuctionService's page
local ROW = 30 -- design px
local MEDALS = { Color3.fromRGB(255, 204, 77), Color3.fromRGB(200, 210, 225), Color3.fromRGB(222, 150, 90) }
local MINE = Color3.fromRGB(46, 160, 100)

type Page = { entries: { any }, page: number, pages: number, total: number, mine: any? }

local function ask(lot: any, page: number, userId: number): (Page?, string?)
	if lot.preview then
		return AuctionPreviews.ranking(page, userId), nil
	end
	local ok, answer = pcall(function()
		return rankingRemote:InvokeServer(lot.id, page)
	end)
	if ok and type(answer) == "table" and answer.ok then
		return answer :: any, nil
	end
	return nil, if ok and type(answer) == "table" then answer.error else "unavailable"
end

local function Row(props: { entry: any, mine: boolean, order: number })
	local skin = useSkin()
	local entry = props.entry
	return e("Frame", {
		Size = UDim2.new(1, 0, 0, skin.px(ROW)),
		BackgroundColor3 = MINE,
		BackgroundTransparency = if props.mine then 0.55 else 1,
		BorderSizePixel = 0,
		LayoutOrder = props.order,
	}, {
		Corner = e("UICorner", { CornerRadius = UDim.new(0, skin.px(8)) }),
		Rank = e(WindowText, {
			text = `#{Tokens.grouped(entry.rank)}`,
			style = Tokens.type.bodyStrong,
			color = MEDALS[entry.rank],
			position = UDim2.fromOffset(skin.px(6), skin.px(6)),
			width = UDim.new(0, skin.px(52)),
			height = ROW - 6,
		}),
		Head = e("ImageLabel", {
			Position = UDim2.fromOffset(skin.px(60), skin.px(3)),
			Size = UDim2.fromOffset(skin.px(ROW - 6), skin.px(ROW - 6)),
			BackgroundColor3 = Tokens.color.inputWell,
			Image = `rbxthumb://type=AvatarHeadShot&id={entry.headId or entry.userId}&w=48&h=48`,
		}, {
			Corner = e("UICorner", { CornerRadius = UDim.new(0.5, 0) }),
		}),
		Name = e(WindowText, {
			text = if props.mine then `{entry.name or "?"} (you)` else entry.name or "?",
			style = Tokens.type.bodyStrong,
			position = UDim2.fromOffset(skin.px(92), skin.px(6)),
			width = UDim.new(1, -skin.px(92 + 90)),
			height = ROW - 6,
		}),
		Amount = e(WindowText, {
			text = Tokens.grouped(entry.amount),
			style = Tokens.type.bodyStrong,
			align = "right",
			position = UDim2.new(1, -skin.px(96), 0, skin.px(6)),
			width = UDim.new(0, skin.px(88)),
			height = ROW - 6,
		}),
	})
end

local function CutLine(props: { copies: number, order: number })
	local skin = useSkin()
	return e("Frame", {
		Size = UDim2.new(1, 0, 0, skin.px(22)),
		BackgroundTransparency = 1,
		LayoutOrder = props.order,
	}, {
		Line = e("Frame", {
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.fromScale(0, 0.5),
			Size = UDim2.new(1, 0, 0, skin.px(2)),
			BackgroundColor3 = Tokens.color.accent,
			BorderSizePixel = 0,
		}),
		Label = e("TextLabel", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			-- Sized to its text, and over the line (which otherwise ran
			-- through the text: QA, 2026-12-11).
			Size = UDim2.fromOffset(0, skin.px(20)),
			AutomaticSize = Enum.AutomaticSize.X,
			ZIndex = 2,
			BackgroundColor3 = Tokens.color.accent,
			Text = `Top {Tokens.grouped(props.copies)} win · below misses out`,
			TextSize = skin.px(12),
			FontFace = Tokens.font(900),
			TextColor3 = Tokens.color.black,
		}, {
			Corner = e("UICorner", { CornerRadius = UDim.new(0.5, 0) }),
			Padding = e("UIPadding", { PaddingLeft = UDim.new(0, skin.px(12)), PaddingRight = UDim.new(0, skin.px(12)) }),
		}),
	})
end

local function AuctionRanking(props: { lot: any, userId: number })
	local skin = useSkin()
	local lot = props.lot
	local page, setPage = React.useState(1)
	local data, setData = React.useState(nil :: Page?)
	local problem, setProblem = React.useState(nil :: string?)

	React.useEffect(function()
		local alive = true
		task.spawn(function()
			while alive do
				local found, why = ask(lot, page, props.userId)
				if not alive then
					return
				end
				if found then
					setData(found)
					setProblem(nil)
				else
					setProblem(why)
				end
				task.wait(REFRESH)
			end
		end)
		return function()
			alive = false
		end
	end, { lot.id, page } :: { any })

	local rows: { [string]: any } = {
		Layout = e("UIListLayout", {
			SortOrder = Enum.SortOrder.LayoutOrder,
			Padding = UDim.new(0, skin.px(2)),
		}),
	}
	if data then
		for index, entry in data.entries do
			rows[`Row{entry.rank}`] = e(Row, { entry = entry, mine = entry.userId == props.userId, order = index * 2 })
			if entry.rank == lot.copies and data.total > lot.copies then
				rows.Cut = e(CutLine, { copies = lot.copies, order = index * 2 + 1 })
			end
		end
	end

	local ended = lot.state == "ended"
	local bidders = lot.bidders or 0
	local winners = lot.winners or 0
	local function count(n: number, one: string, many: string): string
		return `{Tokens.grouped(n)} {if n == 1 then one else many}`
	end
	local headline = if ended and bidders == 0
		then "Nobody bid on this one."
		elseif ended then `{count(winners, "winner", "winners")} · {count(bidders, "person", "people")} bid`
		elseif bidders == 0 then `No bids yet · the top {Tokens.grouped(lot.copies)} win`
		else `{count(bidders, "person", "people")} bidding · the top {Tokens.grouped(lot.copies)} win`
	local mine = data and data.mine
	local pages = if data then data.pages else 1
	local atFirst = page <= 1
	local atLast = page >= pages
	return e(React.Fragment, nil, {
		Headline = e(WindowText, {
			text = headline,
			style = Tokens.type.sectionLabel,
			height = 22,
		}),
		You = e(WindowText, {
			text = if mine and mine.rank == 0
				then `You bid {Tokens.grouped(mine.amount)} · not in the top {Tokens.grouped(mine.beyond or lot.copies)}`
				elseif mine
				then `You're #{Tokens.grouped(mine.rank)} with {Tokens.grouped(mine.amount)}` .. (if mine.rank <= lot.copies then (if ended then " · you won" else " · winning") else " · not in the top")
				else "",
			style = Tokens.type.meta,
			color = if mine and mine.rank > 0 and mine.rank <= lot.copies then Tokens.color.accentSoft else nil,
			transparency = Tokens.alpha.textSoft,
			position = UDim2.fromOffset(0, skin.px(24)),
			height = 20,
		}),
		List = e("ScrollingFrame", {
			Position = UDim2.fromOffset(0, skin.px(50)),
			Size = UDim2.new(1, 0, 1, -skin.px(50 + 44)),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ScrollBarThickness = skin.px(4),
			CanvasSize = UDim2.new(),
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
			ScrollingDirection = Enum.ScrollingDirection.Y,
		}, rows),
		Problem = if problem and not data
			then e(WindowText, {
				text = if problem == "busy" then "Slow down a moment…" else "Couldn't load the bids. Trying again…",
				style = Tokens.type.meta,
				position = UDim2.fromOffset(0, skin.px(60)),
			})
			else nil,
		Previous = e(PillButton, {
			variant = "pill",
			size = 36,
			width = 44,
			icon = "chevron_left",
			disabled = atFirst,
			position = UDim2.new(0, 0, 1, -skin.px(36)),
			onActivated = function()
				setPage(math.max(1, page - 1))
			end,
		}),
		PageText = e(WindowText, {
			text = if data then `Page {data.page} of {data.pages}` else "",
			style = Tokens.type.meta,
			align = "center",
			transparency = if pages <= 1 then Tokens.alpha.textQuiet else 0,
			position = UDim2.new(0, skin.px(50), 1, -skin.px(28)),
			width = UDim.new(0, skin.px(120)),
		}),
		Next = e(PillButton, {
			variant = "pill",
			size = 36,
			width = 44,
			icon = "chevron_right",
			disabled = atLast,
			position = UDim2.new(0, skin.px(176), 1, -skin.px(36)),
			onActivated = function()
				if data then
					setPage(math.min(data.pages, page + 1))
				end
			end,
		}),
		FindMe = if mine and mine.rank > 0
			then e(PillButton, {
				variant = "pill",
				size = 36,
				width = 110,
				label = "Find me",
				disabled = math.ceil(mine.rank / PAGE_SIZE) == page,
				position = UDim2.new(1, -skin.px(110), 1, -skin.px(36)),
				onActivated = function()
					setPage(math.ceil(mine.rank / PAGE_SIZE))
				end,
			})
			else nil,
	})
end

return AuctionRanking
