"""Guess the Stat Line: one player's single season as a card, with how much context the card shows set by position.

QBs, kickers and punters are one per season, so their card gets a 5-year window instead of the year. Everyone
else shows the exact year, plus that season's honors. Offensive linemen have no individual stats anywhere, so
their card is spot + starts + honors, and only seasons with an honor make a card.

mich_statline_cards stores EVERY stat for the player-season; mich_statline_config says what each position
shows. mich_next_question applies the config when it serves a card, so a change to what a position shows is
a config row edit. The MIN thresholds (which seasons are worth a card) are applied here, at build time.
"""
from collections import defaultdict

GROUP = {"QB": "QB", "RB": "RB", "FB": "RB", "WR": "WR", "TE": "TE", "CB": "DB", "S": "DB", "DB": "DB",
         "LB": "LB", "DE": "DL", "DT": "DL", "NT": "DL",
         "LT": "OL", "LG": "OL", "C": "OL", "RG": "OL", "RT": "OL", "OL": "OL"}

S = lambda cat, col, label: dict(cat=cat, col=col, label=label)
CONFIG = [  # pos_group, label, season_display, stats, show_awards, show_spot, show_starts, require_honor, min
    ("QB", "quarterback", "window",
     [S("passing", "comp", "Completions"), S("passing", "att", "Attempts"), S("passing", "yds", "Passing yards"),
      S("passing", "td", "Passing TDs"), S("passing", "int", "Interceptions thrown"), S("passing", "long", "Longest pass"),
      S("rushing", "yds", "Rushing yards"), S("rushing", "td", "Rushing TDs")],
     False, False, False, False, {"passing.att": 100}),
    ("K", "kicker", "window",
     [S("field_goals", "made", "Field goals made"), S("field_goals", "att", "Field goals tried"),
      S("field_goals", "long", "Longest field goal"), S("scoring", "xp_made", "Extra points"), S("scoring", "pts", "Points")],
     False, False, False, False, {"field_goals.att": 5}),
    ("P", "punter", "window",
     [S("punting", "punts", "Punts"), S("punting", "avg", "Average"), S("punting", "long", "Longest punt")],
     False, False, False, False, {"punting.punts": 20}),
    ("RB", "running back", "year",
     [S("rushing", "att", "Carries"), S("rushing", "yds", "Rushing yards"), S("rushing", "td", "Rushing TDs"),
      S("rushing", "long", "Longest run"), S("receiving", "rec", "Catches"), S("receiving", "yds", "Receiving yards")],
     True, False, False, False, {"rushing.att": 50}),
    ("WR", "receiver", "year",
     [S("receiving", "rec", "Catches"), S("receiving", "yds", "Receiving yards"), S("receiving", "td", "Receiving TDs"),
      S("receiving", "long", "Longest catch"), S("punt_returns", "yds", "Punt return yards"),
      S("kick_returns", "yds", "Kick return yards")],
     True, False, False, False, {"receiving.rec": 15}),
    ("TE", "tight end", "year",
     [S("receiving", "rec", "Catches"), S("receiving", "yds", "Receiving yards"), S("receiving", "td", "Receiving TDs"),
      S("receiving", "long", "Longest catch")],
     True, False, False, False, {"receiving.rec": 10}),
    ("DB", "defensive back", "year",
     [S("defense", "tot", "Tackles"), S("interceptions", "int", "Interceptions"), S("interceptions", "yds", "INT return yards"),
      S("interceptions", "td", "Pick-sixes"), S("defense", "tfl", "Tackles for loss"), S("defense", "ff", "Forced fumbles")],
     True, True, False, False, {"defense.tot": 20}),
    ("LB", "linebacker", "year",
     [S("defense", "tot", "Tackles"), S("defense", "tfl", "Tackles for loss"), S("defense", "sacks", "Sacks"),
      S("defense", "ff", "Forced fumbles"), S("interceptions", "int", "Interceptions")],
     True, False, False, False, {"defense.tot": 20}),
    ("DL", "defensive lineman", "year",
     [S("defense", "tot", "Tackles"), S("defense", "tfl", "Tackles for loss"), S("defense", "sacks", "Sacks"),
      S("defense", "ff", "Forced fumbles")],
     True, True, False, False, {"defense.tot": 15}),
    ("OL", "offensive lineman", "year", [], True, True, True, True, {}),
]
# Honors a fan could know. Academic honors, weekly awards and internal Michigan team awards (Hugh Rader Jr.,
# Ufer...) help no one guess, and would let an obscure guard qualify for a card.
SHOW_CATEGORIES = {"All-American", "All-Big Ten", "National award", "Big Ten award"}
SHOW_TEAM_AWARDS = {"Captain", "Team MVP"}


