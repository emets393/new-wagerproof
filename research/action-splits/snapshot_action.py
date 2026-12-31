#!/usr/bin/env python3
"""Hourly Action Network splits capture -> action_public_splits (CFB Supabase).

NFL, CFB, NBA and NCAAB. Runs in GitHub Actions, NOT on Render: see
.github/workflows/action-splits-hourly.yml. Stdlib only, on purpose — no pip step, so the
job is a 20-second checkout-and-run.

    python3 snapshot_action.py                 every league, current slate, infer season
    python3 snapshot_action.py --league nba
    python3 snapshot_action.py --dry-run       fetch and diff, write nothing

WHY HOURLY, WHEN THE SPLITS BARELY MOVE
---------------------------------------
`bets_*`, `money_*` and the opening line SETTLE — re-reading a finished game returns the
same figures, which is why the research CSV could be rebuilt from hand-pastes at all. The
capture-time columns do not: `away_close`/`home_close`/`*_price` are the best price on the
board AT THE MOMENT YOU LOOK, and `tickets` climbs until kickoff. Those were unrecoverable
history under the manual path, and they are the half that makes a timing study possible:
when the money arrives relative to the move, and what the closing side actually was.

SO THIS TABLE IS A CHANGE LOG, NOT A SNAPSHOT LOG
-------------------------------------------------
An hourly full dump across four leagues would be thousands of rows a day with ~95% of each
one identical to the row before. We insert a row only when something about that game-market
CHANGED since its last stored row. Nothing is lost: consecutive rows bracket every interval
we observed, so the last row before kickoff IS the closing state. ⛔ Do not "fix" this into
an unconditional insert — fetch_event_odds_live.py went OOM on Render in October 2026
because a season-growth table was read whole, and this one would grow far faster.

The diff reads one row per key from `action_public_splits_latest` (a DISTINCT ON view), so
the comparison cost is flat in season length rather than linear.

⛔ THE KEY IS (game_id, market)
------------------------------
Action Network's own game id, not the team names and not the week. Football is keyed by week
and basketball has no week at all (`week` comes back null), and two NBA teams meet several
times a season — a name-and-week key silently collapses different games into one row. The
football CSV path still matches names fuzzily because the hand-pasted era carried no id;
this path has one, so it uses it.

TWO LEAGUE SHAPES, FIVE TRAPS
-----------------------------
Football is WEEK-based (`season=YYYY&week=N`); basketball is DATE-based (`date=YYYYMMDD`,
the ET slate date) and ⛔ the date must be passed ALONE — adding `season=` to a basketball
query returns zero games. We request today and tomorrow ET, because a line is posted the day
before and the pre-tip arc is the whole point of capturing hourly.

⛔ NCAAB needs `division=D1` or the endpoint returns only Action Network's featured board
(~13-18 games a day, no error). Caught 2026-11-13; the log holds featured-only college rows
from Nov 1 to Nov 13. See `get_date`.

⛔ `bookIds` is camelCase and the FULL ten-id list is load-bearing: `book_ids=` returns no
games, and a short list returns games with `markets: {}` — no odds, no splits, NO ERROR.

⛔ Basketball seasons are labelled by START year by Action Network and by END year by every
other piece of basketball work in this repo, so they are shifted +1 on the way in. Football
is unshifted. See `season_shift` below and the note in fetch_nba.py.

FAILING LOUD, WITHOUT CRYING WOLF
---------------------------------
Games on the board with nothing parseable is the `bookIds` failure above, so it exits
non-zero and GitHub emails the owner. Two things are NOT that defect:

  1. A board too far out for any book to have posted a market — real on an NCAAB November
     morning. A game must tip within 36 hours before the emptiness counts at all.
  2. ⛔ A HANDFUL of games on one league's board while the others parse. Every league goes
     through the SAME endpoint, the same `bookIds` list and the same parser, so a
     query-shape regression cannot hit one and spare three — and a board of one or two
     games is no evidence either way. Both have to hold. College basketball went dark for
     the 2026 Christmas break (0 games Dec 24-26, ONE game on the 27th with no book
     posted) and the job failed ~20 consecutive hourly runs while nfl/cfb/nba wrote
     normally every time. Rule 1's 36-hour escape had held it quiet until that lone Dec-27
     game drifted inside the window mid-morning, at which point the alarm fired hourly
     over nothing.

⛔ BOTH CONDITIONS, NOT EITHER. Siblings-parsed alone is not enough: a full 16-game NFL
board that suddenly parses nothing IS a defect even while three other leagues are fine, and
a sibling-only rule downgrades it to a log line nobody reads. So a league is forgiven only
when the board is also small enough to be a genuine off-day (< EMPTY_BOARD_GAMES). A full
board that nobody has priced yet is already covered by rule 1's 36 hours.

The unusable leagues are therefore collected and judged ONLY after every league has run.
Deferring also means one dead league no longer aborts the run before the healthy ones have
captured — it used to exit on the spot, so a broken NFL leg (first in the loop) cost the
other three their capture too. Out of season there are no games at all, and that exits 0.
"""
import argparse
import datetime as dt
import json
import os
import sys
import urllib.error
import urllib.request
from zoneinfo import ZoneInfo

