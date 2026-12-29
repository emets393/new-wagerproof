# Task: "Bet this at <book>" buttons that open a prefilled betslip

Build the UI for one-tap betting handoff. A user sees a pick or a game line, taps a
sportsbook button, and lands at that book **with the selection already on their betslip**.

The data is already live. **Do not call The Odds API from the client.** Everything you need
is in one Postgres table, refreshed every 15 minutes by a Render cron.

---

## 1. Where the data is

**Project:** CFB Supabase (`jpxnjuwglavsjbgbasnl`) — use the existing client,
`src/integrations/supabase/college-football-client.ts` (`collegeFootballSupabase`).
Readable with the anon key; RLS allows `anon` and `authenticated`.

**Read `public.betslip_links_live`, never the base table `betslip_links`.** The view
guarantees two things you would otherwise have to remember on every call: **pre-game only**
(a betslip sid dies at kickoff — the book answers a stale link with *"one or more of your
picks are not available"*, which users read as our bug) and **ready links only** (no
`{placeholder}` templates). Columns are identical.

| column | type | notes |
|---|---|---|
| `sport` | text | `nfl` \| `cfb` \| `nba` \| `ncaab` \| `mlb` |
| `game_id` | text | **our** game id — joins directly to the feed `id` and `avatar_picks.game_id` |
| `player` | text | `''` for game lines; the player's name for props |
| `bookmaker_key` | text | `draftkings` \| `fanduel` \| `betmgm` \| `williamhill_us` \| `betrivers` \| `fanatics` |
| `bookmaker_title` | text | display name — `williamhill_us` renders as **Caesars** |
| `market` | text | `h2h` \| `spreads` \| `totals` |
| `selection` | text | `home` \| `away` (h2h/spreads) · `over` \| `under` (totals) |
| `point` | numeric | the spread/total **at the book right now** |
| `price` | integer | american odds right now |
| `link` | text | the prefilled betslip URL |
| `link_is_template` | bool | **generated. `true` = DO NOT OPEN.** See §4 |
| `event_link` | text | the book's event page — optional fallback |
| `commence_time` | timestamptz | rows are pruned 6h after kickoff |
| `updated_at` | timestamptz | last refresh |

Primary key is `(sport, game_id, bookmaker_key, market, selection)`.

**The query — one per game, nothing more:**

```ts
const { data } = await collegeFootballSupabase
  .from('betslip_links_live')     // the VIEW — pre-game + ready links only
  .select('bookmaker_key, bookmaker_title, market, selection, player, point, price, link, updated_at')
  .eq('sport', sport)
  .eq('game_id', String(gameId));
// Game lines are the rows where player === ''. Props are the rows where it is set.
// One fetch per game covers both; filter in memory.
```

Indexed on the PK prefix; the anon key returns a full game in ~130ms. Cache it in React Query
with a ~5 minute stale time, keyed `['betslip', sport, gameId]`. One fetch per game, not per
button — a game returns ~24 rows (4 books × 3 markets × 2 sides).

---

## 2. Mapping a pick to a row

### From an agent pick (`avatar_picks`, on **main**)

`avatar_picks` lives on the main project and `betslip_links` on CFB, so there is no SQL join —
merge in the client by `game_id`, which is identical across both for all five sports
(`2026_16_NYG_DET`, `401874299`, `21718376`, `373274`).

```
bet_type      ->  market
──────────────────────────
'spread'      ->  'spreads'
'moneyline'   ->  'h2h'
'total'       ->  'totals'
'team_total'  ->  NO BUTTON   (market never captured)
'prop'        ->  see "Props" below
```

`pick_selection` is free text and must be parsed for the side:

- **totals** — starts with `Over` → `over`; `Under` → `under`.
- **spreads / h2h** — starts with a team name (`"Atlanta Hawks +1.5"`, `"Belmont ML"`).
  Compare it against the game's `home_team` / `away_team` from the feed to get `home`/`away`.
  Match on the team name only; ignore the trailing number.

### From a game-detail widget

The user is choosing the side in the UI, so you already hold `market` and `selection`.
No parsing.

---

## 3. What to render

```
[ DraftKings   DET -3.5  (-110) ]
```

Show `point` and `price` **from the `betslip_links` row**, not from the pick or the feed —
see §4. Order books consistently (DraftKings, FanDuel, Caesars, Fanatics). Open with
`window.open(link, '_blank', 'noopener,noreferrer')` on web; on native, open in the system
browser so the book's own app-handoff can fire (Fanatics returns an AppsFlyer OneLink that
deep-links straight into their app).

