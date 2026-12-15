"""Turn data/raw/* (CFBD + Wikipedia snapshots) into one JSON row list per mich_* table.

Output: data/rows/<table>.json — native Python values, ready for PostgREST
(not via pandas: to_json turns int+None columns into "0.0", which int columns reject).
"""
import glob, json, os, re
from collections import defaultdict
import mwparserfromhell as mw

HERE = os.path.dirname(__file__)
RAW = os.path.join(HERE, "data", "raw")
OUT = os.path.join(HERE, "data", "rows")
TEAM = "Michigan"
YEARS = range(1986, 2027)

RIVALRY = {
    "Ohio State": "The Game", "Michigan State": "Paul Bunyan Trophy", "Minnesota": "Little Brown Jug",
    "Notre Dame": "Michigan–Notre Dame rivalry", "Northwestern": "George Jewett Trophy",
}
# CFBD's lines carry several books per game; take the first available, most-complete first.
LINE_PROVIDERS = ["consensus", "teamrankings", "numberfire", "Bovada", "ESPN Bet", "DraftKings", "William Hill (New Jersey)"]


def load(kind, name=None):
    if name is not None:
        p = os.path.join(RAW, kind, f"{name}.json")
        return json.load(open(p)) if os.path.exists(p) else []
    out = []
    for f in sorted(glob.glob(os.path.join(RAW, kind, "*.json"))):
        out.extend(json.load(open(f)))
    return out


def num(v):
    try:
        f = float(str(v).replace(",", ""))
        return int(f) if f.is_integer() else f
    except (TypeError, ValueError):
        return None


def dedupe(rows, key):
    seen, out = set(), []
    for r in rows:
        k = tuple(r[c] for c in key)
        if k not in seen:
            seen.add(k)
            out.append(r)
    return out


tables = {}

# ── polls ───────────────────────────────────────────────────────────────────
polls = []
for y in YEARS:
    for wk in load("rankings", y):
        for p in wk["polls"]:
            if p["poll"] not in ("AP Top 25", "Coaches Poll", "Playoff Committee Rankings"):
                continue
            for r in p["ranks"]:
                polls.append(dict(season=wk["season"], season_type=wk["seasonType"], week=wk["week"], poll=p["poll"],
                                  rank=r["rank"], school=r["school"], conference=r.get("conference"),
                                  first_place_votes=r.get("firstPlaceVotes"), points=r.get("points")))
tables["mich_poll_ranks"] = dedupe(polls, ["season", "season_type", "week", "poll", "rank", "school"])

ap = defaultdict(dict)   # (season, season_type, week) -> {school: rank}
for r in polls:
    if r["poll"] == "AP Top 25":
        ap[(r["season"], r["season_type"], r["week"])][r["school"]] = r["rank"]


def ap_entering(season, stype, week):
    """AP rank in the poll in force when the game kicked off: same-week poll, else the latest earlier one."""
    if stype != "regular":
        regs = [k for k in ap if k[0] == season and k[1] == "regular"]
        return ap[max(regs, key=lambda k: k[2])] if regs else {}
    for w in range(week, 0, -1):
        if (season, "regular", w) in ap:
            return ap[(season, "regular", w)]
    return {}


# ── lines ───────────────────────────────────────────────────────────────────
lines_rows, close = [], {}
for g in load("lines"):
    for ln in g["lines"]:
        lines_rows.append(dict(game_id=g["id"], provider=ln["provider"], spread=num(ln.get("spread")),
                               spread_open=num(ln.get("spreadOpen")), over_under=num(ln.get("overUnder")),
                               over_under_open=num(ln.get("overUnderOpen")),
                               home_moneyline=num(ln.get("homeMoneyline")), away_moneyline=num(ln.get("awayMoneyline"))))
    by = {ln["provider"]: ln for ln in g["lines"] if ln.get("spread") is not None}
    pick = next((by[p] for p in LINE_PROVIDERS if p in by), next(iter(by.values()), None))
    if pick:
        s = num(pick["spread"])
        close[g["id"]] = (s if g["homeTeam"] == TEAM else -s, num(pick.get("overUnder")))