from fetch_action import (API, BOOK_IDS, CONSENSUS, UA, fetch_json, get,
                           rows_for_game)


TABLE = "action_public_splits"
VIEW = "action_public_splits_latest"
DEFAULT_URL = "https://jpxnjuwglavsjbgbasnl.supabase.co"
ET = ZoneInfo("America/New_York")

# slug on the endpoint -> how to query it and what to store.
#   mode "week": season+week params, `season` as given, week keyed (NFL, CFB)
#   mode "date": date param ALONE, `season` shifted to the END year (NBA, NCAAB)
LEAGUES = {
    "nfl":   {"sport": "nfl",   "mode": "week", "season_shift": 0},
    "ncaaf": {"sport": "cfb",   "mode": "week", "season_shift": 0},
    "nba":   {"sport": "nba",   "mode": "date", "season_shift": 1},
    "ncaab": {"sport": "ncaab", "mode": "date", "season_shift": 1},
}

# attributes of the game, stable between captures — stored, never diffed
ATTR_COLS = ("sport", "season", "week", "slate_date", "start_time", "game_type",
             "away", "home")
# the mutable half: a change in any of these is what earns a new row
VAL_COLS = ("away_open", "home_open", "away_cons", "home_cons",
            "away_cons_price", "home_cons_price",
            "away_close", "away_price", "home_close",
            "home_price", "bets_away", "bets_home", "money_away", "money_home",
            "tickets", "away_move", "home_move", "money_minus_bets_away")


def consensus(game, market):
    """Book 15's own line for one market — ⛔ THE CURRENT LINE, and the only real one here.

    `*_close` is the BEST number across the eight real books, which is a different value per
    side: on a total the over wants the lowest and the under the highest. Reconstructing a
    line by splitting those two gives numbers no book ever posted — a 3.25 spread — because
    it is the centre of the cross-book spread, not a line. Book 15 is Action Network's
    consensus and carries the posted half-point number directly, which is also the book the
    ticket and money percentages come from, so the line and the splits finally agree on
    which line they describe.

    Returns (away, home) as values for spread/total and as PRICES for ml, matching the
    convention `*_open` already uses (on a moneyline the price IS the line).
    """
    api_key = {"spread": "spread", "total": "total", "ml": "moneyline"}[market]
    a_side, h_side = ("over", "under") if market == "total" else ("away", "home")
    ev = (((game.get("markets") or {}).get(CONSENSUS) or {}).get("event") or {})
    out = {}
    for o in (ev.get(api_key) or []):
        if o.get("side") in (a_side, h_side):
            out[o["side"]] = o
    field = "odds" if market == "ml" else "value"
    a, h = out.get(a_side), out.get(h_side)
    return ((a or {}).get(field), (h or {}).get(field),
            None if market == "ml" else (a or {}).get("odds"),
            None if market == "ml" else (h or {}).get("odds"))

HARD_FAIL_HOURS = 36        # see FAILING LOUD above
# A board this small is a real off-day, not evidence of a defect: a dark holiday slate
# is 0-2 games, while a league whose markets genuinely broke still shows its full board
# (13-88 games here). ⛔ Not a second clock -- unlike HARD_FAIL_HOURS this cannot lapse
# as a tip-off approaches, which is the exact way the old guard started crying wolf.
EMPTY_BOARD_GAMES = 5


