--!strict

--[[
	PointsService

	RAW Points: every player's balance and ledger
	(features/points-auctions). They live in their own DataStore, one key per
	player, written only with UpdateAsync, so any server can change anyone's
	points, whether they're here, on another server or offline (a referrer, an
	outbid bidder). Not through PersistenceService, which saves whole models
	with SetAsync and no session lock: right for outfits, wrong for a
	currency. Studio uses a separate store, so testing never touches real
	points.

	A player's record ("user_<userId>"):
	  balance   points owned, held ones included
	  holds     { [holdId] = points } held by live bids; available =
	            balance - their sum
	  totals    { [source] = net points } per PointsConfig source
	  counts    { [source] = how many credits } (e.g. players referred)
	  recent    the newest ledger entries, newest first (at most
	            PointsConfig.recentEntries; older ones move to pages)
	  pages     how many pages of older entries ("user_<userId>_<n>", n = 1
	            the oldest, each newest first)
	  applied   { [entryId] = true }: every entry ever applied, so the same
	            entry twice (a retry, a second server) changes nothing

	An entry: { id, at (os.time), source, amount (+/-), balance (after),
	ref? (what it was for: an item, a referred user, a lot) }. Holds aren't
	entries: a hold that's spent becomes one.

	API (all yield; none throw; ok false comes with a reason):
		credit(userId, source, amount, entryId, ref?) -> (ok, why?)
		debit(userId, source, amount, entryId, ref?) -> (ok, why?)
		                                    at most what's available
		hold(userId, holdId, amount) -> (ok, why?)
		                                    sets or replaces that hold
		release(userId, holdId) -> ok
		spendHold(userId, holdId, entryId, source, ref?) -> (ok, why?)
		read(userId) -> Record?
		history(userId, page?) -> ({ Entry }?, pages)
		                                    no page: the newest; 1..pages older
		hasApplied(userId, entryId) -> boolean?   (nil: couldn't read)
		available(record) -> number         balance less its holds
		eachHolder(fn(userId))              every player with a record
		                                    (ListKeysAsync over "user_"),
		                                    a page at a time; for rare
		                                    sweeps (auction-open notices)
		refresh(player)                     reload their PointsModel

	`why` is one of "already" (with ok true: the entry was applied before),
	"not enough", "no hold", "bad amount", "unavailable" (the DataStore
	failed after retries). After a change the player's PointsModel is
	refreshed here, or the server they're on is nudged (MessagingService
	"Points").

	Analytics (for the player, whether they're here or not):
	  points_earned    { source, amount, balance, ref }   a credit
	  points_spent     { source, amount, balance, ref }   a debit, or a hold spent
	  points_released  { hold_id, amount }                a hold let go (a bid
	                                                      outbid, lost or cancelled)
]]

local DataStoreService = game:GetService("DataStoreService")
local MessagingService = game:GetService("MessagingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local PointsModel = require(ServerScriptService.models.userSession.PointsModel)
local PointsConfig = require(ReplicatedStorage:WaitForChild("Config"):WaitForChild("PointsConfig"))
local TestMode = require(game:GetService("ServerScriptService").services.framework.TestMode)

local PointsService = {}

export type Entry = PointsModel.Entry

export type Record = {
	balance: number,
	holds: { [string]: number },
	totals: { [string]: number },
	counts: { [string]: number },
	recent: { Entry },
	pages: number,
	applied: { [string]: boolean },
}

local STORE = TestMode.storeName("Points") -- "Points_Studio" in Studio, "Points_Test" in test mode
local TOPIC = "Points"
local RETRIES = 3

local store: DataStore? = nil
local function points(): DataStore
	if not store then
		store = DataStoreService:GetDataStore(STORE)
	end
	return store :: DataStore
end

local function keyOf(userId: number): string
	return `user_{userId}`
end

local function pageKeyOf(userId: number, page: number): string
	return `user_{userId}_{page}`
end

-- A stored record, or a new one, with every field present.
local function recordOf(raw: any): Record
	local record = if type(raw) == "table" then raw else {}
	record.balance = if type(record.balance) == "number" then record.balance else 0
	record.holds = if type(record.holds) == "table" then record.holds else {}
	record.totals = if type(record.totals) == "table" then record.totals else {}
	record.counts = if type(record.counts) == "table" then record.counts else {}
	record.recent = if type(record.recent) == "table" then record.recent else {}
	record.pages = if type(record.pages) == "number" then record.pages else 0
	record.applied = if type(record.applied) == "table" then record.applied else {}
	return record :: Record
end

local function heldOf(record: Record): number
	local held = 0
	for _, amount in record.holds do
		held += amount
	end
	return held
end

local function isAmount(amount: any): boolean
	return type(amount) == "number" and amount > 0 and amount % 1 == 0 and amount < 2 ^ 40
end

local function addEntry(record: Record, entryId: string, source: string, amount: number, ref: string?)
	record.balance += amount
	record.totals[source] = (record.totals[source] or 0) + amount
	if amount > 0 then
		record.counts[source] = (record.counts[source] or 0) + 1
	end
	record.applied[entryId] = true
	table.insert(record.recent, 1, {
		id = entryId,
		at = os.time(),
		source = source,
		amount = amount,
		balance = record.balance,
		ref = ref,
	})
end

local archive: (userId: number) -> ()

-- Changes the player's record: `change` gets it fresh (UpdateAsync may run
-- it more than once) and returns whether to write, and why not. Retries.
-- (ok, why?, the record as written or read).
local function update(userId: number, change: (Record) -> (boolean, string?)): (boolean, string?, Record?)
	local why: string? = nil
	local final: Record? = nil
	for attempt = 1, RETRIES do
		local ok, err = pcall(function()
			points():UpdateAsync(keyOf(userId), function(old: any)
				local record = recordOf(old)
				local write, reason = change(record)
				why = reason
				final = record
				return if write then record else nil
			end)
		end)
		if ok then
			if final and #final.recent > PointsConfig.recentEntries then
				task.spawn(archive, userId)
			end
			return true, why, final
		end
		warn(`[PointsService] couldn't update {userId} (try {attempt}): {err}`)
		if attempt < RETRIES then
			task.wait(attempt)
		end
	end
	return false, "unavailable", nil
