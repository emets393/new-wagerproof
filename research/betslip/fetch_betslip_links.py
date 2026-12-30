#!/usr/bin/env python3
"""
Betslip deep-link collector -> public.betslip_links (CFB Supabase).

WHAT THIS IS FOR
  A "Bet this at DraftKings" button needs a URL that opens the book with the
  selection ALREADY on the slip. The Odds API returns exactly that as
  outcome.link when includeLinks=true. This script captures those links for all
  five sports and keys them to OUR game_id, so clients do a single indexed read
  (sport, game_id) and never touch The Odds API themselves.

  Why server-side: the web app's VITE_THE_ODDS_API_KEY ships inside the browser
  bundle, so a client-side fetch hands every visitor a spendable key -- and the
  native apps have no Odds API client at all. One cron, one key, five sports.

COST
  includeLinks and includeSids are FREE -- they are not in the quota formula
  (verified 2026-12-28: a call with both returned x-requests-last: 3, i.e. just
  3 markets x 1 region). Bulk /odds costs [markets] x [regions], so this is
  3 credits per sport, 15 per run for all five. At */15 that is ~43k/month,
  ~0.9% of the 5M plan.

  Do NOT "upgrade" this to the per-event endpoint for extra markets: that one
  costs [markets] x [regions] PER EVENT and would multiply this by the slate size.

LINK COVERAGE
  Only 6 US books return outcome-level betslip links; the rest return an event
  page or nothing. Measured on a 17-game NFL board 2026-12-28, the 6 below
  returned 102/102 outcomes. Requesting only those 6 keeps the payload small and
  the rows honest -- a row in this table always means a real betslip link.

ORIENTATION
  home/away from The Odds API can be OPPOSITE ours on neutral sites (bowls in
  particular). So games are matched on the UNORDERED team pair + ET date, and
  `selection` is derived by matching each outcome's own team name against our
  home/away -- never by trusting the API's orientation.
"""
import datetime as dt, json, os, re, sys, time
from pathlib import Path
from collections import Counter, defaultdict

import requests
from requests.adapters import HTTPAdapter
from urllib3.util.retry import Retry as _Retry

_s = requests.Session()
_s.mount("https://", HTTPAdapter(max_retries=_Retry(
    total=3, backoff_factor=2, status_forcelist=[502, 503, 504],
    allowed_methods=["GET", "POST"])))
requests = _s

try:
    from zoneinfo import ZoneInfo
    ET = ZoneInfo("America/New_York")
except Exception:
    ET = dt.timezone(dt.timedelta(hours=-5))

ROOT  = Path(__file__).resolve().parent
WRITE = "--write" in sys.argv
ONLY  = next((a.split("=", 1)[1] for a in sys.argv if a.startswith("--sport=")), None)

SUPA   = "https://jpxnjuwglavsjbgbasnl.supabase.co/rest/v1"
TABLE  = "betslip_links"
MARKETS = "h2h,spreads,totals"
# The only US books that return outcome-level betslip links (measured 2026-12-28).
BOOKS = "draftkings,fanduel,betmgm,williamhill_us,betrivers,fanatics"

# sport -> (odds-api sport key, slate relation, game-id col, date col, alias query)
# `alias` maps an Odds API team name -> the name our slate uses. NFL slate names
# are already Odds API full names ("Detroit Lions"), so it needs no alias table.
SPORTS = {
    "nfl":   dict(key="americanfootball_nfl",   rel="nfl_slate_feed",        gid="game_id", ts="kickoff",        alias=None),
    "cfb":   dict(key="americanfootball_ncaaf", rel="cfb_slate_feed",        gid="game_id", ts="kickoff",        alias=None),
    "nba":   dict(key="basketball_nba",         rel="nba_input_values_view", gid="game_id", ts="game_date",
                  alias=("nba_teams_master",   "oddsapi_full_name", "team_full_name_bdl")),
    "ncaab": dict(key="basketball_ncaab",       rel="ncaab_predictions",     gid="game_id", ts="start_utc",
                  alias=("ncaab_team_mapping", "odds_api_format",   "api_team_name")),
    "mlb":   dict(key="baseball_mlb",           rel="mlb_games_today",       gid="game_pk", ts="official_date",
                  alias=("mlb_team_mapping",   "team_name",         "team")),
}


