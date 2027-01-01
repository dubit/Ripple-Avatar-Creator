--!strict

--[[
	AuctionService

	Auctions of minted UGC for RAW Points (features/points-auctions).

	A lot is N copies of one item (a limited redeemable only in this
	experience), a finishing time, and the monolith it stands on.

	Drums define lots (user, 2026-12-10: a dev adds a drum in Studio for
	each auction, and culls old ones). An auction drum (a Workspace
	monolith tagged Monolith, Kind "Auction") with these attributes:
	  AssetId   the item
	  Copies    how many win (1..AuctionConfig.maxCopies)
	  Finish    UTC, "2026-12-14T15:00" (in Studio also "+10m", "+2h",
	            "+3d", for quick tests)
	has its lot made by the first server to start with it (ensureDrum;
	once, however many start together). The lot's id is a hash of the
	drum's name and those three, so it's the same on every server, and
	changing any of them makes a new lot. The server stamps the drum with
	it (attribute LotId): the drum shows that lot and no other, and claims
	are made at it. No AssetId: an empty slot.

	A lot opens when its item is minted (user, 2026-12-17: make the drum,
	point it at the uploaded item, publish, mint, and the auction starts,
	always). Until GetProductInfoAsync says the item is for sale, no lot is
	made: the server stamps the drum Waiting = true (the drum shows the
	item and "bidding opens soon") and every server checks again each
	REFRESH_INTERVAL. The first to see it on sale makes the lot, from then
	to the drum's Finish, and tells players with points that bidding has
	opened (announceOpening, #19). Outside Studio and test mode, a lot whose item
	isn't a limited, or has fewer copies left than the lot's, logs a
	warning when it opens (winners couldn't all claim). In test mode
	(Studio, EDGE) a drum opens at once, minted or not: claims there are
	fake anyway.

	Bad attributes, or a Finish that's passed before the lot was made: no
	lot, and a warning in the log. The same drum makes separate lots in Studio, test mode and
	production (their stores are separate).

	A drum that's culled (gone from the Workspace) keeps its lot running to
	the finish and settling (points held by bids must be paid or
	released); CULL_AFTER after it ended, the lot comes off the list.
	Unclaimed wins on it can't be claimed once the drum's gone.

	Staff cancel and remove lots (AuctionsModel's slash commands). A
	removed lot stays off: its drum won't remake it.

	Rules (user, 2026-12-02):
	  · bid any whole number of points up to what's available; one bid per
	    player per lot, which can be raised (a raise counts as placed now)
	  · the top N bids win; equal bids, the earlier ranks higher; each winner
	    pays their own bid
	  · a bid must rank in the top N when placed: once the lot is full, more
	    than the lowest winning bid
	  · a bid holds its points (PointsService hold "lot:<id>") while it's in
	    the top N; pushed out, they're released
	  · a bid within snipeWindow of the finish moves the finish to
	    snipeExtend after it

	Storage:
	  · DataStore "Auctions" ("Auctions_Studio" in Studio, "Auctions_Test"
	    in test mode, services/framework/TestMode):
	      "lot_<id>"   { id, assetId, name, copies, finishAt, monolith,
	                   createdAt, cancelled?, removed?, result? = {
	                   winners = { { userId, amount, at } }, settledAt } }
	      "lots"       the ids of the lots on the list (live, ended or
	                   cancelled, until staff remove them)
	      "claim_<id>_<userId>"   { state = "prompted" | "claimed", at }
	    Bidding never touches it: a lot's record is written when it's
	    created, cancelled and settled.
	  · MemoryStore (prefixed "Studio_" in Studio, "Test_" in test mode):
	      sorted map "Bids_<id>"   key userId, value { amount, at (ms) },
	                   sorted highest amount first, then earliest
	      hash map "AuctionLive"   "<id>" -> the finish (anti-sniping moves
	                   it atomically across servers); "stats_<id>" ->
	                   { seq, bidders, recent = { { userId, amount, at } } }
	                   (seq counts placed bids; how many have bid; the
	                   latest RECENT); "keep_<id>" -> the lot's keeper (see
	                   below); "settle_<id>" -> the server settling it
	                   (expires, so a server that dies mid-way is replaced;
	                   every settling step is idempotent)
	      hash map "AuctionView_<id>"   "view" -> the lot as it stands:
	                   { seq, at, beat, finishAt, bidders, recent, ranks }
	                   (ranks: the top bids, "userId:amount,..." best first,
	                   up to the winners plus RANK_EXTRA)
	  · MessagingService "Auctions": "this lot changed" after staff changes
	    and settling (rare); every server re-reads it.

	At scale (user, 2026-12-10: dozens of servers expected, hundreds
	plausible, a mint brings a crowd at once): one server per lot, its
	keeper (a lock that expires, so another takes over when it goes), reads
	the bids at most every second or so, and only when a bid has been placed
	(stats seq moved) or the finish moved, and writes the view. Every other
	server reads the view every POLL_INTERVAL (one read; each lot's view is
	its own structure, so lots don't share limits) and works out its own
	players' standing from it: winning, rank, and releasing the hold of a
	bid that's been pushed out. A bid costs two reads and two writes; the
	window's ranking costs nothing (it's the view's).

	API (yield):
		cancel(lotId) -> why?        remove(lotId) -> why?
		bid(player, lotId, amount) -> (ok, why?, minimum?)
		    why: "closed" | "ended" | "bad amount" | "raise" (must beat your
		    own bid) | "low" (minimum given) | "points" (not enough
		    available) | "unavailable"
		lot(lotId) -> Lot?           a known lot (settled ones carry result)
		wasAuctioned(assetId) -> boolean   ever an auction's item (Buy refuses it)
		claimState(lotId, userId) -> ("prompted" | "claimed")?
		setClaim(lotId, userId, state)
		ranking(lotId, page, userId) -> Ranking?   one page (PAGE_SIZE) of
		    the bids, best first (an ended lot: its winners), with names,
		    and where `userId` stands (rank 0: not in the ranking's depth,
		    `beyond` long)

	The lot's view (AuctionsModel) carries the top LEADERS bids and the
	latest RECENT, each with the bidder's display name (looked up here and
	cached).
]]

local CollectionService = game:GetService("CollectionService")
local MarketplaceService = game:GetService("MarketplaceService")
local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local MemoryStoreService = game:GetService("MemoryStoreService")
local MessagingService = game:GetService("MessagingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local PointsService = require(ServerScriptService.services.game.PointsService)
local AvatarService = require(ServerScriptService.services.game.AvatarService)
local AuctionsModel = require(ServerScriptService.models.server.AuctionsModel)
local BidsModel = require(ServerScriptService.models.userSession.BidsModel)
local NotificationsService = require(ServerScriptService.services.game.NotificationsService)

local AuctionConfig = require(ReplicatedStorage:WaitForChild("Config"):WaitForChild("AuctionConfig"))
local TestMode = require(game:GetService("ServerScriptService").services.framework.TestMode)

local UserService = game:GetService("UserService")

local AuctionService = {}

export type Winner = { userId: number, amount: number, at: number }

export type Lot = {
	id: string,
	assetId: number,
	name: string,
	copies: number,
	finishAt: number,
	monolith: string,
	createdBy: number?,
	createdAt: number,
	cancelled: boolean?,
	removed: boolean?, -- taken off the list by staff (its drum won't remake it)
	result: { winners: { Winner }, settledAt: number }?,
}

type Bid = { userId: number, amount: number, at: number }

export type Entry = { userId: number, amount: number, at: number?, name: string? }
type Stats = { seq: number, bidders: number, recent: { Entry } }
-- What a server knows of a live lot from its view.
type Known = { seq: number, at: number, bidders: number, recent: { Entry } }
type Keeping = { lockAt: number, readAt: number, wroteAt: number, seq: number?, finish: number?, at: number, list: { Bid }? }
export type Ranking = {
	entries: { Entry & { rank: number } },
	page: number,
	pages: number,
	total: number,
	mine: { rank: number, amount: number, beyond: number? }?,
}

local STUDIO = RunService:IsStudio()
local MEMORY_PREFIX = TestMode.memoryPrefix
local TOPIC = "Auctions"
local MAX_EXPIRY = 3888000 -- MemoryStore's longest (45 days)
-- A lot's bids are kept this long after its finish: a loser's result can
-- show what they bid until then. (Winners are in the lot's result, for good.)
local BIDS_KEPT = 7 * 86400
local PAGE = 200 -- GetRangeAsync's most per call
local AMOUNT_CEILING = 1e12
local SETTLE_LOCK = 300 -- seconds a settling server holds the lot
-- Seconds after the finish before a lot is settled. Bids are refused from
-- the finish, but one that passed that check just before it is still
-- holding points and writing; settling waits for it, so it's counted.
local SETTLE_GRACE = 5
-- Seconds after settling to release holds again: a bid slower still (its
-- writes retried) lands after the first release, and would otherwise keep
-- its points held for good.
local SWEEP_AFTER = 60
local REFRESH_INTERVAL = 60 -- seconds between re-reading the lot list
-- An ended lot whose drum isn't in this server's Workspace (culled) comes
-- off the list this long after it ended. Not at once: servers still on the
-- last version of the place may still have the drum.
local CULL_AFTER = 86400
local RETRIES = 3
local LEADERS = 8 -- top bids on the view (the face shows some of them)
local RECENT = 4 -- latest bids on the view (the face's feed)
local PAGE_SIZE = 20 -- a page of the window's ranking
-- Keeping. Hash map keys take about 15k reads and 5k writes a minute; a
-- sorted map (a lot's bids) about 30k units a minute in all, a unit per
-- bid read. Polling every 2 s, 300 servers read a view 9k times a minute.
local POLL_INTERVAL = 2 -- seconds between a server's reads of a live lot's view
local KEEP_LOCK = 15 -- seconds a keeper's lock lasts unrenewed
local KEEP_RENEW = 5 -- seconds between a keeper's renewals
local BEAT = 5 -- a keeper rewrites the view at least this often
local STALE = 15 -- a view older than this has lost its keeper: take over
local KEEP_BUDGET = 10000 -- bid reads a minute a keeper may spend on a lot
local RANK_EXTRA = 100 -- bids beyond the winners the view ranks
local RANKING_MAX = 600 -- the most the view ranks (about 12 kB of 32)

local store = DataStoreService:GetDataStore(TestMode.storeName("Auctions"))
local live = MemoryStoreService:GetHashMap(MEMORY_PREFIX .. "AuctionLive")

local lots: { [string]: Lot } = {}
local finishes: { [string]: number } = {} -- live finish, as last seen
local settling: { [string]: boolean } = {}
local tops: { [string]: { Bid } } = {} -- a live lot's ranking, as last seen
local known: { [string]: Known } = {}
local keeping: { [string]: Keeping } = {}
local busy: { [string]: boolean } = {} -- a lot being polled or kept here
local lastPoll: { [string]: number } = {}
-- lot -> user -> the stats seq once their latest bid was written (a view
-- of that seq or later read the bids after it).
local placedSeq: { [string]: { [number]: number } } = {}
-- lot -> user -> the amount whose hold was released here
local released: { [string]: { [number]: number } } = {}

-- Lazy, like AbstractController (avoids a load-order dependency). For the
-- user whether or not they're on this server.
local analytics: any = nil
local function track(userId: number, eventName: string, params: { [string]: any })
	if analytics == nil then
		local ok, service = pcall(function()
			return require(ServerScriptService.services.framework.AnalyticsService)
		end)
		analytics = if ok then service else false
	end
	if analytics and analytics.isEnabled then
		analytics:trackUserEvent(userId, eventName, params)
	end
end

local function holdIdOf(lotId: string): string
	return "lot:" .. lotId
end

local function bidsOf(lotId: string): MemoryStoreSortedMap
	return MemoryStoreService:GetSortedMap(MEMORY_PREFIX .. "Bids_" .. lotId)
end

local function viewsOf(lotId: string): MemoryStoreHashMap
	return MemoryStoreService:GetHashMap(MEMORY_PREFIX .. "AuctionView_" .. lotId)
end

local function expiryOf(lot: Lot): number
	return math.clamp(lot.finishAt - os.time() + BIDS_KEPT, 600, MAX_EXPIRY)
end

-- Highest amount first, then earliest: a string, so neither part loses
-- precision.
local function sortKeyOf(amount: number, at: number): string
	return string.format("%013d%016d", AMOUNT_CEILING - amount, at)
end

local function nowMs(): number
	return DateTime.now().UnixTimestampMillis
end

local function isLive(lot: Lot): boolean
	return not lot.result and not lot.cancelled
end

-- Calls fn, retrying; (ok, result or error).
local function retry(label: string, fn: () -> any): (boolean, any)
	local ok, result
	for attempt = 1, RETRIES do
		ok, result = pcall(fn)
		if ok then
			return true, result
		end
		warn(`[AuctionService] {label} failed (try {attempt}): {result}`)
		if attempt < RETRIES then
			task.wait(attempt)
		end
	end
	return false, result
end

local function isWhole(value: any, low: number, high: number): boolean
	return type(value) == "number" and value == value and value % 1 == 0 and value >= low and value <= high
end

-- ===== Reading =====

-- Every item that has ever been an auction's lot (assetId -> true), so
-- Buy can refuse it for good (PurchaseController): a lot whose drum is
-- reused drops off the list, and its item was otherwise a free item in the
-- catalogue again (30 Dec 2026: 74 free Peacock Sword Feathers taken
-- minutes after its drum was reused). Filled from every lot record read,
-- and at start from all "lot_" records ever written (scanPastLots).
local everAuctioned: { [number]: boolean } = {}

local function noteAuctioned(lot: any)
	if type(lot) == "table" and type(lot.assetId) == "number" then
		everAuctioned[lot.assetId] = true
	end
end

local function readLot(lotId: string): Lot?
	local ok, raw = retry("read lot " .. lotId, function()
		return store:GetAsync("lot_" .. lotId)
	end)
	if ok then
		noteAuctioned(raw)
	end
	return if ok and type(raw) == "table" then raw else nil
end

-- Every lot record ever written ("lot_<id>", kept even after a lot leaves
-- the list): notes each one's item as auctioned. Pages are retried, so a
-- blip can't leave an old item buyable.
local SCAN_TRIES = 5
local function scanPastLots()
	local pages: any = nil
	local ok = retry("list past lots", function()
		pages = store:ListKeysAsync("lot_", 100)
	end)
	if not ok or not pages then
		warn("[AuctionService] couldn't list past lots: Buy only refuses items of lots on the list and on drums until the next start")
		return
	end
	local seen = 0
	while true do
		for _, key in pages:GetCurrentPage() do
			local lotId = string.match(key.KeyName, "^lot_(.+)$")
			if lotId and not lots[lotId] then
				readLot(lotId) -- notes its item
			end
			seen += 1
		end
		if pages.IsFinished then
			break
		end
		local advanced = false
		for attempt = 1, SCAN_TRIES do
			advanced = pcall(function()
				pages:AdvanceToNextPageAsync()
			end)
			if advanced then
				break
			end
			task.wait(2 * attempt)
		end
		if not advanced then
			warn(`[AuctionService] stopped listing past lots after {seen}: the rest stay buyable until the next start`)
			return
		end
	end
	local count = 0
	for _ in everAuctioned do
		count += 1
	end
	print(`[AuctionService] {count} items have been auctioned (from {seen} lot records): Buy refuses them`)
end

-- The top `count` bids, best first (paged).
local function topBids(lotId: string, count: number): { Bid }?
	local list: { Bid } = {}
	local map = bidsOf(lotId)
	local lower: any = nil
	while #list < count do
		local ok, page = retry("read bids " .. lotId, function()
			return map:GetRangeAsync(Enum.SortDirection.Ascending, math.min(PAGE, count - #list), lower)
		end)
		if not ok then
			return nil
		end
		for _, entry in page do
			table.insert(list, { userId = tonumber(entry.key) :: number, amount = entry.value.amount, at = entry.value.at })
		end
		if #page < math.min(PAGE, count - #list + #page) or #page == 0 then
			break
		end
		local last = page[#page]
		lower = { key = last.key, sortKey = last.sortKey }
	end
	return list
end

-- Every bid on a lot (for releasing holds when it's settled or cancelled).
local function allBids(lotId: string): { Bid }
	return topBids(lotId, 1e6) or {}
end

local function finishOf(lot: Lot): number
	local ok, value = pcall(function()
		return live:GetAsync(lot.id)
	end)
	local finish = if ok and type(value) == "number" then value else lot.finishAt
	finishes[lot.id] = finish
	return finish
end

-- The first `count` of a ranking.
local function firstOf(list: { Bid }, count: number): { Bid }
	return table.move(list, 1, math.min(count, #list), 1, {})
end

-- How deep a lot's view ranks.
local function depthOf(lot: Lot): number
	return math.min(lot.copies + RANK_EXTRA, RANKING_MAX)
end

-- A ranking as the view stores it: "userId:amount,..." (about 20 bytes a
-- bid, against a value's 32 kB).
local function encodeRanks(list: { Bid }): string
	local parts = table.create(#list)
	for index, bid in list do
		parts[index] = string.format("%d:%d", bid.userId, bid.amount)
	end
	return table.concat(parts, ",")
end

local function decodeRanks(text: any): { Bid }
	local list = {}
	if type(text) ~= "string" then
		return list
	end
	for userId, amount in string.gmatch(text, "(%-?%d+):(%d+)") do
		table.insert(list, { userId = tonumber(userId) :: number, amount = tonumber(amount) :: number, at = 0 })
	end
	return list
end

-- ===== Names =====

local names: { [number]: string } = {}

-- Display names for these users (cached; one batched lookup for the rest).
-- Someone Roblox can't name (a deleted account) shows as their id.
local function nameAll(userIds: { number })
	local missing = {}
	for _, userId in userIds do
		if not names[userId] and userId > 0 and not table.find(missing, userId) then
			table.insert(missing, userId)
		end
	end
	if #missing > 0 then
		local ok, infos = pcall(function()
			return UserService:GetUserInfosByUserIdsAsync(missing)
		end)
		if ok then
			for _, info in infos do
				names[info.Id] = info.DisplayName
			end
		else
			warn(`[AuctionService] couldn't look up names: {infos}`)
		end
	end
end

local function nameOf(userId: number): string
	return names[userId] or `#{userId}`
end

-- ===== Stats =====

-- nil if it couldn't be read.
local function readStats(lotId: string): Stats?
	local ok, raw = pcall(function()
		return live:GetAsync("stats_" .. lotId)
	end)
	if not ok then
		warn(`[AuctionService] couldn't read {lotId}'s stats: {raw}`)
		return nil
	end
	local stats = if type(raw) == "table" then raw else { bidders = 0, recent = {} }
	stats.seq = stats.seq or 0
	return stats
end

-- After a placed bid: the seq on, one more bidder if it's their first, and
-- the feed.
local function addToStats(lot: Lot, userId: number, amount: number, first: boolean): Stats?
	local ok, stats = retry("update stats " .. lot.id, function()
		return live:UpdateAsync("stats_" .. lot.id, function(old: any)
			local stats = if type(old) == "table" then old else { bidders = 0, recent = {} }
			stats.seq = (stats.seq or 0) + 1
			if first then
				stats.bidders += 1
			end
			table.insert(stats.recent, 1, { userId = userId, amount = amount, at = os.time() })
			while #stats.recent > RECENT do
				table.remove(stats.recent)
			end
			return stats
		end, expiryOf(lot))
	end)
	return if ok then stats else nil
end

-- ===== What everyone sees =====

local function stateOf(lot: Lot): "live" | "ended" | "cancelled"
	if lot.cancelled then
		return "cancelled"
	end
	return if lot.result then "ended" else "live"
end

local function entriesOf(list: { any }, count: number): { Entry }
	local entries = {}
	for index = 1, math.min(count, #list) do
		local entry = list[index]
		table.insert(entries, { userId = entry.userId, amount = entry.amount, at = entry.at })
	end
	return entries
end

-- `top`: the winning bids (live); `stats`: bidders and the feed (live).
local function viewOf(lot: Lot, top: { Bid }?, stats: { bidders: number, recent: { Entry } }?): AuctionsModel.LotView
	local view: AuctionsModel.LotView = {
		id = lot.id,
		assetId = lot.assetId,
		name = lot.name,
		copies = lot.copies,
		finishAt = finishes[lot.id] or lot.finishAt,
		monolith = lot.monolith,
		state = stateOf(lot),
		top = 0,
		lowest = 0,
		bids = 0,
		minimum = 1,
		winners = if lot.result then #lot.result.winners else nil,
		bidders = 0,
		leaders = {},
		recent = {},
	}
	local bids = if lot.result then lot.result.winners else top
	if bids and #bids > 0 then
		view.top = bids[1].amount
		view.lowest = bids[#bids].amount
		view.bids = #bids
		view.minimum = if #bids >= lot.copies then view.lowest + 1 else 1
		view.leaders = entriesOf(bids, LEADERS)
	end
	if lot.result then
		view.bidders = (lot.result :: any).bidders or #lot.result.winners
	elseif stats then
		view.bidders = math.max(stats.bidders, view.bids)
		view.recent = entriesOf(stats.recent, RECENT)
	end
	return view
end

-- Puts names on a view's people and the item's type on it (yields for
-- any not yet known).
local function named(view: AuctionsModel.LotView): AuctionsModel.LotView
	local item = AvatarService.resolve(view.assetId, "Asset")
	view.typeName = if item then item.typeName else nil
	local ids = {}
	for _, entry in view.leaders do
		table.insert(ids, entry.userId)
	end
	for _, entry in view.recent do
		table.insert(ids, entry.userId)
	end
	nameAll(ids)
	for _, entry in view.leaders do
		entry.name = nameOf(entry.userId)
	end
	for _, entry in view.recent do
		entry.name = nameOf(entry.userId)
	end
	return view
end

local function show(view: AuctionsModel.LotView)
	named(view)
	local model = AuctionsModel.get()
	if model then
		model:setLot(view)
	end
end

-- This server's view of a lot, from what it knows.
local function showLot(lot: Lot)
	if isLive(lot) then
		local list = tops[lot.id]
		show(viewOf(lot, if list then firstOf(list, lot.copies) else nil, known[lot.id]))
	else
		show(viewOf(lot, nil, nil))
	end
end

-- Tell every server a lot changed (staff, settling) or went.
local function announce(lotId: string, removed: boolean?)
	local message = HttpService:JSONEncode({ id = lotId, removed = removed })
	local ok, err = pcall(function()
		MessagingService:PublishAsync(TOPIC, message)
	end)
	if not ok then
		warn(`[AuctionService] couldn't announce {lotId}: {err} (other servers see it within {REFRESH_INTERVAL} s)`)
	end
end

-- ===== Standing =====

-- A live lot's player here: winning (in the top `copies`) and rank, from
-- this server's ranking; pushed out, their hold released. Their bid is out
-- if the ranking has it below the winners at the amount they bid, or it's
-- missing from a ranking read after they bid (bids only rise, so once out
-- it stays out unless they raise).
local function standing(player: Player, lot: Lot)
	local model = BidsModel.get(tostring(player.UserId))
	local list = tops[lot.id]
	if not model or not list then
		return
	end
	local userId = player.UserId
	local mine = model.bids[lot.id]
	local index = nil
	for at, bid in list do
		if bid.userId == userId then
			index = at
			break
		end
	end
	if index and index <= lot.copies then
		model:set(lot.id, { amount = math.max(list[index].amount, mine and mine.amount or 0), winning = true, rank = index })
		return
	end
	if not mine or mine.amount <= 0 then
		return
	end
	local out = false
	if index then
		out = list[index].amount == mine.amount
	else
		local seen = known[lot.id]
		local placed = placedSeq[lot.id] and placedSeq[lot.id][userId]
		out = #list >= lot.copies and seen ~= nil and placed ~= nil and seen.seq >= placed
	end
	if not out then
		return
	end
	model:set(lot.id, { winning = false, rank = 0 })
	released[lot.id] = released[lot.id] or {}
	if released[lot.id][userId] ~= mine.amount then
		released[lot.id][userId] = mine.amount
		task.spawn(PointsService.release, userId, holdIdOf(lot.id))
		-- (bid_outbid is recorded by the outbidding bid's server, in bid.)
	end
end

-- A view read (or just written) here: the ranking, the finish, the face,
-- and every player's standing.
local function apply(lot: Lot, record: any)
	tops[lot.id] = decodeRanks(record.ranks)
	known[lot.id] = {
		seq = tonumber(record.seq) or 0,
		at = tonumber(record.at) or 0,
		bidders = tonumber(record.bidders) or 0,
		recent = if type(record.recent) == "table" then record.recent else {},
	}
	if type(record.finishAt) == "number" then
		finishes[lot.id] = record.finishAt
	end
	showLot(lot)
	for _, player in Players:GetPlayers() do
		standing(player, lot)
	end
end

-- The player's own side of a lot (BidsModel), from what's stored (when
-- they join, and when a lot ends or is cancelled).
local function refreshPlayerBid(player: Player, lot: Lot)
	local model = BidsModel.get(tostring(player.UserId))
	if not model then
		return
	end
	if lot.result then
		local won, amount, rank = false, 0, 0
		for index, winner in lot.result.winners do
			if winner.userId == player.UserId then
				won, amount, rank = true, winner.amount, index
				break
			end
		end
		local claim = if won then AuctionService.claimState(lot.id, player.UserId) else nil
		if not won and not model.bids[lot.id] and os.time() < lot.finishAt + BIDS_KEPT then
			-- Not a winner, and no bid seen on this server (placed on another,
			-- or before they left): their losing bid, if the lot's bids are
			-- still kept (expiryOf), so the result doesn't say they never bid.
			local ok, value = pcall(function()
				return bidsOf(lot.id):GetAsync(tostring(player.UserId))
			end)
			if not ok then
				warn(`[AuctionService] couldn't read {player.Name}'s bid on ended lot {lot.id}: {value}`)
			elseif type(value) == "table" and type(value.amount) == "number" then
				amount = value.amount
			end
		end
		if won or amount > 0 or model.bids[lot.id] then
			model:set(lot.id, {
				amount = if won or amount > 0 then amount else model.bids[lot.id].amount,
				winning = false,
				won = won,
				claimed = claim == "claimed",
				rank = rank,
			})
		end
		return
	end
	if lot.cancelled then
		model:clear(lot.id)
		return
	end
	local ok, value = pcall(function()
		return bidsOf(lot.id):GetAsync(tostring(player.UserId))
	end)
	if not ok then
		warn(`[AuctionService] couldn't read {player.Name}'s bid on {lot.id}: {value}`)
		return
	end
	if type(value) == "table" then
		model:set(lot.id, { amount = value.amount })
		-- Placed elsewhere, when isn't known here: count it as after the
		-- views so far (its hold waits for the next one before release).
		placedSeq[lot.id] = placedSeq[lot.id] or {}
		if not placedSeq[lot.id][player.UserId] then
			placedSeq[lot.id][player.UserId] = (known[lot.id] and known[lot.id].seq or 0) + 1
		end
		standing(player, lot)
	end
end

-- ===== Keeping =====

-- Take (or renew) a lot's keeper lock; true if this server holds it.
local function takeKeep(lot: Lot): boolean
	local ok, holder = pcall(function()
		return live:UpdateAsync("keep_" .. lot.id, function(old: any)
			if old ~= nil and old ~= game.JobId then
				return nil
			end
			return game.JobId
		end, KEEP_LOCK)
	end)
	if not ok then
		warn(`[AuctionService] couldn't take {lot.id}'s keeper lock: {holder}`)
		return false
	end
	return holder == game.JobId
end

-- The keeper's turn: when a bid's been placed or the finish moved (or a
-- BEAT has passed), read the bids and write the view.
local function keep(lot: Lot)
	local state = keeping[lot.id]
	local now = os.clock()
	if now - state.lockAt >= KEEP_RENEW then
		if not takeKeep(lot) then
			keeping[lot.id] = nil
			return
		end
		state.lockAt = now
	end
	local depth = depthOf(lot)
	if now - state.readAt < math.max(AuctionConfig.publishInterval, depth * 60 / KEEP_BUDGET) then
		return
	end
	local stats = readStats(lot.id)
	if not stats then
		return
	end
	local finish = finishOf(lot)
	local changed = state.list == nil or stats.seq ~= state.seq or finish ~= state.finish
	if not changed and now - state.wroteAt < BEAT then
		return
	end
	state.readAt = now
	if changed then
		-- Stats first, then the bids: a bid counted in this seq was written
		-- before this read.
		local at = nowMs()
		local list = topBids(lot.id, depth)
		if not list then
			return
		end
		state.list, state.seq, state.finish, state.at = list, stats.seq, finish, at
	end
	local record = {
		seq = state.seq,
		at = state.at,
		beat = os.time(),
		finishAt = finish,
		bidders = stats.bidders,
		recent = stats.recent,
		ranks = encodeRanks(state.list :: { Bid }),
	}
	local ok, err = pcall(function()
		viewsOf(lot.id):SetAsync("view", record, expiryOf(lot))
	end)
	if not ok then
		warn(`[AuctionService] couldn't write {lot.id}'s view: {err}`)
		return
	end
	state.wroteAt = now
	if changed then
		apply(lot, record)
	end
end

-- Another server keeps it: read its view (and take over if it's stale).
local function poll(lot: Lot)
	local ok, record = pcall(function()
		return viewsOf(lot.id):GetAsync("view")
	end)
	if not ok then
		warn(`[AuctionService] couldn't read {lot.id}'s view: {record}`)
		return
	end
	if type(record) ~= "table" or os.time() - (tonumber(record.beat) or 0) > STALE then
		if takeKeep(lot) then
			keeping[lot.id] = { lockAt = os.clock(), readAt = -math.huge, wroteAt = -math.huge, at = 0 }
			keep(lot)
			return
		end
	end
	if type(record) == "table" then
		local seen = known[lot.id]
		if not seen or seen.at ~= record.at or seen.seq ~= record.seq then
			apply(lot, record)
		elseif type(record.finishAt) == "number" then
			finishes[lot.id] = record.finishAt
		end
	end
end

-- ===== Lots =====

local function readIndex(): { string }
	local ok, raw = retry("read the lot list", function()
		return store:GetAsync("lots")
	end)
	return if ok and type(raw) == "table" then raw else {}
end

local function forget(lotId: string)
	lots[lotId] = nil
	tops[lotId] = nil
	known[lotId] = nil
	keeping[lotId] = nil
	lastPoll[lotId] = nil
	placedSeq[lotId] = nil
	released[lotId] = nil
	local model = AuctionsModel.get()
	if model then
		model:removeLot(lotId)
	end
end

local function loadLot(lotId: string)
	local lot = readLot(lotId)
	if not lot then
		return
	end
	local before = lots[lotId]
	lots[lotId] = lot
	if isLive(lot) then
		lastPoll[lotId] = nil -- read its view on the next tick
	else
		keeping[lotId] = nil
	end
	showLot(lot)
	if not isLive(lot) and (not before or stateOf(before) ~= stateOf(lot)) then
		for _, player in Players:GetPlayers() do
			task.spawn(refreshPlayerBid, player, lot)
		end
	end
end

local cull: (lotIds: { string }) -> ()

-- Re-reads the list, and every live lot on it (an ended or cancelled one
-- doesn't change: read once).
local function reloadAll()
	local ids = readIndex()
	local listed: { [string]: boolean } = {}
	for _, lotId in ids do
		listed[lotId] = true
		local lot = lots[lotId]
		if not lot or isLive(lot) then
			loadLot(lotId)
		end
	end
	for lotId in lots do
		if not listed[lotId] then
			forget(lotId)
		end
	end
	-- Ended lots whose drums have been culled.
	local drummed: { [string]: boolean } = {}
	for _, monolith in CollectionService:GetTagged("Monolith") do
		local lotId = monolith:GetAttribute("LotId")
		if type(lotId) == "string" and monolith:IsDescendantOf(workspace) then
			drummed[lotId] = true
		end
	end
	local now = os.time()
	local stale = {}
	for lotId, lot in lots do
		local endedAt = if lot.result then lot.result.settledAt elseif lot.cancelled then lot.finishAt else nil
		if endedAt and not drummed[lotId] and now - endedAt >= CULL_AFTER then
			table.insert(stale, lotId)
		end
	end
	if #stale > 0 then
		task.spawn(cull, stale)
	end
end

-- "2026-12-05T18:00" UTC; in Studio also "+90m", "+2h", "+3d" from now (for
-- quick tests: on a live server each server would read it from its own
-- start).
local function finishFrom(text: string): number?
	local amount, unit = string.match(text, "^%+(%d+)([mhd])$")
	if amount and STUDIO then
		local seconds = ({ m = 60, h = 3600, d = 86400 })[unit] :: number
		return os.time() + tonumber(amount) :: number * seconds
	end
	local y, mo, d, h, mi = string.match(text, "^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d)$")
	if y then
		local ok, when = pcall(function()
			return DateTime.fromUniversalTime(tonumber(y), tonumber(mo), tonumber(d), tonumber(h), tonumber(mi)).UnixTimestamp
		end)
		return if ok then when else nil
	end
	return nil
end

-- ===== Drums =====

type Definition = { assetId: number, copies: number, finishAt: number, finish: string }

-- 32-bit FNV-1a, as 8 hex digits.
local function hashOf(text: string): string
	local hash = 2166136261
	for index = 1, #text do
		hash = bit32.bxor(hash, string.byte(text, index))
		-- × 16777619 (2^24 + 403), mod 2^32, without losing precision
		hash = (bit32.lshift(hash, 24) + hash * 403) % 2 ^ 32
	end
	return string.format("%08x", hash)
end

-- The Workspace's auction drums.
local function drums(): { Instance }
	local list = {}
	for _, monolith in CollectionService:GetTagged("Monolith") do
		if monolith:GetAttribute("Kind") == "Auction" and monolith:IsDescendantOf(workspace) then
			table.insert(list, monolith)
		end
	end
	return list
end

-- The drum's auction, from its attributes: nil (no AssetId: an empty
-- slot), or nil and what's wrong with them.
local function definitionOf(drum: Instance): (Definition?, string?)
	local assetId, copies, finish = drum:GetAttribute("AssetId"), drum:GetAttribute("Copies"), drum:GetAttribute("Finish")
	if assetId == nil then
		return nil, nil
	end
	if not isWhole(assetId, 1, 2 ^ 53) then
		return nil, "AssetId must be a whole number"
	end
	if not isWhole(copies, 1, AuctionConfig.maxCopies) then
		return nil, `Copies must be a whole number, 1 to {AuctionConfig.maxCopies}`
	end
	local finishAt = if type(finish) == "string" then finishFrom(finish) else nil
	if not finishAt then
		return nil, `Finish must be a UTC time like "2026-12-05T18:00"{if STUDIO then ' (or, in Studio, "+90m", "+2h", "+3d")' else ""}`
	end
	return { assetId = assetId, copies = copies, finishAt = finishAt, finish = finish :: string }, nil
end

-- A drum's lot id: the same drum with the same auction is the same lot on
-- every server; change any of them and it's a new lot.
local function lotIdOf(drum: Instance, definition: Definition): string
	return "d" .. hashOf(`{drum.Name}|{definition.assetId}|{definition.copies}|{definition.finish}`)
end

-- ===== Opening notices (#19) =====

-- When a lot opens, players with points to spend get an "opened"
-- notification (NotificationsService), once per lot: everyone with a
-- points record (PointsService.eachHolder) holding at least
-- ANNOUNCE_MIN_POINTS available, except anyone bidding on another live lot
-- that ends within ANNOUNCE_BUSY_WINDOW (decided 26 Dec 2026: Roblox
-- delivers one notification a day, so theirs stays free for outbid and
-- won). Runs in the background on the one server that made the lot, a
-- read at a time within the DataStore budget, pausing between batches.
local ANNOUNCE_MIN_POINTS = 25
local ANNOUNCE_BUSY_WINDOW = 86400
local ANNOUNCE_BATCH = 5
local ANNOUNCE_PAUSE = 3 -- seconds between batches (about 100 a minute: at 20 every 2 s, Roblox failed 9-35% with HTTP 500, #23)
local ANNOUNCE_MIN_BUDGET = 10 -- GetAsync requests left before waiting

local function busyBidders(exceptLotId: string): { [number]: boolean }
	local busy: { [number]: boolean } = {}
	local now = os.time()
	for id, other in lots do
		if id ~= exceptLotId and isLive(other) and finishOf(other) - now <= ANNOUNCE_BUSY_WINDOW then
			for _, bid in allBids(id) do
				busy[bid.userId] = true
			end
		end
	end
	return busy
end

local function announceOpening(lot: Lot): string
	if not NotificationsService.hasTemplate("opened") then
		local why = `no "opened" notification string for experience {game.GameId}: not announcing`
		warn(`[AuctionService] lot {lot.id}: {why}`)
		return why
	end
	local busy = busyBidders(lot.id)
	local queued, skippedBusy, tooFew = 0, 0, 0
	PointsService.eachHolder(function(userId: number)
		if busy[userId] then
			skippedBusy += 1
			return
		end
		while DataStoreService:GetRequestBudgetForRequestType(Enum.DataStoreRequestType.GetAsync) < ANNOUNCE_MIN_BUDGET do
			task.wait(1)
		end
		local record = PointsService.read(userId)
		local available = if record then PointsService.available(record) else 0
		if available < ANNOUNCE_MIN_POINTS then
			tooFew += 1
			return
		end
		NotificationsService.notify(userId, "opened", lot.id, lot.name, available)
		queued += 1
		if queued % ANNOUNCE_BATCH == 0 then
			task.wait(ANNOUNCE_PAUSE)
		end
	end)
	local summary = `"opened" to {queued} players ({skippedBusy} skipped as busy bidders, {tooFew} with under {ANNOUNCE_MIN_POINTS} points)`
	print(`[AuctionService] lot {lot.id} ({lot.name}): {summary}`)
	return summary
end

-- Drums whose item isn't on sale yet (Waiting), checked again each
-- REFRESH_INTERVAL.
local waiting: { [Instance]: boolean } = {}

-- Whether the item can be bought yet (minted), and Roblox's answer; nil
-- if Roblox couldn't say.
local function onSale(assetId: number): (boolean?, any)
	local ok, info = pcall(function()
		return MarketplaceService:GetProductInfoAsync(assetId, Enum.InfoType.Asset)
	end)
	if not ok or type(info) ~= "table" then
		warn(`[AuctionService] couldn't check whether item {assetId} is on sale: {info}`)
		return nil, nil
	end
	return info.IsForSale == true, info
end

-- Warns (outside Studio and test mode) if the lot's item can't give every
-- winner a copy.
local function checkStock(drum: Instance, definition: Definition, info: any)
	if STUDIO or TestMode.on then
		return
	end
	local limited = info.IsLimited or info.IsLimitedUnique or info.CollectiblesItemDetails ~= nil
	if not limited then
		warn(`[AuctionService] {drum:GetFullName()}: item {definition.assetId} isn't a limited`)
	elseif type(info.Remaining) == "number" and info.Remaining < definition.copies then
		warn(`[AuctionService] {drum:GetFullName()}: item {definition.assetId} has {info.Remaining} copies left, fewer than the lot's {definition.copies}`)
	end
end

local function setWaiting(drum: Instance, on: boolean)
	waiting[drum] = if on then true else nil
	drum:SetAttribute("Waiting", if on then true else nil)
end

-- Makes the drum's lot if there isn't one (once, however many servers
-- start together) and its item is on sale, puts it on the list, and stamps
-- the drum with its id (LotId), which is how the drum, its claims and the
-- clients find it.
local function ensureDrum(drum: Instance, listed: { [string]: boolean })
	local definition, why = definitionOf(drum)
	if not definition then
		drum:SetAttribute("LotId", nil)
		setWaiting(drum, false)
		if why then
			warn(`[AuctionService] {drum:GetFullName()} has no auction: {why}`)
		end
		return
	end
	local lotId = lotIdOf(drum, definition)
	local existing = readLot(lotId)
	-- Test mode doesn't wait for the mint: its claims and purchases are
	-- fake, and its drums usually stand on uploaded items that aren't
	-- minted yet (user, 2026-12-21: so QA and Studio can bid on them).
	if not existing and definition.finishAt > os.time() + 60 and not TestMode.on then
		local sale, info = onSale(definition.assetId)
		if not sale then
			if sale == false and not drum:GetAttribute("Waiting") then
				print(`[AuctionService] {drum.Name}'s auction waits for item {definition.assetId} to go on sale`)
			end
			drum:SetAttribute("LotId", nil)
			setWaiting(drum, true)
			return
		end
		checkStock(drum, definition, info)
	end
	setWaiting(drum, false)
	drum:SetAttribute("LotId", lotId)
	if existing then
		-- Removed by staff: stays off. Otherwise make sure it's listed (a
		-- server that made it may have stopped before listing it).
		if existing.removed or listed[lotId] then
			return
		end
	else
		if definition.finishAt <= os.time() + 60 then
			warn(`[AuctionService] {drum:GetFullName()}: its Finish ({definition.finish}) has passed, so its auction wasn't made`)
			return
		end
		local item = AvatarService.resolve(definition.assetId, "Asset")
		local lot: Lot = {
			id = lotId,
			assetId = definition.assetId,
			name = if item and item.name ~= "" then item.name else `Item {definition.assetId}`,
			copies = definition.copies,
			finishAt = definition.finishAt,
			monolith = drum.Name,
			createdAt = os.time(),
		}
		local made = false
		local ok = retry("create lot", function()
			store:UpdateAsync("lot_" .. lotId, function(old: any)
				if type(old) == "table" then
					return nil -- another server made it first
				end
				made = true
				return lot
			end)
		end)
		if not ok then
			return
		end
		if made then
			pcall(function()
				live:SetAsync(lotId, lot.finishAt, expiryOf(lot))
			end)
			print(`[AuctionService] made {drum.Name}'s auction: lot {lotId}, {lot.name} x{lot.copies}, finishing {os.date("!%Y-%m-%d %H:%M", lot.finishAt)} UTC`)
			task.spawn(announceOpening, lot)
		end
	end
	retry("list lot", function()
		store:UpdateAsync("lots", function(old: any)
			local ids = if type(old) == "table" then old else {}
			if table.find(ids, lotId) then
				return nil
			end
			table.insert(ids, lotId)
			return ids
		end)
	end)
	listed[lotId] = true
	announce(lotId)
end

local function ensureDrums()
	local listed: { [string]: boolean } = {}
	for _, lotId in readIndex() do
		listed[lotId] = true
	end
	for _, drum in drums() do
		ensureDrum(drum, listed)
	end
end

-- Checks the waiting drums again (their items may have been minted).
local function ensureWaiting()
	if next(waiting) == nil then
		return
	end
	local listed: { [string]: boolean } = {}
	for _, lotId in readIndex() do
		listed[lotId] = true
	end
	for drum in waiting do
		if drum:IsDescendantOf(workspace) then
			ensureDrum(drum, listed)
		else
			waiting[drum] = nil
		end
	end
end

-- Releases every bid's hold on a lot (after settling or cancelling); the
-- bids it read.
local function releaseAll(lot: Lot, except: { [number]: boolean }): { Bid }
	local bids = allBids(lot.id)
	for _, bid in bids do
		if not except[bid.userId] then
			PointsService.release(bid.userId, holdIdOf(lot.id))
		end
	end
	return bids
end

function AuctionService.cancel(lotId: string): string?
	local lot = readLot(lotId)
	if not lot then
		return "no such lot"
	end
	if lot.result then
		return "already ended"
	end
	local ok = retry("cancel lot", function()
		store:UpdateAsync("lot_" .. lotId, function(old: any)
			if type(old) ~= "table" or old.result then
				return nil
			end
			old.cancelled = true
			return old
		end)
	end)
	if not ok then
		return "unavailable"
	end
	lot.cancelled = true
	lots[lotId] = lot
	keeping[lotId] = nil
	releaseAll(lot, {})
	showLot(lot)
	announce(lotId)
	for _, player in Players:GetPlayers() do
		task.spawn(refreshPlayerBid, player, lot)
	end
	return nil
end

function AuctionService.remove(lotId: string): string?
	local lot = lots[lotId] or readLot(lotId)
	if lot and isLive(lot) then
		return "still live: cancel it first"
	end
	local ok = retry("remove lot", function()
		store:UpdateAsync("lot_" .. lotId, function(old: any)
			if type(old) ~= "table" or old.removed then
				return nil
			end
			old.removed = true
			return old
		end)
		store:UpdateAsync("lots", function(old: any)
			local ids = if type(old) == "table" then old else {}
			local index = table.find(ids, lotId)
			if not index then
				return nil
			end
			table.remove(ids, index)
			return ids
		end)
	end)
	if not ok then
		return "unavailable"
	end
	forget(lotId)
	announce(lotId, true)
	return nil
end

-- Ended lots whose drums have gone (reloadAll): off the list, in one write
-- to it. Not marked removed: if the drum comes back, so does its lot.
cull = function(lotIds: { string })
	local ok = retry("cull lots", function()
		store:UpdateAsync("lots", function(old: any)
			local ids = if type(old) == "table" then old else {}
			local kept = {}
			for _, id in ids do
				if not table.find(lotIds, id) then
					table.insert(kept, id)
				end
			end
			return if #kept < #ids then kept else nil
		end)
	end)
	if not ok then
		return
	end
	for _, lotId in lotIds do
		forget(lotId)
		announce(lotId, true)
	end
	print(`[AuctionService] off the list, ended over a day ago with their drums gone: {table.concat(lotIds, ", ")}`)
end

-- Whether this item has ever been an auction's lot (see everAuctioned).
function AuctionService.wasAuctioned(assetId: number): boolean
	return everAuctioned[assetId] == true
end

function AuctionService.lot(lotId: string): Lot?
	return lots[lotId]
end

-- A lot's finish as this server last saw it (anti-sniping may have moved it).
function AuctionService.finishOf(lot: Lot): number
	return finishOf(lot)
end

-- ===== Bidding =====

function AuctionService.bid(player: Player, lotId: string, amount: any): (boolean, string?, number?)
	local lot = lots[lotId]
	if not lot or not isLive(lot) then
		return false, "closed", nil
	end
	if not isWhole(amount, 1, AMOUNT_CEILING - 1) then
		return false, "bad amount", nil
	end
	local now = os.time()
	local finishAt = finishOf(lot)
	if now >= finishAt then
		return false, "ended", nil
	end
	local userId = player.UserId
	local key = tostring(userId)
	local map = bidsOf(lotId)
	local okMine, mine = pcall(function()
		return map:GetAsync(key)
	end)
	if not okMine then
		return false, "unavailable", nil
	end
	if type(mine) == "table" and amount <= mine.amount then
		return false, "raise", mine.amount + 1
	end
	-- The minimum from this server's ranking (a few seconds old at most). A
	-- bid that crossed with another for the last place is placed, then
	-- found below the winners by the next view, and its hold released.
	local ranking = tops[lotId] or topBids(lotId, depthOf(lot))
	if not ranking then
		return false, "unavailable", nil
	end
	local top = firstOf(ranking, lot.copies)
	local inTop = false
	for _, bid in top do
		if bid.userId == userId then
			inTop = true
		end
	end
	local minimum = if #top >= lot.copies and not inTop then top[#top].amount + 1 else 1
	if amount < minimum then
		return false, "low", minimum
	end

	-- Hold the points, then place the bid.
	local holdId = holdIdOf(lotId)
	local held, why = PointsService.hold(userId, holdId, amount)
	if not held then
		return false, if why == "not enough" then "points" else "unavailable", nil
	end
	local at = nowMs()
	local placed = false
	local okSet, err = pcall(function()
		map:UpdateAsync(key, function(old: any)
			if type(old) == "table" and old.amount >= amount then
				placed = false
				return nil
			end
			placed = true
			return { amount = amount, at = at }, sortKeyOf(amount, at)
		end, expiryOf(lot))
	end)
	if not okSet or not placed then
		-- Not placed: put the hold back as it was.
		if type(mine) == "table" and inTop then
			PointsService.hold(userId, holdId, mine.amount)
		else
			PointsService.release(userId, holdId)
		end
		if not okSet then
			warn(`[AuctionService] bid on {lotId} by {player.Name} failed: {err}`)
		end
		return false, if okSet then "raise" else "unavailable", nil
	end

	-- Anti-sniping.
	if finishAt - now <= AuctionConfig.snipeWindow then
		pcall(function()
			local before = nil
			local newFinish = live:UpdateAsync(lotId, function(old: any)
				local current = if type(old) == "number" then old else lot.finishAt
				before = current
				return math.max(current, now + AuctionConfig.snipeExtend)
			end, expiryOf(lot))
			finishes[lotId] = newFinish
			if before and newFinish > before then
				track(userId, "auction_extended", { lot_id = lotId, amount = amount, seconds_left = before - now, added = newFinish - before })
			end
		end)
	end

	-- The seq that tells the keeper to re-read; a view of it or later has
	-- this bid. Not counted (stats unavailable): the hold isn't released
	-- here (settling releases it if it lost).
	local stats = addToStats(lot, userId, amount, type(mine) ~= "table")
	placedSeq[lotId] = placedSeq[lotId] or {}
	placedSeq[lotId][userId] = if stats then stats.seq else math.huge
	if released[lotId] then
		released[lotId][userId] = nil
	end

	-- This server's ranking at once (the keeper's view follows): the bid
	-- goes below any equal one (they were earlier).
	local wasTop = firstOf(tops[lotId] or ranking, lot.copies)
	local list = table.clone(tops[lotId] or ranking)
	for index, bid in list do
		if bid.userId == userId then
			table.remove(list, index)
			break
		end
	end
	local place = #list + 1
	for index, bid in list do
		if bid.amount < amount then
			place = index
			break
		end
	end
	table.insert(list, place, { userId = userId, amount = amount, at = at })
	tops[lotId] = list
	-- Analytics: whoever this bid pushed out of the winners, recorded here
	-- once, wherever they are (offline = not on this server; QA, Mon 14
	-- Dec: an away bidder's being outbid only showed as auction_lost at
	-- the end). Their hold is still released by their standing (or on
	-- their return, or at settling), not here. A bid that crossed another
	-- for the last place and loses it to the keeper's view isn't recorded.
	local nowTop: { [number]: boolean } = {}
	for _, bid in firstOf(list, lot.copies) do
		nowTop[bid.userId] = true
	end
	for _, bid in wasTop do
		if bid.userId ~= userId and not nowTop[bid.userId] then
			track(bid.userId, "bid_outbid", { lot_id = lotId, amount = bid.amount, copies = lot.copies })
			NotificationsService.notify(bid.userId, "outbid", lotId, lot.name)
		end
	end
	if stats then
		local seen = known[lotId]
		known[lotId] = {
			seq = if seen then seen.seq else 0,
			at = if seen then seen.at else 0,
			bidders = stats.bidders,
			recent = stats.recent,
		}
	end
	local bids = BidsModel.get(key)
	if bids then
		bids:set(lotId, { amount = amount })
	end
	showLot(lot)
	for _, other in Players:GetPlayers() do
		standing(other, lot)
	end
	return true, nil, nil
end

-- ===== Settling =====

local function settle(lot: Lot)
	if settling[lot.id] then
		return
	end
	settling[lot.id] = true
	local ok, taken = pcall(function()
		return live:UpdateAsync("settle_" .. lot.id, function(old: any)
			if old ~= nil and old ~= game.JobId then
				return nil
			end
			return game.JobId
		end, SETTLE_LOCK)
	end)
	if not ok or taken ~= game.JobId then
		settling[lot.id] = nil
		return
	end
	local fresh = readLot(lot.id)
	if not fresh or not isLive(fresh) then
		settling[lot.id] = nil
		if fresh then
			lots[lot.id] = fresh
			showLot(fresh)
		end
		return
	end
	local top = topBids(lot.id, lot.copies)
	if not top then
		settling[lot.id] = nil
		return
	end
	-- Winners pay their own bid: the hold is spent (or, if it was lost,
	-- the amount is taken from what's available). Same entry id either way,
	-- so a second settling server can't charge twice.
	local winners: { Winner } = {}
	local paid: { [number]: boolean } = {}
	for _, bid in top do
		local entryId = "auction:" .. lot.id
		local spent, why = PointsService.spendHold(bid.userId, holdIdOf(lot.id), entryId, "auction", lot.name)
		if not spent and why == "no hold" then
			spent, why = PointsService.debit(bid.userId, "auction", bid.amount, entryId, lot.name)
		end
		if spent then
			table.insert(winners, { userId = bid.userId, amount = bid.amount, at = bid.at })
			paid[bid.userId] = true
		else
			warn(`[AuctionService] lot {lot.id}: {bid.userId} couldn't pay {bid.amount} ({why}); not a winner`)
		end
	end
	local stats = readStats(lot.id)
	local result = { winners = winners, settledAt = os.time(), bidders = if stats then stats.bidders else nil }
	local saved = retry("save result " .. lot.id, function()
		store:UpdateAsync("lot_" .. lot.id, function(old: any)
			if type(old) ~= "table" then
				return nil
			end
			old.result = old.result or result
			result = old.result
			return old
		end)
	end)
	if not saved then
		settling[lot.id] = nil
		return -- the lock expires; the next try finds the same winners already paid
	end
	local everyone = releaseAll(lot, paid)
	task.delay(SWEEP_AFTER, releaseAll, lot, paid)
	-- Outcomes, here only (this server holds the settle lock), for everyone
	-- who bid, here or not.
	local bidders = (result :: any).bidders or #everyone
	for rank, winner in result.winners do
		track(winner.userId, "auction_won", { lot_id = lot.id, asset_id = lot.assetId, amount = winner.amount, rank = rank, copies = lot.copies, bidders = bidders })
		NotificationsService.notify(winner.userId, "won", lot.id, lot.name)
	end
	for _, bid in everyone do
		if not paid[bid.userId] then
			track(bid.userId, "auction_lost", { lot_id = lot.id, asset_id = lot.assetId, amount = bid.amount, copies = lot.copies, bidders = bidders })
		end
	end
	fresh.result = result
	lots[lot.id] = fresh
	keeping[lot.id] = nil
	showLot(fresh)
	announce(lot.id)
	for _, player in Players:GetPlayers() do
		task.spawn(refreshPlayerBid, player, fresh)
	end
	print(`[AuctionService] lot {lot.id} ({lot.name}) settled: {#winners} winners`)
	settling[lot.id] = nil
end

local function checkFinished()
	local now = os.time()
	for _, lot in lots do
		if not isLive(lot) then
			continue
		end
		local finish = finishes[lot.id] or lot.finishAt
		if now >= finish + SETTLE_GRACE then
			-- Re-read the live finish (another server may have moved it).
			if now >= finishOf(lot) + SETTLE_GRACE then
				task.spawn(settle, lot)
			end
		end
	end
end

-- Each live lot: kept here, or its view read every POLL_INTERVAL (one at
-- a time per lot).
local function tick()
	for lotId, lot in lots do
		if not isLive(lot) then
			keeping[lotId] = nil
			continue
		end
		if busy[lotId] then
			continue
		end
		local work: ((Lot) -> ())? = nil
		if keeping[lotId] then
			work = keep
		elseif os.clock() - (lastPoll[lotId] or -math.huge) >= POLL_INTERVAL then
			lastPoll[lotId] = os.clock()
			work = poll
		end
		if work then
			busy[lotId] = true
			task.spawn(function()
				local ok, err = pcall(work, lot)
				if not ok then
					warn(`[AuctionService] {lotId}: {err}`)
				end
				busy[lotId] = nil
			end)
		end
	end
end

-- ===== Rankings =====

-- Where a live bid stands (1 = top), if it's in the top `copies`; else 0.
function AuctionService.rankOf(lot: Lot, userId: number): number
	local list = tops[lot.id] or {}
	for index = 1, math.min(lot.copies, #list) do
		if list[index].userId == userId then
			return index
		end
	end
	return 0
end

function AuctionService.ranking(lotId: string, page: number, userId: number): Ranking?
	local lot = lots[lotId]
	if not lot or lot.cancelled then
		return nil
	end
	-- An ended lot ranks its winners (the other bids aren't kept); a live
	-- one, its view's ranking (the winners and RANK_EXTRA more).
	local list: { any }? = if lot.result then lot.result.winners else tops[lotId]
	if not list then
		return nil
	end
	local total = #list
	local pages = math.max(1, math.ceil(total / PAGE_SIZE))
	page = math.clamp(page, 1, pages)
	local entries = {}
	local ids = {}
	for rank = (page - 1) * PAGE_SIZE + 1, math.min(page * PAGE_SIZE, total) do
		local entry = list[rank]
		table.insert(entries, { rank = rank, userId = entry.userId, amount = entry.amount, at = entry.at })
		table.insert(ids, entry.userId)
	end
	nameAll(ids)
	for _, entry in entries do
		entry.name = nameOf(entry.userId)
	end
	local mine = nil
	for rank, entry in list do
		if entry.userId == userId then
			mine = { rank = rank, amount = entry.amount }
			break
		end
	end
	if not mine and not lot.result then
		local model = BidsModel.get(tostring(userId))
		local bid = model and model.bids[lotId]
		if bid and bid.amount > 0 then
			mine = { rank = 0, amount = bid.amount, beyond = total }
		end
	end
	return { entries = entries, page = page, pages = pages, total = total, mine = mine }
end

-- ===== Claims =====

-- Staff (#17): notifications for a lot's players now, as they'd have had
-- them: an ended lot's winners who haven't claimed ("won"); a live lot's
-- bidders outside the winners ("outbid"). Each still once per lot
-- (NotificationsService). Returns what it did, for the log.
function AuctionService.notifyLot(lotId: string): string
	local lot = readLot(lotId)
	if not lot then
		return "no such lot"
	end
	if lot.cancelled then
		return "cancelled: nothing to send"
	end
	local count = 0
	if lot.result then
		for _, winner in lot.result.winners do
			if AuctionService.claimState(lotId, winner.userId) ~= "claimed" then
				NotificationsService.notify(winner.userId, "won", lot.id, lot.name)
				count += 1
			end
		end
		return `"won" to {count} unclaimed winners of {#lot.result.winners}`
	end
	local list = allBids(lotId)
	for index = lot.copies + 1, #list do
		NotificationsService.notify(list[index].userId, "outbid", lot.id, lot.name)
		count += 1
	end
	return `"outbid" to {count} bidders outside the {lot.copies} winners`
end

-- Staff (#19): the opening notices for a live lot, again (each player
-- still once per lot), e.g. if the automatic run failed. Returns what it
-- did, for the log.
function AuctionService.announceLot(lotId: string): string
	local lot = lots[lotId] or readLot(lotId)
	if not lot then
		return "no such lot"
	end
	if not isLive(lot) then
		return "not live: nothing to announce"
	end
	return announceOpening(lot)
end

function AuctionService.claimState(lotId: string, userId: number): string?
	local ok, raw = pcall(function()
		return store:GetAsync(`claim_{lotId}_{userId}`)
	end)
	return if ok and type(raw) == "table" then raw.state else nil
end

function AuctionService.setClaim(lotId: string, userId: number, state: "prompted" | "claimed"): boolean
	local ok = retry("save claim", function()
		store:UpdateAsync(`claim_{lotId}_{userId}`, function(old: any)
			if type(old) == "table" and old.state == "claimed" then
				return nil
			end
			return { state = state, at = os.time() }
		end)
	end)
	return ok
end

-- Re-read the lot list and every lot (also every REFRESH_INTERVAL).
function AuctionService.reload()
	reloadAll()
end

function AuctionService.refreshPlayer(player: Player)
	for _, lot in lots do
		refreshPlayerBid(player, lot)
	end
end

-- ===== Start =====

function AuctionService.init()
	task.spawn(function()
		local ok, err = pcall(function()
			MessagingService:SubscribeAsync(TOPIC, function(message)
				local decoded, data = pcall(function()
					return HttpService:JSONDecode(message.Data)
				end)
				if not decoded or type(data) ~= "table" or type(data.id) ~= "string" then
					return
				end
				if data.removed then
					forget(data.id)
				else
					task.spawn(loadLot, data.id)
				end
			end)
		end)
		if not ok then
			warn(`[AuctionService] couldn't subscribe to {TOPIC}: {err}`)
		end
	end)
	task.spawn(scanPastLots)
	task.spawn(function()
		ensureDrums()
		reloadAll()
		local sinceRefresh = 0
		while true do
			task.wait(AuctionConfig.publishInterval)
			tick()
			sinceRefresh += AuctionConfig.publishInterval
			if sinceRefresh % AuctionConfig.settleInterval < AuctionConfig.publishInterval then
				checkFinished()
			end
			if sinceRefresh >= REFRESH_INTERVAL then
				sinceRefresh = 0
				task.spawn(function()
					ensureWaiting()
					reloadAll()
				end)
			end
		end
	end)
	Players.PlayerAdded:Connect(AuctionService.refreshPlayer)
end

-- Exposed for testing from a Server execute_luau.
AuctionService._scanPastLots = scanPastLots

return AuctionService
