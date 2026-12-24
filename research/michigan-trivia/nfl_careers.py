"""NFL careers of Michigan players from nflverse (data/raw/nflverse, pulled by pull_nflverse.py).

A season counts for a team when the player was on its roster in a real role: active, reserve/injured,
inactive, PUP, suspended. Practice squad, cuts, free agents and retirees do not: "other NFL teams he
played for" should not list a camp body or a practice-squad week. 2002+ uses weekly rosters (every team
he was on that year); 1987-2001 only has a season file, which keeps his final team and status.
"""
import glob, os
from collections import defaultdict
import pandas as pd

HERE = os.path.dirname(os.path.abspath(__file__))
RAW = os.path.join(HERE, "data", "raw", "nflverse")
COUNTS = {"ACT", "RES", "INA", "PUP", "SUS", "RSN", "RSR", "TRC", "TRD", "TRT", "NON", "EXE"}

# code -> franchise; nflverse reuses codes across eras (STL = Cardinals in 1987, Rams 1995-2001)
def franchise(code, season):
    if code == "BAL" and season <= 1983:
        return "Colts"                       # Baltimore Colts; the Ravens arrive in 1996
    if code in ("ARI", "ARZ", "PHO") or (code == "STL" and season <= 1987):
        return "Cardinals"
    if code in ("STL", "SL", "RAM", "LA"):
        return "Rams"
    if code in ("RAI", "OAK", "LV"):
        return "Raiders"
    if code == "TEN" or (code == "HOU" and season <= 1996):
        return "Titans"
    return {"HOU": "Texans", "HST": "Texans", "BAL": "Ravens", "BLT": "Ravens", "CLE": "Browns", "CLV": "Browns",
            "SD": "Chargers", "LAC": "Chargers", "ATL": "Falcons", "BUF": "Bills", "CAR": "Panthers", "CHI": "Bears",
            "CIN": "Bengals", "DAL": "Cowboys", "DEN": "Broncos", "DET": "Lions", "GB": "Packers", "IND": "Colts",
            "JAX": "Jaguars", "KC": "Chiefs", "MIA": "Dolphins", "MIN": "Vikings", "NE": "Patriots", "NO": "Saints",
            "NYG": "Giants", "NYJ": "Jets", "PHI": "Eagles", "PIT": "Steelers", "SEA": "Seahawks", "SF": "49ers",
            "TB": "Buccaneers", "WAS": "Washington"}[code]


def team_name(fr, season):
    """The team's name that season (1998 Raiders = Oakland Raiders)."""
    city = {"Cardinals": "St. Louis" if season <= 1987 else "Phoenix" if season <= 1993 else "Arizona",
            "Rams": "Los Angeles" if season <= 1994 or season >= 2016 else "St. Louis",
            "Raiders": "Oakland" if season <= 1981 else "Los Angeles" if season <= 1994 else "Oakland" if season <= 2019 else "Las Vegas",
            "Colts": "Baltimore" if season <= 1983 else "Indianapolis",
            "Titans": "Houston" if season <= 1996 else "Tennessee",
            "Chargers": "San Diego" if season <= 2016 else "Los Angeles"}
    if fr == "Titans":
        return f"{city[fr]} {'Oilers' if season <= 1998 else 'Titans'}"
    if fr == "Washington":
        return "Washington Redskins" if season <= 2019 else "Washington Football Team" if season <= 2021 else "Washington Commanders"
    full = {"Falcons": "Atlanta", "Bills": "Buffalo", "Panthers": "Carolina", "Bears": "Chicago", "Bengals": "Cincinnati",
            "Cowboys": "Dallas", "Broncos": "Denver", "Lions": "Detroit", "Packers": "Green Bay", "Colts": "Indianapolis",
            "Jaguars": "Jacksonville", "Chiefs": "Kansas City", "Dolphins": "Miami", "Vikings": "Minnesota",
            "Patriots": "New England", "Saints": "New Orleans", "Giants": "New York", "Jets": "New York",
            "Eagles": "Philadelphia", "Steelers": "Pittsburgh", "Seahawks": "Seattle", "49ers": "San Francisco",
            "Buccaneers": "Tampa Bay", "Ravens": "Baltimore", "Browns": "Cleveland", "Texans": "Houston"}
    return f"{city.get(fr) or full[fr]} {fr}"


def players():
    return pd.read_csv(os.path.join(RAW, "players.csv"), low_memory=False)


def michigan(p):
    """nflverse players who list Michigan among their colleges (transfers print 'Ohio State; Michigan')."""
    return p[p.college_name.fillna("").map(lambda c: "Michigan" in [x.strip() for x in c.split(";")])]


def team_seasons(gsis_ids):
    """{gsis_id: [(season, week, franchise)]}: roster weeks that count, plus any week with a stat line.
    Weeks order a midseason move; 1987-2001 season-file rows sort last (week 99)."""
    ids, out = set(gsis_ids), defaultdict(set)
    for f in sorted(glob.glob(os.path.join(RAW, "*.csv"))):
        b = os.path.basename(f)
        if b.startswith("roster_weekly_"):
            r = pd.read_csv(f, usecols=["season", "week", "team", "status", "gsis_id"], low_memory=False)
            r = r[r.status.isin(COUNTS)]
        elif b.startswith("roster_") and int(b[7:11]) < 2002:
            r = pd.read_csv(f, usecols=["season", "team", "status", "gsis_id"], low_memory=False)
            r = r[r.status.isin(COUNTS)].assign(week=99)   # the season file holds his FINAL team
        elif b.startswith("stats_player_week_"):
            r = pd.read_csv(f, usecols=["season", "week", "team", "player_id"], low_memory=False)
            r = r.rename(columns={"player_id": "gsis_id"})
        else:
            continue
        r = r[r.gsis_id.isin(ids)].dropna(subset=["team"])
        for g, t, s, w in zip(r.gsis_id, r.team, r.season, r.week):
            out[g].add((int(s), int(w), franchise(t, int(s))))
    # a season with week-level rows is already ordered; its season-file rows (week 99) would only reshuffle it
    res = {}
    for g, v in out.items():
        weekly = {s for s, w, _ in v if w != 99}
        res[g] = sorted(e for e in v if e[1] != 99 or e[0] not in weekly)
    return res


def stints(events):
    """[(season, week, franchise)] in time order -> stints; a return after playing elsewhere is a new stint."""
    out = []
    for s, w, fr in sorted(events):
        if out and out[-1]["franchise"] == fr:
            out[-1]["last"] = s
            out[-1]["seasons"].add(s)
        else:
            out.append(dict(franchise=fr, first=s, last=s, seasons={s}))
    for st in out:
        st["seasons"] = len(st["seasons"])
    return out
