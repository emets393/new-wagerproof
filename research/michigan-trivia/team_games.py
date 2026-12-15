"""Team games: Season Trivia (record, bowl, playoff, coach, final rank) and The Game (Michigan-Ohio State box
score, guess the season). Both are served by mich_next_question.

Season Trivia questions are multiple choice: `choices` holds the answer and three wrong options, in a fixed
shuffled order. The Game box scores are the official team stats from 2004 on. 1986-2003 are rebuilt by adding
up player lines, which matches the official rushing totals exactly; passing uses the larger of the passing and
receiving sums, because some game sheets miss a backup passer's line.
"""
import random
from collections import defaultdict

# Bowl names are only in the game notes from 2002. Michigan's postseason opponents are all on file, so earlier
# bowls are named here by season (checked against the opponent on each game row).
BOWL_BY_SEASON = {1986: ("Rose Bowl", "Arizona State"), 1987: ("Hall of Fame Bowl", "Alabama"),
                  1988: ("Rose Bowl", "USC"), 1989: ("Rose Bowl", "USC"), 1990: ("Gator Bowl", "Ole Miss"),
                  1991: ("Rose Bowl", "Washington"), 1992: ("Rose Bowl", "Washington"),
                  1993: ("Hall of Fame Bowl", "NC State"), 1994: ("Holiday Bowl", "Colorado State"),
                  1995: ("Alamo Bowl", "Texas A&M"), 1996: ("Outback Bowl", "Alabama"),
                  1997: ("Rose Bowl", "Washington State"), 1998: ("Citrus Bowl", "Arkansas"),
                  1999: ("Orange Bowl", "Alabama"), 2000: ("Citrus Bowl", "Auburn"), 2001: ("Citrus Bowl", "Tennessee"),
                  2005: ("Alamo Bowl", "Nebraska"), 2007: ("Capital One Bowl", "Florida")}
# sponsor-era names -> the name a fan would say (the game can accept either)
BOWL_WORDS = [("national championship", "CFP National Championship"), ("rose", "Rose Bowl"),
              ("orange", "Orange Bowl"), ("sugar", "Sugar Bowl"), ("fiesta", "Fiesta Bowl"), ("peach", "Peach Bowl"),
              ("citrus", "Citrus Bowl"), ("capital one bowl", "Capital One Bowl"), ("outback", "Outback Bowl"),
              ("reliaquest", "ReliaQuest Bowl"), ("gator", "Gator Bowl"), ("buffalo wild wings bowl", "Buffalo Wild Wings Bowl"),
              ("alamo", "Alamo Bowl"), ("holiday", "Holiday Bowl"), ("hall of fame", "Hall of Fame Bowl")]


def bowl_name(game):
    if game["season"] in BOWL_BY_SEASON:
        return BOWL_BY_SEASON[game["season"]][0]
    n = (game.get("notes") or "").lower()
    for word, name in BOWL_WORDS:
        if word in n:
            return name
    return None


def postseason(games, last_season):
    """{season: [games in date order]} with bowl, round (bowl | semifinal | championship) and the score."""
    out = defaultdict(list)
    for g in sorted(games, key=lambda g: g["start_date"] or ""):
        if g["season_type"] != "postseason" or g["season"] > last_season:
            continue
        exp = BOWL_BY_SEASON.get(g["season"])
        assert not exp or exp[1] == g["opponent"], (g["season"], g["opponent"], exp)   # named bowl = right game
        n = (g.get("notes") or "").lower()
        rnd = "championship" if "national championship" in n else "semifinal" if "semifinal" in n else "bowl"
        out[g["season"]].append(dict(game_id=g["game_id"], bowl=bowl_name(g), round=rnd, opponent=g["opponent"],
                                     result=g["result"], score=f"{g['mich_points']}-{g['opp_points']}"))
    return out


def _choices(answer, pool, rng):
    wrong = [x for x in dict.fromkeys(pool) if x != answer]
    rng.shuffle(wrong)
    c = [answer] + wrong[:3]
    rng.shuffle(c)
    return c


