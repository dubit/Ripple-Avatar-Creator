--!strict

--[[
	AuctionPreviews (Studio only)

	Made-up lots for seeing an auction monolith in each of its states
	without running a real auction to that point. An auction monolith with
	a `Preview` attribute naming one of these shows it instead of its real
	lot (only in Studio: Auction ignores the attribute in a live server).
	Bidding or claiming on one reaches the server with a lot it doesn't
	know, so it's refused.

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
]]

local AuctionPreviews = {}

local ASSET = 62724852 -- Chestnut Bun: any catalogue item, for the thumbnail

local function lot(now: number, fields: { [string]: any }): any
	local base = {
		id = "preview",
		assetId = ASSET,
		name = "Preview item",
		copies = 50,
		finishAt = now + 2 * 3600 + 754,
		monolith = "",
		state = "live",
		top = 420,
		lowest = 96,
		bids = 50,
		minimum = 97,
	}
	for key, value in fields do
		base[key] = value
	end
	return base
end

local ENDED = { state = "ended", winners = 50 }

-- name -> (lot, this player's bid)
local STATES: { [string]: (now: number) -> (any?, any?) } = {
	none = function()
		return nil, nil
	end,
	live = function(now)
		return lot(now, {}), nil
	end,
	winning = function(now)
		return lot(now, {}), { amount = 150, winning = true, won = false, claimed = false }
	end,
	outbid = function(now)
		return lot(now, {}), { amount = 80, winning = false, won = false, claimed = false }
	end,
	closing = function(now)
		return lot(now, { finishAt = now + 95 }), { amount = 150, winning = true, won = false, claimed = false }
	end,
	finishing = function(now)
		return lot(now, { finishAt = now - 3 }), { amount = 150, winning = true, won = false, claimed = false }
	end,
	lost = function(now)
		return lot(now, ENDED), { amount = 80, winning = false, won = false, claimed = false }
	end,
	watched = function(now)
		return lot(now, ENDED), nil
	end,
	won = function(now)
		return lot(now, ENDED), { amount = 150, winning = false, won = true, claimed = false }
	end,
	claimed = function(now)
		return lot(now, ENDED), { amount = 150, winning = false, won = true, claimed = true }
	end,
}

-- The preview's lot and bid, or nothing if `name` isn't a state.
function AuctionPreviews.get(name: string, now: number): (boolean, any?, any?)
	local make = STATES[name]
	if not make then
		return false, nil, nil
	end
	local made, mine = make(now)
	return true, made, mine
end

return AuctionPreviews
