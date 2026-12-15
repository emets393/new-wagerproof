"""'Best player to wear #N': a transparent points score per player, credited to the number he wore.

Every point comes from a row in the warehouse (mich_awards, mich_player_season_stats, mich_records,
mich_draft_picks) and is listed in `breakdown`, so the game can show WHY a player ranks where he does.
Season achievements go to the jersey he wore that season (Braylon Edwards: #80 early, #1 in 2004);
career achievements (draft, Hall of Fame, career records) go to the number he wore most.
"""
import re
from collections import Counter, defaultdict

SCORING = [  # (key, points, description) -- also loaded as mich_jersey_scoring so the rules are visible
    ("heisman_winner", 15, "Won the Heisman Trophy"),
    ("heisman_top5", 4, "Finished 2nd-5th in Heisman voting"),
    ("heisman_top10", 2, "Finished 6th-10th in Heisman voting"),
    ("consensus_aa", 10, "Consensus All-American (replaces the All-American points that season)"),
    ("aa_first", 6, "First-team All-American"),
    ("aa_other", 3, "Second- or third-team All-American"),
    ("national_award", 8, "Won a national award (Maxwell, Walter Camp, Butkus, Outland, Biletnikoff...)"),
    ("national_finalist", 2, "Finalist for a national award"),
    ("big_ten_poy", 6, "Big Ten MVP, Player of the Year, or Offensive/Defensive Player of the Year"),
    ("big_ten_award", 3, "Other Big Ten award (position of the year, freshman of the year...)"),
    ("abt_first", 4, "First-team All-Big Ten"),
    ("abt_second", 2, "Second-team All-Big Ten"),
    ("abt_other", 1, "Third-team or honorable mention All-Big Ten"),
    ("team_mvp", 4, "Michigan team MVP"),
    ("captain", 2, "Team captain"),
    ("starter", 1, "Season as a starter (or the main kicker/punter), so short season ranges still rank"),
    ("team_leader", 2, "Led Michigan in passing, rushing, receiving, tackles, sacks or interceptions (each)"),
    ("record_book", 1, "In a Michigan record-book top-10 season or career list (each, max 5: specialists appear on many lists)"),
    ("draft_r1", 5, "First-round NFL draft pick"),
    ("draft_r23", 3, "Second- or third-round NFL draft pick"),
    ("draft_late", 1, "Drafted in round 4 or later"),
    ("cfb_hof", 10, "College Football Hall of Fame"),
]
PTS = {k: p for k, p, _ in SCORING}
POY = re.compile(r"Silver Football|Big Ten Player of the Year|Offensive Player of the Year|Defensive Player of the Year")
LEADS = [("passing", "yds", "passing yards"), ("rushing", "yds", "rushing yards"), ("receiving", "yds", "receiving yards"),
         ("defense", "tot", "tackles"), ("defense", "sacks", "sacks"), ("interceptions", "int", "interceptions")]