def is_shown_honor(a):
    return a["category"] in SHOW_CATEGORIES or a["award"] in SHOW_TEAM_AWARDS


def qualifies_lineman(a):
    return is_shown_honor(a) and not (a["award"] == "All-Big Ten" and a.get("team") not in ("first", "second", "third"))


def honor_text(a):
    aw, team, res = a["award"], a.get("team"), a.get("result") or ""
    if team in ("first", "second", "third"):
        return f"{team.capitalize()}-team {aw}"
    if aw == "Heisman Trophy" and res and res[0].isdigit():
        return f"{res} in Heisman voting"
    if res in ("winner", "co-winner", "consensus", "") or aw.startswith("Consensus"):
        return aw
    return f"{aw} {res}"


def build(lineup_rows, season_rows, awards, starts, q_players, jersey_wear, letterwinners, last_season):
    eligible = {p["player_id"] for p in q_players}
    # stats: {(pid, season): {category: {col: value}}}; duplicate rows keep the fuller line
    stats = defaultdict(dict)
    for r in season_rows:
        pid = r.get("player_id")
        if not pid or r["season"] > last_season:
            continue
        line = {k: v for k, v in r.items() if isinstance(v, (int, float)) and not isinstance(v, bool) and v
                and k not in ("season", "player_id", "row_id", "games")}
        if r["category"] == "punting" and line.get("punts") and line.get("yds"):
            line["avg"] = round(line["yds"] / line["punts"], 1)
        old = stats[(pid, r["season"])].get(r["category"])
        if not old or len(line) > len(old):
            stats[(pid, r["season"])][r["category"]] = line
    # position that season: the lineup role with the most starts; kickers/punters from starter seasons
    role = {}
    for r in lineup_rows:
        if r["player_id"] and r["role"] and r["season"] <= last_season:
            k = (r["player_id"], r["season"])
            if k not in role or (r["starts"] or 1) > role[k][1]:
                role[k] = (r["role"], r["starts"] or 1)
    total_starts = defaultdict(int)
    for r in lineup_rows:
        if r["player_id"]:
            total_starts[(r["player_id"], r["season"])] += r["starts"] or 1
    spots = {k: (GROUP.get(v[0]), v[0]) for k, v in role.items()}
    for (pid, season, how), _ in starts.items():
        if how in ("kicker", "punter") and season <= last_season and (pid, season) not in spots:
            spots[(pid, season)] = ("K" if how == "kicker" else "P", "K" if how == "kicker" else "P")
    honors, lineman_ok = defaultdict(list), set()
    for a in awards:
        if a.get("player_id") and a["season"] and is_shown_honor(a):
            t = honor_text(a)
            if t not in honors[(a["player_id"], a["season"])]:
                honors[(a["player_id"], a["season"])].append(t)
            if qualifies_lineman(a):
                lineman_ok.add((a["player_id"], a["season"]))
    worn = {(r["player_id"], r["season"]): r["jersey"] for r in jersey_wear}
    lw = {p["player_id"]: p for p in letterwinners}
    cfg = {c[0]: c for c in CONFIG}

    cards = []
    for (pid, season), (group, spot) in sorted(spots.items()):
        if pid not in eligible or group not in cfg:
            continue
        _, _, _, shown, _, _, _, need_honor, mins = cfg[group]
        st = stats.get((pid, season), {})
        if need_honor and (pid, season) not in lineman_ok:
            continue
        if any((st.get(k.split(".")[0], {}).get(k.split(".")[1]) or 0) < v for k, v in mins.items()):
            continue
        if shown and not any(st.get(s["cat"], {}).get(s["col"]) for s in shown):
            continue
        jersey = worn.get((pid, season)) or ((lw[pid]["jerseys"] or [None])[0] if pid in lw else None)
        cards.append(dict(player_id=pid, season=season, pos_group=group, spot=spot,
                          starts=total_starts.get((pid, season)) or None, stats=st,
                          honors=honors.get((pid, season), []), jersey=int(jersey) if jersey is not None else None))
    for i, c in enumerate(cards, 1):
        c["card_id"] = i
    config_rows = [dict(pos_group=g, label=l, season_display=d, stats=s, show_awards=a, show_spot=sp,
                        show_starts=ss, require_honor=h, min_to_qualify=m)
                   for g, l, d, s, a, sp, ss, h, m in CONFIG]
    return cards, config_rows
