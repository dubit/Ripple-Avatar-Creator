--!strict

--[[
	AuctionPreviews (Studio only)

	Made-up lots for seeing an auction monolith in each of its states
	without running a real auction to that point. An auction monolith with
	a `Preview` attribute naming one of these shows it instead of its real
	lot (only in Studio: Auction ignores the attribute in a live server).
	Its windows open, but bidding or claiming on one is stopped before it
	reaches the server (the lot's `preview` flag); its ranking is made up
	here too (ranking).

	The row of these in Workspace.Monoliths.Previews is Auction3–Auction12:
	previews in Studio, real auction slots on a live server.

	Times run from when this module first loads, so countdowns count down;
	"closing" loops through its final two minutes.

	The states (what the lot is, and where this player stands in it):
	  none          no lot on the monolith
	  live          live, no bid from them
	  winning       live, their bid is in the top copies
	  outbid        live, their bid was pushed out (its points released)
	  closing       live in the last 2 minutes (a bid now extends it)
	  finishing     past its finish, the server still settling it
	  lost          ended, their bid didn't win
	  watched       ended, they never bid
	  won           ended, they won and haven't claimed
	  claimed       ended, they won and have claimed (or already owned it)

	The crowd: BIDDERS bidders for COPIES copies. Made-up bidders have
	negative ids (never the player) and show the local player's face
	(`headId`), not any real person's.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local AuctionConfig = require(ReplicatedStorage:WaitForChild("Config"):WaitForChild("AuctionConfig"))

local AuctionPreviews = {}

local ASSET = 62724852 -- Chestnut Bun: any catalogue item, for the model
local COPIES = 50
local BIDDERS = 2847
local PAGE_SIZE = 20
local MY_WINNING = { rank = 23, amount = 150 }
local MY_OUTBID = { rank = 312, amount = 80 }

local NAMES = {
	"PixelPanda", "Mayabloxx", "StarlightSkye", "Dev_Blox", "UGC_Collector", "CraftMaster",
	"NovaKid", "LunaLoops", "TurboTaco", "GlitchGoblin", "MintyMoss", "Captain_Comet",
}

local start: number? = nil

-- The made-up bid at a rank: falls quickly from the top, then a long tail.
local function amountAt(rank: number): number
	return math.max(1, math.floor(420 * rank ^ -0.32))
end

local function personAt(rank: number): any
	return {
		userId = -rank,
		headId = Players.LocalPlayer.UserId,
		amount = amountAt(rank),
		name = `{NAMES[(rank - 1) % #NAMES + 1]}{if rank > #NAMES then tostring(rank) else ""}`,
	}
end

local function lot(now: number, fields: { [string]: any }): any
	local leaders = {}
	for rank = 1, 8 do
		table.insert(leaders, personAt(rank))
	end
	local recent = {}
	for index, rank in { 41, 7, 260, 19 } do
		local person = personAt(rank)
		person.at = now - index * 9
		table.insert(recent, person)
	end
	local base = {
		id = "preview",
		preview = true,
		assetId = ASSET,
		typeName = "Hat",
		name = "Preview item",
		copies = COPIES,
		finishAt = (start or now) + 2 * 3600 + 754,
		monolith = "",
		state = "live",
		top = amountAt(1),
		lowest = amountAt(COPIES),
		bids = COPIES,
		minimum = amountAt(COPIES) + 1,
		bidders = BIDDERS,
		leaders = leaders,
		recent = recent,
	}
	for key, value in fields do
		base[key] = value
	end
	return base
end

local ENDED = { state = "ended", winners = COPIES, recent = {} }

local function bid(mine: { rank: number, amount: number }, fields: { [string]: any }): any
	local made = { amount = mine.amount, rank = mine.rank, winning = false, won = false, claimed = false }
	for key, value in fields do
		made[key] = value
	end
	return made
end

-- name -> (lot, this player's bid)
local STATES: { [string]: (now: number) -> (any?, any?) } = {
	none = function()
		return nil, nil
	end,
	live = function(now)
		return lot(now, {}), nil
	end,
	winning = function(now)
		return lot(now, {}), bid(MY_WINNING, { winning = true })
	end,
	outbid = function(now)
		return lot(now, {}), bid(MY_OUTBID, { rank = 0 })
	end,
	closing = function(now)
		local window = AuctionConfig.snipeWindow
		local into = (now - (start or now)) % window
		return lot(now, { finishAt = now + window - into }), bid(MY_WINNING, { winning = true })
	end,
	finishing = function(now)
		return lot(now, { finishAt = (start or now) - 3 }), bid(MY_WINNING, { winning = true })
	end,
	lost = function(now)
		return lot(now, ENDED), bid(MY_OUTBID, { rank = 0 })
	end,
	watched = function(now)
		return lot(now, ENDED), nil
	end,
	won = function(now)
		return lot(now, ENDED), bid(MY_WINNING, { won = true })
	end,
	claimed = function(now)
		return lot(now, ENDED), bid(MY_WINNING, { won = true, claimed = true })
	end,
}

-- The preview's lot and bid, or nothing if `name` isn't a state.
function AuctionPreviews.get(name: string, now: number): (boolean, any?, any?)
	local make = STATES[name]
	if not make then
		return false, nil, nil
	end
	start = start or now
	local made, mine = make(now)
	return true, made, mine
end

-- A page of the made-up ranking, as the server's would be (the player at
-- MY_WINNING's rank).
function AuctionPreviews.ranking(page: number, userId: number): any
	local pages = math.ceil(BIDDERS / PAGE_SIZE)
	page = math.clamp(page, 1, pages)
	local entries = {}
	for rank = (page - 1) * PAGE_SIZE + 1, math.min(page * PAGE_SIZE, BIDDERS) do
		local person = personAt(rank)
		person.rank = rank
		if rank == MY_WINNING.rank then
			person.userId = userId
			person.amount = MY_WINNING.amount
			person.name = Players.LocalPlayer.DisplayName
		end
		table.insert(entries, person)
	end
	return { entries = entries, page = page, pages = pages, total = BIDDERS, mine = MY_WINNING }
end

return AuctionPreviews
