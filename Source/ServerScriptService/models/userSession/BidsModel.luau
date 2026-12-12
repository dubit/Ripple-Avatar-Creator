--!strict

--[[
	BidsModel (UserSession scope — per player, not saved here)

	The player's own side of each lot, for the auction monoliths
	(AuctionService keeps it up to date):

	  bids[lotId] = {
	    amount    their bid (0: none)
	    winning   live: their bid is in the top `copies` (points held)
	    won       ended: they won (their points were spent)
	    claimed   they've claimed their copy (or already owned it)
	    rank      where their bid stands, 1 = top (live: while winning;
	              ended: among the winners); 0 if it's not in the top
	  }
]]

local AbstractModel = require(script.Parent.Parent.AbstractModel)

local BidsModel = {}
BidsModel.__index = BidsModel
setmetatable(BidsModel, AbstractModel)

export type Bid = {
	amount: number,
	winning: boolean,
	won: boolean,
	claimed: boolean,
	rank: number?,
}

export type BidsModel = typeof(setmetatable({} :: {
	bids: { [string]: Bid },
}, BidsModel)) & AbstractModel.AbstractModel

function BidsModel.new(ownerId: string): BidsModel
	local self = AbstractModel.new("BidsModel", ownerId, "UserSession") :: any
	setmetatable(self, BidsModel)
	self.bids = {}
	return self :: BidsModel
end

function BidsModel.get(ownerId: string): BidsModel?
	return AbstractModel.getOrCreate("BidsModel", ownerId, function()
		return BidsModel.new(ownerId)
	end) :: BidsModel?
end

function BidsModel.remove(ownerId: string): ()
	AbstractModel.removeInstance("BidsModel", ownerId)
end

-- Change one lot's entry (fields given replace the old ones).
function BidsModel:set(lotId: string, fields: { [string]: any }): ()
	local bid = self.bids[lotId] or { amount = 0, winning = false, won = false, claimed = false }
	local changed = false
	for key, value in fields do
		if (bid :: any)[key] ~= value then
			(bid :: any)[key] = value
			changed = true
		end
	end
	if changed or not self.bids[lotId] then
		self.bids[lotId] = bid
		self:syncState()
	end
end

function BidsModel:clear(lotId: string): ()
	if self.bids[lotId] then
		self.bids[lotId] = nil
		self:syncState()
	end
end

return BidsModel
