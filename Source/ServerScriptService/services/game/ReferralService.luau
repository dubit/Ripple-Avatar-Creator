--!strict

--[[
	ReferralService

	RAW Points for bringing new players (features/points-auctions). On a
	player's first-ever join (AvatarService.onFirstJoin: the join that first
	seeds their look), whoever brought them earns the "referral" source,
	once per new player, ever ("referral:<newUserId>" in the referrer's
	ledger). Who brought them, first found wins:

	  1. a referral link, launchData "r:<userId>" (the share-link monolith)
	  2. a share link, "s:<code>": the code's owner (an outfit or store they
	     shared)
	  3. Roblox's own invites (joinData.ReferredByPlayerId)

	Not counted: yourself; an account younger than
	PointsConfig.referralMinAccountAge days (user, 2026-12-02: 28), to keep
	alts from farming it.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local AvatarService = require(ServerScriptService.services.game.AvatarService)
local PointsService = require(ServerScriptService.services.game.PointsService)
local SharedContentService = require(ServerScriptService.services.game.SharedContentService)
local LaunchData = require(ReplicatedStorage:WaitForChild("Utils"):WaitForChild("LaunchData"))

local PointsConfig = require(ReplicatedStorage:WaitForChild("Config"):WaitForChild("PointsConfig"))

local ReferralService = {}

-- Who brought this player, and how (see the header); nil if no one.
function ReferralService.referrerOf(player: Player): (number?, string?)
	local launchData = LaunchData.read(player)
	local fromLink = LaunchData.referrer(launchData)
	if fromLink then
		return fromLink, "link"
	end
	local code = SharedContentService.normalise(LaunchData.shareCode(launchData))
	if code then
		local record = SharedContentService.lookup(code)
		if type(record) == "table" and type(record.ownerId) == "number" then
			return record.ownerId, "share"
		end
	end
	local ok, joinData = pcall(function()
		return player:GetJoinData()
	end)
	local invitedBy = if ok and type(joinData) == "table" then tonumber(joinData.ReferredByPlayerId) else nil
	if invitedBy and invitedBy > 0 then
		return invitedBy, "invite"
	end
	return nil, nil
end

local function onFirstJoin(player: Player)
	local referrer, how = ReferralService.referrerOf(player)
	if not referrer or referrer == player.UserId then
		return
	end
	if player.AccountAge < PointsConfig.referralMinAccountAge then
		print(`[ReferralService] {player.Name} came through {referrer}'s {how}, but the account is {player.AccountAge} days old: not counted`)
		return
	end
	local source = PointsConfig.sources.referral
	local amount = source and source.amount or 0
	if amount <= 0 then
		return
	end
	local ok, why = PointsService.credit(referrer, "referral", amount, `referral:{player.UserId}`, tostring(player.UserId))
	print(`[ReferralService] {player.Name} came through {referrer}'s {how}: {if ok then (why or "credited") else why}`)
end

function ReferralService.init()
	AvatarService.onFirstJoin(onFirstJoin)
end

-- Exposed for testing from a Server execute_luau.
ReferralService._onFirstJoin = onFirstJoin

return ReferralService
