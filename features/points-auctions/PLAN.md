# Points & auctions: PLAN

Worked task by task with `/next-task`. Spec: `features/points-auctions/SPEC.md`.
Branch: `feature/points-auctions`.

### Task 1: The points ledger
- **Status:** [TODO]
- **Why here:** Everything else earns, holds or spends points. Built first, on
  its own, and tested from a Server `execute_luau` before anything shows it.
- **Depends on:** none
- **Refs:** SPEC > Points; SPEC > Replication and storage
- **Acceptance criteria:**
  - `PointsService.credit(userId, source, amount, entryId, ref)` and
    `debit`, `hold(userId, holdId, amount)`, `release(holdId)`,
    `spendHold(holdId, entryId)`: each one `UpdateAsync` on the player's key,
    works whether the player is on this server, another, or offline.
  - The same entry id twice changes nothing (retries are safe).
  - Balance and available never go below 0; a hold bigger than available fails.
  - Older entries move to pages; the newest stay in the player's key.
  - A PointsModel (UserSession) shows the player their balance, held and recent
    entries, refreshed after every change on this server and, through a
    MessagingService nudge, after a change made on another.
- **Associated UI:** none yet.
- **Replication:** server state; the player's own numbers replicated to them.
- **Sub-tasks:**
  - [ ] 1.1 `PointsConfig` (sources and their amounts, page size, recent count).
  - [ ] 1.2 `PointsService` (DataStore `Points`, `UpdateAsync` only).
  - [ ] 1.3 `PointsModel` (UserSession) and the cross-server nudge.
  - [ ] 1.4 Check it from Server `execute_luau`: credit twice with one id,
        overdraw, hold/release/spend, a credit to an offline user.

### Task 2: Earning
- **Status:** [TODO]
- **Why here:** Points need to arrive before there's anything to show or spend.
- **Depends on:** 1
- **Refs:** SPEC > Points; `PurchaseController` (bought items are confirmed
  by Roblox, not the client)