If no row exists for the game → render nothing. No button is the correct state; do not fall
back to a constructed URL (see §5).

---

## 4. Five rules that will bite you

1. **Never open a templated link.** The view already excludes them; this is why. BetMGM returns
   `https://sports.{state}.betmgm.com/...` and BetRivers also needs `{pickType}` and
   `{wagerAmount}`. `sports.{state}.betmgm.com` is not a real host — the user gets a dead
   page. The query in §1 already filters them out; keep that filter. That leaves **four**
   books (DraftKings, FanDuel, Caesars, Fanatics), which is the intended launch set.

2. **`point`/`price` are the book's live numbers, not the pick's.** An agent may have picked
   `DET -3.5` when the book now offers `-4.5`. A betslip link cannot point at a line the book
   no longer offers, so the button must show the book's current number. If it differs from the
   pick's stored line, show the book's number on the button and leave the pick's line in the
   pick card — do not silently imply the user is getting the pick's price.

3. **No links exist for `team_total` or any `1H` selection.** Those markets are never
   captured. `pick_selection` carries halves as text (`"Buffalo Bills 1H -1.5"`,
   `"Over 17.5 1H"`) — detect `1H` and suppress the button. Rendering a full-game button on
   a 1H pick sends the user to the wrong bet. (Props **are** supported — see below.)

4. **A missing game is normal, not a bug.** Rows exist only for games on our own slate.
   NFL week N+1 has no links until the Tuesday slate build; hypothetical CFP bracket matchups
   the books post never get rows at all.

5. **Rows disappear at kickoff**, and the view hides them to the second. Do not cache a link
   across kickoff — set a React Query stale time of ~5 minutes and let it refetch. A link
   that was valid when the page loaded is dead once the game starts.

---

## 5. Delete this code — it is broken

- **`src/utils/betslipLinkGenerator.ts` — delete the whole file.** Its
  `constructDraftKingsLink` / `constructFanDuelLink` / `constructBetMGMLink` / etc.
  interpolate *The Odds API's own UUID* into sportsbook URLs
  (`sportsbook.draftkings.com/event/{oddsApiUuid}`). Those are not DraftKings event ids —
  every one of those links 404s. Only the API-supplied `link` works. Do not keep them as a
  fallback.

- **`src/services/theOddsApi.ts` and `src/services/oddsCache.ts` — delete.** They fetch The
  Odds API *from the browser* using `VITE_THE_ODDS_API_KEY`, which ships inside the Netlify
  bundle where any visitor can read and spend it. `SportsbookButtons` is their only consumer.

- **`src/components/SportsbookButtons.tsx` — rewrite** against the table above. Drop the
  `pickId` / `betslip_links` jsonb write-back entirely; the cron is the cache now.

