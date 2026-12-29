#!/usr/bin/env python3
"""
PLAYER-PROP betslip deep links -> public.betslip_links (player <> '').

Companion to fetch_betslip_links.py, which does game lines. Same table, same
client query shape; this fills the `player` column.

WHY A SECOND SCRIPT, AND WHY IT COSTS MONEY
  Props only exist on the PER-EVENT endpoint, which bills
  [unique markets returned] x [regions] PER EVENT -- unlike the bulk /odds call,
  its cost scales with the slate. includeLinks/includeSids are still free
  (verified: a 4-market event call returned x-requests-last: 4), but the markets
  themselves are not.

  ⚠ The three production prop crons (live_props.py here, nba_props_live.py and
  mlb_fetch_player_props.py in cfb_automation) ALREADY buy these exact markets
  every run and throw the links away. Teaching them includeLinks=true would make
  prop links completely free and make this script redundant. That is the right
  end state; it is not done here because it means editing three live capture
  jobs in two repos, and a bad edit there costs prop SIGNALS, not just buttons.
  This script buys the data a second time to keep those jobs untouched.
  See research/betslip/README.md "Making props free".

ONLY THREE SPORTS HAVE PROPS
  Probed 2026-12-28 via the free /events + /markets endpoints: NCAAB returns
  ZERO player-prop markets across all 7 US books, and NCAAF returns only
  player_anytime_td (DraftKings, Bovada). So props are an NFL/NBA/MLB feature and
  there is no college prop cost question to answer.

MARKETS mirror what each production prop pipeline captures, so a button exists
for every prop the app actually displays. MLB ALTERNATE ladders are deliberately
excluded -- see the `point` note on the table.
"""
import datetime as dt, json, os, sys
import requests

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from fetch_betslip_links import (_env, hdrs, slate, aliases, resolve, norm,
                                 app_ready, SUPA, TABLE, BOOKS, SPORTS)

WRITE = "--write" in sys.argv
ONLY  = next((a.split("=", 1)[1] for a in sys.argv if a.startswith("--sport=")), None)
LIMIT = int(next((a.split("=", 1)[1] for a in sys.argv if a.startswith("--max-events=")), "0"))

# Market lists mirror the production prop captures exactly:
#   nfl -> research/nfl-extreme-outcomes/live_props.py
#   nba -> cfb_automation/scripts/cfb/nba_props_live.py
#   mlb -> cfb_automation/scripts/mlb/mlb_fetch_player_props.py (STANDARD only)
PROP_MARKETS = {
    "nfl": ("player_pass_tds,player_pass_yds,player_receptions,player_reception_yds,"
            "player_rush_yds,player_anytime_td,player_pass_attempts,player_rush_attempts,"
            "player_pass_completions"),
    "nba": ("player_points,player_rebounds,player_assists,player_threes,player_blocks,"
            "player_steals,player_points_rebounds_assists,player_points_rebounds,"
            "player_points_assists,player_rebounds_assists"),
    "mlb": ("batter_home_runs,batter_hits,batter_total_bases,batter_rbis,"
            "batter_hits_runs_rbis,batter_walks,batter_strikeouts,pitcher_strikeouts,"
            "pitcher_hits_allowed,pitcher_walks,pitcher_outs"),
}