# ── games ───────────────────────────────────────────────────────────────────
games = []
for g in load("games"):
    home = g["homeTeam"] == TEAM
    m, o = ("home", "away") if home else ("away", "home")
    mp, op = g.get(f"{m}Points"), g.get(f"{o}Points")
    ranks = ap_entering(g["season"], g["seasonType"], g["week"])
    opp = g[f"{o}Team"]
    games.append(dict(
        game_id=g["id"], season=g["season"], week=g["week"], season_type=g["seasonType"], start_date=g["startDate"],
        venue=g.get("venue"), venue_id=g.get("venueId"), neutral_site=g.get("neutralSite"),
        conference_game=g.get("conferenceGame"), attendance=g.get("attendance"),
        home_away="neutral" if g.get("neutralSite") else m,
        opponent=opp, opponent_conference=g.get(f"{o}Conference"), opponent_classification=g.get(f"{o}Classification"),
        mich_points=mp, opp_points=op,
        result=None if mp is None or op is None else ("W" if mp > op else "L" if mp < op else "T"),
        mich_line_scores=g.get(f"{m}LineScores"), opp_line_scores=g.get(f"{o}LineScores"),
        mich_rank=ranks.get(TEAM), opp_rank=ranks.get(opp),
        mich_pregame_elo=g.get(f"{m}PregameElo"), opp_pregame_elo=g.get(f"{o}PregameElo"),
        mich_win_prob_postgame=g.get(f"{m}PostgameWinProbability"), excitement_index=g.get("excitementIndex"),
        notes=g.get("notes"), rivalry=RIVALRY.get(opp)))
tables["mich_games"] = dedupe(games, ["game_id"])
game_ids = {g["game_id"] for g in tables["mich_games"]}

# ── box scores ──────────────────────────────────────────────────────────────
team_box, player_box = [], []
for g in load("game_team_stats"):
    for t in g["teams"]:
        for s in t["stats"]:
            team_box.append(dict(game_id=g["id"], team=t["team"], is_michigan=t["team"] == TEAM,
                                 stat=s["category"], value=s["stat"], value_num=num(s["stat"])))
for g in load("game_player_stats"):
    for t in g["teams"]:
        for c in t["categories"]:
            for ty in c["types"]:
                for a in ty["athletes"]:
                    player_box.append(dict(game_id=g["id"], team=t["team"], is_michigan=t["team"] == TEAM,
                                           player_id=str(a["id"]), player=a["name"].strip(), category=c["name"],
                                           stat=ty["name"], value=a["stat"], value_num=num(a["stat"])))
tables["mich_game_team_stats"] = [r for r in dedupe(team_box, ["game_id", "team", "stat"]) if r["game_id"] in game_ids]


# ── drives & plays ──────────────────────────────────────────────────────────
secs = lambda c: None if not c else (c.get("minutes") or 0) * 60 + (c.get("seconds") or 0)
tables["mich_drives"] = dedupe([dict(
    drive_id=str(d["id"]), game_id=d["gameId"], offense=d["offense"], defense=d["defense"],
    is_michigan_offense=d["offense"] == TEAM, drive_number=d.get("driveNumber"), start_period=d.get("startPeriod"),
    start_yards_to_goal=d.get("startYardsToGoal"), end_yards_to_goal=d.get("endYardsToGoal"), plays=d.get("plays"),
    yards=d.get("yards"), elapsed_seconds=secs(d.get("elapsed")), drive_result=d.get("driveResult"),
    scoring=d.get("scoring")) for d in load("drives") if d["gameId"] in game_ids], ["drive_id"])
tables["mich_plays"] = dedupe([dict(
    play_id=str(p["id"]), game_id=p["gameId"], drive_id=str(p["driveId"]) if p.get("driveId") else None,
    offense=p["offense"], defense=p["defense"], is_michigan_offense=p["offense"] == TEAM, period=p.get("period"),
    clock_seconds=secs(p.get("clock")), offense_score=p.get("offenseScore"), defense_score=p.get("defenseScore"),
    down=p.get("down"), distance=p.get("distance"), yards_to_goal=p.get("yardsToGoal"), yards_gained=p.get("yardsGained"),
    play_type=p.get("playType"), play_text=p.get("playText"), scoring=p.get("scoring"), ppa=num(p.get("ppa")))
    for p in load("plays") if p["gameId"] in game_ids], ["play_id"])

# ── season stats ────────────────────────────────────────────────────────────
tables["mich_team_season_stats"] = dedupe([dict(season=r["season"], stat=r["statName"], value=num(r["statValue"]))
                                           for r in load("team_season_stats")], ["season", "stat"])
pss = [dict(season=r["season"], player_id=str(r["playerId"]), player=r["player"], position=r.get("position"),
            category=r["category"], stat=r["statType"], value=num(r["stat"]), source="cfbd")
       for r in load("player_season_stats")]

