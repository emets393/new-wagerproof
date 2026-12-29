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

```sql
select bookmaker_key, bookmaker_title, market, selection, point, price, link
from betslip_links
where sport = $1 and game_id = $2 and link_is_template = false;
```

Indexed by the primary key `(sport, game_id, bookmaker_key, market, selection)`; the anon
key reads a full game in ~130ms.

⚠ `point` and `price` are **the book's current numbers**, not the line the pick was made at.
A betslip link cannot point at a line the book no longer offers, so surfaces must show the
number from this row next to the button rather than the pick's stored line.
