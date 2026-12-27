--!strict

--[[
	AuctionsModel (Server scope — one per server, synced to everyone, not saved)

	Every lot this server knows about, for the auction monoliths. The lots
	themselves live in AuctionService's DataStore and MemoryStore; this is
	the copy it keeps up to date (from its own bids and the "Auctions"
	MessagingService topic).

	  lots[id] = {
	    id, assetId, name, copies,
	    finishAt     os.time() it finishes (anti-sniping moves it)
	    monolith     the Workspace monolith it stands on (its Name)
	    state        "live" | "ended" | "cancelled"
	    top          the highest bid (0: none yet)
	    lowest       the lowest bid in the top `copies` (0: none yet)
	    bids         how many bids are in the top `copies` (≤ copies)
	    minimum      the least a new bid must be to rank (1 until full,
	                 then lowest + 1)
	    winners      ended: how many won
	    bidders      how many players have bid (live: everyone, in or out
	                 of the top; ended: as it finished)
	    leaders      the top few bids, best first: { userId, amount, name }
	                 (ended: the top winners)
	    recent       live: the latest few bids, newest first: { userId,
	                 amount, at (os.time), name }
	    typeName     the item's asset type ("Hat", "ShirtAccessory", …),
	                 for its 3D model; nil if Roblox didn't say
	  }

	Lots come from the auction drums in the Workspace (their AssetId,
	Copies and Finish attributes: see AuctionService), not commands.

	Staff (rank 200+) slash commands, as /auctionsmodel <command> …:
		cancel <lotId>      a live lot: bids released, nobody wins
		remove <lotId>      an ended or cancelled lot leaves the list (its
		                    drum stops offering claims, and won't remake it)
		list                every lot, printed to the server log
		notify <lotId>      notifications now (#17): an ended lot's
		                    unclaimed winners, or a live lot's outbid
		                    bidders (NotificationsService; once per lot)
		announce <lotId>    the "opened" notices for a live lot again (#19;
		                    each player still once per lot)
]]

local AbstractModel = require(script.Parent.Parent.AbstractModel)

local AuctionsModel = {}
AuctionsModel.__index = AuctionsModel
setmetatable(AuctionsModel, AbstractModel)

export type Person = { userId: number, amount: number, at: number?, name: string? }

export type LotView = {
	id: string,
	assetId: number,
	name: string,
	copies: number,
	finishAt: number,
	monolith: string,
	state: "live" | "ended" | "cancelled",
	top: number,
	lowest: number,
	bids: number,
	minimum: number,
	winners: number?,
	bidders: number,
	leaders: { Person },
	recent: { Person },
	typeName: string?,
}

export type AuctionsModel = typeof(setmetatable({} :: {
	lots: { [string]: LotView },
}, AuctionsModel)) & AbstractModel.AbstractModel

function AuctionsModel.new(ownerId: string): AuctionsModel
	local self = AbstractModel.new("AuctionsModel", ownerId, "Server") :: any
	setmetatable(self, AuctionsModel)
	self.lots = {}
	return self :: AuctionsModel
end

function AuctionsModel.get(ownerId: string?): AuctionsModel?
	local id = ownerId or "SERVER"
	return AbstractModel.getOrCreate("AuctionsModel", id, function()
		return AuctionsModel.new(id)
	end) :: AuctionsModel?
end

function AuctionsModel:setLot(lot: LotView): ()
	self.lots[lot.id] = lot
	self:syncState()
end

function AuctionsModel:removeLot(id: string): ()
	if self.lots[id] then
		self.lots[id] = nil
		self:syncState()
	end
end

-- Lazy: AuctionService requires this model.
local function service(): any
	return require(script.Parent.Parent.Parent.services.game.AuctionService)
end

function AuctionsModel:cancel(id: any): ()
	print(`[AuctionsModel] cancel {id}: {service().cancel(tostring(id)) or "done"}`)
end

function AuctionsModel:remove(id: any): ()
	print(`[AuctionsModel] remove {id}: {service().remove(tostring(id)) or "done"}`)
end

function AuctionsModel:notify(id: any): ()
	print(`[AuctionsModel] notify {id}: {service().notifyLot(tostring(id))}`)
end

function AuctionsModel:announce(id: any): ()
	task.spawn(function()
		print(`[AuctionsModel] announce {id}: {service().announceLot(tostring(id))}`)
	end)
end

function AuctionsModel:list(): ()
	for id, lot in self.lots do
		print(`[AuctionsModel] {id}: {lot.name} ({lot.assetId}) x{lot.copies} on {lot.monolith}, {lot.state}, finishes {os.date("!%Y-%m-%d %H:%M:%S", lot.finishAt)} UTC, top {lot.top}, lowest {lot.lowest}, {lot.bids} bids`)
	end
end

return AuctionsModel