def build(lw, awards, season_rows, records, draft, roster_jersey, norm, starts=None):
    """-> (rows for mich_jersey_best, rows for mich_jersey_scoring)"""
    by_id = {p["player_id"]: p for p in lw}
    items = defaultdict(list)                       # player_id -> [(season or None, key, text)]

    # ── honors ──
    by_season = defaultdict(lambda: defaultdict(list))
    for a in awards:
        if a["player_id"] and a["season"]:
            by_season[a["player_id"]][a["season"]].append(a)
    for pid, seasons in by_season.items():
        for s, rows in seasons.items():
            names = {a["award"] for a in rows}
            for a in rows:
                aw, res, cat = a["award"], a["result"] or "", a["category"]
                if aw == "Heisman Trophy":
                    m = re.match(r"(\d+)", res)
                    if res == "winner":
                        items[pid].append((s, "heisman_winner", f"{s} Heisman Trophy"))
                    elif m and int(m.group(1)) <= 10:
                        key = "heisman_top5" if int(m.group(1)) <= 5 else "heisman_top10"
                        items[pid].append((s, key, f"{s} Heisman {res}"))
                elif aw == "Consensus All-American":
                    items[pid].append((s, "consensus_aa", f"{s} consensus All-American"))
                elif aw == "All-American" and "Consensus All-American" not in names:
                    key = "aa_first" if a["team"] == "first" else "aa_other"
                    items[pid].append((s, key, f"{s} {a['team'] or ''} team All-American".replace("  ", " ")))
                elif cat == "National award" and res in ("winner", "co-winner"):
                    items[pid].append((s, "national_award", f"{s} {aw}"))
                elif cat == "National award" and res == "finalist":
                    items[pid].append((s, "national_finalist", f"{s} {aw} finalist"))
                elif cat == "Big Ten award":
                    key = "big_ten_poy" if POY.search(aw) else "big_ten_award"
                    items[pid].append((s, key, f"{s} {aw}"))
                elif aw == "All-Big Ten":
                    key = {"first": "abt_first", "second": "abt_second"}.get(a["team"], "abt_other")
                    items[pid].append((s, key, f"{s} {a['team'] or ''} team All-Big Ten".replace("  ", " ")))
                elif aw == "Team MVP":
                    items[pid].append((s, "team_mvp", f"{s} team MVP"))
                elif aw == "Captain":
                    items[pid].append((s, "captain", f"{s} captain"))
                elif aw == "College Football Hall of Fame":
                    items[pid].append((None, "cfb_hof", f"College Football Hall of Fame ({s})"))

    # ── team stat leaders (1986+, from the season tables) ──
    jersey_seen = defaultdict(Counter)              # (pid) -> Counter(season, jersey) from stat lines
    best = {}
    for r in season_rows:
        if r.get("player_id") and r.get("jersey") not in (None, ""):
            try:
                jersey_seen[r["player_id"]][(r["season"], int(r["jersey"]))] += 1
            except ValueError:
                pass
        for cat, col, label in LEADS:
            v = r.get(col)
            if r["category"] == cat and r.get("player_id") and v:
                k = (r["season"], label)
                if k not in best or v > best[k][0]:
                    best[k] = (v, r["player_id"])
    for (s, label), (v, pid) in best.items():
        items[pid].append((s, "team_leader", f"{s} led Michigan in {label} ({v:g})"))

    # ── record book: season and career top-10 lists ──
    names = defaultdict(list)
    for p in lw:
        for n in {p["common_name"], p["full_name"]}:
            names[norm(n)].append(p["player_id"])
    rb = defaultdict(set)
    for r in records:
        if r["scope"] in ("season", "career") and r["who"] == "individual" and (r["rank"] or 99) <= 10:
            ids = set(names.get(norm(r["player"] or ""), []))
            if len(ids) == 1:
                rb[ids.pop()].add((r["scope"], r["list_name"]))
    for pid, lists in rb.items():
        for scope, name in sorted(lists)[:5]:
            items[pid].append((None, "record_book", f"Record book: {name}"))

    # ── seasons as a starter ──
    for (pid, season, how) in sorted(starts or {}):
        label = "starter" if how == "lineup" else f"main {how}"
        items[pid].append((season, "starter", f"{season} {label}"))

    # ── draft ──
    for p in lw:
        if p["draft_year"]:
            key = "draft_r1" if p["draft_round"] == 1 else "draft_r23" if p["draft_round"] in (2, 3) else "draft_late"
            items[p["player_id"]].append((None, key, f"{p['draft_year']} NFL draft, round {p['draft_round']} ({p['draft_team']})"))

    def jersey_in(p, season):
        """The number p wore in `season`, or None when he wore several and no source says which."""
        worn = [int(j) for j in p["jerseys"]]
        if len(worn) == 1:
            return worn[0]
        seen = Counter({j: c for (s, j), c in jersey_seen[p["player_id"]].items() if s == season and j in worn})
        if seen:
            return seen.most_common(1)[0][0]
        for key in ((season, norm(p["common_name"])), (season, norm(p["full_name"]))):
            if roster_jersey.get(key) in worn:
                return roster_jersey[key]
        return None

    # honors given after the career (Ford-Kinnick Leadership Award 2015 to Brian Griese, a 1997 QB) belong to
    # the career, not to a season: otherwise a 2000-2025 board would list players from the 1990s
    for pid, its in items.items():
        last = (by_id.get(pid) or {}).get("last_year")
        if last:
            items[pid] = [(None if s and s > last else s, k, t) for s, k, t in its]

    # ── credit each item to a jersey ──
    out, points = [], []
    for pid, its in items.items():
        its = list(dict.fromkeys(its))           # one honor listed twice (formal + everyday name) scores once
        p = by_id.get(pid)
        if not p or not p["jerseys"]:
            continue
        worn = [int(j) for j in p["jerseys"]]
        seasons = {y: jersey_in(p, y) for y in (p["letter_years"] or [])}
        known = Counter(j for j in seasons.values() if j is not None)
        main = known.most_common(1)[0][0] if known else worn[0]
        per = defaultdict(lambda: [0, []])
        # several numbers and no record of which season went with which (pre-1986: Harmon #6/#98):
        # credit the whole career to each number rather than guess, and flag it
        unknown = len(worn) > 1 and not known
        for s, key, text in its:
            targets = worn if unknown else [(seasons.get(s) or jersey_in(p, s) or main) if s else main]
            for j in targets:
                per[j][0] += PTS[key]
                per[j][1].append(dict(points=PTS[key], what=text))
                points.append(dict(player_id=pid, jersey=j, season=s, key=key, points=PTS[key], what=text))
        for j in worn:
            pts, br = per.get(j, [0, []])
            yrs = sorted(y for y, jj in seasons.items() if jj == j) or (p["letter_years"] if len(worn) == 1 else [])
            out.append(dict(jersey=j, player_id=pid, player=p["common_name"], position=p["position"],
                            first_year=p["first_year"], last_year=p["last_year"],
                            seasons_in_number=yrs, score_in_number=pts,
                            career_score=sum(PTS[k] for _, k, _ in its), jersey_years_known=not unknown,
                            breakdown=sorted(br, key=lambda b: -b["points"])))
    # players with a jersey but no points still belong on the list (score 0)
    have = {(r["jersey"], r["player_id"]) for r in out}
    for p in lw:
        for j in p["jerseys"] or []:
            if (int(j), p["player_id"]) not in have:
                yrs = sorted(y for y in (p["letter_years"] or []) if jersey_in(p, y) == int(j))
                out.append(dict(jersey=int(j), player_id=p["player_id"], player=p["common_name"], position=p["position"],
                                first_year=p["first_year"], last_year=p["last_year"], seasons_in_number=yrs,
                                score_in_number=0, career_score=0, jersey_years_known=len(p["jerseys"]) == 1,
                                breakdown=[]))
    # rank within each number by points earned in it; career score, then most recent, breaks ties
    by_j = defaultdict(list)
    for r in out:
        by_j[r["jersey"]].append(r)
    for j, rows in by_j.items():
        rows.sort(key=lambda r: (-r["score_in_number"], -r["career_score"], -(r["last_year"] or 0)))
        for i, r in enumerate(rows, 1):
            r["rank"] = i
    scoring = [dict(key=k, points=p, description=d) for k, p, d in SCORING]
    for i, r in enumerate(points, 1):
        r["item_id"] = i
    return out, scoring, points
