--!strict

--[[
	AuctionsController

	Bidding on lots and claiming what you won (features/points-auctions).
	The rules are AuctionService's; this checks who's asking and where they
	are.

	"AuctionBid"(lotId, amount) (Bolt remote function)
	    -> { ok = true } or { ok = false, error, minimum? }
	    error: AuctionService.bid's reasons, or "busy" (too many requests)

	"AuctionRanking"(lotId, page) (Bolt remote function)
	    -> { ok = true, entries = { { rank, userId, name, amount } }, page,
	    pages, total, mine = { rank, amount }? } or { ok = false, error }
	    The window's full list (AuctionService.ranking), a page at a time.
	    error: "closed" | "busy" | "unavailable"

	"AuctionClaim"(lotId) (Bolt remote function)
	    -> { ok = true, owned? } or { ok = false, error }
	    Claiming follows dubit/vodafone-roblox's UgcFlow: the client only
	    asks; the server checks, in order, that the lot has ended and they
	    won it, that they're at its monolith (AuctionConfig.claimDistance;
	    a lot whose monolith has gone from the Workspace can't be claimed),
	    that no prompt of theirs is open, a fresh PlayerOwnsAsset (already
	    owned: marked claimed; unknown: refused), a fresh stock check
	    (GetProductInfoAsync; off sale, a limited with none left, or no
	    answer: refused),
	    then records the claim and waits for the save before calling
	    MarketplaceService:PromptPurchase itself. A dismissed prompt can be
	    claimed again.
	    error: "not won" | "not here" | "gone" | "busy" | "try again" |
	    "sold out" | "claimed"

	Test mode (services/framework/TestMode): once it's won, here and not yet claimed,
	the claim is recorded with no Roblox prompt -> { ok = true, test = true }
	(a lot's item may be a public one on sale: a real prompt would charge
	real Robux).

	Roblox's PromptPurchaseFinished marks the claim done (in Studio, where
	nothing is granted, a reported purchase counts). A lot's item bought
	with no prompt of ours is tracked as item_possible_leak: free limiteds
	can be prompted by a client (vodafone's SPEC), so leaks are measured,
	not blocked. (Bulk purchases, the catalogue's Buy, never fire
	PromptPurchaseFinished: PurchaseController counts those, via "bulk".)

	Analytics: bid_placed (lot, amount, previous: their bid before (0:
	first), seconds_left), bid_refused (lot, reason, amount tried), item_claim_prompted,
	item_claimed, item_claim_refused (lot, reason), item_possible_leak.
	(Outcomes, outbids and extensions are AuctionService's; points,
	PointsService's.)
]]

local CollectionService = game:GetService("CollectionService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local AbstractController = require(script.Parent.AbstractController)
local AuctionService = require(ServerScriptService.services.game.AuctionService)
local BidsModel = require(script.Parent.Parent.models.userSession.BidsModel)
local Bolt = require(ReplicatedStorage.Bolt)

local AuctionConfig = require(ReplicatedStorage:WaitForChild("Config"):WaitForChild("AuctionConfig"))
local TestMode = require(game:GetService("ServerScriptService").services.framework.TestMode)

local AuctionsController = {}
AuctionsController.__index = AuctionsController
setmetatable(AuctionsController, AbstractController)

export type AuctionsController = typeof(setmetatable({}, AuctionsController)) & AbstractController.AbstractController

local BUDGET = 6 -- bids and claims per WINDOW seconds per player
local PAGES = 12 -- ranking pages per WINDOW seconds per player (their own budget)
local WINDOW = 10
local PROMPT_TIMEOUT = 120 -- seconds before an unanswered claim prompt can be re-offered

local recent: { [Player]: { number } } = {}
local recentPages: { [Player]: { number } } = {}
local prompting: { [Player]: { lotId: string, assetId: number, at: number } } = {}

-- Lazy, like AbstractController (avoids a load-order dependency).
local analytics: any = nil
local function track(player: Player, eventName: string, params: { [string]: any })
	if analytics == nil then
		local ok, service = pcall(function()
			return require(script.Parent.Parent.services.framework.AnalyticsService)
		end)
		analytics = if ok then service else false
	end
	if analytics and analytics.isEnabled then
		analytics:trackEvent(player, eventName, params)
	end
end

local function allowed(player: Player, pages: boolean?): boolean
	local now = os.clock()
	local log = if pages then recentPages else recent
	local times = log[player] or {}
	log[player] = times
	while times[1] and now - times[1] > WINDOW do
		table.remove(times, 1)
	end
	if #times >= (if pages then PAGES else BUDGET) then
		return false
	end
	table.insert(times, now)
	return true
end

local function bid(player: Player, lotId: any, amount: any): any
	if type(lotId) ~= "string" or #lotId > 16 then
		return { ok = false, error = "closed" }
	end
	if not allowed(player) then
		return { ok = false, error = "busy" }
	end
	local model = BidsModel.get(tostring(player.UserId))
	local before = model and model.bids[lotId]
	local previous = if before then before.amount else 0
	local ok, why, minimum = AuctionService.bid(player, lotId, amount)
	if ok then
		local lot = AuctionService.lot(lotId)
		track(player, "bid_placed", {
			lot_id = lotId,
			amount = amount,
			previous = previous,
			seconds_left = if lot then math.max(0, AuctionService.finishOf(lot) - os.time()) else nil,
		})
		return { ok = true }
	end
	track(player, "bid_refused", {
		lot_id = lotId,
		reason = why,
		-- What they tried (whole, and capped: it's untrusted input).
		amount = if type(amount) == "number" and amount == amount then math.floor(math.clamp(amount, -1, 1e12)) else nil,
	})
	return { ok = false, error = why, minimum = minimum }
end

local function ranking(player: Player, lotId: any, page: any): any
	if type(lotId) ~= "string" or #lotId > 16 then
		return { ok = false, error = "closed" }
	end
	if not allowed(player, true) then
		return { ok = false, error = "busy" }
	end
	local wanted = if type(page) == "number" and page == page then math.floor(page) else 1
	local found = AuctionService.ranking(lotId, wanted, player.UserId)
	if not found then
		return { ok = false, error = if AuctionService.lot(lotId) then "unavailable" else "closed" }
	end
	local answer = table.clone(found) :: any
	answer.ok = true
	return answer
end

-- The lot's drum in the Workspace (tagged Monolith, stamped with the lot's
-- id: AuctionService's ensureDrum), or nil if it's gone.
local function monolithOf(lotId: string): Instance?
	for _, monolith in CollectionService:GetTagged("Monolith") do
		if monolith:GetAttribute("LotId") == lotId and monolith:IsDescendantOf(workspace) then
			return monolith
		end
	end
	return nil
end

local function isNear(player: Player, monolith: Instance): boolean
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return false
	end
	local position = if monolith:IsA("Model") then monolith:GetPivot().Position elseif monolith:IsA("BasePart") then monolith.Position else nil
	return position ~= nil and (root.Position - position).Magnitude <= AuctionConfig.claimDistance
end

local function won(lot: AuctionService.Lot, userId: number): boolean
	if not lot.result then
		return false
	end
	for _, winner in lot.result.winners do
		if winner.userId == userId then
			return true
		end
	end
	return false
end

local function markClaimed(player: Player, lotId: string)
	AuctionService.setClaim(lotId, player.UserId, "claimed")
	local bids = BidsModel.get(tostring(player.UserId))
	if bids then
		bids:set(lotId, { claimed = true })
	end
end

local function tryClaim(player: Player, lotId: any): any
	if type(lotId) ~= "string" or #lotId > 16 then
		return { ok = false, error = "not won" }
	end
	if not allowed(player) then
		return { ok = false, error = "busy" }
	end
	local lot = AuctionService.lot(lotId)
	if not lot or not won(lot, player.UserId) then
		return { ok = false, error = "not won" }
	end
	local monolith = monolithOf(lot.id)
	if not monolith then
		return { ok = false, error = "gone" }
	end
	if not isNear(player, monolith) then
		return { ok = false, error = "not here" }
	end
	local open = prompting[player]
	if open and os.clock() - open.at < PROMPT_TIMEOUT then
		return { ok = false, error = "busy" }
	end
	if AuctionService.claimState(lotId, player.UserId) == "claimed" then
		return { ok = false, error = "claimed" }
	end
	if TestMode.on then
		markClaimed(player, lotId)
		track(player, "item_claimed", { lot_id = lotId, asset_id = lot.assetId })
		return { ok = true, test = true }
	end

	-- Fresh checks; each yields, so the player may have left or walked off.
	local ownsOk, owns = pcall(function()
		return MarketplaceService:PlayerOwnsAsset(player, lot.assetId)
	end)
	if not ownsOk then
		return { ok = false, error = "try again" }
	end
	if owns then
		markClaimed(player, lotId)
		return { ok = true, owned = true }
	end
	local infoOk, info = pcall(function()
		return MarketplaceService:GetProductInfoAsync(lot.assetId, Enum.InfoType.Asset)
	end)
	if not infoOk or type(info) ~= "table" then
		return { ok = false, error = "try again" }
	end
	-- Off sale counts as none left (as vodafone's StockPolling): its prompt
	-- would fail.
	local limited = info.IsLimited or info.IsLimitedUnique or info.CollectiblesItemDetails ~= nil
	if info.IsForSale == false or (limited and not (type(info.Remaining) == "number" and info.Remaining > 0)) then
		return { ok = false, error = "sold out" }
	end
	if not player.Parent or not isNear(player, monolith) then
		return { ok = false, error = "not here" }
	end
	if not AuctionService.setClaim(lotId, player.UserId, "prompted") then
		return { ok = false, error = "try again" }
	end
	prompting[player] = { lotId = lotId, assetId = lot.assetId, at = os.clock() }
	local prompted, err = pcall(function()
		MarketplaceService:PromptPurchase(player, lot.assetId)
	end)
	if not prompted then
		prompting[player] = nil
		warn(`[AuctionsController] couldn't prompt {player.Name} for lot {lotId}: {err}`)
		return { ok = false, error = "try again" }
	end
	track(player, "item_claim_prompted", { lot_id = lotId, asset_id = lot.assetId })
	return { ok = true }
end

local function claim(player: Player, lotId: any): any
	local answer = tryClaim(player, lotId)
	if not answer.ok and answer.error ~= "busy" then
		track(player, "item_claim_refused", { lot_id = if type(lotId) == "string" then string.sub(lotId, 1, 16) else nil, reason = answer.error })
	end
	return answer
end

-- A lot (on the list) whose item this is, if any.
local function lotForAsset(assetId: number): string?
	local model = require(script.Parent.Parent.models.server.AuctionsModel).get()
	for id, lot in (model and model.lots or {}) :: any do
		if lot.assetId == assetId then
			return id
		end
	end
	return nil
end

local function onPurchaseFinished(player: Player, assetId: number, purchased: boolean)
	local open = prompting[player]
	if open and open.assetId == assetId then
		prompting[player] = nil
		if purchased then
			markClaimed(player, open.lotId)
			track(player, "item_claimed", { lot_id = open.lotId, asset_id = assetId, studio = RunService:IsStudio() })
		end
		return
	end
	if purchased then
		local lotId = lotForAsset(assetId)
		if lotId then
			warn(`[AuctionsController] {player.Name} got lot {lotId}'s item with no claim prompt of ours`)
			track(player, "item_possible_leak", { lot_id = lotId, asset_id = assetId, via = "single" })
		end
	end
end

function AuctionsController.new(): AuctionsController
	local self = AbstractController.new("AuctionsController") :: any
	setmetatable(self, AuctionsController)

	Bolt.RemoteFunction("AuctionBid").OnServerInvoke = bid
	Bolt.RemoteFunction("AuctionClaim").OnServerInvoke = claim
	Bolt.RemoteFunction("AuctionRanking").OnServerInvoke = ranking
	MarketplaceService.PromptPurchaseFinished:Connect(onPurchaseFinished)
	Players.PlayerRemoving:Connect(function(player: Player)
		recent[player] = nil
		recentPages[player] = nil
		prompting[player] = nil
	end)

	return self :: AuctionsController
end

-- Exposed for testing from a Server execute_luau.
AuctionsController._claim = claim
AuctionsController._bid = bid

return AuctionsController
