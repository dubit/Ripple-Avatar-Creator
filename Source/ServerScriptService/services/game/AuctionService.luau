--!strict

--[[
	AuctionService

	Auctions of minted UGC for RAW Points (features/points-auctions).

	A lot is N copies of one item (a limited redeemable only in this
	experience), a finishing time, and the monolith it stands on. Staff
	create, cancel and remove lots (AuctionsModel's slash commands).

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
	  · DataStore "Auctions" ("Auctions_Studio" in Studio):
	      "lot_<id>"   { id, assetId, name, copies, finishAt, monolith,
	                   createdBy, createdAt, cancelled?, result? = {
	                   winners = { { userId, amount, at } }, settledAt } }
	      "lots"       the ids of the lots on the list (live, ended or
	                   cancelled, until staff remove them)
	      "claim_<id>_<userId>"   { state = "prompted" | "claimed", at }
	  · MemoryStore (prefixed "Studio_" in Studio):
	      sorted map "Bids_<id>"   key userId, value { amount, at (ms) },
	                   sorted highest amount first, then earliest
	      hash map "AuctionLive"   "<id>" -> the finish (anti-sniping moves
	                   it atomically across servers); "stats_<id>" ->
	                   { bidders, recent = { { userId, amount, at } } }
	                   (how many have bid, and the latest RECENT bids, for
	                   the face's crowd and feed); "settle_<id>" -> the
	                   server settling it (expires, so a server that dies
	                   mid-way is replaced; every settling step is
	                   idempotent)
	  · MessagingService "Auctions": a lot's summary after a change (at most
	    once per publishInterval per lot), or a reload after staff changes;
	    every server's AuctionsModel follows it.

	API (yield):
		create(assetId, copies, finish, monolith, staffId?) -> (lotId?, why?)
		cancel(lotId) -> why?        remove(lotId) -> why?
		bid(player, lotId, amount) -> (ok, why?, minimum?)
		    why: "closed" | "ended" | "bad amount" | "raise" (must beat your
		    own bid) | "low" (minimum given) | "points" (not enough
		    available) | "outbid" (someone got there first) | "unavailable"
		lot(lotId) -> Lot?           a known lot (settled ones carry result)
		claimState(lotId, userId) -> ("prompted" | "claimed")?
		setClaim(lotId, userId, state)
		ranking(lotId, page, userId) -> Ranking?   one page (PAGE_SIZE) of
		    the bids, best first (an ended lot: its winners), with names,
		    and where `userId` stands

	The lot's view (AuctionsModel) carries the top LEADERS bids and the
	latest RECENT, each with the bidder's display name (looked up here and
	cached; cross-server messages carry ids only, each server adds names).
]]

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

local AuctionConfig = require(ReplicatedStorage:WaitForChild("Config"):WaitForChild("AuctionConfig"))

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
	result: { winners: { Winner }, settledAt: number }?,
}

type Bid = { userId: number, amount: number, at: number }

export type Entry = { userId: number, amount: number, at: number?, name: string? }
type Stats = { bidders: number, recent: { Entry } }
export type Ranking = {
	entries: { Entry & { rank: number } },
	page: number,
	pages: number,
	total: number,
	mine: { rank: number, amount: number }?,
}

