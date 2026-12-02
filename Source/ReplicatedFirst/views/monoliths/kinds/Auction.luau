--!strict

--[[
	Auction monolith: the lot standing on it (AuctionsModel: the lot whose
	`monolith` is this model's Name; a live one first, else the latest that
	ended). Shows the item, copies, the countdown, the top and lowest
	winning bids, the player's own bid and where it stands, and their
	available RAW Points.

	The prompt: Bid while it's live (a window with a suggested bid), Claim
	once they've won (a window that asks the server, which opens Roblox's
	purchase prompt for the limited).

	The suggested bid (a placeholder rule, to tune): the least that ranks,
	plus a margin that grows as the finish nears (a quarter of the spread
	between the top and lowest winning bids with over an hour left, half
	within the hour, all of it in the last ten minutes), and never more
	than they have.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local React = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("React"))
local Bolt = require(ReplicatedStorage:WaitForChild("Bolt"))
local PointsConfig = require(ReplicatedStorage:WaitForChild("Config"):WaitForChild("PointsConfig"))

local monoliths = script.Parent.Parent
local views = monoliths.Parent
local MonolithText = require(monoliths:WaitForChild("MonolithText"))
local WindowText = require(monoliths:WaitForChild("WindowText"))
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
}

local Auction = {}

-- The lot on this monolith, if any.
local function lotOf(props: any): any?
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

function Auction.suggest(lot: any, available: number, now: number): number
	local spread = math.max(1, lot.top - lot.lowest)
	local left = lot.finishAt - now
	local share = if left > 3600 then 0.25 elseif left > 600 then 0.5 else 1
	local suggested = lot.minimum + math.ceil(spread * share)
	if lot.bids < lot.copies then
		suggested = math.max(lot.minimum, math.ceil(lot.lowest * 0.5 + spread * share))
	end
	return math.max(lot.minimum, math.min(suggested, available))
end

function Auction.title(props: any): string
	local lot = lotOf(props)
	return if lot then lot.name else "Auction"
end

local function standing(props: any, lot: any): (string, Color3?)
	local mine = props.bids[lot.id]
	if lot.state == "ended" then
		if mine and mine.won then
			return if mine.claimed then "You won · claimed" else "You won! Claim it here", GREEN
		end
		return if mine and mine.amount > 0 then "Your bid didn't win" else "", nil
	end
	if not mine or mine.amount == 0 then
		return "No bid from you yet", nil
	end
	return `Your bid {Tokens.grouped(mine.amount)} · ` .. (if mine.winning then "winning" else "outbid"), if mine.winning then GREEN else RED
end

function Auction.face(props: any): any
	local lot = lotOf(props)
	if not lot then
		return e(MonolithText, { text = "No auction here right now", size = 34, weight = 800, position = UDim2.fromOffset(0, 300), align = "center", wrap = true, height = 100 })
	end
	local live = lot.state == "live"
	local status, statusColor = standing(props, lot)
	local stats = if live
		then {
			{ "Top bid", if lot.bids > 0 then Tokens.grouped(lot.top) else "—" },
			{ "Lowest winning", if lot.bids > 0 then Tokens.grouped(lot.lowest) else "—" },
			{ "To win a copy", Tokens.grouped(lot.minimum) .. "+" },
			{ `Your {PointsConfig.name}`, Tokens.grouped(props.points.available) },
		}
		else {
			{ "Winners", Tokens.grouped(lot.winners or 0) .. " of " .. Tokens.grouped(lot.copies) },
			{ "Top bid", if lot.bids > 0 then Tokens.grouped(lot.top) else "—" },
			{ "Lowest winning", if lot.bids > 0 then Tokens.grouped(lot.lowest) else "—" },
		}
	local rows = {}
	for index, stat in stats do
		local y = 470 + (index - 1) * 46
		rows[`Stat{index}`] = e(React.Fragment, nil, {
			Label = e(MonolithText, { text = stat[1], size = 28, weight = 800, position = UDim2.fromOffset(0, y), width = UDim.new(1, -170) }),
			Value = e(MonolithText, { text = stat[2], size = 28, weight = 900, position = UDim2.new(1, -170, 0, y), width = UDim.new(0, 170), align = "right" }),
		})
	end
	return e(React.Fragment, nil, {
		Item = e("ImageLabel", {
			Position = UDim2.new(0.5, -150, 0, 0),
			Size = UDim2.fromOffset(300, 300),
			BackgroundTransparency = 1,
			Image = `rbxthumb://type=Asset&id={lot.assetId}&w=420&h=420`,
		}),
		Copies = e(MonolithText, {
			text = `{Tokens.grouped(lot.copies)} {if lot.copies == 1 then "copy" else "copies"} · the top {Tokens.grouped(lot.copies)} bids win`,
			size = 26,
			weight = 800,
			position = UDim2.fromOffset(0, 310),
			height = 70,
			wrap = true,
			align = "center",
		}),
		Clock = e(MonolithText, {
			text = if live then countdown(lot.finishAt - props.now) else "Ended",
			size = 46,
			weight = 900,
			position = UDim2.fromOffset(0, 390),
			height = 60,
			align = "center",
		}),
		Rows = e(React.Fragment, nil, rows),
		Status = e(MonolithText, {
			text = status,
			size = 30,
			weight = 900,
			position = UDim2.new(0, 0, 1, -110),
			height = 90,
			wrap = true,
			align = "center",
			color = statusColor,
		}),
	})
