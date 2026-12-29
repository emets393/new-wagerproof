# Betslip deep links

Captures the URLs that open a sportsbook with a selection **already on the betslip**,
and keys them to our own `game_id` so clients can read them straight out of Postgres.

One script, one table, one cron:

```
fetch_betslip_links.py  --->  public.betslip_links   (CFB Supabase, jpxnjuwglavsjbgbasnl)
```

## Why it is server-side

The web app can already call The Odds API directly (`src/services/theOddsApi.ts`), but it
does it with `VITE_THE_ODDS_API_KEY`, which **ships inside the browser bundle** — every
visitor can read it and spend the plan. The iOS and Android apps have no Odds API client
at all. So the key stays on one cron, and all three clients read a table.

It is also just cheaper: the cost is per *refresh*, not per *user*.

## Cost

| | |
|---|---|
| Bulk `/odds` | `[markets] × [regions]` = **3 credits per sport** |
| `includeLinks`, `includeSids` | **free** — not in the quota formula |
| Full run, 5 sports in season | 15 credits |
| At `*/15` | ~43,000/month — **0.9%** of the 5M plan |

Verified 2026-12-28: one call carrying both `includeLinks=true` and `includeSids=true`
returned `x-requests-last: 3`, i.e. exactly `3 markets × 1 region` and nothing for the links.

Sports with no upcoming games are skipped **before** the HTTP call, so the off-season is free.

⛔ **Do not move this to `/v4/sports/{sport}/events/{id}/odds`** to pick up more markets.
That endpoint bills `[markets] × [regions]` *per event*, so the same markets across a
50-game NCAAB board would cost ~150 credits a run instead of 3.

## Which books actually work

Only 6 US books return outcome-level betslip links; the other ~6 return an event page or
nothing, so the script requests only these 6. Measured on a 17-game NFL board, all six
returned links on 102/102 outcomes.

| Book | Link shape | Usable as-is |
|---|---|---|
| DraftKings, FanDuel, Caesars (`williamhill_us`), Fanatics | ready URL | **yes** |
| BetMGM | `sports.{state}.betmgm.com/...` | no — fill `{state}` |
| BetRivers | `{state}.betrivers.com/...coupon={pickType}\|id\|{wagerAmount}` | no — fill 3 placeholders |

`betslip_links.link_is_template` is a generated column that is `true` for exactly those
rows. **Never open a templated link unsubstituted** — `sports.{state}.betmgm.com` is not a
real host.

## Matching games

The join from an Odds API event to our `game_id` is the only hard part. Two rules:

1. **Unordered pair + date.** Odds API `home_team`/`away_team` can be the *opposite* of ours
   on neutral sites, which is most of bowl season. Games are matched on the unordered pair,
   and `selection` is then derived by matching each outcome's own team name against our
   home/away — never by trusting the API's orientation. Oracle-checked 2026-12-28 against
   `cfb_slate_feed.fg_spread_close` on all 18 neutral-site bowls: 18/18 agreed, 0 flipped.
2. **Four-pass name resolution** (`resolve()`): identity → alias table → leading tokens →
   unique mascot. Leading *tokens*, not raw string prefixes: a `startswith` test with a
   4-char floor silently dropped SMU, BYU, USC and LSU — eight bowl games in one run.

Per-sport sources:

| Sport | Slate relation | Alias source |
|---|---|---|
| nfl | `nfl_slate_feed` | none — slate names already *are* Odds API full names |
| cfb | `cfb_slate_feed` | none — leading-token match handles the mascot |
| nba | `nba_input_values_view` | ⚠ `nba_teams_master.oddsapi_full_name` is **NULL for all 30 teams**; NBA rides the mascot pass ("Los Angeles Clippers" → our "LA Clippers") |
| ncaab | `ncaab_predictions` | `ncaab_team_mapping.odds_api_format` |
| mlb | `mlb_games_today` | `mlb_team_mapping.team_name` — **unverified, offseason until March 2027** |

A game we do not have on our slate gets no rows, which is correct: there is nothing to put
a button on. NFL week N+1 therefore has no links until the Tuesday slate build runs.

## Running it

```bash
python3 fetch_betslip_links.py                 # dry run: match rates + credit spend, no writes
python3 fetch_betslip_links.py --sport=ncaab    # one sport
python3 fetch_betslip_links.py --write          # upsert + prune started games
```

The dry run prints every unmatched event, which is the first thing to read when a sport's
buttons go missing.

## Two safety rules in the writer