def _env(name):
    if os.environ.get(name):
        return os.environ[name]
    for line in (ROOT.parent.parent / ".env.local").read_text().splitlines():
        if line.startswith(name + "="):
            return line.split("=", 1)[1].strip().strip('"').strip("'")
    sys.exit(f"{name} not found (env or .env.local)")


def norm(s):
    """Fold a team name to a comparable token: lowercase, alphanumerics only.
    'Texas A&M Aggies' -> 'texasamaggies'."""
    return re.sub(r"[^a-z0-9]", "", (s or "").lower())


def lead_forms(s):
    """Progressive leading-token joins of an Odds API name, longest first.
    'Wake Forest Demon Deacons' -> wakeforestdemondeacons, wakeforestdemon,
    wakeforest, wake.  Matching on TOKEN boundaries (not raw string prefixes) is
    what lets a 3-letter school land safely: 'SMU Mustangs' yields 'smu' as a
    whole token, while a raw startswith(len>=4) test silently dropped SMU, BYU,
    USC and LSU -- eight bowl games on the 2026-12-28 board."""
    toks = [t for t in re.split(r"[^A-Za-z0-9]+", s or "") if t]
    return [norm("".join(toks[:i])) for i in range(len(toks), 0, -1)]


def hdrs(key):
    return {"apikey": key, "Authorization": f"Bearer {key}", "Content-Type": "application/json"}


def slate(sport, cfg, key):
    """Our upcoming games -> {frozenset(normed pair): (game_id, home, away)}.
    Unordered pair because neutral-site orientation disagrees with ours."""
    lo = (dt.datetime.now(dt.timezone.utc) - dt.timedelta(hours=8)).date().isoformat()
    hi = (dt.datetime.now(dt.timezone.utc) + dt.timedelta(days=9)).date().isoformat()
    sel = f"{cfg['gid']},home_team,away_team,{cfg['ts']}"
    if cfg["rel"] == "mlb_games_today":
        sel = f"{cfg['gid']},home_team_name,away_team_name,{cfg['ts']}"
    q = (f"{SUPA}/{cfg['rel']}?select={sel}"
         f"&{cfg['ts']}=gte.{lo}&{cfg['ts']}=lte.{hi}&limit=5000")
    r = requests.get(q, headers=hdrs(key), timeout=60)
    if not r.ok:
        print(f"  [{sport}] slate read failed {r.status_code}: {r.text[:200]}")
        return {}
    out = {}
    for g in r.json():
        h = g.get("home_team") or g.get("home_team_name")
        a = g.get("away_team") or g.get("away_team_name")
        if not (h and a):
            continue
        out[frozenset((norm(h), norm(a)))] = (str(g[cfg["gid"]]), h, a)
    return out


def aliases(cfg, key):
    """{normed Odds API name: our slate name} from the per-sport mapping table."""
    if not cfg["alias"]:
        return {}
    tbl, oc, mc = cfg["alias"]
    r = requests.get(f"{SUPA}/{tbl}?select={oc},{mc}&limit=5000", headers=hdrs(key), timeout=60)
    if not r.ok:
        return {}
    return {norm(row[oc]): row[mc] for row in r.json() if row.get(oc) and row.get(mc)}


def resolve(name, alias, slate_names):
    """Odds API team name -> the normed name our slate uses, or None.

    Four passes, most trustworthy first:
      1. identity          -- NFL slate names ARE Odds API full names
      2. alias table       -- ncaab_team_mapping.odds_api_format etc.
      3. leading tokens    -- college boards append a mascot: 'Georgia Bulldogs'
                              vs our 'Georgia', 'SMU Mustangs' vs our 'SMU'
      4. unique mascot     -- NBA says 'Los Angeles Clippers', we say
                              'LA Clippers'; the mascot disambiguates. Only
                              accepted when exactly ONE slate team ends with it,
                              so it can never silently pick the wrong team.
    nba_teams_master.oddsapi_full_name is NULL for all 30 teams (checked
    2026-12-28), so NBA rides pass 4 -- do not assume that column works."""
    n = norm(name)
    if n in slate_names:
        return n
    if n in alias:
        an = norm(alias[n])
        if an in slate_names:
            return an
    for form in lead_forms(name):
        if form in slate_names:
            return form
    toks = [t for t in re.split(r"[^A-Za-z0-9]+", name or "") if t]
    if toks:
        mascot = norm(toks[-1])
        hits = [s for s in slate_names if s != mascot and s.endswith(mascot) and len(mascot) >= 4]
        if len(hits) == 1:
            return hits[0]
    return None