def collect(sport, okey, skey):
    cfg = SPORTS[sport]
    games = slate(sport, cfg, skey)
    if not games:
        print(f"  [{sport}] no upcoming games on our slate — skipped, 0 credits")
        return [], 0
    alias = aliases(cfg, skey)
    names = {n for pair in games for n in pair}

    # /events is FREE -- resolve the whole board to our game_ids before spending
    # a single credit, so we never buy props for a game we cannot attach to.
    ev = requests.get(f"https://api.the-odds-api.com/v4/sports/{cfg['key']}/events",
                      params={"apiKey": okey}, timeout=60)
    if not ev.ok:
        print(f"  [{sport}] /events failed {ev.status_code}")
        return [], 0

    targets = []
    for e in ev.json():
        rh, ra = resolve(e.get("home_team"), alias, names), resolve(e.get("away_team"), alias, names)
        hit = games.get(frozenset((rh, ra))) if rh and ra else None
        if hit:
            targets.append((e, hit))
    if LIMIT:
        targets = targets[:LIMIT]
    print(f"  [{sport}] {len(targets)} of {len(ev.json())} API events matched our slate "
          f"-> up to {len(targets)} per-event calls")

    rows, spend = [], 0
    for e, (gid, our_h, our_a) in targets:
        r = requests.get(
            f"https://api.the-odds-api.com/v4/sports/{cfg['key']}/events/{e['id']}/odds",
            params={"apiKey": okey, "regions": "us", "markets": PROP_MARKETS[sport],
                    "bookmakers": BOOKS, "oddsFormat": "american",
                    "includeLinks": "true", "includeSids": "true"}, timeout=60)
        last = r.headers.get("x-requests-last", "0")
        spend += int(last) if str(last).isdigit() else 0
        if not r.ok:
            # A single event failing must not abandon the rest of the board.
            print(f"    [{sport}] event {e['id']} {r.status_code}: {r.text[:120]}")
            continue
        d = r.json()
        for bk in d.get("bookmakers", []):
            for mk in bk.get("markets", []):
                for oc in mk.get("outcomes", []):
                    link, player = oc.get("link"), (oc.get("description") or "").strip()
                    # No link or no player name -> no row. A prop button with no
                    # player attached cannot be matched to anything on the board.
                    if not link or not player:
                        continue
                    sel = (oc.get("name") or "").lower()
                    if sel not in ("over", "under", "yes", "no"):
                        continue
                    # anytime-TD style markets come back Yes/No; store them as
                    # over/under so clients keep ONE selection vocabulary.
                    sel = {"yes": "over", "no": "under"}.get(sel, sel)
                    rows.append({
                        "sport": sport, "game_id": gid, "player": player,
                        "bookmaker_key": bk["key"], "bookmaker_title": bk.get("title"),
                        "market": mk["key"], "selection": sel,
                        "point": oc.get("point"), "price": oc.get("price"),
                        "link": app_ready(bk["key"], link), "sid": oc.get("sid"),
                        # ⛔ All THREE ids, not just the outcome. An app betslip
                        # payload needs them: Fanatics' legs[] carries eventId +
                        # marketId + selectionId. Parsing these back out of the
                        # URL string is how the Fanatics slip came up empty.
                        "event_sid": bk.get("sid"), "market_sid": mk.get("sid"),
                        "event_link": bk.get("link"),
                        "oddsapi_event_id": e["id"],
                        "commence_time": e.get("commence_time"),
                        "book_last_update": bk.get("last_update"),
                        "updated_at": dt.datetime.now(dt.timezone.utc).isoformat(),
                    })
    return rows, spend


def main():
    okey, skey = _env("ODDS_API_KEY"), _env("SUPABASE_SERVICE_KEY")
    total, spend = [], 0
    for sport in PROP_MARKETS:
        if ONLY and sport != ONLY:
            continue
        rows, cost = collect(sport, okey, skey)
        spend += cost
        if rows:
            print(f"  [{sport}] {len(rows)} prop rows, "
                  f"{len({r['player'] for r in rows})} players, {cost} credits")
        total += rows

    # ⛔ A book can post the SAME player/market/side at more than one line
    # (FanDuel in particular lists a second points line beside the standard one),
    # and `point` is deliberately not in the key -- so one batch can carry two
    # rows for one key and PostgREST answers 21000 "cannot affect row a second
    # time". Collapse to the MAIN line: the one priced closest to standard -110
    # juice, which is what a betslip button should open.
    STD = 1.0 + 100.0 / 110.0            # decimal odds of -110
    def _dec(american):
        if american is None:
            return 999.0
        return 1 + american / 100.0 if american > 0 else 1 + 100.0 / -american
    best, dupes = {}, 0
    for r in total:
        k = (r["sport"], r["game_id"], r["bookmaker_key"], r["market"], r["selection"], r["player"])
        if k in best:
            dupes += 1
            if abs(_dec(r["price"]) - STD) >= abs(_dec(best[k]["price"]) - STD):
                continue
        best[k] = r
    if dupes:
        print(f"  collapsed {dupes} duplicate line(s) to the main line "
              f"({len(total)} -> {len(best)} rows)")
    total = list(best.values())

    print(f"\n[betslip-props] {len(total)} rows, {spend} credits spent")
    if not WRITE:
        print("[betslip-props] dry run — pass --write to upsert")
        if total:
            print(json.dumps(total[0], indent=2))
        return
    if not total:
        print("[betslip-props] nothing to write")
        return

    for i in range(0, len(total), 500):
        resp = requests.post(f"{SUPA}/{TABLE}",
                             headers={**hdrs(skey),
                                      "Prefer": "resolution=merge-duplicates,return=minimal"},
                             json=total[i:i + 500], timeout=90)
        if resp.status_code not in (200, 201, 204):
            sys.exit(f"[write] {resp.status_code} upserting props: {resp.text[:500]}")
    print(f"[betslip-props] upserted {len(total)} rows")
    # Started games are pruned by fetch_betslip_links.py on its own run; props
    # share the table and the same commence_time, so no second pruner is needed.


if __name__ == "__main__":
    main()
