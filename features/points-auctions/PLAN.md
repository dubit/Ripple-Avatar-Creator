# Points & auctions: PLAN

Worked task by task with `/next-task`. Spec: `features/points-auctions/SPEC.md`.
Branch: `feature/points-auctions`.

Decisions (user, 2026-12-02) are in the SPEC: 1 point per Robux, ~25 per task,
10 per invite, lots of N copies with the top N bids winning and paying their own
bid, finishing times, any bid amount, 2-minute anti-sniping, no HUD, names on
monoliths, notifications in scope.

### Task 1: The points ledger
- **Status:** [BUILT] (2026-12-02; waiting on the user's check)
- **Why here:** Everything else earns, holds or spends points. Built first, on
  its own, and tested from a Server `execute_luau` before anything shows it.
- **Depends on:** none
- **Refs:** SPEC > The economy; SPEC > Replication and storage
- **Acceptance criteria:**
  - `PointsService`: `credit`, `debit` (staff, with a reason), `hold`,
    `release`, `spendHold`; each one `UpdateAsync` on the player's key, working
    whether the player is on this server, another, or offline.
  - The same entry id twice changes nothing.
  - Available (balance - held) never goes below 0; a hold bigger than
    available fails and says so.
  - Older entries move to pages; the newest stay in the player's key; the whole
    history can be read back, newest first, a page at a time.
  - A PointsModel (UserSession) shows the player their balance, held and
    recent entries, refreshed after a change here or (MessagingService nudge)
    on another server.
- **Associated UI:** none yet.
- **Replication:** server state; the player's own numbers replicated to them.
- **Sub-tasks:**
  - [DONE] 1.1 `PointsConfig` (sources and amounts, page size, recent count);
        live copy created in Studio.
  - [DONE] 1.2 `PointsService` (DataStore `Points`, `Points_Studio` in
        Studio, `UpdateAsync` only).
  - [DONE] 1.3 `PointsModel` (UserSession) and the cross-server nudge
        (batched: one message a second at most, up to 80 players each).
  - [DONE] 1.4 Staff adjust: `/pointsmodel adjust <userId> <amount> <reason>`.
  - [DONE] 1.5 Checked from Server `execute_luau` on test ids: a repeated
        entry id is ignored; overdraw, over-hold and over-debit refused;
        hold/raise/release/spend; spend twice ignored; 122 entries -> 72
        recent + 1 page of 50 (oldest first in pages); staff adjust with
        reasons. Not yet seen: the chat command typed by a staff member
        (a scripted SendAsync doesn't trigger TextChatCommands), and a
        player's PointsModel on screen (Task 4).

### Task 2: Earning
- **Status:** [BUILT] (2026-12-02; purchases and the join prompt need the user's check)
- **Depends on:** 1
- **Refs:** SPEC > The economy; `PurchaseController` (items Roblox confirms as
  bought)
- **Acceptance criteria:**
  - Buying UGC in our shop credits 1 point per Robux of each item Roblox
    confirms as newly owned (server-side prices, never the client's), once per
    item.
  - Joining the group credits once ever (the join prompt's result, checked on
    the server with `IsInGroup`; also credited on join if already a member).
  - Turning on notifications credits once ever (see Task 7 for how we can tell).
  - A new player arriving through a player's link credits the referrer once
    per referred player, ever; not yourself; not an account younger than 28 days;
    on the new player's first-ever join.
  - Each is a source in `PointsConfig`; adding one is config plus one call.
- **Sub-tasks:**
  - [DONE] 2.1 Purchases: `PurchaseController` looks up each item's price
        when it opens the prompt (`AvatarService.pricesOf`, Roblox's price;
        a limited's lowest resale), and credits the items Roblox confirms
        ("purchase:<key>", once per item). Not yet seen end to end: it needs
        a real (or Studio test) purchase through the prompt.
  - [DONE] 2.2 Group: `PointsController` checks on join and on
        `CheckGroup` (after the join prompt, Task 4) with `GetGroupsAsync`
        (fresh); entry "group", once ever. Checked: 25 paid on join, once.
  - [DONE] 2.3 Referrals: `ReferralService` on the first-ever join
        (`AvatarService.onFirstJoin`, the join that seeds the look):
        `launchData` `r:<userId>` (new; `LaunchData.referralLink`), else a
        share code's owner, else Roblox's `ReferredByPlayerId`; not
        yourself; account 28+ days. Checked with `TestLaunchData`: paid
        once, a repeat ignored, self ignored.
  - [DONE] 2.4 Notifications (with Task 7.2).

### Task 3: Monoliths
- **Status:** [BUILT] (2026-12-02; waiting on the user's check)
- **Why here:** The shared way everything shows up in the world.
- **Depends on:** none
- **Refs:** SPEC > The experience; `docs/VIEW_GUIDE.md` (tagged Workspace
  interactables); Mall R&D's Focus
- **Acceptance criteria:**
  - A Workspace model tagged `Monolith` with a `Kind` attribute gets that
    kind's view, drawn per player (a SurfaceGui in PlayerGui, adorned to the
    monolith) and headed with the player's name and/or face.
  - A monolith's proximity prompt can open a window (history, bidding,
    claiming); moving away or Back closes it. Nothing on the HUD.
  - Placeholder monoliths in our world (the user moves them).
- **Sub-tasks:**
  - [DONE] 3.1 `views/monoliths/Monoliths` (in Hud's tree): every Model
        tagged `Monolith` with a `Kind` (and optional `Number`) gets a
        SurfaceGui on its PrimaryPart's Front face, through a portal into
        PlayerGui, headed with the player's face and "<Name>'s …"
        (`MonolithFace`). Each kind is its own module in
        `views/monoliths/kinds/`.
  - [DONE] 3.2 A local ProximityPrompt per monolith; windows
        (`MonolithWindow`) over the HUD, closed by the X, a tap outside,
        Back, or walking out of the prompt's range. No camera focus yet.
  - [DONE] 3.3 Placeholders in Studio's Workspace (`Workspace.Monoliths`):
        ShareLink #1, Invites #2, Tasks #3, Points #4, Auction1, Auction2,
        in a line north of spawn (z = -45). The user moves them; Studio
        needs saving.

### Task 4: Share link, invites, tasks and points monoliths
- **Status:** [BUILT] (2026-12-02; seen in Studio: faces, the history
  window; the invite and join-group prompts are Roblox's and need the user)
- **Depends on:** 1, 2, 3
- **Acceptance criteria:**
  - Share link: the player's link and QR code; its window shows the link to
    copy.
  - Invites: players brought and points earned.
  - Tasks: each one-off earner, done or not, with its points; join the group /
    turn on notifications from here.
  - Points: balance, held, totals by source; its window shows the full
    history, newest first, loading older pages as you scroll.

### Task 5: Auctions (server)
- **Status:** [BUILT] (2026-12-02; the claim prompt and two real servers need the user)
- **Depends on:** 1
- **Refs:** SPEC > Auctions; SPEC > Replication and storage
- **Acceptance criteria:**
  - Staff create a lot (item, copies, finishing time, which monolith), list and
    cancel lots (slash command, rank 200+).
  - A bid (or raise) of 1..available is accepted; while in the top N it holds
    its points; a bid pushed out of the top N has its hold released. Equal bids
    rank by time.
  - A bid in the last 2 minutes moves the finish to 2 minutes after it.
  - Two servers bidding at once stay consistent (MemoryStore `UpdateAsync`);
    every server sees a change within about a second (MessagingService).
  - At the finish exactly one server settles: winners' holds spent, results and
    who may claim saved to the DataStore.
  - Claim (as `dubit/vodafone-roblox`'s `UgcFlow`): the client only asks;
    the server checks they won and haven't claimed, that they're at the
    monolith, a fresh `PlayerOwnsAsset` (unknown refuses) and a fresh stock
    check (`GetProductInfo`; unknown counts as sold out), records the claim and
    waits for the save, then calls `MarketplaceService:PromptPurchase` itself.
    One prompt open per player. Ownership confirmed by `PromptPurchaseFinished`,
    a poll and a check on join; a dismissed prompt can be re-offered.
  - Leaks are measured, not blocked: `item_possible_leak` when a player gains a
    lot's item with no server prompt.
  - Survives a server shutting down mid-auction.
- **Sub-tasks:**
  - [DONE] 5.1 `AuctionConfig` (live copy in Studio), `AuctionService`
        (lots, results and claims in DataStore `Auctions`; bids in a
        MemoryStore sorted map per lot; the live finish and the settle lock
        in hash map `AuctionLive`; `Auctions` topic, batched per lot).
        `AuctionsModel` (Server, everyone sees every lot), `BidsModel`
        (UserSession, your side of each lot).
  - [DONE] 5.2 Bidding (`AuctionsController`, remote function
        `AuctionBid`). Checked with simulated bidders: a full lot asks for
        more than the lowest winning bid; an equal later bid doesn't rank;
        the pushed-out bid's hold is released; not enough points refused;
        a raise must beat your own bid; a bid inside the last 2 minutes
        moved the finish to 2 minutes after it.
  - [DONE] 5.3 Settlement: checked on a 2-copy lot with 3 bidders, settled
        by the game's own loop: the two winners paid their own bids, the
        loser kept their points, no holds left.
  - [DONE] 5.4 Claiming (`AuctionClaim`, after vodafone's UgcFlow).
        Checked: too far from the monolith refused; someone who didn't win
        refused; already owned (Chestnut Bun) marked claimed. Not yet seen:
        the purchase prompt itself (needs an item you don't own, and you at
        the keyboard), and a leak report.
  - [DONE] 5.5 Staff commands: `/auctionsmodel create <assetId> <copies>
        <+2h | 2026-12-05T18:00> <monolith>`, `cancel <id>`, `remove <id>`,
        `list`.
  - [ ] 5.6 Two real servers (needs a published test place, or Team Test
        with two players).

### Task 6: Auction monoliths
- **Status:** [BUILT] (2026-12-02; seen in Studio: a live lot, the bid
  window, a bid placed from it (points held, standing shown), a won and
  claimed lot. The item shows as its thumbnail, not a spinning model yet)
- **Depends on:** 3, 5
- **Acceptance criteria:**
  - Live: the item (spinning), its name, copies, top bid, lowest winning bid,
    your bid and rank, your available points, the countdown; updates live.
  - Bid window: a suggested bid, an amount, Bid; refusals say why.
  - Completed: the result; a winner's prompt claims their copy.

### Task 7: Notifications
- **Status:** [IN PROGRESS] (2026-12-02: the opt-in is built; sending waits
  on the user's Creator Dashboard setup)
- **Depends on:** 2, 5
- **Refs:** SPEC > Notifications
- **Acceptance criteria:**
  - The opt-in prompt at onboarding, and again at a first bid if they haven't
    turned them on (Roblox shows it at most once per 30 days).
  - Outbid and won notifications sent from the server through Open Cloud,
    at most one per player per day (won first).
- **Sub-tasks:**
  - [ ] 7.1 Templates in the Creator Dashboard (user), an Open Cloud API key
        as a secret (user).
  - [DONE] 7.2 The prompt (`views/NotificationsPrompt`): 20 s after the
        first ring opens (onboarding's end), from the Tasks monolith, and
        after a bid. Its closing pays the "notifications" source once
        (`PointsController` NotificationsPrompted; Q4). Not yet seen: the
        prompt itself (Roblox's UI) and the points arriving.
  - [ ] 7.3 Sending, with the daily limit in mind.

### Task 8: Analytics and playtest
- **Status:** [TODO]
- **Depends on:** 1-7
- **Acceptance criteria:** the SPEC's events arrive in GA4; a playtest with two
  players on two servers, through a full auction to claiming.

## Open questions

- **Q2 More earners.** What else should earn? Roblox lets us detect: joining
  the group (the join prompt reports it), invites that bring a new player (the
  referral system; one-time rewards recommended), purchases. It gives us no way
  to detect a favourite or an upvote, so we can't reward those. Turning on
  notifications: see Q4.
- **Q4 Rewarding notifications.** Roblox tells us when the opt-in prompt
  closes, not whether they accepted, and won't show it again for 30 days.
  `CanPromptOptInAsync` turning false afterwards could mean "accepted" or
  "dismissed recently". So we may not be able to verify it, and Roblox's
  guidance warns against gating anything on it. Options: reward anyone who
  gets the prompt (cheap, 25 points), or drop that reward. [reward on prompt
  close, once ever; revisit if Roblox adds a result]
- **Q5 Claim gate (settled 2026-12-02, from our own games).** Items are minted
  free, limited, 1 per user, sale location "Experience by Place ID" (our live
  and test places), stock fixed at minting. The server prompts; nothing in code
  can stop a client prompting a free limited itself (vodafone's SPEC cites May
  2026 forum reports that it still works), so we copy vodafone: server-only
  prompts, the checks above, and leak analytics. Residual risks: an exploiter
  taking a copy meant for a winner (stock = winners would make that cost a
  winner their copy: mint a few spare), and once stock sells out a server
  prompt can offer a paid resale copy (the fresh stock check narrows it).

Answered (user, 2026-12-02): points are called **RAW Points**; a referred
player's account must be at least **28 days** old to count; winners can claim
for as long as the lot's monolith is in the Workspace; the number of lots at
once is open ("probably more than 2"): one topic and one MemoryStore map per
lot scale fine to dozens, so the limit is room in the world, not the servers.
Reference games for claiming and group rewards: `dubit/vodafone-roblox`
(`Server/modules/UgcFlow.luau`, `UgcRewardService.luau`, `UgcOwnership.luau`)
and `dubit/WorldGoldCouncil` (`Rewards.server.lua`, `GroupMemberReward.server.lua`),
cloned in `refs/vodafone` and `refs/wgc`.
