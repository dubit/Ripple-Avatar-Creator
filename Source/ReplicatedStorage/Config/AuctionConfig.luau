--!strict
-- REFERENCE COPY. The live module is Studio-authored at
-- ReplicatedStorage.Config.AuctionConfig (configs aren't Rojo-synced in
-- this template — see docs/CONFIG_GUIDE.md). Keep the two in step.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ConfigTypes = ReplicatedStorage:WaitForChild("Config"):WaitForChild("ConfigTypes")
local AuctionConfigTypes = require(ConfigTypes:WaitForChild("AuctionConfigTypes"))

type AuctionConfig = AuctionConfigTypes.AuctionConfig

-- Rules (user, 2026-12-02): the top N bids win and pay their own bid; equal
-- bids, the earlier wins; a bid in the last 2 minutes moves the finish to 2
-- minutes after it.
local config: AuctionConfig = {
	snipeWindow = 120,
	snipeExtend = 120,
	maxCopies = 500,
	claimDistance = 20,
	settleInterval = 5,
	publishInterval = 1,
}

return config