end

function Auction.prompt(props: any): any
	local lot = lotOf(props)
	if not lot then
		return nil
	end
	if lot.state == "live" then
		return { text = "Bid", run = props.openWindow }
	end
	local mine = props.bids[lot.id]
	if lot.state == "ended" and mine and mine.won and not mine.claimed then
		return { text = "Claim", run = props.openWindow }
	end
	return nil
end

local function BidWindow(props: any)
	local skin = useSkin()
	local lot = lotOf(props)
	local available = props.points.available
	local suggested = if lot then Auction.suggest(lot, available, props.now) else 1
	local text, setText = React.useState(tostring(suggested))
	local busy, setBusy = React.useState(false)
	local message, setMessage = React.useState(nil :: string?)
	if not lot then
		return nil
	end
	local mine = props.bids[lot.id]

	local function place()
		local amount = tonumber(text)
		if not amount or busy then
			setMessage(REFUSALS["bad amount"])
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
		Summary = e(WindowText, {
			text = `{Tokens.grouped(lot.copies)} copies · lowest winning {if lot.bids > 0 then Tokens.grouped(lot.lowest) else "—"} · ends in {countdown(lot.finishAt - props.now)}`,
			style = Tokens.type.meta,
			transparency = Tokens.alpha.textSoft,
			height = 40,
		}),
		Yours = e(WindowText, {
			text = `You have {Tokens.grouped(available)} {PointsConfig.name} available` .. (if mine and mine.amount > 0 then ` · your bid {Tokens.grouped(mine.amount)}` else ""),
			style = Tokens.type.meta,
			position = UDim2.fromOffset(0, skin.px(44)),
			height = 40,
		}),
		Amount = e("Frame", {
			Position = UDim2.fromOffset(0, skin.px(96)),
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
			position = UDim2.fromOffset(0, skin.px(160)),
			height = 40,
		}),
		Message = if message
			then e(WindowText, { text = message, style = Tokens.type.meta, position = UDim2.fromOffset(0, skin.px(206)), height = 60 })
			else nil,
		Bid = e(PillButton, {
			variant = "pill",
			size = 48,
			width = 180,
			label = "Bid",
			active = true,
			loading = busy,
			position = UDim2.new(1, -skin.px(180), 1, -skin.px(48)),
			onActivated = place,
		}),
	})
end

local function ClaimWindow(props: any)
	local skin = useSkin()
	local busy, setBusy = React.useState(false)
	local message, setMessage = React.useState(nil :: string?)
	local lot = lotOf(props)
	if not lot then
		return nil
	end
	local function claim()
		if busy then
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
	local mine = props.bids[lot.id]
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
			then e(WindowText, { text = message, style = Tokens.type.meta, position = UDim2.fromOffset(0, skin.px(130)), height = 60 })
			else nil,
		Claim = e(PillButton, {
			variant = "pill",
			size = 48,
			width = 180,
			label = "Claim",
			active = true,
			loading = busy,
			position = UDim2.new(1, -skin.px(180), 1, -skin.px(48)),
			onActivated = claim,
		}),
	})
end

function Auction.window(props: any): any
	local lot = lotOf(props)
	if not lot then
		return nil
	end
	return if lot.state == "live" then e(BidWindow, props) else e(ClaimWindow, props)
end

return Auction