def app_ready(book, link):
    """Rewrite a book's web link onto a path its APP actually claims.

    ⛔ CAESARS publishes its betslip link at the ROOT path
    (sportsbook.caesars.com/?selectionIds=...), which matches NO pattern in its
    apple-app-site-association -- so iOS hands it to Safari instead of the app,
    while DraftKings/FanDuel/Fanatics all open theirs. Its AASA DOES claim a flat
    "/betslip" route ("RN Web flat path (CXPT-5248): /betslip landing"), and a
    query string plays no part in path matching, so simply moving the path makes
    the same link open the app. Verified by hand 2026-12-29.

    Their one exclude rule is ?dl=retail_mode; ours is dl=betslip, so it stands.

    ⚠ Keep this list SHORT and evidence-based -- each entry is a guess about
    someone else's app config until a human has clicked it. Do not add a book here
    on the strength of its AASA alone.
    """
    if book == "williamhill_us" and "sportsbook.caesars.com/?" in link:
        return link.replace("sportsbook.caesars.com/?", "sportsbook.caesars.com/betslip?", 1)
    return link


def collect(sport, cfg, okey, skey):
    games = slate(sport, cfg, skey)
    if not games:
        print(f"  [{sport}] no upcoming games on our slate — skipping (no API call, 0 credits)")
        return [], {}
    alias = aliases(cfg, skey)
    names = {n for pair in games for n in pair}

    r = requests.get(
        f"https://api.the-odds-api.com/v4/sports/{cfg['key']}/odds",
        params={"apiKey": okey, "regions": "us", "markets": MARKETS, "bookmakers": BOOKS,
                "oddsFormat": "american", "includeLinks": "true", "includeSids": "true"},
        timeout=60)
    cost = r.headers.get("x-requests-last", "?")
    if not r.ok:
        print(f"  [{sport}] odds fetch failed {r.status_code}: {r.text[:200]}")
        return [], {}
    events = r.json()

    rows, unmatched, matched = [], [], 0
    mappings = []
    for ev in events:
        eh, ea = ev.get("home_team"), ev.get("away_team")
        rh = resolve(eh, alias, names)
        ra = resolve(ea, alias, names)
        hit = games.get(frozenset((rh, ra))) if rh and ra else None
        if not hit:
            unmatched.append(f"{ea} @ {eh}")
            continue
        matched += 1
        gid, our_h, our_a = hit
        # Keep a refresh target even for games that have no usable outcomes yet.
        if ev.get("id") and ev.get("commence_time"):
            mappings.append(dict(sport=sport, game_id=gid, oddsapi_event_id=ev["id"],
                                 commence_time=ev["commence_time"]))
        # Which of OUR sides is this Odds API side? Decided by name, not orientation.
        side_of = {norm(eh): ("home" if rh == norm(our_h) else "away"),
                   norm(ea): ("home" if ra == norm(our_h) else "away")}
        for bk in ev.get("bookmakers", []):
            for mk in bk.get("markets", []):
                if mk["key"] not in ("h2h", "spreads", "totals"):
                    continue
                for oc in mk.get("outcomes", []):
                    link = oc.get("link")
                    if not link:          # no betslip link -> no row; a row always means a real link
                        continue
                    if mk["key"] == "totals":
                        selection = (oc.get("name") or "").lower()   # 'over' / 'under'
                        if selection not in ("over", "under"):
                            continue
                    else:
                        selection = side_of.get(norm(oc.get("name")))
                        if not selection:
                            continue
                    rows.append({
                        "sport": sport, "game_id": gid,
                        "bookmaker_key": bk["key"], "bookmaker_title": bk.get("title"),
                        "market": mk["key"], "selection": selection,
                        "point": oc.get("point"), "price": oc.get("price"),
                        "link": app_ready(bk["key"], link), "sid": oc.get("sid"),
                        # ⛔ All THREE ids, not just the outcome. An app betslip
                        # payload needs them: Fanatics' legs[] carries eventId +
                        # marketId + selectionId. Parsing these back out of the
                        # URL string is how the Fanatics slip came up empty.
                        "event_sid": bk.get("sid"), "market_sid": mk.get("sid"),
                        "event_link": bk.get("link"),
                        "oddsapi_event_id": ev["id"],
                        "commence_time": ev.get("commence_time"),
                        "book_last_update": bk.get("last_update"),
                        "updated_at": dt.datetime.now(dt.timezone.utc).isoformat(),
                    })
    stats = dict(slate=len(games), events=len(events), matched=matched,
                 unmatched=unmatched, rows=len(rows), cost=cost, mappings=mappings)
    return rows, stats