- **Empty capture never prunes.** If nothing matched anywhere the script returns before the
  DELETE, so a bad API day cannot empty every button on the site.
- **Prune cutoff ends in `Z`, not `+00:00`.** A literal `+` in a PostgREST query string
  decodes to a space and the timestamp parse 400s.

## What the clients read

**`public.betslip_links_live`, never the base table.**

```sql
select bookmaker_key, bookmaker_title, market, selection, point, price, link
from betslip_links_live
where sport = $1 and game_id = $2;
```

The view pins down the two rules a caller would otherwise have to remember:
`commence_time > now()` and `link_is_template = false`.

⛔ **Freshness is a READ-time guarantee, not a cron one.** A betslip sid dies at
kickoff -- the book retires the pre-game market and answers a stale link with
"one or more of your picks are not available", which users read as *our* bug. A
pruner only runs when the cron runs, so between runs the table always holds
started games; on 2026-12-29T01:38Z that was 1,824 rows across 11 games, the
oldest 3h25m past kickoff. The pruner is hygiene. The view is the guarantee.

Indexed by the primary key `(sport, game_id, bookmaker_key, market, selection)`; the anon
key reads a full game in ~130ms.

⚠ `point` and `price` are **the book's current numbers**, not the line the pick was made at.
A betslip link cannot point at a line the book no longer offers, so surfaces must show the
number from this row next to the button rather than the pick's stored line.

---

# Player props

Props land in the **same table**, with `player` set (game lines carry `player = ''`).
The app's prop tables already use The Odds API's own market keys verbatim
(`player_points`, `batter_hits`, `pitcher_outs`), so there is no mapping layer.

```
fetch_betslip_prop_links.py  --->  public.betslip_links   (player <> '')
```

## Only three sports have props

Probed 2026-12-28 through the free `/events` + 1-credit `/markets` endpoints:

| Sport | Player-prop markets on the board |
|---|---|
| NFL, NBA, MLB | full boards |
| **NCAAB** | **zero**, across all 7 US books including DraftKings |
| **CFB** | `player_anytime_td` only, DraftKings + Bovada |

So props are an NFL/NBA/MLB feature. There is no college prop cost question.

## Cost — this one is not free

Props exist only on `/v4/sports/{sport}/events/{id}/odds`, which bills
`[unique markets returned] × [regions]` **per event**. `includeLinks`/`includeSids`
are still free, but the markets are not.

| | measured |
|---|---|
| NBA, 10-game board | **90 credits/run** |
| NFL | **9 credits/game** |
| MLB (11 markets × ~15 games) | ~165/run (unverified, offseason) |
| Hourly, worst in-season overlap | **~190k/month — ~4% of the 5M plan** |

Hourly rather than `*/15`: per-event billing makes a 15-minute cadence four times
the cost for no user-visible benefit on a prop button.

## ⚠ Making props free

`live_props.py` (here), `nba_props_live.py` and `mlb_fetch_player_props.py`
(cfb_automation) **already buy these exact markets every run and discard the
links**. Adding `includeLinks=true&includeSids=true` to those three calls would
make prop links cost nothing and make `fetch_betslip_prop_links.py` redundant.

That is the right end state. It is not done yet because it means editing three
live capture jobs in two repos, where a bad edit costs prop **signals**, not just
buttons. This script buys the data a second time to keep them untouched.

## One trap: duplicate lines

A book can post the same player/market/side at **more than one line** (FanDuel
especially). Since `point` is not in the key, one batch then carries two rows for
one key and PostgREST answers `21000 — ON CONFLICT DO UPDATE command cannot
affect row a second time`. The collector collapses them to the line priced
closest to standard −110 juice. On 2026-12-28 that was 48 of 5,163 rows (0.9%).

## Book coverage on props

Identical split to game lines — the same four books are usable:

| Book | Ready prop rows (2026-12-28) |
|---|---|
| FanDuel | 1,872 |
| DraftKings | 876 |
| Fanatics | 735 |
| Caesars | 416 |
| BetMGM, BetRivers | 0 — templated, same `{state}` problem |

---

# Parlays

✅ **DraftKings parlays WORK** — verified by hand 2026-12-29:
`?outcomes=<sid1>,<sid2>` with comma-joined sids puts every leg on the slip. Legs
may mix game lines and props, but all must come from one bookmaker.

✅ **FanDuel parlays WORK too** — but not with the comma-joined `marketId`/
`selectionId` pair that was tried first. The working form is PLURAL parameter
names with parallel comma lists:
`?marketIds=<m1>,<m2>&selectionIds=<s1>,<s2>`, paired positionally.

