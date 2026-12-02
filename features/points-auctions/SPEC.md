# Points & auctions: SPEC

Milestone 3 of three. The experience splits by place: **CaC parity in the HUD**
(milestone 1, `features/cac-adaptation`), **recommendations in the ring**
(milestone 2, `features/recommendations`), and **points and rewards in the
space** (this milestone). See `docs/PROJECT_BRIEF.md`, workstream 2.

The functional reference is the user's Mall R&D place (placeId
111106152558632, code in `refs/roblox-mall-r-and-d`). It's a mock-up of the
experience, not code to carry over: its auctions don't take bids, its points
total is added up on the client, and its server trusts the client. We keep its
shape and rebuild everything in our template, with our code style.

**Expect to change it.** Which monoliths exist, what each shows, and what
earns points will all move once it's playable (user, 2026-12-02). So: what
earns points is a list of sources in config, each monolith is its own view,
and the server rules (ledger, bids, settlement) don't know about either.

## The experience

Monoliths stand in the world, numbered as a sequence the player can follow:

1. **Get your link.** Your personal referral link and its QR code. Its prompt
   focuses the camera on the code and shows the link to copy (Mall R&D's
   Focus).
2. **Share your link.** How many new players your link has brought, and the
   points they earned you.
3. **Your points.** Your balance, what's held in bids, and totals by source.
   Its prompt opens your history: dated rows, newest first.
4. **Auctions** (one case per lot). The item spins inside; the case shows its
   name, the top bid, the minimum next bid, your bid, your available points
   and a countdown. Its prompt opens a bid panel.

Every monolith is the same object for everyone but shows each player their own
numbers. Nothing about points is on the HUD except a small balance when it
changes (open question Q9).

## Points

- Earned from **sources** (config): Robux spent in our shop, joining the
  group, referring a new player. More will be added (user, 2026-12-02), so a
  source is a name, an amount rule and a once-only key, nothing more.
- **Every change is a ledger entry**: id, time, source, amount (+/-), the
  balance after, and a reference (the purchase, the referred user, the
  auction). An entry with an id that's already in the ledger is ignored, so a
  retry can never pay twice.
- **Available = balance - held.** A bid holds points; being outbid releases
  them; winning spends them.
- The server is the only writer. Clients only ever see their own numbers.

## Auctions

- A lot is one item (or N copies, Q5) with a start, an end, an opening bid and
  an increment.
- A bid must be at least the top bid plus the increment (or the opening bid).
  It holds the bidder's points; the previous leader's hold is released.
- A bid in the last minutes extends the end (anti-sniping, Q4).
- When it ends, the leader's held points are spent and the lot is theirs;
  delivery is Q6.
- Lots are created by staff (group rank 200+, like `/onboardingmodel reset`),
  not by players. Mall R&D's Sell form is a staff tool, if anything.

## Replication and storage

- **Points** live in their own DataStore, one key per player, written only with
  `UpdateAsync`. Not through PersistenceService: that writes a whole model with
  `SetAsync` and no session lock, which is fine for outfits and wrong for a
  currency, and points must be creditable from any server (a referrer or an
  outbid bidder may be on another server or offline). The ledger keeps the
  newest entries in the player's key and moves older ones to numbered pages
  (Q8).
- The player's **view of their points** (balance, held, recent entries) is a
  UserSession model the server refreshes; clients read it like any state.
- **Live auction state** (top bid, leader, end) is in MemoryStore (a hash map,
  `UpdateAsync`, atomic across servers), because a DataStore key takes about one
  write every 6 seconds and bidding is bursty. Each change is published on a
  MessagingService topic so every server updates its cases within a second or
  so. Lots and their results are kept in a DataStore (MemoryStore isn't
  durable).
- **Settlement** is claimed once (a MemoryStore flag) by whichever server sees
  the end first; others only display the result.

## Analytics

`points_earned` (source, amount), `points_spent`, `bid_placed`, `bid_outbid`,
`auction_won`, `auction_ended`, `monolith_view` (which one). Feeds the
ledger's audit as well as GA4.

## Out of scope for this milestone

- The final monolith designs (the user's, after it works).
- Players selling to each other.
- Proxy (automatic) bidding, unless Q4 says otherwise.

## Open questions

See `PLAN.md` > Open questions (Q1-Q12). Each has a working default so building
can start.
