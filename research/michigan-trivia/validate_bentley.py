"""Arithmetic check for a transcribed Bentley stat sheet (see extract_bentley.md).

Per team & category: player rows must sum to the TOTAL row (long = max), rushing
gain - loss = yds, defense solo + ast = tot, and receiving must tie to passing.
Prints FAIL lines; exit 1 if any. Usage: validate_bentley.py FILE.json [FILE.json ...]
"""
import json, sys
from collections import defaultdict

SUM = {"rushing": ["att", "gain", "loss", "yds", "td"], "passing": ["att", "comp", "int", "yds", "td"],
       "receiving": ["rec", "yds", "td"], "punting": ["punts", "yds", "blocked"], "field_goals": ["made", "att"],
       "punt_returns": ["ret", "yds", "td"], "kick_returns": ["ret", "yds", "td"],
       "defense": ["solo", "ast", "tot", "tfl", "sacks", "fum_rec", "ff"], "interceptions": ["int", "yds", "td", "pbu"]}


def check(path):
    d = json.load(open(path))
    fails = []
    rows = defaultdict(list)
    for r in d["rows"]:
        rows[(r["team"], r["category"])].append(r)
        if r["category"] == "rushing" and None not in (r.get("gain"), r.get("loss"), r.get("yds")):
            if r["gain"] - r["loss"] != r["yds"]:
                fails.append(f"{r['team']} rushing {r['name']}: gain-loss {r['gain']}-{r['loss']} != yds {r['yds']}")
        if r["category"] == "defense" and None not in (r.get("solo"), r.get("ast"), r.get("tot")):
            if r["solo"] + r["ast"] != r["tot"]:
                fails.append(f"{r['team']} defense {r['name']}: solo+ast {r['solo']}+{r['ast']} != tot {r['tot']}")
    totals = {(t["team"], t["category"]): t for t in d.get("totals", [])}
    for key, t in totals.items():
        rs = rows.get(key, [])
        for k in SUM.get(key[1], []):
            if t.get(k) is None:
                continue
            s = sum((r.get(k) or 0) for r in rs)
            # defense sacks can be half-sacks; tolerate float noise
            if abs(s - t[k]) > 0.01:
                fails.append(f"{key[0]} {key[1]}.{k}: rows sum {s} != TOTAL {t[k]}")
        if t.get("long") is not None and rs and any(r.get("long") is not None for r in rs):
            m = max((r.get("long") or 0) for r in rs)
            if m != t["long"]:
                fails.append(f"{key[0]} {key[1]}.long: max {m} != TOTAL {t['long']}")
    for key in rows:
        if key not in totals and key[1] not in ("defense",):
            fails.append(f"{key[0]} {key[1]}: no TOTAL row transcribed")
    for team in {k[0] for k in totals}:
        p, rc = totals.get((team, "passing")), totals.get((team, "receiving"))
        if p and rc:
            for a, b in (("yds", "yds"), ("comp", "rec"), ("td", "td")):
                if p.get(a) is not None and rc.get(b) is not None and p[a] != rc[b]:
                    fails.append(f"{team}: passing.{a} {p[a]} != receiving.{b} {rc[b]}")
    return fails


bad = 0
for f in sys.argv[1:]:
    fl = check(f)
    print(f"{'OK  ' if not fl else 'FAIL'} {f} ({len(fl)} issues)")
    for x in fl:
        print("   FAIL", x)
    bad += bool(fl)
sys.exit(1 if bad else 0)