# ── people ──────────────────────────────────────────────────────────────────
# CFBD's roster "year" is sometimes the class year (1-5), not the season: the season is the request year y
roster = [dict(season=y, player=f"{r['firstName']} {r['lastName']}".strip(), player_id=str(r["id"]),
               first_name=r["firstName"], last_name=r["lastName"], jersey=r.get("jersey"), position=r.get("position"),
               class_year=r["year"] if isinstance(r.get("year"), int) and r["year"] < 10 else None, height_in=r.get("height"), weight_lb=r.get("weight"),
               home_city=r.get("homeCity"), home_state=r.get("homeState"), source="cfbd")
          for y in YEARS for r in load("roster", y)]
tables["mich_recruits"] = dedupe([dict(
    recruit_id=str(r["id"]), year=r["year"], name=r["name"], athlete_id=r.get("athleteId"), position=r.get("position"),
    high_school=r.get("school"), city=r.get("city"), state=r.get("stateProvince"), height_in=r.get("height"),
    weight_lb=num(r.get("weight")), stars=r.get("stars"), rating=r.get("rating"), national_rank=r.get("ranking"),
    recruit_type=r.get("recruitType")) for r in load("recruits")], ["recruit_id"])
# Draft: Wikipedia's "List of Michigan Wolverines in the NFL draft" is the complete all-time list, with the
# team named as it was then (1998 Woodson = Oakland Raiders; CFBD says "Las Vegas") and Pro Bowl / MVP /
# Hall of Fame highlighting. CFBD fills any pick Wikipedia lacks and supplies height/weight.
def _wiki_draft():
    path = os.path.join(RAW, "wikipedia", "List of Michigan Wolverines in the NFL draft.json")
    if not os.path.exists(path):
        return []
    wt = json.load(open(path))["wikitext"]
    wt = wt[wt.find("==Selections=="):]
    out, year = [], None
    honor = {"lightsteelblue": "pro_bowl", "lightgreen": "mvp", "#FFCC00": "hall_of_fame"}
    for block in wt.split("\n|-")[1:]:
        text = " ".join(l.strip() for l in block.strip().split("\n") if l.strip().startswith("|") and not l.strip().startswith("|}"))
        if not text:
            continue
        colors = set(re.findall(r"background-color:\s*([#\w]+)", text))
        # attributes end at the first "|"; highlighted rows often leave the style quote unclosed
        cells = [re.sub(r'^\s*(?:(?:style|rowspan|colspan)\s*=\s*"?[^|]*?"?\s*)+\|', "", c).strip()
                 for c in re.split(r"\|\|", text.lstrip("|"))]
        cells = [re.sub(r"\[\[(?:[^\]|]*\|)?([^\]]*)\]\]", r"\1", c).strip() for c in cells]
        if len(cells) == 7:
            year = int(re.sub(r"\D", "", cells[0])[:4])
            cells = cells[1:]
        if len(cells) != 6 or year is None:
            continue
        rnd, pk, ov, name, team, pos = cells
        try:
            rnd, pk, ov = int(rnd), int(pk), int(ov)
        except ValueError:
            continue
        row = dict(year=year, overall=ov, round=rnd, pick=pk, name=name, position=pos, nfl_team=team,
                   height_in=None, weight_lb=None, pro_bowl=False, mvp=False, hall_of_fame=False, source="wikipedia")
        for c in colors:
            if c in honor:
                row[honor[c]] = True
        # the page colors only the highest honor: an MVP was a Pro Bowler; for a Hall of Famer it's unknown
        if row["mvp"]:
            row["pro_bowl"] = True
        elif row["hall_of_fame"] and not row["pro_bowl"]:
            row["pro_bowl"] = None
        out.append(row)
    return out


def _sur(name):
    return re.sub(r"[^a-z]", "", (name or "").lower().split()[-1]) if name else ""


_draft = {(r["year"], r["overall"]): r for r in _wiki_draft()}
_wiki_names = {(r["year"], _sur(r["name"])) for r in _draft.values()}
for r in load("draft"):
    k = (r["year"], r["overall"])
    if k in _draft:
        _draft[k]["height_in"], _draft[k]["weight_lb"] = r.get("height"), num(r.get("weight"))
    elif (r["year"], _sur(r["name"])) in _wiki_names:
        continue        # same player, CFBD's overall number is off by one or two (McGee 1993, Epstein 2002)
    else:
        _draft[k] = dict(year=r["year"], overall=r["overall"], round=r["round"], pick=r["pick"], name=r["name"],
                         position=r.get("position"), nfl_team=r.get("nflTeam"), height_in=r.get("height"),
                         weight_lb=num(r.get("weight")), pro_bowl=None, mvp=None, hall_of_fame=None, source="cfbd")
tables["mich_draft_picks"] = sorted(_draft.values(), key=lambda r: (r["year"], r["overall"]))

