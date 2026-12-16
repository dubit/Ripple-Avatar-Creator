--!strict

--[[
	Recommender (client)

	What goes in the recommendation ring: Ripple's recommendation engine,
	asked through the server ("Recommend", RecommendationsController). Only
	the engine (user, 2026-11-24): if it's off or fails, recommend() says
	why and the ring shows that, rather than filling itself some other way.

	Ask for ENGINE_ASK items (more than a ring holds; the server drops ones
	already known to be owned), look them up in one batch, then take the first ones
	that fit, in the engine's order: not worn, not already shown on this
	trail, not off sale, not a skipped type (RecommendationConfig.skipTypes:
	gear, backgrounds, emotes; never sent as basis or worn either:
	unsentTypes), and not crowding one body area (a type already in the ring, or
	the basis's own type, is saved for a second pass). Then Ripple items
	(Tomorrow's Players, group RecommendationConfig.rippleGroupId) are
	promoted: one left out of the ring replaces the ring's weakest
	non-Ripple item if its score is at least rippleWithin x that item's,
	best Ripple item first, as long as it fits the same rules. Each
	recommendation's reason is the engine's first reason (bought_with,
	worn_with…); fallback = the engine padded its list with popular items,
	having too few recommendations for the basis.

	Ownership: only what is about to be shown is checked ("OwnedOf"): the
	ring (or each row's first ROW_CHECK) is fitted, its unchecked items are
	asked about in one call, owned ones are dropped and the gaps refitted
	from further down the list, until nothing unchecked is left to show
	(at most OWNED_ROUNDS calls). Answers are kept for the session.

	Drop counts (for the engine's developer, 2026-12-02): every ring prints
	what happened to each item the engine sent: "[Recommender] ring drops:"
	with how many were left out as deleted or moderated (no catalogue
	details), worn or already shown, an excluded type, owned, off sale,
	crowded (an area the ring or basis already has), replaced by a promoted
	Ripple item, or spare (fine, but the ring was full), and whether the list
	was a fallback one.

	Empty slots: each outfit-based ask carries emptyTypes, the asset type
	ids for the slots in EMPTY_AREAS (RecommendationConfig.areas) that
	nothing worn covers, so the engine can lean towards filling them.

	  recommend(context)  (yields) up to context.count recommendations, each
	                      { item, reason, score?, ripple?, promoted? }, and
	                      whether the engine fell back; or nil and why not
	                      (a short message for the ring). Last, the engine's
	                      whole answer (a Pool), for more() and canFill()
	  more(context, pool) (yields) the next ring from the same answer, no new
	                      request (the ring's Skip pad): fitted the same way,
	                      leaving out context.exclude (everything shown on
	                      the trail, promoted Ripple items too)
	  canFill(context, pool, least)
	                      (yields) whether more() would find at least `least`
	                      items: the next ring's items are checked for
	                      ownership first, as more() would, so it's exact
	  rows(contexts, tab, count)
	                      (yields) the catalogue's recommendation rows, all
	                      in one request ("RecommendRows"), limited to a
	                      catalogue tab's types; fitted like a ring but
	                      without spreading body areas (see rows below)
	  prefetch(worn, tab) (yields) once on joining: the first ring and the
	                      tab's outfit row in one request, kept while the
	                      outfit stays the same (recommend and
	                      prefetchedRow use them)
	  prefetchedRow(basis, tab, count)
	                      that row, fitted, if basis is still that outfit
	  describe(list)      one line per recommendation, for debugging

	context = {
		basis   the items the ring is about: the whole outfit for the first
		        ring, then the one item just walked through
		worn    what the player is wearing now
		exclude ids not to recommend (everything already shown on this trail)
		count   how many (6 with a back pad, 7 for the first ring)
	}
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CatalogueClient = require(script.Parent:WaitForChild("CatalogueClient"))
local Bolt = require(ReplicatedStorage:WaitForChild("Bolt"))

local Config = ReplicatedStorage:WaitForChild("Config")
local RecommendationConfig = require(Config:WaitForChild("RecommendationConfig"))

type Item = CatalogueClient.Item

export type Recommendation = {
	item: Item,
	reason: string, -- the engine's first reason
	score: number?, -- the engine's score
	ripple: boolean?, -- a Ripple (Tomorrow's Players) item
	promoted: boolean?, -- moved into the ring over a non-Ripple item
}

export type Context = {
	basis: { Item },
	worn: { Item },
	exclude: { [number]: boolean }?,
	count: number,
}

local Recommender = {}

local ENGINE_ASK = 40 -- how many to ask for; the ring takes the first that fit, and
-- Ripple items further down can be promoted into it. 40 (was 20, the engine's developer,
-- 2026-12-01): the ring's Skip pad takes further rings from the same answer (user, 2026-12-16)
local ROW_CHECK = 16 -- a row's first items checked for ownership (the screen shows 12 after dropping worn / repeats)
local OWNED_ROUNDS = 4
-- Slots whose emptiness is sent (user, 2026-12-01): an outfit without one
-- of these is missing something; without a jacket or a hat it isn't.
local EMPTY_AREAS = { "Hair", "Top", "Legs", "Shoes" }
local engineRemote = Bolt.RemoteFunction("Recommend")
local rowsRemote = Bolt.RemoteFunction("RecommendRows")
local ownedRemote = Bolt.RemoteFunction("OwnedOf")

export type RowContext = {
	basis: { Item }, -- what the row is about ({} with others = true)
	worn: { Item }, -- sent as worn (context for the engine); not left out here
	others: boolean?, -- about what everyone else here is wearing (the server knows)
	outfit: { Item }?, -- the outfit whose empty slots are sent (outfit-based rows only)
}

export type RowAnswer = {
	list: { Recommendation }?, -- nil: this row failed (why says why)
	why: string?,
	fallback: boolean?,
}


local function refOf(item: Item): { kind: string, id: number }
	return { kind = item.kind, id = item.targetId }
end

local skipTypes: { [string]: boolean } = {}
for _, name in RecommendationConfig.skipTypes do
	skipTypes[name] = true
end
local unsentTypes: { [string]: boolean } = {}
for _, name in RecommendationConfig.unsentTypes do
	unsentTypes[name] = true
end

-- The basis and worn refs to send for these items (unsentTypes left out;
-- a basis item isn't also sent as worn).
local function refsFor(basisItems: { Item }, wornItems: { Item }): ({ any }, { any })
	local basisIds: { [number]: boolean } = {}
	local basis = {}
	for _, item in basisItems do
		basisIds[item.id] = true
		if not unsentTypes[item.typeName] then
			table.insert(basis, refOf(item))
		end
	end
	-- First ring: the basis is the whole outfit, so nothing else is worn.
	local worn = {}
	for _, item in wornItems do
		if not basisIds[item.id] and not unsentTypes[item.typeName] then
			table.insert(worn, refOf(item))
		end
	end
	return basis, worn
end

-- Asset type ids for EMPTY_AREAS nothing in `outfit` covers.
local areaTypes: { [string]: { names: { [string]: boolean }, ids: { number } } } = {}
for _, area in RecommendationConfig.areas do
	if table.find(EMPTY_AREAS, area.name) then
		local entry = { names = {}, ids = {} }
		for _, name in area.covers do
			entry.names[name] = true
			local ok, assetType = pcall(function()
				return (Enum.AssetType :: any)[name]
			end)
			if ok and assetType then
				table.insert(entry.ids, assetType.Value)
			end
		end
		areaTypes[area.name] = entry
	end
end
local function emptyTypesOf(outfit: { Item }): { number }
	local ids = {}
	for _, name in EMPTY_AREAS do
		local entry = areaTypes[name]
		if not entry then
			continue
		end
		local covered = false
		for _, item in outfit do
			if entry.names[item.typeName] then
				covered = true
				break
			end
		end
		if not covered then
			for _, id in entry.ids do
				if not table.find(ids, id) then
					table.insert(ids, id)
				end
			end
		end
	end
	return ids
end

-- Ownership answers this session (catalogue id -> owned), from OwnedOf.
local ownedKnown: { [number]: boolean } = {}
local function notOwned(item: Item): boolean
	return ownedKnown[item.id] ~= true
end

-- (yields) Ask the server about the items in `items` not yet known; records
-- the answers. False if the server couldn't answer (shown as is, unchecked).
local function checkOwned(items: { Item }): boolean
	local refs, asked = {}, {}
	for _, item in items do
		if ownedKnown[item.id] == nil and not item.owned and #refs < 24 then
			table.insert(refs, { kind = item.kind, id = item.targetId })
			table.insert(asked, item)
		end
	end
	if #refs == 0 then
		return true
	end
	local started = os.clock()
	local ok, answer = pcall(function()
		return ownedRemote:InvokeServer(refs)
	end)
	if not ok or type(answer) ~= "table" or not answer.ok or type(answer.owned) ~= "table" then
		warn("[Recommender] ownership check failed:", if ok and type(answer) == "table" then answer.error else answer)
		return false
	end
	local owned = 0
	for index, item in asked do
		ownedKnown[item.id] = answer.owned[index] == true
		if ownedKnown[item.id] then
			owned += 1
		end
	end
	print(string.format("[Recommender] ownership: %d checked (%d owned) in %.2fs", #refs, owned, os.clock() - started))
	return true
end

-- Items in `list` (recommendations) not yet known to be owned or not.
local function unchecked(list: { Recommendation }, limit: number): { Item }
	local items = {}
	for index, entry in list do
		if index > limit then
			break
		end
		if ownedKnown[entry.item.id] == nil and not entry.item.owned then
			table.insert(items, entry.item)
		end
	end
	return items
end

-- The engine's items (from the server) as recommendations, in its order;
-- ones that can't be looked up are left out.
local function recommendationsOf(rawItems: { any }): { Recommendation }
	local refs = {}
	for _, raw in rawItems do
		table.insert(refs, { kind = raw.kind, targetId = raw.id })
	end
	local items = CatalogueClient.lookupMany(refs)
	local list: { Recommendation } = {}
	for _, raw in rawItems do
		local item = items[if raw.kind == "Bundle" then -raw.id else raw.id]
		if item then
			table.insert(list, {
				item = item,
				reason = raw.reasons[1] or "engine",
				score = raw.score,
				ripple = raw.groupId == RecommendationConfig.rippleGroupId,
			})
		end
	end
	return list
end

-- What the server passed on for a ring, for its drop counts: how many
-- items, and how many it had already left out as owned (count + those = the engine's list).
-- ids: what the engine sent, so the drop line can name the deleted ones.
type Sent = { count: number, ownedDropped: number, ids: { number } }

local function idsOf(items: { any }): { number }
	local ids = {}
	for _, item in items do
		if type(item) == "table" and type(item.id) == "number" then
			table.insert(ids, item.id)
		end
	end
	return ids
end

-- The engine's list for this context, as items in its order, whether it
-- fell back, and whether it went on the real Roblox avatar (nothing worn
-- to go on); or nil and why not. Then what was sent.
local function fromEngine(context: Context): ({ Recommendation }?, boolean, string?, boolean, Sent)
	local basis, worn = refsFor(context.basis, context.worn)
	local exclude = {}
	for id in context.exclude or {} do
		table.insert(exclude, { kind = if id < 0 then "Bundle" else "Asset", id = math.abs(id) })
	end
	-- An empty basis is fine: the server goes on their real Roblox avatar.

	local started = os.clock()
	local ok, answer = pcall(function()
		return engineRemote:InvokeServer({
			basis = basis,
			worn = worn,
			exclude = exclude,
			count = ENGINE_ASK,
			emptyTypes = emptyTypesOf(context.worn),
		})
	end)
	local answered = os.clock()
	if not ok or type(answer) ~= "table" or not answer.ok then
		local why = if not ok
			then "couldn't reach the server"
			elseif type(answer) ~= "table" then "no answer"
			else tostring(answer.detail or answer.error)
		if ok and type(answer) == "table" and answer.error == "empty" then
			return nil, false, why, false, { count = 0, ownedDropped = 0, ids = {} } -- not a failure: nothing to go on at all
		end
		warn("[Recommender] engine failed:", why, if not ok then answer else "")
		return nil, false, "Engine failed: " .. why, false, { count = 0, ownedDropped = 0, ids = {} }
	end

	local list = recommendationsOf(answer.items)
	print(string.format("[Recommender] ring asked: server %.2fs (engine + ownership checks), item details %.2fs for %d items",
		answered - started, os.clock() - answered, #answer.items))
	local sent = { count = #answer.items, ownedDropped = if type(answer.ownedDropped) == "number" then answer.ownedDropped else 0, ids = idsOf(answer.items) }
	return list, answer.fallback == true, nil, answer.fromRoblox == true, sent
end

-- The first `count` of the engine's list that fit (see the header).
-- spread = false (catalogue rows): no saving a crowded body area for a
-- second pass. keep: also leave out items it says no to.
local function fitRing(context: Context, candidates: { Recommendation }, spread: boolean?, keep: ((Item) -> boolean)?): { Recommendation }
	local spreading = spread ~= false
	local excluded: { [number]: boolean } = {}
	for id in context.exclude or {} do
		excluded[id] = true
	end
	for _, item in context.worn do
		excluded[item.id] = true
	end
	local crowded: { [string]: boolean } = {}
	for _, item in context.basis do
		excluded[item.id] = true
		crowded[item.typeName] = true
	end
	local chosen: { Recommendation } = {}
	local taken: { [number]: boolean } = {}
	for pass = 1, 2 do
		for _, entry in candidates do
			if #chosen >= context.count then
				break
			end
			local item = entry.item
			if excluded[item.id] or taken[item.id] or skipTypes[item.typeName] or item.owned or item.offSale
				or (keep and not keep(item)) then
				continue
			end
			if pass == 1 and spreading and crowded[item.typeName] then
				continue
			end
			taken[item.id] = true
			crowded[item.typeName] = true
			table.insert(chosen, entry)
		end
	end

	-- Promote Ripple items: each left-out one, best score first, may take
	-- the place of the ring's weakest non-Ripple item if it scores at least
	-- rippleWithin x that item and doesn't crowd a body area (other than the
	-- one it frees).
	local waiting: { Recommendation } = {}
	for _, entry in candidates do
		local item = entry.item
		if entry.ripple and entry.score and not taken[item.id] and not excluded[item.id]
			and not skipTypes[item.typeName] and not item.owned and not item.offSale
			and (not keep or keep(item)) then
			table.insert(waiting, entry)
		end
	end
	table.sort(waiting, function(a, b)
		return (a.score :: number) > (b.score :: number)
	end)
	for _, entry in waiting do
		local weakest: number? = nil
		for index, other in chosen do
			if not other.ripple and other.score
				and (not weakest or (other.score :: number) < (chosen[weakest].score :: number)) then
				weakest = index
			end
		end
		if not weakest then
			break -- the ring is all Ripple (or all unscored)
		end
		local victim = chosen[weakest]
		if (entry.score :: number) < RecommendationConfig.rippleWithin * (victim.score :: number) then
			break -- best first, against the easiest to beat: none further on can
		end
		local typeName = entry.item.typeName
		local clash = false
		for _, item in if spreading then context.basis else {} do
			if item.typeName == typeName then
				clash = true
			end
		end
		for index, other in if spreading then chosen else {} do
			if index ~= weakest and other.item.typeName == typeName then
				clash = true
			end
		end
		if not clash then
			taken[entry.item.id] = true
			chosen[weakest] = table.clone(entry)
			chosen[weakest].promoted = true
		end
	end
	return chosen
end

-- Why each item the engine sent isn't in the ring (see the header), printed
-- as one line. `chosen` is fitRing's answer for these candidates.
local function reportDrops(context: Context, candidates: { Recommendation }, chosen: { Recommendation }, sent: Sent, fallback: boolean)
	local shown: { [number]: boolean } = {}
	local crowded: { [string]: boolean } = {}
	for _, entry in chosen do
		shown[entry.item.id] = true
		crowded[entry.item.typeName] = true
	end
	local excluded: { [number]: boolean } = {}
	for id in context.exclude or {} do
		excluded[id] = true
	end
	for _, item in context.worn do
		excluded[item.id] = true
	end
	for _, item in context.basis do
		excluded[item.id] = true
		crowded[item.typeName] = true
	end
	-- Named for the engine developer: what they sent that isn't buyable.
	local found: { [number]: boolean } = {}
	for _, entry in candidates do
		found[entry.item.id] = true
	end
	local deletedIds, offSaleIds = {}, {}
	for _, id in sent.ids do
		if not found[id] then
			table.insert(deletedIds, id)
		end
	end
	local counts = { deleted = sent.count - #candidates, shownBefore = 0, skipType = 0, owned = sent.ownedDropped, offSale = 0, crowded = 0, replaced = 0, spare = 0 }
	local full = #chosen >= context.count
	for _, entry in candidates do
		local item = entry.item
		if shown[item.id] then
			continue
		elseif excluded[item.id] then
			counts.shownBefore += 1
		elseif skipTypes[item.typeName] then
			counts.skipType += 1
		elseif item.owned or ownedKnown[item.id] == true then
			counts.owned += 1
		elseif item.offSale then
			counts.offSale += 1
			table.insert(offSaleIds, item.id)
		elseif not full then
			counts.spare += 1 -- shouldn't happen: a ring with room takes everything that fits
		else
			-- Fine, but left out: its area was taken, or the ring filled
			-- before it (promoted Ripple items are counted below).
			if crowded[item.typeName] then
				counts.crowded += 1
			else
				counts.spare += 1
			end
		end
	end
	-- A promoted item replaces exactly one: count those, not guesses.
	local promoted = 0
	for _, entry in chosen do
		if entry.promoted then
			promoted += 1
		end
	end
	if promoted > 0 then
		local moved = math.min(promoted, counts.crowded + counts.spare)
		counts.replaced = moved
		local fromSpare = math.min(moved, counts.spare)
		counts.spare -= fromSpare
		counts.crowded -= moved - fromSpare
	end
	print(string.format(
		"[Recommender] ring drops: engine sent %d%s, ring shows %d of %d | deleted or moderated %d, worn or already shown %d, excluded type %d, owned %d, off sale %d, crowded area %d, replaced by Ripple %d, spare %d",
		sent.count + sent.ownedDropped, if fallback then " (fallback: true)" else " (fallback: false)", #chosen, context.count,
		counts.deleted, counts.shownBefore, counts.skipType, counts.owned, counts.offSale, counts.crowded, counts.replaced, counts.spare
	))
	if #deletedIds > 0 or #offSaleIds > 0 then
		print(`[Recommender] ring drops ids: deleted or moderated [{table.concat(deletedIds, ", ")}], off sale [{table.concat(offSaleIds, ", ")}]`)
	end
end

-- ===== Join-time prefetch =====
-- Asked once when the player joins (Hud): the ring's first ring and the
-- catalogue's "Goes with your outfit" row, for what they're wearing, in one
-- request. Both are the whole outfit as basis; they differ only in types
-- (the ring: all but skipTypes; the row: one catalogue tab). Each is used
-- while the outfit is still exactly that one.
local function signatureOf(items: { Item }): string
	local ids = {}
	for _, item in items do
		table.insert(ids, tostring(item.id))
	end
	return table.concat(ids, ",")
end

type Prefetched = { signature: string, candidates: { Recommendation }, fallback: boolean, fromRoblox: boolean, sent: Sent }
local prefetchedRing: Prefetched? = nil
local prefetchedRows: { [string]: Prefetched } = {}

-- (yields) Ask for both now. Failures are only warned: the ring and the
-- row then ask for themselves as usual (and show it if that fails too).
function Recommender.prefetch(worn: { Item }, tab: string)
	local basis = refsFor(worn, {})
	local signature = signatureOf(worn)
	local emptyTypes = emptyTypesOf(worn)
	local started = os.clock()
	local ok, answer = pcall(function()
		return rowsRemote:InvokeServer({
			tab = tab,
			rows = {
				{ basis = basis, worn = {}, ring = true, emptyTypes = emptyTypes },
				{ basis = basis, worn = {}, emptyTypes = emptyTypes },
			},
		})
	end)
	print(string.format("[Recommender] join-time prefetch asked: server %.2fs (engine + ownership checks)", os.clock() - started))
	if not ok or type(answer) ~= "table" or not answer.ok or type(answer.rows) ~= "table" then
		warn("[Recommender] prefetch failed:", if ok and type(answer) == "table" then answer.detail or answer.error else answer)
		return
	end
	local ring, row = answer.rows[1], answer.rows[2]
	if type(ring) == "table" and ring.ok and type(ring.items) == "table" then
		prefetchedRing = {
			signature = signature,
			candidates = recommendationsOf(ring.items),
			fallback = ring.fallback == true,
			fromRoblox = ring.fromRoblox == true,
			-- (the rows request drops owned ones for all rows together)
			sent = { count = #ring.items, ownedDropped = 0, ids = idsOf(ring.items) },
		}
	end
	if type(row) == "table" and row.ok and type(row.items) == "table" then
		local candidates = recommendationsOf(row.items)
		-- Check what the row will show now, so prefetchedRow needn't wait.
		local inTab: { Recommendation } = {}
		for _, entry in candidates do
			if entry.item.main == tab then
				table.insert(inTab, entry)
			end
		end
		for _ = 1, OWNED_ROUNDS do
			local shown = {}
			for _, entry in inTab do
				if notOwned(entry.item) then
					table.insert(shown, entry)
				end
			end
			local todo = unchecked(shown, ROW_CHECK)
			if #todo == 0 or not checkOwned(todo) then
				break
			end
		end
		prefetchedRows[tab] = {
			signature = signature,
			candidates = candidates,
			fallback = row.fallback == true,
			fromRoblox = row.fromRoblox == true,
			sent = { count = #row.items, ownedDropped = 0, ids = idsOf(row.items) },
		}
	end
end

-- The prefetched outfit row for `tab`, fitted, if `basis` is still the
-- outfit it was asked for; else nil.
function Recommender.prefetchedRow(basis: { Item }, tab: string, count: number): RowAnswer?
	local kept = prefetchedRows[tab]
	if not kept or kept.signature ~= signatureOf(basis) then
		return nil
	end
	local function inTab(item: Item): boolean
		return item.main == tab and notOwned(item)
	end
	return { list = fitRing({ basis = basis, worn = {}, count = count }, kept.candidates, false, inTab), fallback = kept.fallback }
end

-- One engine answer for a ring, kept so Skip can take the next ring from it.
export type Pool = { candidates: { Recommendation }, fallback: boolean, fromRoblox: boolean, sent: Sent }

-- The ring from a pool: fitted, its items checked for ownership and refitted
-- past owned ones, its drops printed.
local function ringFrom(context: Context, pool: Pool): ({ Recommendation }?, boolean, string?)
	local candidates, fallback = pool.candidates, pool.fallback
	local list = fitRing(context, candidates, nil, notOwned)
	for _ = 1, OWNED_ROUNDS do
		local todo = unchecked(list, #list)
		if #todo == 0 or not checkOwned(todo) then
			break
		end
		list = fitRing(context, candidates, nil, notOwned)
	end
	reportDrops(context, candidates, list, pool.sent, fallback)
	if #list == 0 then
		return nil, fallback, `The engine found nothing new ({#candidates} suggested, all worn, owned or shown)`
	end
	print(`[Recommender] engine ring{if pool.fromRoblox then " from the Roblox avatar" else ""} ({#candidates} found{if fallback then ", fallback" else ""}):\n{Recommender.describe(list)}`)
	return list, fallback
end

function Recommender.recommend(context: Context): ({ Recommendation }?, boolean, string?, Pool?)
	-- The first ring (the whole outfit, nothing shown yet) can use the
	-- join-time prefetch if the outfit hasn't changed since.
	local pool: Pool
	local ring = prefetchedRing
	if ring and next(context.exclude or {}) == nil
		and signatureOf(context.basis) == ring.signature and signatureOf(context.worn) == ring.signature then
		pool = { candidates = ring.candidates, fallback = ring.fallback, fromRoblox = ring.fromRoblox, sent = ring.sent }
		print("[Recommender] first ring from the join-time prefetch")
	else
		local candidates, fallback, why, fromRoblox, sent = fromEngine(context)
		if not candidates then
			return nil, false, why
		end
		pool = { candidates = candidates, fallback = fallback, fromRoblox = fromRoblox, sent = sent }
	end
	local list, fallback, why = ringFrom(context, pool)
	return list, fallback, why, pool
end

-- (yields) The next ring from the same answer (Skip): no engine request.
function Recommender.more(context: Context, pool: Pool): ({ Recommendation }?, boolean, string?)
	print("[Recommender] skipped: the next ring from the same answer")
	return ringFrom(context, pool)
end

-- (yields) Whether more() would have at least `least` items for this
-- context: fitted and checked for ownership the way more() does it (the
-- answers are kept, so more() then needn't ask again).
function Recommender.canFill(context: Context, pool: Pool, least: number): boolean
	local list = fitRing(context, pool.candidates, nil, notOwned)
	for _ = 1, OWNED_ROUNDS do
		local todo = unchecked(list, #list)
		if #todo == 0 or not checkOwned(todo) then
			break
		end
		list = fitRing(context, pool.candidates, nil, notOwned)
	end
	return #list >= least
end

-- The catalogue's recommendation rows (CatalogueScreen): every row in one
-- request ("RecommendRows"), limited to the catalogue tab `tab`. Each row is
-- fitted like a ring but without spreading body areas, up to `count`, and
-- only items in that tab (item.main). Worn items are NOT left out (the
-- screen does that as it draws, so a row survives trying things on).
-- (yields) One answer per row, or nil and why the whole request failed.
function Recommender.rows(contexts: { RowContext }, tab: string, count: number): ({ RowAnswer }?, string?)
	local rows = {}
	for index, context in contexts do
		local basis, worn = refsFor(context.basis, context.worn)
		rows[index] = {
			basis = basis,
			worn = worn,
			others = context.others,
			emptyTypes = if context.outfit then emptyTypesOf(context.outfit) else nil,
		}
	end
	local started = os.clock()
	local ok, answer = pcall(function()
		return rowsRemote:InvokeServer({ tab = tab, rows = rows })
	end)
	local answered = os.clock()
	if not ok or type(answer) ~= "table" or not answer.ok or type(answer.rows) ~= "table" then
		local why = if not ok
			then "couldn't reach the server"
			elseif type(answer) ~= "table" then "no answer"
			else tostring(answer.detail or answer.error)
		warn("[Recommender] engine rows failed:", why, if not ok then answer else "")
		return nil, "Engine failed: " .. why
	end
	local function inTab(item: Item): boolean
		return item.main == tab and notOwned(item)
	end
	local answers: { RowAnswer } = {}
	for index, context in contexts do
		local row = answer.rows[index]
		if type(row) ~= "table" or not row.ok or type(row.items) ~= "table" then
			local why = if type(row) == "table" then tostring(row.detail or row.error) else "no answer"
			answers[index] = { why = if type(row) == "table" and row.error == "empty" then why else "Engine failed: " .. why }
			continue
		end
		local fitted = fitRing({ basis = context.basis, worn = {}, count = count }, recommendationsOf(row.items), false, inTab)
		answers[index] = { list = fitted, fallback = row.fallback == true }
	end
	-- Check each row's first ROW_CHECK (all rows in one call), dropping
	-- owned ones, until what they'll show is checked.
	for _ = 1, OWNED_ROUNDS do
		local todo, seen = {}, {}
		for _, answer in answers do
			for _, item in if answer.list then unchecked(answer.list, ROW_CHECK) else {} do
				if not seen[item.id] then
					seen[item.id] = true
					table.insert(todo, item)
				end
			end
		end
		if #todo == 0 or not checkOwned(todo) then
			break
		end
		for _, answer in answers do
			if answer.list then
				local kept = {}
				for _, entry in answer.list do
					if notOwned(entry.item) then
						table.insert(kept, entry)
					end
				end
				answer.list = kept
			end
		end
	end
	print(string.format("[Recommender] %d rows asked: server %.2fs (engine + ownership checks), item details %.2fs",
		#contexts, answered - started, os.clock() - answered))
	return answers
end

function Recommender.describe(list: { Recommendation }): string
	local lines = {}
	for index, entry in list do
		local item = entry.item
		local marks = (if entry.ripple then " R" else "") .. (if entry.promoted then "↑" else "")
		local score = if entry.score then string.format(" %.4f", entry.score) else ""
		table.insert(lines, `{index}. [{entry.reason}]{marks}{score} {item.name} ({item.typeName}, by {item.creator}, {item.id})`)
	end
	return table.concat(lines, "\n")
end


return Recommender