end

-- Players changed here who aren't on this server: their servers are
-- nudged in one message every NUDGE_INTERVAL (MessagingService allows a
-- server about one publish a second).
local nudges: { [number]: boolean } = {}
local NUDGE_INTERVAL = 1
local NUDGE_MAX = 80 -- ids per message (a message is at most 1 kB)

local function flushNudges()
	local ids = {}
	for userId in nudges do
		if #ids >= NUDGE_MAX then
			break
		end
		table.insert(ids, tostring(userId))
		nudges[userId] = nil
	end
	if #ids == 0 then
		return
	end
	local ok, err = pcall(function()
		MessagingService:PublishAsync(TOPIC, table.concat(ids, ","))
	end)
	if not ok then
		warn(`[PointsService] couldn't nudge {#ids} players' servers: {err}`)
	end
end

-- Lazy, like AbstractController (avoids a load-order dependency).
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

-- The entry just added (addEntry puts it first in recent), as an event.
local function trackEntry(userId: number, eventName: string, record: Record?)
	local entry = record and record.recent[1]
	if entry then
		track(userId, eventName, {
			source = entry.source,
			amount = math.abs(entry.amount),
			balance = entry.balance,
			ref = entry.ref,
		})
	end
end

-- Show the change: refresh the player here, or nudge the server they're on.
local function after(userId: number, record: Record?)
	local player = Players:GetPlayerByUserId(userId)
	if player then
		local model = PointsModel.get(tostring(userId))
		if model and record then
			model:show(record)
		end
		return
	end
	nudges[userId] = true
end

-- Move the oldest pageSize entries to a new page (one at a time per player
-- on this server). Two servers doing it at once write the same page (the
-- oldest entries don't change until it's done), and only one removes them
-- from the record (the pages check).
local archiving: { [number]: boolean } = {}
local archiveOnce: (userId: number) -> ()
archive = function(userId: number)
	if archiving[userId] then
		return
	end
	archiving[userId] = true
	pcall(archiveOnce, userId)
	archiving[userId] = nil
end
archiveOnce = function(userId: number)
	local ok, raw = pcall(function()
		return points():GetAsync(keyOf(userId))
	end)
	if not ok then
		return
	end
	local record = recordOf(raw)
	if #record.recent <= PointsConfig.recentEntries then
		return
	end
	local page = record.pages + 1
	local moving = {}
	for index = #record.recent - PointsConfig.pageSize + 1, #record.recent do
		table.insert(moving, record.recent[index])
	end
	local wrote, err = pcall(function()
		points():SetAsync(pageKeyOf(userId, page), moving)
	end)
	if not wrote then
		warn(`[PointsService] couldn't archive {userId}'s page {page}: {err}`)
		return
	end
	local moved: { [string]: boolean } = {}
	for _, entry in moving do
		moved[entry.id] = true
	end
	update(userId, function(current)
		if current.pages ~= page - 1 then
			return false, "already"
		end
		local kept = {}
		for _, entry in current.recent do
			if not moved[entry.id] then
				table.insert(kept, entry)
			end
		end
		current.recent = kept
		current.pages = page
		return true, nil
	end)
end

function PointsService.credit(userId: number, source: string, amount: number, entryId: string, ref: string?): (boolean, string?)
	if not isAmount(amount) then
		return false, "bad amount"
	end
	local ok, why, record = update(userId, function(record)
		if record.applied[entryId] then
			return false, "already"
		end
		addEntry(record, entryId, source, amount, ref)
		return true, nil
	end)
	if ok and why == nil then
		after(userId, record)
		trackEntry(userId, "points_earned", record)
	end
	return ok, why
end

function PointsService.debit(userId: number, source: string, amount: number, entryId: string, ref: string?): (boolean, string?)
	if not isAmount(amount) then
		return false, "bad amount"
	end
	local ok, why, record = update(userId, function(record)
		if record.applied[entryId] then
			return false, "already"
		end
		if amount > record.balance - heldOf(record) then
			return false, "not enough"
		end
		addEntry(record, entryId, source, -amount, ref)
		return true, nil
	end)
	if ok and why == nil then
		after(userId, record)
		trackEntry(userId, "points_spent", record)
	end
	return ok and why ~= "not enough", why