# ── coaches ─────────────────────────────────────────────────────────────────
coaches, coach_seasons, coach_by_year = [], [], {}
for c in load("coaches", "all"):
    ss = [s for s in c["seasons"] if s["school"] == TEAM]
    full = f"{c['firstName']} {c['lastName']}"
    coaches.append(dict(coach_id=c["id"], first_name=c["firstName"], last_name=c["lastName"], full_name=full,
                        hire_date=(c.get("hireDate") or "")[:10] or None,
                        first_season=min(s["year"] for s in ss), last_season=max(s["year"] for s in ss),
                        wins=sum(s["wins"] for s in ss), losses=sum(s["losses"] for s in ss), ties=sum(s["ties"] for s in ss)))
    for s in ss:
        coach_by_year.setdefault(s["year"], full)
        coach_seasons.append(dict(coach_id=c["id"], season=s["year"], games=s["games"], wins=s["wins"], losses=s["losses"],
                                  ties=s["ties"], preseason_rank=s.get("preseasonRank"), postseason_rank=s.get("postseasonRank"),
                                  srs=s.get("srs"), sp_overall=s.get("spOverall"), sp_offense=s.get("spOffense"),
                                  sp_defense=s.get("spDefense")))
tables["mich_coaches"], tables["mich_coach_seasons"] = coaches, coach_seasons

# ── Wikipedia: rosters, awards, narrative sections ──────────────────────────
def plain(node):
    """Wikitext -> readable text: drop refs/templates/files, keep link labels."""
    code = mw.parse(re.sub(r"<ref[^>]*/>|<ref.*?</ref>", "", str(node), flags=re.S))
    return re.sub(r"\n{3,}", "\n\n", code.strip_code(normalize=True, collapse=True)).strip()

AWARD_LABELS = {"all-american": "All-American", "all-conference": "All-Big Ten", "all-big ten": "All-Big Ten",
                "most valuable player": "Team MVP", "captain": "Captain", "co-captain": "Captain", "co-captains": "Captain",
                "captains": "Captain"}
CLASS = {"fr": "Fr", "so": "So", "jr": "Jr", "sr": "Sr", "gr": "Gr", "rs": "RS"}
awards, wiki_sections, captains, mvp, wiki_title = [], [], defaultdict(list), {}, {}

for f in sorted(glob.glob(os.path.join(RAW, "wikipedia", "*.json"))):
    page = json.load(open(f))
    title, text = page["title"], page["wikitext"]
    m = re.match(r"(\d{4}) Michigan Wolverines football team", title)
    season = int(m.group(1)) if m else None
    if season:
        wiki_title[season] = title
    code = mw.parse(text)

    for i, sec in enumerate(code.get_sections(levels=[2], include_lead=True, include_headings=True)):
        heads = sec.filter_headings()
        name = plain(heads[0].title) if heads else "Lead"
        body = plain(sec)
        if body and name not in ("References", "External links", "Notes", "Further reading", "See also"):
            wiki_sections.append(dict(page_title=title, season=season, section=name, ord=i, body=body))

    if not season:
        continue
    for t in code.filter_templates():
        if t.name.strip().lower() != "american football roster/player":
            continue
        g = lambda k: t.get(k).value.strip_code().strip() if t.has(k) else None
        first, last = g("first"), g("last")
        if not last:
            continue
        roster.append(dict(season=season, player=f"{first or ''} {last}".strip(), player_id=None, first_name=first,
                           last_name=last, jersey=num(g("num")), position=g("pos"),
                           class_year=CLASS.get((g("class") or "").lower(), g("class")), height_in=None, weight_lb=None,
                           home_city=None, home_state=None, source="wikipedia"))
    # "*Label: [[A]], B" bullets under Awards / Awards and honors
    for sec in code.get_sections(matches=r"[Aa]wards|[Hh]onors"):
        for line in str(sec).splitlines():
            mm = re.match(r"^\*+\s*'*([^:]{3,60}?)'*\s*:\s*(.+)$", line)
            if not mm:
                continue
            label = plain(mm.group(1)).strip()
            names = [n.strip(" .") for n in re.split(r",| and |;", plain(mm.group(2))) if n.strip(" .")]
            award = AWARD_LABELS.get(label.lower().rstrip("s") if label.lower().rstrip("s") in AWARD_LABELS else label.lower(), label)
            for n in names:
                if len(n) > 40 or not re.search(r"[A-Z]", n):
                    continue
                n = re.sub(r"\s*\(.*?\)", "", n).strip()
                awards.append(dict(season=season, player=n, award=award, detail=None, source="wikipedia"))
                if award == "Captain":
                    captains[season].append(n)
                if award == "Team MVP":
                    mvp.setdefault(season, n)

