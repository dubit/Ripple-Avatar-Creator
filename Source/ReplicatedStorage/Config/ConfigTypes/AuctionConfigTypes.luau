--!strict
--[[
    AuctionConfigTypes
    Type definitions for auctions of minted UGC for RAW Points. Shared: the
    server runs the rules, the monoliths show them.
]]

export type AuctionConfig = {
    snipeWindow: number, -- seconds: a bid this close to the finish moves it...
    snipeExtend: number, -- ...to this many seconds after the bid
    maxCopies: number, -- copies in one lot (the top this-many bids win)
    claimDistance: number, -- studs from the lot's monolith to claim
    settleInterval: number, -- seconds between checks for finished lots
    publishInterval: number, -- seconds between the auction loop's ticks (keeping, polling)
}

return nil