def supa():
    """REST base for the CFB project. ⛔ Logs WHICH host it picked, every run.

    The workflow passes `vars.CFB_SUPABASE_URL` and that repo variable is not set, so every
    run so far has quietly used DEFAULT_URL. That is the right project and nothing is
    broken — but a silent fallback is how a later tidy-up of DEFAULT_URL sends the writes
    nowhere with no line in the log to show for it.
    """
    env = os.environ.get("CFB_SUPABASE_URL")
    url = (env or DEFAULT_URL).rstrip("/")
    key = os.environ.get("SUPABASE_SERVICE_KEY")
    if not key:
        sys.exit("SUPABASE_SERVICE_KEY not set")
    print(f"[snapshot] writing to {url}"
          + ("" if env else "   (CFB_SUPABASE_URL unset — built-in default)"))
    return f"{url}/rest/v1", {"apikey": key, "Authorization": f"Bearer {key}",
                              "Content-Type": "application/json"}


def rest(method, path, hdr, body=None, extra=None):
    req = urllib.request.Request(path, method=method,
                                 data=None if body is None else json.dumps(body).encode(),
                                 headers={**hdr, **(extra or {})})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            raw = r.read().decode()
            return json.loads(raw) if raw else None
    except urllib.error.HTTPError as e:
        sys.exit(f"{method} {path.split('/rest/v1/')[-1][:80]} -> "
                 f"{e.code} {e.read().decode()[:300]}")


def get_date(league, day):
    """Basketball: one ET slate date. ⛔ `date` travels ALONE (no `season=`) — see the docstring.

    ⛔ NCAAB needs `division=D1`. Without it the endpoint returns Action Network's FEATURED college
    board only — 13 of 59 games on 2026-11-13, and the feed ran that way from opening night
    (Nov 1) to Nov 13, so `action_public_splits` holds ~15 college games a day for that stretch
    instead of the full Division I slate. With it, every D1 game with a posted market comes back,
    splits included (55 of 59 that day). NBA is unaffected either way; `division=all` is a 400.
    """
    from urllib.parse import urlencode
    params = {"period": "game", "date": f"{day:%Y%m%d}",
              "bookIds": ",".join(str(b) for b in BOOK_IDS)}
    if league == "ncaab":
        params["division"] = "D1"
    # ⛔ Goes through fetch_action.fetch_json for the SHARED transient retry. This used
    # to be its own bare urlopen, so the 2026-12-31 504 fix in get() would have left
    # basketball just as exposed. One retry implementation, both paths.
    q = urlencode(params)
    return fetch_json(f"{API.format(league=league)}?{q}", league)


def f(v):
    """CSV-shaped value ('' for absent) -> float or None, rounded for comparison.

    Rounding is the point: the API hands back 3 and 3.0 interchangeably and a bare string
    compare would log a "change" every hour on a line that never moved.
    """
    if v is None or v == "":
        return None
    return round(float(v), 4)


def current_season(today):
    """Football season label: Aug-Dec is this year, Jan-Jul is last year's season."""
    return today.year if today.month >= 8 else today.year - 1


def parse_games(payload, cfg, season, slate_date):
    """One payload -> {(game_id, market): {attrs + values}}, plus what we skipped."""
    rows, skipped, soonest = {}, 0, None
    for g in payload.get("games") or []:
        gid = g.get("id")
        start = g.get("start_time")
        if start:
            try:
                tip = dt.datetime.fromisoformat(start.replace("Z", "+00:00"))
                soonest = tip if soonest is None else min(soonest, tip)
            except ValueError:
                pass
        # the season label travels in the payload; the CLI value is only a fallback
        gs = g.get("season")
        row_season = int(gs) + cfg["season_shift"] if gs is not None else season
        # basketball has no week and takes its slate day from the `date` we asked for —
        # ⛔ never from slicing start_time, which is UTC and rolls a 7pm ET tip to the
        # next day. Football has a week and we derive its ET date for convenience only.
        day = slate_date
        if day is None and start:
            try:
                day = dt.datetime.fromisoformat(start.replace("Z", "+00:00")) \
                        .astimezone(ET).date()
            except ValueError:
                day = None
        parsed = rows_for_game(g, cfg["sport"], row_season)
        if gid is None:
            skipped += len(parsed)      # unkeyable without an id; never silently stored
            continue
        for r in parsed:
            key = (int(gid), r["market"])
            c_a, c_h, cp_a, cp_h = consensus(g, r["market"])
            rows[key] = {
                "sport": cfg["sport"], "season": row_season,
                "week": r["week"] if r.get("week") not in (None, "") else None,
                "slate_date": day.isoformat() if day else None,
                "start_time": start, "game_type": g.get("type"),
                # ⛔ trim: the feed ships "Army " with a trailing space
                "away": (r["away"] or "").strip(), "home": (r["home"] or "").strip(),
                **{c: f(r[c]) for c in VAL_COLS if c in r},
                "away_cons": f(c_a), "home_cons": f(c_h),
                "away_cons_price": f(cp_a), "home_cons_price": f(cp_h),
            }
    return rows, skipped, soonest


