"""NFL careers for Michigan players: nflverse player master (college for everyone, drafted or not) and
season rosters 1987-2026 (team history) -> data/raw/nflverse/. Parsing happens in nfl_careers.py."""
import os, requests

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "data", "raw", "nflverse")
BASE = "https://github.com/nflverse/nflverse-data/releases/download"
os.makedirs(OUT, exist_ok=True)
# season files keep only a player's final status that year; weekly files (2002+) show every team he was on
files = ([("players", "players.csv")] + [("rosters", f"roster_{y}.csv") for y in range(1987, 2027)]
         + [("weekly_rosters", f"roster_weekly_{y}.csv") for y in range(2002, 2027)]
         # game stat lines (1999+): fills roster gaps, e.g. Braylon Edwards' 2011 49ers weeks are missing
         + [("stats_player", f"stats_player_week_{y}.csv") for y in range(1999, 2027)])
for tag, name in files:
    p = os.path.join(OUT, name)
    if os.path.exists(p) and not name.startswith(("players", "roster_2026", "roster_weekly_2026", "stats_player_week_2026")):
        continue
    r = requests.get(f"{BASE}/{tag}/{name}", timeout=120)
    if r.status_code == 200:
        open(p, "wb").write(r.content)
        print(name, len(r.content))
    else:
        print("MISSING", name, r.status_code)
