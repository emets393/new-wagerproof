# Parlay God

Pro-gated feature that harvests every bettable selection currently backed by a
**perfect streak** (100% hit rate, sample ≥ 3) and assembles them into themed
3–5 leg parlay cards with per-leg odds and a combined price. All client-side —
no server or schema changes.

Now shipped on **two platforms**: iOS (the reference implementation, four
surfaces) and **web** (a pure-TS port of the engine, MLB-only, wired into the
Outliers dashboard). Everything below documents iOS; the web port and its
surfaces are covered in `src/features/parlayGod/README.md` (engine) and
`src/features/outliers/README.md` (the Parlay God + Props Cheats bands on the
`/today-in-sports` page). The web build intentionally ports **MLB only** this
phase for the cross-game rails. NBA, CFB and NFL game details on web have a
same-game card (`src/features/parlayGod/sameGame.ts`) that saves as one Watchlist ticket.

## What qualifies as a leg

A leg is a concrete bet (side + line + odds) whose supporting trend went N-of-N:

- **Team legs** (MLB): from the Outliers MLB bundle — `mlb_team_trends` splits
  (overall / home-away / fav-dog / day-night, plus F5 markets) and H2H
  `matchups`, joined to today's context (a home-split streak only counts if the
  team is home today, etc.). Odds come from `mlb_games_today` +
  `mlb_odds_snapshots` via `OutliersTrendsMLBContext`. A perfect *losing*
  streak becomes a fade leg (back the opponent's ML/RL).
- **Team legs** (NFL): from the Outliers NFL bundle — `nfl_team_trends` splits
  (overall / home-away / fav-dog; markets moneyline / spread / total, plus
  h1_spread / h1_total → the First Half category) and H2H `matchups`, same
  join-to-today rules. Odds come from `nfl_slate_feed` via
  `OutliersTrendsNFLContext`: real ML closes and fully-priced H1 markets; FG
  spread/total juice isn't stored there so those legs price at the standard
  −110 (`nflDefaultJuice`).
- **Prop legs** (MLB): from the props slate (`get_mlb_player_props_l10` RPC) —
  L10 recent form (over or under), day/night split, vs-arm-type split, and
  alternate-line current streaks (deeper gate: ≥ 7 straight).
- **Prop legs** (NFL): from `nfl_slate_props` via PropsStore — L10 recent form
  and vs-opponent, at the close line with consensus prices. Built per-game only
  (slate slate dates would pollute the live rails).

Guards: sample ≥ 3 (`minSample`), juice floor −350 (`oddsFloor`), alternate
lines need a ≥ 7 streak (`altLineMinStreak`). All tunables sit at the top of
`ParlayGodEngine`.

## Streaks are graded AT THE PRICE (fixed 2026-10-04)

A streak leg is a claim that the player **beat the posted prop**, so every game
in the window is graded against the line *that game* was priced at —
`recent_game_log.lines[market]`, or the served O/U letter, both of which
`gen_nfl_player_prop_trends` computes off each game's own T-60 close.

It used to compare raw actuals to **today's** line, which manufactured perfect
streaks wherever a line had since dropped. Calvin Ridley read `10/10` on
receiving yards against a 5.5 line he clears on any catch; at the prices he was
actually posted at he was **5-10**. Across the wk4 board **173 of 540
player-markets (32%) read high** and 5 showed a false perfect run — and those
low-line rows are exactly what a streak harvester surfaces first.

Rules now in force:

- `NFLPropRecentGame.line` carries the per-game line; `cleared` carries the
  per-game grade. `NFLPropMarket.gradeAtPostedPrice` applies the precedence
  (own line → served grade → today's line, which is a fallback, not a hit rate).
- A **push** (actual exactly on that game's line) returns nil: it breaks a run
  and leaves the denominator instead of counting as a miss.
- A recent-form leg requires `l10HistoricalBasisShare == 1.0` — every game in
  the window must have a real basis before the card advertises a streak.
- `miniStrip` colors bars with the same grade the fraction uses, so the strip
  and the "x/y" under it cannot disagree.
- Streak evidence carries its DATE RANGE (`ParlayGodEngine.spanLabel`):
  "Hit in 3 straight — 2024 wk2 to 2025 wk17". `NFLPropRecentGame.season` makes
  that possible. Willis's pass-TD run really was two seasons old, and "3
  straight" on its own reads as current form; a window that spans seasons now
  says so. One season reads "— 2025 wks 6-12"; undated games add nothing.

`nfl_slate_props.recent_games` now ships `{opp, week, actual, line}` too
(`nfl_slate_props_build.prior_week_closes`): the line for week W is the
`close_line` we published on the week-W board, so the strip is self-consistent
with what users saw. About 57% of entries resolve — the rest are weeks no book
posted that market and carry `line: null`. The same build grades its stored
`over_rate_l5` / `over_rate_l10` at the posted price now, which matters because
the **V3 agent prompt builder reads those columns** (`agentGameHelpers.ts`), so
an inflated rate there became a false claim inside a generated pick.

Still check `l10HistoricalBasisShare` before trusting a fraction from any new
source: a partial basis is a blend of "beat the price" and "would clear today's
number", and only the first is a hit rate.

`nfl_player_prop_trends.recent_game_log` carries the current season as of
2026-10-04. It used to advertise `through_season/through_week = (2026, 3)` with
its newest game at **2025 wk22** — zero 2026 entries, because the generator read
only `props_frame.parquet` / `props_rows_extra.parquet` and those backfills end
at 2025. A "last 10 games" strip four weeks into the season was ten bars of last
year, and every hit rate and career-vs-opponent record described 2025.

`current_season_rows()` now adds this season: actuals from
`nfl_player_game_logs`, lines from our own `nfl_slate_props` boards. A game with
no posted line yields no row, so it adds no basis rather than a guess. Verified
on wk4 — 3,059 current-season rows, log by season 2023:1000 2024:1159 2025:3299
2026:1091, players 810 → 886.

⚠ Both this generator and the slate build take the historical line from **our own
published boards**, not from the raw capture. That is deliberate (the capture is
784k rows for three weeks and grows weekly), and it means a week we never built
a board for has no basis at all — it will read as missing, not as a guess.

## Categories

`ParlayGodCategory` — each rail card is one category; every leg on it is
perfect in that dimension: Versus Opponent, Recent Form, Alternate Lines,
Home/Away, Team Form, Fav vs Dog, Day/Night, First 5, First Half (NFL's F5
analog), vs Arm Type. Categories that can't field 3 legs today don't render
(thin days shrink the rail).

Every leg is sport-tagged (`ParlaySport`); tickets carry a `sports` array.
Sports whose slates are concurrently **live** (any game not long started —
6h grace, `ParlayGodEngine.liveSports`) merge into ONE cross-sport card per
category — cross-sport parlays are placeable, and one deep pool beats two thin
cards. A **stale** slate (entirely past dates, e.g. the NFL slate) keeps its
own per-sport card after the merged one, so a merged ticket is never a
fictional bet pairing tonight's games with a months-old slate. The rail header
shows a right-aligned "Supports ⚾🏈" overlapping-icon cluster
(`ParlayGodRail.sports`, fed by `ParlayGodStore.slateSports`/`propsSports` —
sports fielding ≥ 1 ticket), and each card header carries one small sport chip
per contributing sport.

## Assembly rules (`ParlayGodEngine.assemble`)

Greedy best-first (streak depth, then friendlier odds), enforcing: unique
subject, unique (game, subject, bet) — the same fade can qualify via Team Form
AND H2H — max 2 legs per market per card, one leg per game on cross-game
rails, and conflict rules (no Over+Under of the same total; no same-game legs
backing opposite teams). Deterministic: same data in → same parlays out.
Combined odds = product of per-leg decimal odds.

## Surfaces

| Surface | Where | Tickets |
|---|---|---|
| Parlay God rail | Top of Outliers tab (`OutliersTrendsView`), above the market sections | `slateTickets` (cross-game, **game-market legs only** — mirrors the Outliers page's markets) |
| Search section | `SearchView` empty state, below Explore | same `slateTickets` |
| Props Cheats | Home with its Props filter on (`HomePropTools`), under Best Picks | `propsTickets` (prop legs only — the props counterpart to Parlay God) |
| Matchup Parlays | `MLBGameBottomSheet` (after Player Props) and `NFLGameBottomSheet` (after predictions) as a `WidgetCollapsingSection` with a horizontal card scroller | same-game tickets, ≤ 3 cards × ≤ 4 legs |

All surfaces are Pro-gated via `ProContentSection` (blur + tap-to-unlock).
Tapping a card opens `ParlayGodDetailSheet` (expanded legs with evidence +
responsible-gambling note).

`ParlayGodRail` pages one ticket per swipe via `.snappingCardCarousel(inset:)`
(`WagerproofDesign/Modifiers/`), so a card always settles on the host's gutter
(`bleedInset`) with a haptic tick — one behavior for all three rails. The
`MatchupParlaysWidget` scroller inside the game sheets is still free-scrolling.

## Files

- Models: `WagerproofKit/Sources/WagerproofModels/ParlayGod.swift`
- Engine: `WagerproofKit/Sources/WagerproofServices/ParlayGodEngine.swift`
- Store: `WagerproofKit/Sources/WagerproofStores/ParlayGodStore.swift` —
  shell-hoisted in `MainTabView`, fetches the MLB + NFL trends bundles + props
  slate itself (5-min TTL), builds the leg pool off-main, memoizes per-game
  tickets. Each source tolerates the others failing (stale legs of that kind
  are kept for the TTL).
- UI: `Wagerproof/Features/Outliers/Components/ParlayGodCard.swift`
  (`ParlayGodCard`, `ParlayGodRail`, `ParlayGodCardShimmer`,
  `ParlayGodDetailSheet`)
- Tests: `WagerproofKit/Tests/WagerproofStoresTests/ParlayGodEngineTests.swift`
- Reference implementation (validated against live data before the Swift
  port): `.context/parlay_god_demo.py` (gitignored scratch)

## Known constraints

- MLB props carry no opponent-team field in their game log, so Versus Opponent
  is team-markets + NFL-props territory.
- `mlb_team_trends.through_date` lags the season (data-ops job) — team-form
  evidence reflects that snapshot date, same as the Outliers tab.
- NFL *prop* legs stay out of the cross-game rails until the in-season props
  cutover replaces the slate tables; NFL *team* legs are on the rails now —
  as separate tickets while the slate slate is stale, merging into the
  cross-sport cards automatically once the NFL slate has live dates.
- NFL FG spread/total legs price at −110 (real juice isn't in
  `nfl_slate_feed`); ML and H1 legs use real closes.
- NFL team trends also ship `team_total` splits — not yet turned into legs.