def season_trivia(seasons, games, last_season):
    rng = random.Random(1879)                     # fixed seed: the same build gives the same choice order
    post = postseason(games, last_season)
    rows = [s for s in seasons if s["season"] <= last_season]
    coaches = sorted({s["head_coach"] for s in rows if s["head_coach"]})
    bowls = sorted({p["bowl"] for ps in post.values() for p in ps if p["bowl"] and p["round"] == "bowl"})
    opps = sorted({p["opponent"] for ps in post.values() for p in ps})
    qs = []

    def q(season, kind, question, answer, choices, detail=None):
        qs.append(dict(season=season, kind=kind, question=question, answer=answer, choices=choices, detail=detail))

    for s in rows:
        y, w, l, t = s["season"], s["wins"], s["losses"], s["ties"] or 0
        rec = lambda a, b, c: f"{a}-{b}" + (f"-{c}" if c else "")
        n = w + l + t
        q(y, "wins", f"How many games did Michigan win in {y}?", str(w),
          _choices(str(w), [str(x) for x in range(max(0, w - 3), min(n, w + 3) + 1)], rng), f"Went {rec(w, l, t)}")
        q(y, "record", f"What was Michigan's record in {y}?", rec(w, l, t),
          _choices(rec(w, l, t), [rec(w + d, l - d, t) for d in (-3, -2, -1, 1, 2, 3) if 0 <= w + d <= n and 0 <= l - d], rng))
        cw, cl, ct = s["conf_wins"], s["conf_losses"], s["conf_ties"] or 0
        if cw is not None:
            cn = cw + cl + ct
            q(y, "big_ten_record", f"What was Michigan's Big Ten record in {y}?", rec(cw, cl, ct),
              _choices(rec(cw, cl, ct), [rec(cw + d, cl - d, ct) for d in (-3, -2, -1, 1, 2, 3) if 0 <= cw + d <= cn and 0 <= cl - d], rng))
        if s["head_coach"]:
            q(y, "coach", f"Who was Michigan's head coach in {y}?", s["head_coach"],
              _choices(s["head_coach"], coaches, rng))
        r = s["final_ap_rank"]
        ans = f"No. {r}" if r else "Unranked"
        near = [f"No. {x}" for x in range(max(1, (r or 25) - 4), (r or 22) + 5)] + ["Unranked"]
        q(y, "final_rank", f"Where did Michigan finish in the final AP poll in {y}?", ans, _choices(ans, near, rng))

        ps = post.get(y, [])
        cfp = [p for p in ps if p["round"] != "bowl"]
        if cfp:
            last = cfp[-1]
            reach = ("Won the national championship" if last["round"] == "championship" and last["result"] == "W"
                     else "Lost in the championship game" if last["round"] == "championship" else "Lost in the semifinal")
            q(y, "playoff", f"How far did Michigan go in the College Football Playoff in {y}?", reach,
              ["Lost in the semifinal", "Lost in the championship game", "Won the national championship",
               "Didn't make the playoff"],
              "; ".join(f"{p['round'].capitalize()} vs {p['opponent']} ({p['bowl']}): {p['result']} {p['score']}" for p in cfp))
        main = ps[0] if ps else None
        bowl = (f"CFP semifinal ({main['bowl']})" if main and main["round"] == "semifinal"
                else main["bowl"] if main else "No bowl game")
        if not main or main["bowl"]:
            q(y, "bowl", f"What bowl game did Michigan play in after the {y} season?", bowl,
              _choices(bowl, bowls + ["No bowl game"], rng),
              f"{main['result']} {main['score']} vs {main['opponent']}" if main else f"Went {rec(w, l, t)}, no bowl")
        for p in ps:
            where = {"semifinal": f"the CFP semifinal ({p['bowl']})", "championship": "the national championship game"}.get(
                p["round"], f"the {p['bowl']}")
            q(y, "postseason_opponent", f"Who did Michigan play in {where} after the {y} season?", p["opponent"],
              _choices(p["opponent"], opps, rng), f"{'Won' if p['result'] == 'W' else 'Lost'} {p['score']}")
    for i, r in enumerate(qs, 1):
        r["question_id"] = i
    return qs


BOX = [  # (key, label) shown in this order; None values are left off the card
    ("score_hidden", None), ("first_downs", "First downs"), ("rushing", "Rushing (att-yds)"), ("rush_td", "Rushing TDs"),
    ("passing", "Passing (comp-att-yds)"), ("pass_td", "Passing TDs"), ("int_thrown", "Interceptions thrown"),
    ("total_yards", "Total yards"), ("turnovers", "Turnovers"), ("third_down", "Third downs"),
    ("penalties", "Penalties-yards"), ("possession", "Time of possession")]


