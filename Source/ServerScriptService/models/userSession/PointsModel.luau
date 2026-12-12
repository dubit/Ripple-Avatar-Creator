--!strict

--[[
	PointsModel (UserSession scope — per player, not saved here)

	The player's view of their RAW Points, for the monoliths. The points
	themselves live in PointsService's own DataStore (written only with
	UpdateAsync, from any server); this is a copy PointsService refreshes
	after every change.

	  ready      false until the first read
	  balance    points owned, including held ones
	  held       points held by live bids
	  available  balance - held: what can be bid
	  totals     { [source] = net points } per PointsConfig source
	  counts     { [source] = how many credits } (players referred, …)
	  recent     the newest ledger entries (RECENT of them), newest first:
	             { id, at, source, amount, balance, ref? }
	  pages      how many older pages of history there are

	Staff (rank 200+) slash command:
		/pointsmodel adjust <userId> <amount> <reason…>
	gives (positive) or takes (negative, up to their available points) a
	player's points, as a "staff" ledger entry with the reason and who did it.

	In test mode only (services/framework/TestMode), also:
		/pointsmodel ledger [userId]
	prints a player's whole ledger (yours with no userId) to the server log,
	oldest first, then their holds, totals and balance, and whether the
	entries add up to the balance: the record to check QA's notes against.
]]

local AbstractModel = require(script.Parent.Parent.AbstractModel)

local PointsModel = {}
PointsModel.__index = PointsModel
setmetatable(PointsModel, AbstractModel)

local RECENT = 20

export type Entry = {
	id: string,
	at: number,
	source: string,
	amount: number,
	balance: number,
	ref: string?,
}

export type PointsModel = typeof(setmetatable({} :: {
	ready: boolean,
	balance: number,
	held: number,
	available: number,
	totals: { [string]: number },
	counts: { [string]: number },
	recent: { Entry },
	pages: number,
}, PointsModel)) & AbstractModel.AbstractModel

function PointsModel.new(ownerId: string): PointsModel
	local self = AbstractModel.new("PointsModel", ownerId, "UserSession") :: any
	setmetatable(self, PointsModel)
	self.ready = false
	self.balance = 0
	self.held = 0
	self.available = 0
	self.totals = {}
	self.counts = {}
	self.recent = {}
	self.pages = 0
	return self :: PointsModel
end

-- Session models have nothing to load, so no waiting (getOrWait would wait
-- forever: only persisted models are marked loaded).
function PointsModel.get(ownerId: string): PointsModel?
	return AbstractModel.getOrCreate("PointsModel", ownerId, function()
		return PointsModel.new(ownerId)
	end) :: PointsModel?
end

function PointsModel.remove(ownerId: string): ()
	AbstractModel.removeInstance("PointsModel", ownerId)
end

-- Show this record (PointsService's shape) to the player.
function PointsModel:show(record: any): ()
	local held = 0
	for _, amount in record.holds do
		held += amount
	end
	local recent = {}
	for index, entry in record.recent do
		if index > RECENT then
			break
		end
		table.insert(recent, entry)
	end
	self.ready = true
	self.balance = record.balance
	self.held = held
	self.available = record.balance - held
	self.totals = table.clone(record.totals)
	self.counts = table.clone(record.counts or {})
	self.recent = recent
	self.pages = record.pages
	self:syncState()
end

-- Staff: /pointsmodel adjust <userId> <amount> <reason…> (see the header).
-- `self` is the staff member's own model.
function PointsModel:adjust(userId: any, amount: any, ...: any): ()
	local words = {}
	for _, word in { ... } do
		table.insert(words, tostring(word))
	end
	local reason = table.concat(words, " ")
	if type(userId) ~= "number" or type(amount) ~= "number" or amount == 0 or amount % 1 ~= 0 or reason == "" then
		warn("[PointsModel] usage: /pointsmodel adjust <userId> <whole amount, +/-> <reason>")
		return
	end
	-- Lazy: PointsService requires this model.
	local PointsService = require(script.Parent.Parent.Parent.services.game.PointsService)
	local entryId = `staff:{self.ownerId}:{os.time()}:{math.random(1, 1e6)}`
	local ref = `{reason} (by {self.ownerId})`
	local ok, why
	if amount > 0 then
		ok, why = PointsService.credit(userId, "staff", amount, entryId, ref)
	else
		ok, why = PointsService.debit(userId, "staff", -amount, entryId, ref)
	end
	print(`[PointsModel] adjust {userId} by {amount} ({reason}): {if ok then "done" else why}`)
end

-- Staff, test mode only: /pointsmodel ledger [userId] (see the header).
function PointsModel:ledger(userId: any): ()
	-- Lazy, as in adjust.
	local ServerScriptService = game:GetService("ServerScriptService")
	local TestMode = require(ServerScriptService.services.framework.TestMode)
	if not TestMode.on then
		warn("[PointsModel] ledger is for test mode only")
		return
	end
	local id = if userId == nil then tonumber(self.ownerId) else userId
	if type(id) ~= "number" then
		warn("[PointsModel] usage: /pointsmodel ledger [userId]")
		return
	end
	local PointsService = require(script.Parent.Parent.Parent.services.game.PointsService)
	local record = PointsService.read(id)
	if not record then
		warn(`[PointsModel] ledger {id}: couldn't read their points`)
		return
	end
	-- Every entry, oldest first: page 1 is the oldest, `recent` the newest.
	local entries = {}
	for page = 1, record.pages do
		local list = PointsService.history(id, page)
		if not list then
			warn(`[PointsModel] ledger {id}: couldn't read page {page}`)
			return
		end
		for index = #list, 1, -1 do
			table.insert(entries, list[index])
		end
	end
	for index = #record.recent, 1, -1 do
		table.insert(entries, record.recent[index])
	end
	local lines = { `[PointsModel] ledger for {id}: {#entries} entries (times UTC)` }
	local sum = 0
	for _, entry in entries do
		sum += entry.amount
		table.insert(lines, `  {os.date("!%Y-%m-%d %H:%M:%S", entry.at)}  {entry.source}  {if entry.amount > 0 then "+" else ""}{entry.amount}  → {entry.balance}  {entry.ref or ""}  [{entry.id}]`)
	end
	local held = 0
	for holdId, amount in record.holds do
		held += amount
		table.insert(lines, `  held: {amount} for {holdId}`)
	end
	for source, total in record.totals do
		table.insert(lines, `  total {source}: {total}`)
	end
	table.insert(lines, `  balance {record.balance}, held {held}, available {record.balance - held}`)
	table.insert(lines, `  entries add up to {sum}: {if sum == record.balance then "matches the balance" else "DOES NOT MATCH the balance"}`)
	print(table.concat(lines, "\n"))
end

return PointsModel