end

function PointsService.hold(userId: number, holdId: string, amount: number): (boolean, string?)
	if not isAmount(amount) then
		return false, "bad amount"
	end
	local ok, why, record = update(userId, function(record)
		local available = record.balance - heldOf(record) + (record.holds[holdId] or 0)
		if amount > available then
			return false, "not enough"
		end
		if record.holds[holdId] == amount then
			return false, "already"
		end
		record.holds[holdId] = amount
		return true, nil
	end)
	if ok and why == nil then
		after(userId, record)
	end
	return ok and why ~= "not enough", why
end

function PointsService.release(userId: number, holdId: string): boolean
	local amount = 0
	local ok, why, record = update(userId, function(record)
		if record.holds[holdId] == nil then
			return false, "no hold"
		end
		amount = record.holds[holdId]
		record.holds[holdId] = nil
		return true, nil
	end)
	if ok and why == nil then
		after(userId, record)
		track(userId, "points_released", { hold_id = holdId, amount = amount })
	end
	return ok
end

function PointsService.spendHold(userId: number, holdId: string, entryId: string, source: string, ref: string?): (boolean, string?)
	local ok, why, record = update(userId, function(record)
		if record.applied[entryId] then
			if record.holds[holdId] ~= nil then
				record.holds[holdId] = nil
				return true, "already"
			end
			return false, "already"
		end
		local amount = record.holds[holdId]
		if amount == nil then
			return false, "no hold"
		end
		record.holds[holdId] = nil
		addEntry(record, entryId, source, -amount, ref)
		return true, nil
	end)
	if ok and (why == nil or why == "already") then
		after(userId, record)
	end
	if ok and why == nil then
		trackEntry(userId, "points_spent", record)
	end
	return ok and why ~= "no hold", why
end

function PointsService.read(userId: number): Record?
	local ok, raw = pcall(function()
		return points():GetAsync(keyOf(userId))
	end)
	if not ok then
		warn(`[PointsService] couldn't read {userId}: {raw}`)
		return nil
	end
	return recordOf(raw)
end

function PointsService.history(userId: number, page: number?): ({ Entry }?, number)
	local record = PointsService.read(userId)
	if not record then
		return nil, 0
	end
	if page == nil then
		return record.recent, record.pages
	end
	if type(page) ~= "number" or page < 1 or page > record.pages or page % 1 ~= 0 then
		return {}, record.pages
	end
	local ok, raw = pcall(function()
		return points():GetAsync(pageKeyOf(userId, page))
	end)
	if not ok then
		warn(`[PointsService] couldn't read {userId}'s page {page}: {raw}`)
		return nil, record.pages
	end
	return if type(raw) == "table" then raw else {}, record.pages
end

function PointsService.hasApplied(userId: number, entryId: string): boolean?
	local record = PointsService.read(userId)
	if not record then
		return nil
	end
	return record.applied[entryId] == true
end

function PointsService.available(record: Record): number
	return record.balance - heldOf(record)
end

-- Every player who has a points record, by user id (page keys skipped).
-- Yields between pages; stops early if a page can't be read (and says so).
function PointsService.eachHolder(fn: (userId: number) -> ())
	local ok, pages = pcall(function()
		return points():ListKeysAsync("user_", 100)
	end)
	if not ok then
		warn(`[PointsService] couldn't list players: {pages}`)
		return
	end
	while true do
		for _, key in (pages :: DataStoreKeyPages):GetCurrentPage() do
			local id = string.match(key.KeyName, "^user_(%d+)$")
			if id then
				fn(tonumber(id) :: number)
			end
		end
		if (pages :: DataStoreKeyPages).IsFinished then
			return
		end
		local advanced, err = pcall(function()
			(pages :: DataStoreKeyPages):AdvanceToNextPageAsync()
		end)
		if not advanced then
			warn(`[PointsService] couldn't list more players: {err}`)
			return
		end
	end
end

function PointsService.refresh(player: Player)
	local record = PointsService.read(player.UserId)
	local model = PointsModel.get(tostring(player.UserId))
	if record and model and player.Parent then
		model:show(record)
	end
end

function PointsService.init()
	task.spawn(function()
		local ok, err = pcall(function()
			MessagingService:SubscribeAsync(TOPIC, function(message)
				for id in string.gmatch(tostring(message.Data), "%d+") do
					local player = Players:GetPlayerByUserId(tonumber(id) :: number)
					if player then
						task.spawn(PointsService.refresh, player)
					end
				end
			end)
		end)
		if not ok then
			warn(`[PointsService] couldn't subscribe to {TOPIC}: {err}`)
		end
	end)
	task.spawn(function()
		while true do
			task.wait(NUDGE_INTERVAL)
			flushNudges()
		end
	end)
	Players.PlayerAdded:Connect(PointsService.refresh)
	for _, player in Players:GetPlayers() do
		task.spawn(PointsService.refresh, player)
	end
end

return PointsService