FanDuel also accepts repeated singular params
(`?marketId=a&selectionId=x&marketId=b&selectionId=y`), and both were verified by
hand. **Prefer the plural form.** Repeated query parameters are the classic thing
CDNs, proxies and HTTP client libraries collapse to one value; if any layer ever
dedupes them the slip comes back with legs MISSING rather than empty, and a user
could place a parlay that is not the one they picked. One value per parameter
cannot be deduped.

⚠ FanDuel needs the marketId as well as the sid, and returns null for
`market_sid` -- so the marketId has to be parsed out of `link`. That is the one
place a client must read a URL rather than a column.

✅ **Caesars and Fanatics parlays work too.** Caesars takes comma-joined
`selectionIds`; Fanatics takes additional objects in its `legs` array. All four
books were verified by hand on a real device 2026-12-29 across four combinations
each -- single game line, single player prop, two-leg parlay, and a CROSS-SPORT
line + prop parlay. Every one worked, and all four open the native app.

⛔ **Percent-encode every sid when building a multi-leg URL.** DraftKings prop sids
contain a `#` (e.g. `0QA400422762#2418843037_...`), which in a URL starts the
fragment -- everything after it is dropped before the request is sent. A naively
joined DK prop parlay loses that leg AND every leg after it, so the slip comes
back SHORT rather than empty and a user could place a parlay they did not choose.
The stored single-leg `link` is already encoded; only constructed URLs are at
risk.

⚠ This is an UNDOCUMENTED contract. The Odds API only promises per-outcome links;
multi-leg is a URL shape we inferred and confirmed by clicking. A book can change
it without notice and the button fails silently — if parlays ship, add a health
check that opens a known two-leg URL and alerts on regression.

**The Odds API itself has no parlay link and no parlay price.** Links are per *outcome*;
the official deep-links release page documents a single-link fallback chain
(outcome → market → event → homepage) and nothing multi-leg.

What we do have is `sid` on every row — the bookmaker's own outcome id, which the
docs say is there "to construct your own links". The single-leg URL shapes suggest
multi-leg is supported, but **this is unverified**:

| Book | Single-leg shape | Multi-leg outlook |
|---|---|---|
| DraftKings | `?outcomes=<sid>` | param is **plural** and the sid is the entire value — comma-joining is the obvious design |
| Caesars | `?selectionIds=<sid>` | **plural** |
| BetRivers | `?coupon={pickType}\|<sid>\|{wagerAmount}` | has an explicit **pickType** slot (single vs parlay) |
| FanDuel | `addToBetslip?marketId=X&selectionId=Y` | **singular** params — least likely without repeats |

⛔ Not verified in a browser: Chrome's safety restrictions block sportsbook
domains, so this could not be tested from here. Confirm by hand before building
on it — paste a comma-joined two-leg DraftKings URL into a browser and count the
legs on the slip.

⚠ **Pricing caveat if parlays ship.** `parlayGod/engine.ts` prices a ticket as the
product of decimal odds (`combinedOddsText`), which is correct only for
*independent* legs. `assemble()` supports same-game tickets (`uniqueSubjects:
false`), and books reprice correlated same-game legs — usually worse. A same-game
ticket that deep-links to a book will therefore show a different payout at the
book than in our UI. Either restrict parlay hand-off to `onePerGame` tickets or
stop displaying a computed price for same-game ones.

---

# Opening links on mobile (app hand-off)

The `link` The Odds API returns is a **web** URL. Whether it opens the book's APP
is decided by the book's own universal-link config, not by us. Those configs are
public, and checking them beats guessing. Findings 2026-12-29:

| Book | `apple-app-site-association` paths | Consequence |
|---|---|---|
| **FanDuel** | `com.fanduel.sportsbookwrapper` claims **`/*`** | our `/addToBetslip` link SHOULD open the app; if it doesn't, suspect an in-app webview or the app not being installed, not the URL |
| **Caesars** | no root path, but a flat `/betslip` route ("RN Web flat path CXPT-5248"), plus state-scoped `/us/<st>/bet/*` | ✅ FIXED server-side: the collector rewrites `/?selectionIds=…` to `/betslip?selectionIds=…`, which the app claims. Verified. No state needed after all |
| **DraftKings** | 403s automated fetches | unread; confirmed working by hand |
| **Fanatics** | n/a — AppsFlyer OneLink handles routing | app opens reliably; the open question is payload, not routing |

## Android needs no separate links