Once those are gone, `VITE_THE_ODDS_API_KEY` can be removed from the Netlify environment.
(The `editors_picks.betslip_links` jsonb column goes dead — leave it, don't migrate it.)

---

## 6. Where to mount it

Currently the buttons exist **only** on `EditorPickCard` / `EditorPickListItem` (the retired
Editor's Picks surface, still routed at `/free-picks`). Extend to:

- `/games` detail pane — `src/features/games/detail/sections/` per-sport widgets, on the
  spread / total / moneyline rows
- `/agents` split-view detail — agent pick cards, `src/components/agents/split/`
- Outliers board rows

Keep one shared component and one shared hook so all surfaces behave identically.

**Gating is your call, but note the rows are readable signed-out** — RLS deliberately does not
gate them, because the gate belongs in the UI. If betslip buttons should be Pro-only, use the
existing `ProGate` / `useAccessControl`; if they're a free-tier hook, no extra work.

---

## 7. Acceptance criteria

- [ ] Tapping a button on a live NBA/NCAAB/CFB game opens the book with the right side, line and stake field focused
- [ ] No button ever opens a URL containing `{`
- [ ] A `team_total`, `prop`, or `1H` pick renders no button
- [ ] A game with no rows renders no button and logs nothing scary
- [ ] The displayed line/price always matches the row, never the pick's stored line
- [ ] One network request per game, not one per button
- [ ] `grep -r "the-odds-api\|VITE_THE_ODDS_API_KEY" src/` returns nothing

---

## 8. Background, if you want it

- Feed + schema: **PR #252** (`feat/betslip-links`), `research/betslip/README.md`
- The links come from The Odds API's `includeLinks=true`, which is free — it is not in the
  quota cost formula. The cron spends ~43k credits/month of a 5M plan.
- Orientation was the hard part server-side: The Odds API reports home/away *reversed* from
  ours on neutral sites (most of bowl season), so `selection` is derived by matching each
  outcome's own team name, oracle-checked on 18/18 neutral-site bowls. **You can trust
  `selection` = our home/away.**
- One thing to eyeball on first run: DraftKings' URL shape
  (`sportsbook.draftkings.com/?outcomes=0HC87583332P150_1`) returns 403 to `curl`, which is
  bot-blocking rather than a bad link — FanDuel, Caesars and Fanatics all return 200. Confirm
  DK opens correctly in a real browser before launch.

---

## 9. Props

Props live in the **same table and the same query** — they are the rows where
`player !== ''`. NFL, NBA and MLB only (NCAAB and CFB have no prop markets on the board).

Match a prop on **`(market, player, selection)`**:

- `market` is The Odds API key and is **identical to the key our own prop tables use** —
  `player_points`, `player_rebounds`, `player_pass_yds`, `batter_hits`, `pitcher_outs`. No
  translation needed; join on it directly.
- `player` is the name as the book reports it. Match case-insensitively and trim; if your
  surface keys on a player id, map id → name once.
- `selection` is `over` / `under`. Anytime-TD style Yes/No markets are already normalised to
  `over`/`under`, so there is one vocabulary everywhere.

Same rules as game lines apply: show `point`/`price` from the row, and filter
`link_is_template = false`.

**One line per player/market/side.** Where a book posted two lines for the same selection,
the collector kept the one priced closest to standard −110 and dropped the rest, so you will
never get two rows for one key. Alternate ladders are deliberately not available — if a prop
surface shows a ladder, the button should open the main line only.

Ready prop rows as of 2026-12-28: **FanDuel 1,872 · DraftKings 876 · Fanatics 735 ·
Caesars 416**. BetMGM and BetRivers are templated on props too, so the same four-book set.

Surfaces to cover: `/props` (`PropsPage.tsx`), the NBA props board
(`src/features/nbaProps/`), NFL prop matchups (`src/features/nflTools/propMatchups/`), and
the MLB player-props report (`src/features/mlbTools/playerPropsReport/`).

---

## 10. Parlays — DraftKings confirmed, others not

**Verified by hand on 2026-12-29.** Build to this table, not to assumptions:

| Book | Single leg | Parlay | Format |
|---|---|---|---|
| **DraftKings** | ✅ works | ✅ **works** | `?outcomes=<sid1>,<sid2>,...` — comma-joined |
| **FanDuel** | ✅ works | ✅ **works** | `?marketIds=<m1>,<m2>&selectionIds=<s1>,<s2>` — parallel comma lists |
| **Caesars** | ✅ works | ✅ **works** | `/betslip?selectionIds=<s1>,<s2>&dl=betslip` — comma-joined |
| **Fanatics** | ✅ works | ✅ **works** | `deep_link_sub1={"legs":[{eventId,marketId,selectionId},…]}` |

So: **four books support single legs AND parlays AND open the native app.**
Verified by hand on a real device 2026-12-29 across four combinations each —
single game line, single player prop, two-leg parlay, and a cross-sport
line + prop parlay.

| Book | App opens | Slip populates | Ship as |
|---|---|---|---|
| DraftKings | ✅ | ✅ | app + parlays |
| FanDuel | ✅ | ✅ | app + parlays |
| Caesars | ✅ | ✅ | app + parlays |
| Fanatics | ✅ | ✅ | app + parlays |
| BetMGM | app opens but slip is EMPTY | ✅ via browser | **web link only** |
| BetRivers | iOS ❌ (no parsable AASA) / Android ✅ | ✅ | **web link only** |

BetMGM and BetRivers also need the `{state}` field before they can ship at all, so
they are phase 2 — and they ship as web links, not app links. See the rule below
on why that is the right call rather than a compromise.
Do not render a parlay button for a book until its format is in the table above as
a tick — an unverified multi-leg URL fails as "one or more of your picks are not
available", which users read as our bug.

### Building the DraftKings parlay URL

```ts
const url = `https://sportsbook.draftkings.com/?outcomes=${legs.map(l => l.sid).join(',')}`;
```

`sid` is on every row of `betslip_links_live` — game lines and props alike, so a
parlay can mix a spread, a total and a player prop. All legs must be from the same
`bookmaker_key`; there is no cross-book parlay.

### Building the FanDuel parlay URL

FanDuel needs `marketId` as well as `selectionId` per leg. **`sid` is the
selectionId; the marketId must be parsed out of `link`** (FanDuel returns null for
`market_sid`, so there is no column for it):

```ts
// link looks like: .../addToBetslip?marketId=42.631817701&selectionId=550999
const marketIdOf = (link: string) =>
  new URL(link).searchParams.get('marketId');

const url = 'https://sportsbook.fanduel.com/addToBetslip'
  + `?marketIds=${legs.map(l => marketIdOf(l.link)).join(',')}`
  + `&selectionIds=${legs.map(l => l.sid).join(',')}`;
```

⚠ The two lists are paired **positionally**, so they must be the same length and
in the same order. Guard that before building the URL.

**Two formats work; use the plural one above, not repeated params.** FanDuel also
accepts `?marketId=a&selectionId=x&marketId=b&selectionId=y`, but repeated query
parameters are the classic thing CDNs, proxies and HTTP client libraries collapse
to a single value. If any layer ever dedupes them, the slip comes back with legs
**missing rather than empty** — a user could place a parlay that isn't the one
they picked. The plural form carries one value per parameter and cannot be
deduped. Both were verified by hand 2026-12-29.

### Single legs use the stored `link`

Do not build a URL for a one-leg bet. The `link` column is the book's own,
verified working on every book. Construct a URL only for 2+ legs.

### Pricing — label it an ESTIMATE (owner decision 2026-12-29)

`src/features/parlayGod/engine.ts` prices a ticket as the product of decimal odds
(`decimalOdds` → product → `combinedOddsText`). That is exact for **independent**
legs, but `assemble()` also builds SAME-GAME tickets (`uniqueSubjects: false`), and
books reprice correlated legs — normally worse than the naive product. A same-game
ticket will therefore show one payout here and a different one on the book's slip.

**The decision is to keep same-game tickets and present the price as an estimate**,
not to restrict hand-off to one-leg-per-game. So:

- Label the combined price as an estimate wherever it appears — e.g.
  "Est. +265" or "≈ +265", with the book's own price being authoritative.
- Say it once, near the number, in the user's words: the sportsbook sets the final
  price, and same-game legs usually price lower.
- ⛔ Never present a computed parlay price as the price the user will get. The
  betslip is the source of truth; we are showing a projection.
- Cross-game parlays are exact, so an estimate label is conservative there rather
  than wrong — do not build two different treatments.

This matters most on SGPs, where the gap is largest. A user who sees "+265" here
and "+180" on DraftKings should understand why before they tap, not after.

### Reuse, don't rebuild

Parlay God already does leg selection, conflict rules (opposite totals sides,
same-game legs backing different teams) and combined pricing. A multi-select
builder should reuse `assemble()` and `combinedOddsText`. The only new code is
collecting `sid`s from the chosen legs and joining them.

### ⛔ Percent-encode every sid

DraftKings **prop** sids contain a `#`:

```
0QA400422762#2418843037_13L42648Q1935105358Q20
```

In a URL `#` starts the fragment, so everything after it is dropped before the
request is sent. A naively joined DK prop parlay silently loses that leg **and
every leg after it** — the slip comes back short rather than empty, which means a
user could place a parlay they did not choose. Always
`legs.map(l => encodeURIComponent(l.sid)).join(',')`, never raw concatenation.
The stored single-leg `link` is already encoded, so only constructed URLs are at
risk.

### It is an undocumented contract

The Odds API only promises per-outcome links; multi-leg is a URL shape we inferred
and verified by hand. A book can change it without notice and the button fails
silently. If parlays ship, add a health check that opens a known two-leg URL and
alerts on regression.

---

## 11. Opening links on mobile

**Open book links in the SYSTEM browser, never an in-app webview.** The OS then
hands off to the book's app via its universal-link config, and the book's web
betslip is the natural fallback when the app is not installed. Maintaining
per-book app schemes instead means six integrations that break silently.

Read from the books' own published configs:

- **FanDuel** claims `/*` on `sportsbook.fanduel.com`, so `/addToBetslip` opens the
  app. Confirmed working for single legs.
- **Caesars** needed a path fix, now applied server-side. Its AASA does not claim
  the root path, so `/?selectionIds=…` fell through to Safari — but it does claim a
  flat `/betslip` route, and a query string plays no part in path matching. The
  collector now rewrites every Caesars link to
  `/betslip?selectionIds=…&dl=betslip`, which opens the app. **Verified.** Nothing
  for a client to do; the `link` column already carries the app-ready path.
- ⚠ Universal links frequently do not fire from inside an in-app webview. If you
  test by tapping a link in a chat app, a failure may be the webview, not the URL.

### ⛔ The goal is the PICK LANDING, not the app opening

Opening the native app is a means. The product promise is that the user's
selection is on the slip when they arrive. **Where those conflict, the populated
slip wins.**

This is not hypothetical — BetMGM presents exactly that choice (tested 2026-12-29):

| BetMGM link | App opens | Pick on slip |
|---|---|---|
| `/en/sports?options=…` | ❌ falls to Safari | ✅ **yes** |
| `/en/sportsapp/?options=…` | ✅ yes | ❌ **no** |

A user in Safari with their bet loaded can place it. A user in the BetMGM app with
an empty slip has LOST the pick and must rebuild it by hand — strictly worse, while
looking like a success. So BetMGM ships as the web link, and
`/en/sportsapp/` is deliberately NOT used despite being the app-opening path.

Apply the same test to any book added later: if the app-opening variant arrives
empty, prefer the one that carries the bet.

### Android: the SAME links, and no path matching

⛔ **Do not compose Android-specific URLs.** Android App Links use the same https
URLs as iOS universal links. There is one link per selection, full stop.

Every book publishes `/.well-known/assetlinks.json` with
`delegate_permission/common.handle_all_urls` (verified 2026-12-29):

| Book | Android package | Android | iOS |
|---|---|---|---|
| DraftKings | `com.draftkings.sportsbook` | ✅ | ✅ |
| FanDuel | `com.fanduel.sportsbook` | ✅ | ✅ |
| Caesars | `com.williamhill.us.nj.sports` | ✅ | ✅ (after the `/betslip` rewrite) |
| BetMGM (OH) | `com.playmgm.nj.sports` | ✅ | ✅ |
| BetRivers (OH) | `com.rush.oh.ri` | ✅ | ⛔ no AASA — Android + web only |

`handle_all_urls` is **host-wide**, unlike Apple's path-scoped AASA. So the Caesars
root-path problem never existed on Android, and our `/betslip` rewrite is simply
harmless there. One URL satisfies both platforms.

### Per-platform: the difference is HOW you open, not WHAT you open

**Android** (`wagerproof-android-native`) — ask for a non-browser handler first and
fall back:

```kotlin
fun openBetslip(ctx: Context, url: String) {
    val uri = Uri.parse(url)
    // REQUIRE_NON_BROWSER throws if no APP claims the link, which is exactly the
    // signal we want -- it never silently lands the user in Chrome.
    val appIntent = Intent(Intent.ACTION_VIEW, uri).apply {
        addFlags(Intent.FLAG_ACTIVITY_REQUIRE_NON_BROWSER)
    }
    try {
        ctx.startActivity(appIntent)
    } catch (e: ActivityNotFoundException) {
        // App not installed, or the user turned off "Open supported links" for it.
        ctx.startActivity(Intent(Intent.ACTION_VIEW, uri))   // browser
    }
}
```

**iOS** (`wagerproof-ios-native`) — `UIApplication.shared.open(url)`. Pass
`options: [.universalLinksOnly: true]` and handle the `false` completion if you
want app-or-nothing with your own fallback.

⛔ **Never open these in an in-app `WKWebView` / `WebView`.** A webview resolves the
URL itself and the OS never gets the chance to hand off, so the user lands on the
book's web page with the app sitting unopened on the same device. This is the
single most common way to break an otherwise-correct deep link.

**Web** (`src/`) — `window.open(link, '_blank', 'noopener,noreferrer')`. On desktop
it goes to the book's web betslip; nothing can open an app from a desktop browser,
and that is fine. On mobile web the OS may still hand off.

⚠ On Android the user can disable "Open supported links" per app, and on iOS a
prior "open in browser" choice sticks per domain. Neither is something a URL can
override, so the browser fallback must always work.

### Fallback rule — implement this

**Betslip link first, `event_link` second.** If a book's prefilled link fails, or
its format is unverified, open `event_link` instead: the user lands on the right
game at the right book and taps once. `event_link` is on every row. This degrades
gracefully for all four books today and does not depend on reverse-engineering
anyone's app.

### The `{state}` field — now only about BetMGM and BetRivers

Caesars no longer needs it (the `/betslip` rewrite solved app hand-off). A
*"which state do you bet in?"* profile setting would still unlock **BetMGM and
BetRivers**, whose links are literal `{state}` templates — roughly 800 game-line
and 1,200 prop rows currently filtered out of `betslip_links_live`. Worth doing,
no longer urgent, and it should ship alongside a "my sportsbooks" preference so a
card shows one or two buttons instead of four.