def main():
    okey, skey = _env("ODDS_API_KEY"), _env("SUPABASE_SERVICE_KEY")
    total, spend = [], 0
    mappings = []
    for sport, cfg in SPORTS.items():
        if ONLY and sport != ONLY:
            continue
        rows, st = collect(sport, cfg, okey, skey)
        if st:
            mappings.extend(st.get("mappings", []))
            spend += int(st["cost"]) if str(st["cost"]).isdigit() else 0
            print(f"  [{sport}] slate={st['slate']} apiEvents={st['events']} "
                  f"matched={st['matched']} rows={st['rows']} cost={st['cost']}")
            if st["unmatched"]:
                print(f"         UNMATCHED ({len(st['unmatched'])}): {st['unmatched'][:8]}")
        total += rows

    print(f"\n[betslip] {len(total)} rows across "
          f"{len({(r['sport'], r['game_id']) for r in total})} games, {spend} credits spent")
    if not WRITE:
        print("[betslip] dry run — pass --write to upsert")
        if total:
            print(json.dumps(total[0], indent=2))
        return

    if mappings:
        try:
            # Reject ambiguous doubleheaders instead of attaching one game's links to another.
            counts = Counter((m["sport"], m["game_id"]) for m in mappings)
            unique = [m for m in mappings if counts[(m["sport"], m["game_id"])] == 1]
            if unique:
                response = requests.post(f"{SUPA}/betslip_event_map",
                    headers={**hdrs(skey), "Prefer": "resolution=merge-duplicates,return=minimal"},
                    json=unique, timeout=10)
                response.raise_for_status()
        except Exception as error:
            print(f"[betslip] event map unavailable ({type(error).__name__})")

    if not total:
        # Nothing matched anywhere. Upserting nothing is fine; PRUNING on an empty
        # capture is not -- a bad API day would silently empty every button on the
        # site. Bail before the delete. (postgrest-slate-write-laws: never empty a
        # read table before its replacement is known writable.)
        print("[betslip] nothing to write — skipping prune so live links survive")
        return

    for i in range(0, len(total), 500):
        resp = requests.post(
            f"{SUPA}/{TABLE}", headers={**hdrs(skey),
            "Prefer": "resolution=merge-duplicates,return=minimal"},
            json=total[i:i + 500], timeout=90)
        if resp.status_code not in (200, 201, 204):
            sys.exit(f"[write] {resp.status_code} upserting {TABLE}: {resp.text[:500]}")
    print(f"[betslip] upserted {len(total)} rows")

    # Drop links for games that have already started: the book retires the pre-game
    # market at kickoff, so the sid 404s into "one or more of your picks are not
    # available" -- which users read as OUR bug.
    #
    # ⛔ Prune AT KICKOFF, not kickoff + N hours. This was `- 6 hours` until
    # 2026-12-29, meaning a game that started ten minutes ago kept its buttons; the
    # exposure at the moment it was caught was 1,824 rows across 11 games, oldest
    # 3h25m past kickoff. There is no case for a grace window: a started game's
    # pre-game link is dead whether or not we keep the row.
    #
    # ⚠ This is HYGIENE, not the guarantee. A pruner only runs when the cron runs,
    # so between runs the table always holds started games. Clients must read the
    # view public.betslip_links_live, which filters commence_time > now() exactly.
    # ⛔ Ends in 'Z', not '+00:00': a literal '+' in a query string decodes to a
    # space and PostgREST answers 400 on the timestamp parse (hit 2026-12-28).
    cutoff = dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    d = requests.delete(f"{SUPA}/{TABLE}?commence_time=lt.{cutoff}",
                        headers={**hdrs(skey), "Prefer": "return=minimal"}, timeout=60)
    print(f"[betslip] pruned started games (<{cutoff}): HTTP {d.status_code}")


if __name__ == "__main__":
    main()
