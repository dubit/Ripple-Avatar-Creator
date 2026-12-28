--!strict
--[[
    PointsConfigTypes
    Type definitions for RAW Points: what earns them and how the ledger is
    kept. Shared: the server pays by it, the monoliths show the names.
]]

-- A way to earn (or lose) points. `amount` is fixed points per event, or
-- with `perRobux` points per Robux spent (purchases).
export type Source = {
    label: string, -- shown on the monoliths ("Joined the group")
    amount: number?, -- points each time (once-only sources pay it once ever)
    perRobux: number?, -- points per Robux (purchases)
    maxPerItem: number?, -- most points one bought item can earn (purchases)
    once: boolean?, -- at most once per player, ever
}

export type PointsConfig = {
    name: string, -- what points are called on the monoliths ("RAW Points")
    sources: { [string]: Source }, -- by source id ("purchase", "group", "referral", …)
    groupId: number, -- joining this group earns the "group" source (Ripple, 15288940)
    referralMinAccountAge: number, -- days: a referred account younger than this doesn't count
    recentEntries: number, -- ledger entries kept in the player's own key (newest)
    pageSize: number, -- older entries move to pages this big
}

return nil