- **Acceptance criteria:**
  - Buying in our shop credits points for the Robux price of each item Roblox
    confirms as newly owned (server-side prices, not the client's), once per
    item.
  - Joining the group credits once ever (checked on join and after the join
    prompt).
  - A new player arriving through a referral link credits the referrer once
    per referred player, ever; not yourself; not an account newer than Q3's
    minimum age.
  - Each is a source in `PointsConfig`; adding a source is config plus one call.
- **Associated UI:** none (seen on monolith 3 in Task 4).
- **Replication:** server only.
- **Sub-tasks:**
  - [ ] 2.1 Purchases (from `PurchaseController`'s confirmed list).
  - [ ] 2.2 Group join.
  - [ ] 2.3 Referrals: `launchData` `referral:<userId>` (the format share
        links already use), first-ever join only.

### Task 3: Monoliths
- **Status:** [TODO]
- **Why here:** The shared way points show up in the world, before any one
  monolith's content.
- **Depends on:** none
- **Refs:** SPEC > The experience; `docs/VIEW_GUIDE.md` (tagged Workspace
  interactables); Mall R&D's Focus
- **Acceptance criteria:**
  - A Workspace model tagged `Monolith` with a `Kind` attribute gets that
    kind's view; a per-player SurfaceGui (in PlayerGui, adorned to the
    monolith) so the same object shows each player their own numbers.
  - A focus prompt moves the camera onto the monolith and opens an overlay;
    moving or Back closes it.
  - Placeholder monoliths (Mall R&D's numbered slabs) placed in our world.
- **Associated UI:** the monolith frame and the focus overlay.
- **Replication:** client-only views of replicated state.
- **Sub-tasks:**
  - [ ] 3.1 The tag-to-view runner and the per-player SurfaceGui.
  - [ ] 3.2 Focus and the overlay.
  - [ ] 3.3 Place the placeholders (Q10).

### Task 4: Link, referrals and points monoliths
- **Status:** [TODO]
- **Depends on:** 1, 2, 3
- **Acceptance criteria:**
  - #1 shows the player's link and QR code (our existing QR generator); focus
    shows the link to copy.
  - #2 shows how many players they've brought and the points earned.
  - #3 shows balance, held, and totals by source; focus shows the history.
- **Sub-tasks:**
  - [ ] 4.1 #1, 4.2 #2, 4.3 #3 and its history overlay.

### Task 5: Auctions (server)
- **Status:** [TODO]
- **Depends on:** 1
- **Refs:** SPEC > Auctions; SPEC > Replication and storage
- **Acceptance criteria:**
  - Staff create, list and cancel lots (slash command, rank 200+).
  - A bid is accepted only if it beats the top bid by the increment and the
    bidder has the points available; it holds them, releases the previous
    leader's hold, and extends the end if it lands in the anti-snipe window.
  - Two servers bidding at once can't both win (MemoryStore `UpdateAsync`).
  - Every server shows a new top bid within about a second (MessagingService).
  - At the end, exactly one server settles: the winner's hold is spent, the
    result saved in the DataStore, everyone else's holds released.
  - Survives a server shutting down mid-auction.
- **Sub-tasks:**
  - [ ] 5.1 `AuctionConfig`, `AuctionService` (lots in DataStore, live state
        in MemoryStore, topic per change).
  - [ ] 5.2 Bidding and holds. 5.3 Settlement. 5.4 Staff commands.
  - [ ] 5.5 Check with two Studio servers (Team Test / multi-client).

### Task 6: Auction monoliths
- **Status:** [TODO]
- **Depends on:** 3, 5
- **Acceptance criteria:**
  - Each case shows the item (spinning model), its name, top bid, minimum next
    bid, your bid, your available points and the countdown; updates live.
  - Its prompt opens a bid panel: the minimum next bid, + increment buttons, Bid.
    Refusals say why (outbid meanwhile, not enough points, ended).
  - Outbid: a toast if you're in the game (Q9).
  - Won: shown on the case and in your history; delivery per Q6.

### Task 7: Analytics and playtest
- **Status:** [TODO]
- **Depends on:** 1-6
- **Acceptance criteria:** the SPEC's events arrive in GA4; a playtest with two
  players across two servers.

## Open questions

Each has a working default (in brackets) so building can start.

- **Q1 Points for Robux.** How many points per Robux spent in our shop? Does a
  purchase through someone's store also earn its owner points (asked at
  Task 17 of milestone 1: none then)? [1 point per Robux; no store reward]
- **Q2 Group join.** How many points? [100, once ever]
- **Q3 Referrals.** How many points per referred player, and what stops alts:
  a minimum account age for the new player, and/or only after they've played a
  while? [50 points; account at least 7 days old; credited on their first-ever
  join]
- **Q4 Auction rules.** Lot length, opening bid, increment (fixed or a
  percentage), anti-snipe window and extension, proxy bidding? [set per lot;
  increment 10 or 5%, whichever is larger; a bid in the last 2 minutes extends
  to 2 minutes; no proxy bidding]
- **Q5 Lots.** One item per lot, or N copies (top N bids win)? How many cases
  at once? [one item per lot; two cases, as in Mall R&D]
- **Q6 Supply and delivery.** The big one. What gets auctioned (our own
  minted UGC?) and how does the winner receive it? Roblox doesn't let a game
  grant a catalogue item for free; the options I know of are: the item is a
  limited sold only in this experience and the winner gets a purchase prompt
  at its floor price (costs them Robux, so not "free UGC"); we transfer it by
  hand; or the prize is something in-game. Needs checking against Roblox's
  current UGC and limited rules before we promise "Free UGC". [results
  recorded; delivery manual until decided]
- **Q7 Lost points.** Can points expire, or be taken back (e.g. a refunded
  purchase, a banned alt's referrals)? [no expiry; staff can debit with a
  reason, as a ledger entry]
- **Q8 History.** How much of the ledger does the player see, and do we need
  the full history kept forever for audit? [player sees the last 50; all kept
  in pages]
- **Q9 HUD.** Anything about points on the HUD (a balance pill, a "+50"
  toast), or strictly in the world? [a toast when points change or you're
  outbid; no permanent HUD]
- **Q10 Placement.** Where do the monoliths go in our world: near spawn, in a
  line, around the plaza? [a short numbered line near spawn, auctions beside it]
- **Q11 What the monoliths show.** Mall R&D's #3 splits Referrals / Rewards /
  Purchases (purchases meaning points spent). [balance, held in bids, then
  totals by source]
- **Q12 Offline notifications.** Tell an outbid player who's left the game
  (Roblox experience notifications, opt-in)? [not this milestone]
