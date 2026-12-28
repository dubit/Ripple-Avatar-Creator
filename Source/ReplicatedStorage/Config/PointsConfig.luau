--!strict
-- REFERENCE COPY. The live module is Studio-authored at
-- ReplicatedStorage.Config.PointsConfig (configs aren't Rojo-synced in
-- this template — see docs/CONFIG_GUIDE.md). Keep the two in step.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ConfigTypes = ReplicatedStorage:WaitForChild("Config"):WaitForChild("ConfigTypes")
local PointsConfigTypes = require(ConfigTypes:WaitForChild("PointsConfigTypes"))

type PointsConfig = PointsConfigTypes.PointsConfig

-- The economy (user, 2026-12-02): 1 point per Robux spent on UGC through
-- the game; everything else is balanced around it (about 25 for a one-off
-- task, 10 for an invite that brings a new player).
local config: PointsConfig = {
	name = "RAW Points",
	sources = {
		purchase = { label = "Purchases", perRobux = 1, maxPerItem = 1000 }, -- maxPerItem: after the 27 Dec 2026 price exploit
		group = { label = "Joined the group", amount = 25, once = true },
		notifications = { label = "Notifications on", amount = 25, once = true },
		referral = { label = "Invites", amount = 10 },
		staff = { label = "Adjustments" }, -- moderation (any amount, with a reason)
		auction = { label = "Auctions" }, -- winning bids spent
	},
	groupId = 15288940,
	referralMinAccountAge = 28,
	recentEntries = 100,
	pageSize = 50,
}

return config
