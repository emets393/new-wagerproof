"""Pull every CFBD endpoint that has Michigan football data, 1986-2026, to raw JSON.

Raw JSON (not parquet) on purpose: the loader decides columns later, and re-running
skips files that already exist so a rate-limit death just resumes.
Usage: research/.venv/bin/python research/michigan-trivia/pull_cfbd.py
"""
import json, os, sys, time
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "cfb-model"))
import cfbd

TEAM = "Michigan"
YEARS = range(1986, 2027)
RAW = os.path.join(os.path.dirname(__file__), "data", "raw")


def save(kind, name, fetch):
    d = os.path.join(RAW, kind)
    os.makedirs(d, exist_ok=True)
    p = os.path.join(d, f"{name}.json")
    if os.path.exists(p):
        return
    try:
        data = fetch()
    except Exception as e:
        print(f"  ! {kind}/{name}: {str(e)[:120]}")
        return
    json.dump(data, open(p, "w"))
    print(f"  {kind}/{name}: {len(data) if hasattr(data, '__len__') else 1}")
    time.sleep(0.15)


def mich(rows, *keys):
    return [r for r in rows if any(r.get(k) == TEAM for k in keys)]


# One-shot (all-time) endpoints
save("coaches", "all", lambda: cfbd.get("/coaches", team=TEAM))
save("records", "all", lambda: cfbd.get("/records", team=TEAM))
save("teams", "michigan", lambda: [t for t in cfbd.get("/teams") if t.get("school") == TEAM])
save("venues", "all", lambda: cfbd.get("/venues"))

for y in YEARS:
    print(y)
    save("games", y, lambda: cfbd.get("/games", year=y, team=TEAM, seasonType="both"))
    save("team_season_stats", y, lambda: cfbd.get("/stats/season", year=y, team=TEAM))
    save("rankings", y, lambda: cfbd.get("/rankings", year=y, seasonType="both"))
    save("draft", y, lambda: [p for p in cfbd.get("/draft/picks", year=y) if p.get("collegeTeam") == TEAM])
    save("elo", y, lambda: cfbd.get("/ratings/elo", year=y, team=TEAM))
    save("sp", y, lambda: cfbd.get("/ratings/sp", year=y, team=TEAM))
    if y >= 2000:
        save("recruits", y, lambda: cfbd.get("/recruiting/players", year=y, team=TEAM))
        save("recruiting_rank", y, lambda: mich(cfbd.get("/recruiting/teams", year=y), "team"))
    if y >= 2001:
        save("drives", y, lambda: cfbd.get("/drives", year=y, team=TEAM, seasonType="both"))
        # /plays needs a week; regular weeks 1-16 + postseason week 1
        for st, wk in [("regular", w) for w in range(1, 17)] + [("postseason", 1)]:
            save("plays", f"{y}_{st}_{wk}", lambda: cfbd.get("/plays", year=y, team=TEAM, week=wk, seasonType=st))
    if y >= 2004:
        save("game_team_stats", y, lambda: cfbd.get("/games/teams", year=y, team=TEAM, seasonType="both"))
        save("game_player_stats", y, lambda: cfbd.get("/games/players", year=y, team=TEAM, seasonType="both"))
        save("player_season_stats", y, lambda: cfbd.get("/stats/player/season", year=y, team=TEAM, seasonType="both"))
        save("roster", y, lambda: cfbd.get("/roster", year=y, team=TEAM))
    if y >= 2013:
        save("lines", y, lambda: cfbd.get("/lines", year=y, team=TEAM, seasonType="both"))
        save("game_advanced", y, lambda: cfbd.get("/stats/game/advanced", year=y, team=TEAM, seasonType="both"))
        save("player_usage", y, lambda: cfbd.get("/player/usage", year=y, team=TEAM))
        save("player_ppa", y, lambda: cfbd.get("/ppa/players/season", year=y, team=TEAM))
        save("talent", y, lambda: mich(cfbd.get("/talent", year=y), "team", "school"))
    if y >= 2021:
        save("portal", y, lambda: mich(cfbd.get("/player/portal", year=y), "origin", "destination"))
print("done")