def the_game(games, team_stats, player_stats, seasons, last_season):
    osu = {g["game_id"]: g for g in games if g["opponent"] == "Ohio State" and g["season"] <= last_season}
    official = defaultdict(dict)
    for r in team_stats:
        if r["game_id"] in osu:
            official[(r["game_id"], r["is_michigan"])][r["stat"]] = r["value"]
    sums, seen = defaultdict(lambda: defaultdict(float)), set()
    for r in player_stats:
        if r["game_id"] not in osu:
            continue
        k = (r["game_id"], r["is_michigan"], r.get("player_id") or r["player"], r["category"])
        if k in seen:                                     # duplicate stat line: count once
            continue
        seen.add(k)
        a = sums[(r["game_id"], r["is_michigan"])]
        for cat, col in (("rushing", "att"), ("rushing", "yds"), ("rushing", "td"), ("passing", "comp"), ("passing", "att"),
                         ("passing", "yds"), ("passing", "td"), ("passing", "int"), ("receiving", "yds"), ("fumbles", "fumbles_lost")):
            if r["category"] == cat:
                a[f"{cat}.{col}"] += r.get(col) or 0
    coach = {s["season"]: s["head_coach"] for s in seasons}

    def side(gid, mich):
        o, a = official.get((gid, mich)), sums.get((gid, mich), {})
        if o:
            ca = o.get("completionAttempts", "")
            comp, att = (ca.split("-") + ["", ""])[:2]
            pen = o.get("totalPenaltiesYards")
            ints = o.get("interceptions")
            return dict(first_downs=o.get("firstDowns"), rushing=f"{o.get('rushingAttempts')}-{o.get('rushingYards')}",
                        rush_td=o.get("rushingTDs"), passing=f"{comp}-{att}-{o.get('netPassingYards')}",
                        pass_td=o.get("passingTDs"), int_thrown=ints, total_yards=o.get("totalYards"),
                        turnovers=o.get("turnovers"), third_down=o.get("thirdDownEff"), penalties=pen,
                        possession=o.get("possessionTime"), source="official box score")
        if not a:
            return None
        ry, py = int(a["rushing.yds"]), int(max(a["passing.yds"], a["receiving.yds"]))
        fl = a.get("fumbles.fumbles_lost")
        return dict(rushing=f"{int(a['rushing.att'])}-{ry}", rush_td=int(a["rushing.td"]),
                    passing=f"{int(a['passing.comp'])}-{int(a['passing.att'])}-{py}", pass_td=int(a["passing.td"]),
                    int_thrown=int(a["passing.int"]), total_yards=ry + py,
                    turnovers=int(a["passing.int"] + fl) if fl is not None and mich else None,
                    source="sum of player stats")

    cards = []
    for gid, g in sorted(osu.items(), key=lambda x: x[1]["season"]):
        m, o = side(gid, True), side(gid, False)
        if not m or not o:
            continue
        clean = lambda d: {k: v for k, v in d.items() if v not in (None, "", "None", "-", "--None")}
        # the official feed leaves gaps in some older games: penalties "0-0" for both teams, or possession
        # times that don't add up to a full game (2004: 15:21 + 20:45). Leave those fields off rather than show them.
        mins = lambda t: int(t.split(":")[0]) + int(t.split(":")[1]) / 60 if t and ":" in t else None
        pm, po = mins(m.get("possession")), mins(o.get("possession"))
        if pm is None or po is None or not 58 <= pm + po <= 62:
            m.pop("possession", None); o.pop("possession", None)
        if m.get("penalties") == "0-0" and o.get("penalties") == "0-0":
            m.pop("penalties", None); o.pop("penalties", None)
        cards.append(dict(season=g["season"], game_id=gid,
                          location="Ann Arbor" if g["home_away"] == "home" else "Columbus",
                          michigan=clean(m), ohio_state=clean(o),
                          mich_points=g["mich_points"], osu_points=g["opp_points"], result=g["result"],
                          mich_rank=g["mich_rank"], osu_rank=g["opp_rank"],
                          mich_quarters=g["mich_line_scores"] or None, osu_quarters=g["opp_line_scores"] or None,
                          mich_coach=coach.get(g["season"])))
    return cards