local STUDIO = RunService:IsStudio()
local MEMORY_PREFIX = if STUDIO then "Studio_" else ""
local TOPIC = "Auctions"
local MAX_EXPIRY = 3888000 -- MemoryStore's longest (45 days)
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
local RETRIES = 3
local LEADERS = 8 -- top bids on the view (the face shows some of them)
local RECENT = 4 -- latest bids on the view (the face's feed)
local PAGE_SIZE = 20 -- a page of the window's ranking
local RANKING_TTL = 3 -- seconds a server reuses a lot's ranking it has read
local RANKING_MAX = 5000 -- the most of a lot's ranking a page can reach

local store = DataStoreService:GetDataStore(if STUDIO then "Auctions_Studio" else "Auctions")
local live = MemoryStoreService:GetHashMap(MEMORY_PREFIX .. "AuctionLive")

local lots: { [string]: Lot } = {}
local finishes: { [string]: number } = {} -- live finish, as last seen
local settling: { [string]: boolean } = {}
local toPublish: { [string]: boolean } = {}

local function holdIdOf(lotId: string): string
	return "lot:" .. lotId
end

local function bidsOf(lotId: string): MemoryStoreSortedMap
	return MemoryStoreService:GetSortedMap(MEMORY_PREFIX .. "Bids_" .. lotId)
end

local function expiryOf(lot: Lot): number
	return math.clamp(lot.finishAt - os.time() + 7 * 86400, 600, MAX_EXPIRY)
end

-- Highest amount first, then earliest: a string, so neither part loses
-- precision.
local function sortKeyOf(amount: number, at: number): string
	return string.format("%013d%016d", AMOUNT_CEILING - amount, at)
end

local function nowMs(): number
	return DateTime.now().UnixTimestampMillis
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

local function readLot(lotId: string): Lot?
	local ok, raw = retry("read lot " .. lotId, function()
		return store:GetAsync("lot_" .. lotId)
	end)
	return if ok and type(raw) == "table" then raw else nil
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

-- ===== Stats and rankings =====

local function readStats(lotId: string): Stats
	local ok, raw = pcall(function()
		return live:GetAsync("stats_" .. lotId)
	end)
	return if ok and type(raw) == "table" then raw else { bidders = 0, recent = {} }
end

-- After a placed bid: one more bidder if it's their first, and the feed.
local function addToStats(lot: Lot, userId: number, amount: number, first: boolean): Stats?
	local ok, stats = pcall(function()
		return live:UpdateAsync("stats_" .. lot.id, function(old: any)
			local stats = if type(old) == "table" then old else { bidders = 0, recent = {} }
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
	if not ok then
		warn(`[AuctionService] couldn't update {lot.id}'s stats: {stats}`)
		return nil
	end
	return stats
end

-- A lot's bids, best first, read at most every RANKING_TTL seconds here.
-- `count`: how many are wanted (the list may be shorter: that's all).
local rankings: { [string]: { at: number, list: { Bid }, complete: boolean } } = {}
local function rankingOf(lotId: string, count: number): { Bid }?
	local cached = rankings[lotId]
	if cached and os.clock() - cached.at < RANKING_TTL and (cached.complete or #cached.list >= count) then
		return cached.list
	end
	local list = topBids(lotId, count)
	if not list then
		return nil
	end
	rankings[lotId] = { at = os.clock(), list = list, complete = #list < count }
	return list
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

local function viewOf(lot: Lot, top: { Bid }?, stats: Stats?): AuctionsModel.LotView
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

-- A view for a message: no names (each server adds its own), so it stays
-- well inside MessagingService's 1 kB.
local function compact(view: AuctionsModel.LotView): any
	local copy = table.clone(view) :: any
	local function strip(list: { any }): { any }
		local out = {}
		for _, entry in list do
			table.insert(out, { userId = entry.userId, amount = entry.amount, at = entry.at })
		end
		return out
	end
	copy.leaders = strip(view.leaders)
	copy.recent = strip(view.recent)
	copy.typeName = nil
	return copy
end

local function show(view: AuctionsModel.LotView)
	named(view)
	local model = AuctionsModel.get()
	if model then
		model:setLot(view)
	end
end

-- Recompute a lot's view here and tell the other servers (batched).
-- `stats`: already known (a bid just updated them), else read.
local function refreshLot(lot: Lot, stats: Stats?)
	local open = not lot.result and not lot.cancelled
	local top = if open then topBids(lot.id, lot.copies) else nil
	if top then
		-- Just read: ranks within the top come from this, not another read.
		rankings[lot.id] = { at = os.clock(), list = top, complete = #top < lot.copies }
	end
	show(viewOf(lot, top, if open then stats or readStats(lot.id) else nil))
	toPublish[lot.id] = true
end

local function flushPublishes()
	for lotId in toPublish do
		toPublish[lotId] = nil
		local model = AuctionsModel.get()
		local view = model and model.lots[lotId]
		local message = if view
			then HttpService:JSONEncode({ id = lotId, view = compact(view) })
			else HttpService:JSONEncode({ id = lotId, removed = true })
		pcall(function()
			MessagingService:PublishAsync(TOPIC, message)
		end)
	end
end

-- The player's own side of a lot (BidsModel), from what's stored.
local function refreshPlayerBid(player: Player, lot: Lot)
	local model = BidsModel.get(tostring(player.UserId))
	if not model then
		return
	end
	if lot.result then
		local won, amount = false, 0
		for _, winner in lot.result.winners do
			if winner.userId == player.UserId then
				won, amount = true, winner.amount
				break
			end
		end
		local rank = nil
		for index, winner in lot.result.winners do
			if winner.userId == player.UserId then
				rank = index
				break
			end
		end
		local claim = if won then AuctionService.claimState(lot.id, player.UserId) else nil
		if won or model.bids[lot.id] then
			model:set(lot.id, { amount = if won then amount else (model.bids[lot.id] and model.bids[lot.id].amount or 0), winning = false, won = won, claimed = claim == "claimed", rank = rank or 0 })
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
	if ok and type(value) == "table" then
		local record = PointsService.read(player.UserId)
		local winning = record ~= nil and record.holds[holdIdOf(lot.id)] ~= nil
		model:set(lot.id, { amount = value.amount, winning = winning, rank = if winning then AuctionService.rankOf(lot, player.UserId) else 0 })
	end
end

-- ===== Lots =====

local function readIndex(): { string }
	local ok, raw = retry("read the lot list", function()
		return store:GetAsync("lots")
	end)
	return if ok and type(raw) == "table" then raw else {}
end

local function loadLot(lotId: string)
	local lot = readLot(lotId)
	if not lot then
		return
	end
	lots[lotId] = lot
	if not lot.result and not lot.cancelled then
		finishOf(lot)
	end
	local open = not lot.result and not lot.cancelled
	local top = if open then topBids(lot.id, lot.copies) else nil
	show(viewOf(lot, top, if open then readStats(lot.id) else nil))
	for _, player in Players:GetPlayers() do
		task.spawn(refreshPlayerBid, player, lot)
	end
end

local function reloadAll()
	local ids = readIndex()
	local listed: { [string]: boolean } = {}
	for _, lotId in ids do
		listed[lotId] = true
		loadLot(lotId)
	end
	for lotId in lots do
		if not listed[lotId] then
			lots[lotId] = nil
			local model = AuctionsModel.get()
			if model then
				model:removeLot(lotId)
			end
		end
	end
end

-- "+90m", "+2h", "+3d" from now, or "2026-12-05T18:00" UTC.
local function finishFrom(text: string): number?
	local amount, unit = string.match(text, "^%+(%d+)([mhd])$")
	if amount then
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

function AuctionService.create(assetId: any, copies: any, finish: any, monolith: any, staffId: number?): (string?, string?)
	if not isWhole(assetId, 1, 2 ^ 53) then
		return nil, "assetId must be a number"
	end
	if not isWhole(copies, 1, AuctionConfig.maxCopies) then
		return nil, `copies must be 1..{AuctionConfig.maxCopies}`
	end
	local finishAt = finishFrom(tostring(finish))
	if not finishAt or finishAt <= os.time() + 60 then
		return nil, "finish must be +90m / +2h / +3d or a UTC time like 2026-12-05T18:00, at least a minute away"
	end
	if type(monolith) ~= "string" or monolith == "" then
		return nil, "monolith must be the Name of a Workspace monolith"
	end
	local item = AvatarService.resolve(assetId, "Asset")
	local lotId = string.lower(string.sub(HttpService:GenerateGUID(false), 1, 8))
	local lot: Lot = {
		id = lotId,
		assetId = assetId,
		name = if item and item.name ~= "" then item.name else `Item {assetId}`,
		copies = copies,
		finishAt = finishAt,
		monolith = monolith,
		createdBy = staffId,
		createdAt = os.time(),
	}
	local ok = retry("create lot", function()
		store:SetAsync("lot_" .. lotId, lot)
		store:UpdateAsync("lots", function(old: any)
			local ids = if type(old) == "table" then old else {}
			table.insert(ids, lotId)
			return ids
		end)
	end)
	if not ok then
		return nil, "unavailable"
	end
	pcall(function()
		live:SetAsync(lotId, finishAt, expiryOf(lot))
	end)
	lots[lotId] = lot
	finishes[lotId] = finishAt
	refreshLot(lot)
	return lotId, nil
end

-- Releases every bid's hold on a lot (after settling or cancelling).
local function releaseAll(lot: Lot, except: { [number]: boolean })
	for _, bid in allBids(lot.id) do
		if not except[bid.userId] then
			PointsService.release(bid.userId, holdIdOf(lot.id))
		end
	end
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
	releaseAll(lot, {})
	refreshLot(lot)
	for _, player in Players:GetPlayers() do
		task.spawn(refreshPlayerBid, player, lot)
	end
	return nil
end

function AuctionService.remove(lotId: string): string?
	local lot = lots[lotId] or readLot(lotId)
	if lot and not lot.result and not lot.cancelled then
		return "still live: cancel it first"
	end
	local ok = retry("remove lot", function()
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
	lots[lotId] = nil
	local model = AuctionsModel.get()
	if model then
		model:removeLot(lotId)
	end
	toPublish[lotId] = true
	return nil
end

function AuctionService.lot(lotId: string): Lot?
	return lots[lotId]
end

-- ===== Bidding =====

function AuctionService.bid(player: Player, lotId: string, amount: any): (boolean, string?, number?)
	local lot = lots[lotId]
	if not lot or lot.cancelled or lot.result then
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
	local top = topBids(lotId, lot.copies)
	if not top then
		return false, "unavailable", nil
	end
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
			local newFinish = live:UpdateAsync(lotId, function(old: any)
				local current = if type(old) == "number" then old else lot.finishAt
				return math.max(current, now + AuctionConfig.snipeExtend)
			end, expiryOf(lot))
			finishes[lotId] = newFinish
		end)
	end

	-- Whoever is now beyond the top N loses their hold (usually one bid;
	-- a few if bids crossed).
	local ranked = topBids(lotId, lot.copies + 5) or {}
	local outbidMe = false
	for index = lot.copies + 1, #ranked do
		local loser = ranked[index]
		PointsService.release(loser.userId, holdId)
		if loser.userId == userId then
			outbidMe = true
		end
		local loserPlayer = Players:GetPlayerByUserId(loser.userId)
		if loserPlayer then
			local bids = BidsModel.get(tostring(loser.userId))
			if bids then
				bids:set(lotId, { winning = false })
			end
		end
	end
	local stats = addToStats(lot, userId, amount, type(mine) ~= "table")
	refreshLot(lot, stats)
	local bids = BidsModel.get(key)
	if bids then
		bids:set(lotId, { amount = amount, winning = not outbidMe, rank = if outbidMe then 0 else AuctionService.rankOf(lot, userId) })
	end
	if outbidMe then
		local view = AuctionsModel.get() and (AuctionsModel.get() :: any).lots[lotId]
		return false, "outbid", view and view.minimum or nil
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
	if not fresh or fresh.result or fresh.cancelled then
		settling[lot.id] = nil
		if fresh then
			lots[lot.id] = fresh
			refreshLot(fresh)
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
	local result = { winners = winners, settledAt = os.time(), bidders = readStats(lot.id).bidders }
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
	releaseAll(lot, paid)
	task.delay(SWEEP_AFTER, releaseAll, lot, paid)
	fresh.result = result
	lots[lot.id] = fresh
	refreshLot(fresh)
	for _, player in Players:GetPlayers() do
		task.spawn(refreshPlayerBid, player, fresh)
	end
	print(`[AuctionService] lot {lot.id} ({lot.name}) settled: {#winners} winners`)
	settling[lot.id] = nil
end

local function checkFinished()
	local now = os.time()
	for _, lot in lots do
		if lot.result or lot.cancelled then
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

-- ===== Rankings =====

-- Where a live bid stands (1 = top), if it's in the top `copies`; else 0.
function AuctionService.rankOf(lot: Lot, userId: number): number
	local list = rankingOf(lot.id, lot.copies) or {}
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
	-- An ended lot ranks its winners (the other bids aren't kept).
	local list: { any }? = if lot.result then lot.result.winners else rankingOf(lotId, RANKING_MAX)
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
	return { entries = entries, page = page, pages = pages, total = total, mine = mine }
end

-- ===== Claims =====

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
					lots[data.id] = nil
					local model = AuctionsModel.get()
					if model then
						model:removeLot(data.id)
					end
				elseif not lots[data.id] or (type(data.view) == "table" and data.view.state ~= stateOf(lots[data.id])) then
					task.spawn(loadLot, data.id) -- new, or ended/cancelled elsewhere
				elseif type(data.view) == "table" then
					finishes[data.id] = data.view.finishAt
					show(data.view)
					for _, player in Players:GetPlayers() do
						task.spawn(refreshPlayerBid, player, lots[data.id])
					end
				end
			end)
		end)
		if not ok then
			warn(`[AuctionService] couldn't subscribe to {TOPIC}: {err}`)
		end
	end)
	task.spawn(function()
		reloadAll()
		local sinceRefresh = 0
		while true do
			task.wait(AuctionConfig.publishInterval)
			flushPublishes()
			sinceRefresh += AuctionConfig.publishInterval
			if sinceRefresh % AuctionConfig.settleInterval < AuctionConfig.publishInterval then
				checkFinished()
			end
			if sinceRefresh >= REFRESH_INTERVAL then
				sinceRefresh = 0
				task.spawn(reloadAll)
			end
		end
	end)
	Players.PlayerAdded:Connect(AuctionService.refreshPlayer)
end

return AuctionService
