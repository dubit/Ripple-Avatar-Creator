# Points & auctions: SPEC

Milestone 3 of three. The experience splits by place: **CaC parity in the HUD**
(milestone 1, `features/cac-adaptation`), **recommendations in the ring**
(milestone 2, `features/recommendations`), and **points and rewards in the
space** (this milestone). See `docs/PROJECT_BRIEF.md`, workstream 2.

The functional reference is the user's Mall R&D place (placeId
111106152558632, code in `refs/roblox-mall-r-and-d`). It's a mock-up of the
experience, not code to carry over: its auctions don't take bids, its points
total is added up on the client, and its server trusts the client. We keep its
shape and rebuild everything in our template and code style, with current
Roblox practice for anything new (MemoryStore and MessagingService across
servers, Open Cloud for notifications).

**Expect to change it.** Which monoliths exist, what each shows, where they
stand, and what earns points will all move once it's playable (user,
2026-12-02). So: what earns points is a list of sources in config, each
monolith is its own view, and the server rules (ledger, bids, settlement,
claiming) don't know about either.

## The economy (user, 2026-12-02)

- Points are called **RAW Points**.
- **1 point per Robux** the player spends buying UGC through our game. Simple
  for the player; everything else is balanced around it. (Our share of a sale
  is the seller's 30%; in principle points hand that back.)
- Small rewards for actions: about **25 for an onboarding-style task**
  (joining the group, turning on notifications) and **10 for a successful
  invite**.
- Points are spent only at auctions. Our cost is fixed up front: we mint a lot
  (a dozen to a couple of hundred copies of an item, about 100 Robux each to
  mint) before the auction, so we can never owe more than we minted. The
  winning bids set what a point is worth, and that balances itself.
- Whales (someone with a big following earning lots of referral points) are
  fine: they can win only one copy per lot, so as long as there are few of
  them relative to the copies minted, they don't push the lowest winning bid
  out of reach.
- Points last forever. Staff can take points back, with a reason, as a
  ledger entry (moderation).

## The experience

Monoliths stand in the world. Each one says whose it is: **the player's name
and/or face on it** ("Sean's points", "Sean's share link", "Sean's tasks"),
because the same object shows every player their own numbers.

**No HUD.** Nothing about points goes on the HUD: no balance, no toasts
(user, 2026-12-02). Everything is on the monoliths; detail (history, bidding,
claiming) opens in a window from a monolith's proximity prompt.

Starting set (placeholders, after Mall R&D; the user will rework them):

1. **Your share link.** Your referral link and its QR code; the prompt
   focuses on the code and shows the link to copy.
2. **Your invites.** How many players your link has brought, and the points
   they earned you.
3. **Your tasks.** The one-off point earners (join the group, turn on
   notifications, …), done or not, with their points; doing one from here
   where Roblox gives a prompt for it.
4. **Your points.** Balance, held in bids, and totals by source. Its prompt
   opens the full history, newest first (all of it, paged as you scroll).
5. **Auctions**, one monolith per lot (see below), each with a completed state
   once it ends.

## Auctions (user, 2026-12-02)

- **A lot** is N copies of one item (a limited, redeemable only in this
  experience), with a **finishing time** (not a length), set by staff.
- **Bid any amount** (at least 1, at most your available points). No
  increment, no automatic bidding. One bid per player per lot; you can raise
  it (a raise counts as placed now).
- **The top N bids win.** Equal bids: the earlier one ranks higher. Each winner
  **pays their own bid** (not the lowest winning bid).
- A bid holds its points while it's among the top N; pushed out of the top N,
  the points are released (you can bid again).
- **Anti-sniping:** a bid in the last 2 minutes moves the finish to 2 minutes
  from that bid.
- **A suggested bid** on the bid window, from the top and lowest winning bids,
  the time left and your available points.
- **When it ends**, winners' held points are spent (we're our own escrow), the
  monolith shows its completed state, and each winner can **claim** their copy
  by interacting with it: the server checks they won and haven't claimed, then
  opens Roblox's purchase prompt for the limited.
- Winners can claim for as long as the lot's monolith is in the Workspace.
- Fewer bids than copies: the rest stay unclaimed (staff can rerun them).
- Any number of lots at once, each on its own monolith.

## Notifications (user, 2026-12-02: important)

- We want players to turn on experience notifications. Ask at onboarding; if
  that doesn't happen, ask again when they first bid. Turning them on earns
  the usual task reward (25).
- Tell players **when they're outbid** and **when they win**, even when
  they've left the game, through Roblox experience notifications (Open Cloud,
  sent by the server).
- Roblox's limits: one notification per player per day from an experience;
  the experience needs 100+ visits; the message templates are made in the
  Creator Dashboard. So "you won" outranks "you were outbid" on a given day.

## Replication and storage

- **Points** live in their own DataStore, one key per player, written only with
  `UpdateAsync`. Not through PersistenceService: that writes a whole model with
  `SetAsync` and no session lock, fine for outfits and wrong for a currency,
  and points must be creditable from any server (a referrer or an outbid bidder
  may be elsewhere or offline). Every entry has an id, so a retry can't apply
  twice. The newest entries stay in the player's key; older ones move to
  numbered pages.
- The player's **view of their points** (balance, held, recent entries) is a
  UserSession model the server refreshes; a change made on another server
  nudges this one over MessagingService.
- **Live auction state** (the bids, the finish) is in MemoryStore (a sorted map
  per lot, `UpdateAsync`, atomic across servers), because a DataStore key takes
  about one write every 6 seconds and bidding is bursty. Changes are published
  on a MessagingService topic so every server's monoliths update within a
  second or so. Lots, final results and claims are kept in a DataStore
  (MemoryStore isn't durable).
- **Settlement** is claimed once (a MemoryStore flag) by whichever server sees
  the finish first.

## Analytics

`points_earned` (source, amount), `points_spent`, `bid_placed` (amount, rank),
`bid_outbid`, `auction_won`, `auction_ended` (lot, copies, bids, lowest and
top winning bid), `item_claimed`, `notifications_prompted`,
`monolith_prompt` (which). The lowest winning bid per lot is the number that
tells us what a point is worth.

## Out of scope for this milestone

- The final monolith designs and their placement (the user's, once it works).
- Players selling or trading.
- Automatic (proxy) bidding.

## Open questions

See `PLAN.md` > Open questions.