Android App Links use the SAME https URLs. Every book publishes
`/.well-known/assetlinks.json` with `delegate_permission/common.handle_all_urls`
(verified 2026-12-29): DraftKings `com.draftkings.sportsbook`, FanDuel
`com.fanduel.sportsbook`, Caesars `com.williamhill.us.nj.sports`, BetMGM
`com.playmgm.nj.sports`, BetRivers `com.rush.oh.ri`.

`handle_all_urls` is HOST-wide, unlike Apple's path-scoped AASA -- so the Caesars
root-path problem never existed on Android and the `/betslip` rewrite is merely
harmless there. One URL per selection serves both platforms.

⚠ **BetRivers is the inverse of the usual case: Android ✅, iOS ⛔** (it publishes
assetlinks.json but no parsable apple-app-site-association). It is Android + web
only, not "skip it".

⚠ **Universal links frequently do not fire from inside an in-app browser** (a chat
app's webview). Test mobile hand-off from Safari/Chrome directly, or the result is
a testing artifact rather than a product defect.

**Implication for clients:** open the book link in the SYSTEM browser, never an
in-app webview, and let the OS hand off to the app. The book's web betslip is then
the natural fallback when the app isn't installed. Maintaining per-book app
schemes instead means six integrations that break silently.

## BetMGM / BetRivers, probed for Ohio (2026-12-29)

| Book | Host | App-link config | Verdict |
|---|---|---|---|
| BetMGM | `sports.oh.betmgm.com` 301s its AASA to `www.oh.betmgm.com` | ⛔ claims ONLY `/*/sportsapp/*`, with `{"/": "/*", "exclude": true}` excluding everything else | app opens on `/en/sportsapp/` but the slip arrives EMPTY; `/en/sports` populates but stays in Safari -> **ship the web link** |
| BetRivers | `oh.betrivers.com` (200) | ⛔ **none parsable** -- `.well-known/apple-app-site-association` returns the SPA's HTML | app will NOT open from a web link; web-only |

So filling `{state}` unlocks BetMGM fully and BetRivers for web only. BetRivers
also needs `{pickType}` (`single`) and `{wagerAmount}` (empty or a stake), and its
coupon rides in a URL FRAGMENT (`#event/<id>?coupon=...`), which is a different
shape from every other book.

## The `{state}` dependency — BetMGM and BetRivers only

Caesars turned out NOT to need it: its AASA claims a flat `/betslip` route, so
rewriting the path was enough (see the table above). A "which state do you bet
in?" profile field still unlocks BetMGM and BetRivers, whose links are literal
`{state}` templates -- about 800 game-line and 1,200 prop rows currently filtered
out of the live view. Worth doing, no longer blocking.

## Fanatics: resolved

The empty-slip report did not reproduce once retested with a live board -- single
legs, props and multi-leg all work. The ids were never the problem.

## Fanatics: the ids were right

The empty-slip report was NOT caused by bad ids. The captured triple matches what
the single-leg URL contains exactly (South Carolina −14: event 6176063, market
812754952, selection 1998158624). The payload was structurally correct, so the
cause is elsewhere -- most likely that `pid=share_bet` accepts a single leg only,
or app login/region state. Test the SINGLE-leg Fanatics link before concluding
anything about multi-leg.


---

# ⛔ The goal is the PICK LANDING, not the app opening

Opening the native app is a means; the promise is that the selection is on the slip
when the user arrives. **Where those conflict, the populated slip wins.**

BetMGM forced the question (2026-12-29): `/en/sports?options=...` falls to Safari
but DOES populate, while `/en/sportsapp/?options=...` opens the app and arrives
EMPTY. A user in Safari with their bet loaded can place it; a user in the app with
an empty slip has lost the pick and must rebuild it by hand -- strictly worse while
looking like a success. BetMGM therefore ships as the web link.

## Two ways an app-link check lies to you

Both of these produced confident wrong answers about BetMGM before a human clicked
anything, so verify configs this way:

1. **Fetch with redirects OFF.** Apple does not follow redirects when fetching
   `apple-app-site-association`. `curl -L` happily followed BetMGM's 301 from
   `sports.` to `www.` and validated a file iOS would never see.
2. **Preserve `exclude` rules.** BetMGM's components are
   `[{"/": "/*/sportsapp/*"}, {"/": "/*", "exclude": true}]`. A parser that reads
   only the `/` key sees `/*` and concludes the whole host is claimed, when the
   truth is the exact opposite. The same class of error hid Caesars' `/betslip`
   route behind output truncation.