# Articles shorten repeat mentions to a surname ("Woodson"); expand from that season's roster/award names.
full_names = defaultdict(set)
for r in roster:
    full_names[r["season"]].add(r["player"])
for a in awards:
    if " " in a["player"]:
        full_names[a["season"]].add(a["player"])
coach_names = {c["full_name"] for c in coaches}
for a in awards:
    if " " not in a["player"]:
        hits = {n for n in full_names[a["season"]] | coach_names if n.split()[-1] == a["player"]}
        if len(hits) == 1:
            a["player"] = hits.pop()
import honors   # official media guide honors + All-Big Ten lists, merged with these season-article awards
tables["mich_awards"] = honors.build(dedupe(awards, ["season", "player", "award"]))
# two program-page names can redirect to the same article (Little Brown Jug): keep one copy
tables["mich_wiki_sections"] = dedupe(wiki_sections, ["page_title", "ord"])
# CFBD wins a season/player collision (has ids, height, hometown); Wikipedia fills the years CFBD lacks.
# CFBD rows that carry a class year are a later snapshot repeated across seasons (same number every
# year), so their jersey can be wrong; Wikipedia's season-article roster is per-season. Prefer it there.
def _k(r):
    return (r["season"], re.sub(r"[^a-z]", "", (r["player"] or "").lower()))
wiki_num = {_k(r): r["jersey"] for r in roster if r["source"] == "wikipedia" and r.get("jersey") is not None}
for r in roster:
    if r["source"] == "cfbd" and r.get("class_year") is not None and _k(r) in wiki_num:
        r["jersey"] = wiki_num[_k(r)]
tables["mich_roster"] = dedupe(roster, ["season", "player"])

# ── seasons ─────────────────────────────────────────────────────────────────
rec = {r["year"]: r for r in load("records", "all")}
one = lambda kind, y, key: (load(kind, y) or [{}])[0].get(key)
seasons = []
for y in YEARS:
    r = rec.get(y)
    if not r:
        continue
    gs = [g for g in tables["mich_games"] if g["season"] == y and g["mich_points"] is not None]
    bowl = next((g for g in gs if g["season_type"] == "postseason"), None)
    final = lambda poll: next((p["rank"] for p in polls if p["season"] == y and p["season_type"] == "postseason"
                               and p["poll"] == poll and p["school"] == TEAM), None)
    pre = next((p["rank"] for p in polls if p["season"] == y and p["season_type"] == "regular" and p["week"] == 1
                and p["poll"] == "AP Top 25" and p["school"] == TEAM), None)
    cfp = [p for p in polls if p["season"] == y and p["poll"] == "Playoff Committee Rankings" and p["school"] == TEAM]
    rr = load("recruiting_rank", y)
    seasons.append(dict(
        season=y, head_coach=coach_by_year.get(y), conference=r.get("conference"),
        wins=r["total"]["wins"], losses=r["total"]["losses"], ties=r["total"]["ties"],
        conf_wins=r["conferenceGames"]["wins"], conf_losses=r["conferenceGames"]["losses"], conf_ties=r["conferenceGames"]["ties"],
        home_wins=r["homeGames"]["wins"], home_losses=r["homeGames"]["losses"],
        away_wins=r["awayGames"]["wins"], away_losses=r["awayGames"]["losses"],
        neutral_wins=r["neutralSiteGames"]["wins"], neutral_losses=r["neutralSiteGames"]["losses"],
        points_for=sum(g["mich_points"] for g in gs), points_against=sum(g["opp_points"] for g in gs),
        preseason_ap_rank=pre, final_ap_rank=final("AP Top 25"), final_coaches_rank=final("Coaches Poll"),
        final_cfp_rank=max(cfp, key=lambda p: (p["season_type"] == "postseason", p["week"]))["rank"] if cfp else None,
        bowl_name=bowl["notes"] if bowl else None, bowl_result=bowl["result"] if bowl else None,
        recruiting_class_rank=rr[0]["rank"] if rr else None, recruiting_class_points=rr[0]["points"] if rr else None,
        captains=captains.get(y) or None, mvp=mvp.get(y), wiki_title=wiki_title.get(y)))
tables["mich_seasons"] = seasons

os.makedirs(OUT, exist_ok=True)
for t, rows in tables.items():
    json.dump(rows, open(os.path.join(OUT, f"{t}.json"), "w"), default=str)
    print(f"{t:28s} {len(rows):>7,}")