def fetch(league, cfg, season, today):
    """Everything currently on the board for one league."""
    rows, skipped, soonest, games = {}, 0, None, 0
    if cfg["mode"] == "week":
        # ⛔ ASK FOR BOTH SEASON TYPES. seasonType is a FILTER: "reg" returns only
        # regular-season games, so when the regular season ends the football board comes
        # back empty and this capture quietly stops -- no error, no empty-board warning
        # that looks different from an off-day. Measured 2026-12-16:
        #     ncaaf seasonType=reg  -> 1 game   (Army-Navy, 12-12)
        #     ncaaf seasonType=post -> 40 games (12-15 -> 01-03), splits on 120/120 rows
        # which is exactly why action_public_splits held ONE stale CFB game from 12-06 and
        # the public-betting board showed no CFB percentages for ten days. NFL is the same
        # shape and the same trap in January: nfl seasonType=post is 0 games today only
        # because the bracket is not seeded, and it fills with the wildcard round.
        # Safe to union: rows key on (game_id, market) using Action Network's OWN game id,
        # so the two payloads cannot double-count. game_type ("reg"/"post") carries the
        # distinction, which matters because AN labels BOWLS week 15 -- the same week
        # number it gives the last regular week.
        payloads = [(get(league, season, None, st), None)   # week=None -> current week
                    for st in ("reg", "post")]
    else:
        payloads = [(get_date(league, today + dt.timedelta(days=n)),
                     today + dt.timedelta(days=n)) for n in (0, 1)]
    for payload, day in payloads:
        games += len(payload.get("games") or [])
        r, sk, soon = parse_games(payload, cfg, season, day)
        rows.update(r)
        skipped += sk
        if soon is not None:
            soonest = soon if soonest is None else min(soonest, soon)
    return games, rows, skipped, soonest


