"""Cross-check built player stats against the official record book (data/rows/mich_records.json).

For every individual game/season/career record from 1986 on whose stat we carry, look for the same
player (by last name) with the same value in our tables. Prints matches/mismatches per list, plus
every mismatch, so transcription or rollup errors surface before load. Run after build_players.py.
"""
import json, os, re
from collections import defaultdict

ROWS = os.path.join(os.path.dirname(__file__), "data", "rows")
rec = json.load(open(os.path.join(ROWS, "mich_records.json")))
games = {g["game_id"]: g for g in json.load(open(os.path.join(ROWS, "mich_games.json")))}
gs = [r for r in json.load(open(os.path.join(ROWS, "mich_player_game_stats.json"))) if r["is_michigan"]]
ss = json.load(open(os.path.join(ROWS, "mich_player_season_stats.json")))

# (record category, stat) -> (our category, column)
MAP = {("rushing", "yards"): ("rushing", "yds"), ("rushing", "attempts"): ("rushing", "att"),
       ("rushing", "touchdowns"): ("rushing", "td"), ("passing", "yards"): ("passing", "yds"),
       ("passing", "completions"): ("passing", "comp"), ("passing", "attempts"): ("passing", "att"),
       ("passing", "touchdowns"): ("passing", "td"), ("receiving", "yards"): ("receiving", "yds"),
       ("receiving", "receptions"): ("receiving", "rec"), ("receiving", "touchdowns"): ("receiving", "td"),
       ("tackles", "tackles"): ("defense", "tot"), ("sacks", "sacks"): ("defense", "sacks"),
       ("tackles_for_loss", "tackles_for_loss"): ("defense", "tfl"),
       ("interceptions", "interceptions"): ("interceptions", "int"),
       ("kicking", "field_goals"): ("field_goals", "made"), ("punting", "punts"): ("punting", "punts")}


def last(name):
    name = re.sub(r"\b(jr|sr|ii|iii|iv)\b\.?", "", (name or "").lower())
    parts = re.split(r"[ .,]+", name.strip(" ."))
    return re.sub(r"[^a-z]", "", parts[-1] if "," not in (name or "") else name.split(",")[0])


def ours_last(r):
    return last(r["player"])


by_season = defaultdict(list)
for r in ss:
    by_season[(r["season"], r["category"])].append(r)
by_game = defaultdict(list)
for r in gs:
    g = games[r["game_id"]]
    by_game[(g["start_date"][:10], r["category"])].append(r)
covered_years = {r["season"] for r in gs} | {r["season"] for r in ss}

stats = defaultdict(lambda: [0, 0])
misses = []
for r in rec:
    if r["who"] != "individual" or (r["category"], r["stat"]) not in MAP or r["value"] is None:
        continue
    cat, col = MAP[(r["category"], r["stat"])]
    if r["scope"] == "season" and r["season"] and r["season"] >= 1986 and r["season"] in covered_years:
        pool = by_season[(r["season"], cat)]
    elif r["scope"] == "game" and r["date"] and r["date"][:4].isdigit() and int(r["date"][:4]) >= 1986:
        d = r["date"][:10]
        pool = by_game.get((d, cat))
        if pool is None:   # CFBD dates are UTC; a night game lands on the next day
            from datetime import date, timedelta
            nxt = (date.fromisoformat(d) + timedelta(days=1)).isoformat()
            pool = by_game.get((nxt, cat))
        if pool is None:
            continue       # no per-game lines for that game (2000-2003, or a missing sheet)
    else:
        continue
    key = (r["scope"], r["category"], r["stat"])
    hit = [p for p in pool if ours_last(p) == last(r["player"])]
    ok = any(p[col] is not None and abs(float(p[col]) - float(r["value"])) < 0.01 for p in hit)
    stats[key][0 if ok else 1] += 1
    if not ok:
        misses.append((r["scope"], r["category"], r["stat"], r["season"] or r["date"], r["player"], r["value"],
                       [(p["player"], p[col], p["source"]) for p in hit] or "player not found"))

for k, (good, bad) in sorted(stats.items()):
    print(f"{k[0]:6s} {k[1]:16s} {k[2]:14s} match {good:3d}  mismatch {bad}")
print(f"\n{len(misses)} mismatches")
for m in misses:
    print("  ", m)
