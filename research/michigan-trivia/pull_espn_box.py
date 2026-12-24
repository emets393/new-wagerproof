"""ESPN game summaries for Michigan 2001-2003 — the years CFBD has games but no player box scores.

Game ids are the CFBD ids (CFBD reuses ESPN event ids). No defensive tackles in these years.
"""
import json, os, time, requests

HERE = os.path.dirname(__file__)
OUT = os.path.join(HERE, "data", "raw", "espn_summary")
os.makedirs(OUT, exist_ok=True)
for y in (2000, 2001, 2002, 2003):
    for g in json.load(open(os.path.join(HERE, "data", "raw", "games", f"{y}.json"))):
        p = os.path.join(OUT, f"{g['id']}.json")
        if os.path.exists(p):
            continue
        r = requests.get("https://site.api.espn.com/apis/site/v2/sports/football/college-football/summary",
                         params={"event": g["id"]}, headers={"User-Agent": "trivia-research/1.0"}, timeout=60)
        if r.ok and r.json().get("boxscore", {}).get("players"):
            json.dump(r.json(), open(p, "w"))
            print(y, g["id"], "ok")
        time.sleep(0.3)