def stored(base, hdr, keys):
    """Latest stored row per key, for the games we just fetched."""
    if not keys:
        return {}
    ids = sorted({str(k[0]) for k in keys})
    cols = ",".join(("game_id", "market") + VAL_COLS)
    out = {}
    for i in range(0, len(ids), 300):           # keep the URL well inside any limit
        chunk = ",".join(ids[i:i + 300])
        q = f"{base}/{VIEW}?select={cols}&game_id=in.({chunk})&limit=20000"
        for r in rest("GET", q, hdr) or []:
            out[(int(r["game_id"]), r["market"])] = {c: f(r[c]) for c in VAL_COLS}
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--season", type=int, default=None,
                    help="football season label; basketball takes it from the payload")
    ap.add_argument("--league", choices=sorted(LEAGUES), action="append",
                    help="repeatable; default every league")
    ap.add_argument("--dry-run", action="store_true")
    a = ap.parse_args()

    today = dt.datetime.now(ET).date()
    season = a.season or current_season(today)
    leagues = a.league or list(LEAGUES)
    base, hdr = supa()
    now = dt.datetime.now(dt.timezone.utc)
    snap = now.isoformat(timespec="seconds")
    total_new, total_games = 0, 0
    # Leagues whose board had games but nothing parseable, and how many leagues DID
    # parse. Judged against each other after the loop — see the resolution below.
    unusable, usable = [], 0
    # Leagues we could not even REACH. Distinct from `unusable`: that one is about a
    # board we read and could not parse; this one is about never getting a board.
    unreachable = []

    for league in leagues:
        cfg = LEAGUES[league]
        try:
            games, fresh, skipped, soonest = fetch(league, cfg, season, today)
        except Exception as e:
            # ⛔ ONE LEAGUE'S UPSTREAM FAILURE MUST NOT COST THE OTHERS THEIR CAPTURE.
            # fetch_action.get() already retried transient 5xx/timeouts, so arriving
            # here means it stayed broken. The old code let the exception escape the
            # loop, which on 2026-12-31 lost cfb/nba/ncaab an hour because a 504 landed
            # on the league after nfl. Hold it, let the rest write, resolve below.
            unreachable.append((cfg["sport"], f"{type(e).__name__}: {e}"))
            # ⚠ No attempt count here: a 4xx fails on the FIRST try (see fetch_json),
            # so "after 3 attempts" would be a lie on the most common bad-query case.
            # The retry lines above, when there are any, say how many actually happened.
            print(f"  [{cfg['sport']}] FETCH FAILED — {e}")
            continue
        total_games += games

        if games and not fresh:
            # ⛔ Do NOT exit here. Whether this is a defect depends on the OTHER leagues,
            # which have not all run yet; exiting mid-loop also robbed the healthy leagues
            # of their capture. Hold it and resolve below.
            hrs = (soonest - now).total_seconds() / 3600 if soonest else None
            unusable.append((cfg["sport"], games, hrs))
            continue
        if not fresh:
            print(f"[{cfg['sport']}] nothing on the board — out of season")
            continue

        usable += 1
        have = stored(base, hdr, set(fresh))
        changed = [k for k, v in fresh.items()
                   if have.get(k) != {c: v[c] for c in VAL_COLS}]
        new = [k for k in changed if k not in have]

        if not a.dry_run and changed:
            payload = [dict(fresh[k], game_id=k[0], market=k[1], snap_ts=snap)
                       for k in changed]
            for i in range(0, len(payload), 500):
                rest("POST", f"{base}/{TABLE}", hdr, payload[i:i + 500],
                     {"Prefer": "return=minimal"})
        total_new += len(changed)

        span = sorted({r["week"] for r in fresh.values() if r["week"] is not None}) \
            or sorted({r["slate_date"] for r in fresh.values() if r["slate_date"]})
        print(f"[{cfg['sport']} {season if cfg['mode'] == 'week' else ''} "
              f"{','.join(str(s) for s in span)}] {games} games, {len(fresh)} "
              f"game-markets, {len(changed)} written ({len(new)} new, "
              f"{len(changed) - len(new)} moved)"
              + (f", {skipped} skipped with no game id" if skipped else "")
              + (" [dry run]" if a.dry_run else ""))

    # ⛔ A SMALL BOARD BESIDE HEALTHY LEAGUES IS AN OFF-DAY. ANYTHING ELSE IS A DEFECT.
    # The query is shared, so one league parsing nothing while others parse says nothing
    # about the query -- but only a SMALL board says nothing about the league. Both
    # conditions, never either: see FAILING LOUD for the holiday slate that made the old
    # per-league exit fire ~20 times in a row, and for why siblings-parsed alone would let a
    # broken full board pass as a log line.
    # ⚠ `--league <one>` leaves no sibling to compare against, so a single-league run still
    # fails loudly. That is wanted when probing one league by hand; the schedule runs four.
    # A league we never reached is ALWAYS fatal. There is no off-day exemption for it:
    # an empty board is data ("no games today"), while a 504 is the absence of data, and
    # the two must never be reported the same way.
    fatal = [f"[{sport}] board unreachable — {err}" for sport, err in unreachable]
    for sport, games, hrs in unusable:
        msg = f"[{sport}] {games} games on the board carried NO usable rows"
        if hrs is not None and hrs > HARD_FAIL_HOURS:
            # no book has posted a market yet — normal this far out, not a defect
            print(f"  WARN {msg}; soonest tips in {hrs:.0f}h, no markets posted yet")
        elif usable and games < EMPTY_BOARD_GAMES:
            print(f"  WARN {msg}; under {EMPTY_BOARD_GAMES} games and {usable} other "
                  f"league(s) parsed normally — an off-day board, not a defect")
        else:
            fatal.append(msg)
    if fatal:
        # ⚠ Other leagues MAY have written by now — the exit is deferred, so say what the
        # run actually did instead of the old blanket "Writing nothing."
        sys.exit("⛔ " + "; ".join(fatal) + " — the query is wrong (bookIds?) or the "
                 f"response shape changed. {total_new} rows written from "
                 f"{usable} healthy league(s).")

    print(f"[snapshot] {total_games} games, {total_new} rows -> {TABLE} @ {snap}")


if __name__ == "__main__":
    main()
