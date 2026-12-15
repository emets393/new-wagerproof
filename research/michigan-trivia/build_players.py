"""Build the player-stat tables the trivia game is built on (run after build_rows.py + parse_letterwinners.py).

  mich_player_game_stats    one row per player x game x category, canonical columns, all sources:
                              1986-1999 Bentley official game sheets (data/bentley_json, transcribed)
                              2004-2026 CFBD box scores
  mich_player_season_stats  one row per player x season x category:
                              official MGoBlue season report where transcribed (data/season_reports_json),
                              else the sum of that season's game rows
  mich_records              official record book top-N lists (data/record_book.json)

Every Michigan row carries player_id = the letterwinner id when the name matches one, so a player's
games, seasons and career join up across sources that spell names differently
("C.WILLIAMS" / "Williams, Clarence" / "Clarence Williams").
"""
import glob, json, os, re, unicodedata
from collections import defaultdict

HERE = os.path.dirname(__file__)
D = os.path.join(HERE, "data")
ROWS = os.path.join(D, "rows")
TEAM = "Michigan"

STAT_COLS = ["att", "comp", "int", "yds", "td", "long", "rec", "gain", "loss", "punts", "blocked", "made",
             "xp_made", "xp_att", "ret", "solo", "ast", "tot", "tfl", "tfl_yds", "sacks", "sack_yds",
             "fum_rec", "ff", "pbu", "qb_hurries", "fumbles", "fumbles_lost", "pts",
             "two_pt", "safety", "rush", "pr", "kr", "ir", "fr", "total", "plays", "pass"]
MAX_COLS = {"long"}     # combine by max, not sum, when rolling up

# ── letterwinners = player master ───────────────────────────────────────────
# This script rewrites mich_letterwinners.json (common_name, filled jerseys), so regenerate it from the
# PDF first: otherwise a previous run's filled-in values would stick.
import runpy, contextlib, io
with contextlib.redirect_stdout(io.StringIO()):
    runpy.run_path(os.path.join(os.path.dirname(os.path.abspath(__file__)), "parse_letterwinners.py"), run_name="__main__")
lw = json.load(open(os.path.join(ROWS, "mich_letterwinners.json")))
for i, p in enumerate(lw, 1):
    p["player_id"] = i
modern = [p for p in lw if p["last_year"] and p["last_year"] >= 1980 and p["last_name"].strip()]

NICK = {"chris": "christopher", "tom": "thomas", "mike": "michael", "jim": "james", "bill": "william",
        "will": "william", "bob": "robert", "rob": "robert", "dave": "david", "dan": "daniel", "joe": "joseph",
        "matt": "matthew", "nick": "nicholas", "tony": "anthony", "steve": "steven", "jon": "jonathan",
        "ben": "benjamin", "sam": "samuel", "alex": "alexander", "zach": "zachary", "jake": "jacob",
        "ed": "edward", "greg": "gregory", "jeff": "jeffrey", "andy": "andrew", "drew": "andrew", "pat": "patrick",
        "tim": "timothy", "ron": "ronald", "don": "donald", "rick": "richard", "rich": "richard", "dick": "richard",
        "ken": "kenneth", "larry": "lawrence", "jerry": "gerald", "fred": "frederick", "charlie": "charles",
        "chuck": "charles", "doug": "douglas", "phil": "philip", "ray": "raymond", "nate": "nathan",
        "ricky": "richard", "rickey": "richard", "bobby": "robert", "billy": "william", "jimmy": "james",
        "johnny": "john", "tommy": "thomas", "danny": "daniel", "mikey": "michael", "stevie": "steven",
        "jamie": "james", "kenny": "kenneth", "timmy": "timothy", "freddie": "frederick", "eddie": "edward"}


def norm(s):
    s = unicodedata.normalize("NFKD", s or "").encode("ascii", "ignore").decode()   # Meskó -> Mesko
    s = re.sub(r"\b(jr|sr|ii|iii|iv)\b\.?", "", s.lower())
    return re.sub(r"[^a-z]", "", s)


def first_ok(a, b):
    """Do two first names plausibly refer to the same person? (initials and nicknames allowed)"""
    a, b = norm(a), norm(b)
    if not a or not b:
        return True
    if len(a) == 1 or len(b) == 1:
        return a[0] == b[0]
    a, b = NICK.get(a, a), NICK.get(b, b)
    return a == b or a.startswith(b) or b.startswith(a) or (len(a) >= 4 and a in b) or (len(b) >= 4 and b in a)   # Lano / Delano


by_last = defaultdict(list)
for p in modern:
    by_last[norm(p["last_name"].split()[-1])].append(p)
    by_last[norm(p["last_name"])].append(p)
# honors, the draft and NFL careers reach back before 1980, so those links search every letterwinner
by_last_all = defaultdict(list)
for p in lw:
    if p["last_name"].strip() and p["first_year"] and p["last_year"]:
        by_last_all[norm(p["last_name"].split()[-1])].append(p)
        by_last_all[norm(p["last_name"])].append(p)


def split_name(raw):
    """'C.WILLIAMS' / 'Williams, Clarence' / 'Clarence Williams' / 'BIAKABUTUKA' -> (first, last)."""
    raw = re.sub(r",?\s+(Jr|Sr|II|III|IV)\.?$", "", (raw or "").strip(), flags=re.I)   # "Devin Bush Jr."
    if "," in raw:
        last, first = [x.strip() for x in raw.split(",", 1)]
    elif " " not in raw and re.match(r"^[A-Za-z]{1,3}\.\S", raw):   # Bentley style "C.WILLIAMS"
        first, last = raw.split(".", 1)
    elif " " in raw:
        first, last = raw.rsplit(" ", 1)
    else:
        first, last = "", raw
    return first.strip(" ."), last.strip(" .")


_cache = {}


POS_FOR = {"rushing": "QB RB TB FB WR TE SE", "passing": "QB RB TB WR", "receiving": "WR TE SE RB TB FB",
           "defense": "DB LB DL DT DE CB S MG EDGE FS SS ILB OLB NG", "interceptions": "DB LB CB S FS SS ILB OLB",
           "field_goals": "K PK", "punting": "P K PK"}


def match_player(raw, season, jersey=None, category=None):
    """Letterwinner for a Michigan stat line, or None. Season must fall within letter years (±1 for
    redshirts / pre-letter seasons); ties broken by first name, then jersey's last digit."""
    key = (raw, season, jersey, category)
    if key in _cache:
        return _cache[key]
    first, last = split_name(raw)
    cands = [p for p in by_last.get(norm(last), []) if p["first_year"] - 1 <= season <= p["last_year"] + 1]
    if not cands and " " in (raw or "").strip() and "," not in raw:
        # a two-word surname printed alone ("VAN DYNE" = VanDyne) splits as first "Van", last "Dyne"
        whole = [p for p in by_last.get(norm(raw), []) if p["first_year"] - 1 <= season <= p["last_year"] + 1]
        if whole:
            first, cands = "", whole
    cands = list({id(p): p for p in cands}.values())
    if len(cands) > 1:
        cands = [p for p in cands if first_ok(first, p["first_name"])] or cands
    if len(cands) > 1:
        cands = [p for p in cands if p["first_year"] <= season <= p["last_year"]] or cands
    if len(cands) > 1 and jersey:
        j = re.sub(r"\D", "", str(jersey))
        if j:
            cands = [p for p in cands if any(str(n).endswith(j) for n in (p["jerseys"] or []))] or cands
    if len(cands) > 1 and category in POS_FOR:   # "POWERS" rushing: the tailback, not the lineman
        ok = set(POS_FOR[category].split())
        cands = [p for p in cands if ok & set(re.split(r"[/ ]", p["position"] or ""))] or cands
    # one candidate left: accept a compatible first name, or at least the same first initial
    # ("Jon" Vaughn = "Johnathon" Vaughn) since nobody else with that surname fits the season
    out = None
    if len(cands) == 1:
        f1, f2 = norm(first), norm(cands[0]["first_name"])
        if first_ok(first, cands[0]["first_name"]) or (f1 and f2 and (f1[0] == f2[0] or f1 in f2)):
            out = cands[0]
        # surname only ("POWERS"): accept when the lone candidate lettered that very season
        elif not f1 and cands[0]["first_year"] <= season <= cands[0]["last_year"]:
            out = cands[0]
    _cache[key] = out
    return out


def display(raw, p):
    if p:
        return p["full_name"]
    first, last = split_name(raw)
    return f"{first.title()} {last.title()}".strip() if raw and raw.isupper() else f"{first} {last}".strip()


# ── games (CFBD ids) for date/opponent lookups ──────────────────────────────
games = json.load(open(os.path.join(ROWS, "mich_games.json")))
game_by_date = {g["start_date"][:10]: g for g in games}


def find_game(date, opponent, season):
    if date in game_by_date:
        return game_by_date[date]
    # dates in CFBD are UTC; late kickoffs land on the next day
    for g in games:
        if g["season"] == season and (opponent or "").split()[0].lower() in g["opponent"].lower():
            return g
    return None


game_rows = []


def add(game, team, raw, jersey, category, stats, source):
    is_m = team == TEAM
    p = match_player(raw, game["season"], jersey, category) if is_m else None
    row = dict(game_id=game["game_id"], season=game["season"], team=team, is_michigan=is_m,
               player_id=p["player_id"] if p else None, player=display(raw, p) if is_m else raw,
               name_as_printed=raw, jersey=str(jersey) if jersey not in (None, "") else None,
               category=category, source=source)
    for c in STAT_COLS:
        row[c] = stats.get(c)
    game_rows.append(row)


# ── 1986-1999: Bentley sheets ───────────────────────────────────────────────
unmatched_games = []
for f in sorted(glob.glob(os.path.join(D, "bentley_json", "*.json"))):
    d = json.load(open(f))
    g = find_game(d.get("date", ""), d.get("opponent"), d["season"])
    if not g:
        unmatched_games.append(os.path.basename(f))
        continue
    for r in d["rows"]:
        if (r.get("extra") or {}).get("struck_through"):
            continue                            # line crossed out by hand on the sheet = voided
        stats = {k: v for k, v in r.items() if k in STAT_COLS}
        # handwritten forms put some canonical stats (pbu, int on defense rows) under "extra"
        ex = r.get("extra") or {}
        for k, v in ex.items():
            if k in STAT_COLS and stats.get(k) is None and isinstance(v, (int, float)):
                stats[k] = v
        # pen corrections on the sheet (often "includes coach films") are the official figure: they win
        if isinstance(ex.get("hand_solo"), (int, float)) or isinstance(ex.get("hand_ast"), (int, float)):
            stats["solo"] = ex.get("hand_solo", stats.get("solo"))
            stats["ast"] = ex.get("hand_ast", stats.get("ast"))
            stats["tot"] = (stats["solo"] or 0) + (stats["ast"] or 0)
        if isinstance(ex.get("att_handwritten"), (int, float)):
            stats["att"] = ex["att_handwritten"]
        if ex.get("hand_corrected_yds") not in (None, ""):
            stats["yds"] = int(str(ex["hand_corrected_yds"]))
        if ex.get("gross_handwritten") not in (None, "") and stats.get("gain") is None:
            stats["gain"] = int(str(ex["gross_handwritten"]))
        for k, v in re.findall(r"\b(att|comp|yds|int|td)\s+(-?\d+)", str(ex.get("hand_corrected") or "")):
            stats[k] = int(v)
        add(g, TEAM if r["team"] == TEAM else g["opponent"], r["name"], r.get("jersey"), r["category"], stats, "bentley")

# ── 1997-2026: MGoBlue official box scores (StatCrew) ───────────────────────
# Preferred over Bentley and CFBD for any game it covers: official, digital, both teams, with defense.
BOX_MAP = {
    "RushPlay": ("rushing", {"attempts": "att", "gain": "gain", "loss": "loss", "yards": "yds",
                             "touchdowns": "td", "longestRush": "long"}),
    "PassPlay": ("passing", {"attempts": "att", "completions": "comp", "interceptions": "int", "yards": "yds",
                             "touchdowns": "td", "longestPass": "long"}),
    "ReceptionPlay": ("receiving", {"number": "rec", "yards": "yds", "touchdowns": "td", "longestReception": "long"}),
    "PuntPlay": ("punting", {"number": "punts", "yards": "yds", "longestPunt": "long", "blocked": "blocked"}),
    "FieldGoalPlay": ("field_goals", {"made": "made", "attempts": "att", "longestFieldGoal": "long"}),
    "KickReturnPlay": ("kick_returns", {"number": "ret", "yards": "yds", "touchdowns": "td", "longestKickReturn": "long"}),
    "PuntReturnPlay": ("punt_returns", {"number": "ret", "yards": "yds", "touchdowns": "td", "longestPuntReturn": "long"}),
    "InterceptionReturnPlay": ("interceptions", {"number": "int", "yards": "yds", "touchdowns": "td",
                                                 "longestInterceptionReturn": "long"}),
    "DefensePlay": ("defense", {"tacklesUnassisted": "solo", "tacklesAssisted": "ast", "totalTackles": "tot",
                                "totalTacklesForLoss": "tfl", "tackleForLossYards": "tfl_yds", "totalSacks": "sacks",
                                "sackYardsForLoss": "sack_yds", "fumblesRecovered": "fum_rec", "fumblesForces": "ff",
                                "passBreakups": "pbu", "quarterbackHurries": "qb_hurries", "blockedKicks": "blocked"}),
    "FumblePlay": ("fumbles", {"number": "fumbles", "lost": "fumbles_lost"}),
}


def bnum(v):
    try:
        f = float(str(v).replace(",", ""))
        return int(f) if f.is_integer() else f
    except (TypeError, ValueError):
        return None


def box_game(b):
    parts = [int(x) for x in b["gameDate"].split()[0].split("/")]
    if len(parts) == 2:                         # a few sheets print "10/22" with no year; take it from the file name
        parts.append(int(os.path.basename(b["_file"])[:4]) + (1 if parts[0] < 6 else 0))
    m, d, y = parts
    season = y if m > 6 else y - 1
    import datetime as _dt
    day = _dt.date(y, m, d)
    for off in (0, 1, -1):                      # CFBD dates are UTC
        g = game_by_date.get(str(day + _dt.timedelta(days=off)))
        if g and g["season"] == season:
            return g
    # a few boxes print the wrong date (2021 Wisconsin says 10/04, played 10/02): match on opponent
    opp = b["visitingTeamName"] if b["homeTeamName"] == TEAM else b["homeTeamName"]
    w = re.sub(r"[^a-z ]", "", (opp or "").lower()).split()
    hits = [g for g in games if g["season"] == season and w and w[0] in g["opponent"].lower()
            and abs((_dt.date.fromisoformat(g["start_date"][:10]) - day).days) <= 7]
    return hits[0] if len(hits) == 1 else None


box_games = set()
for f in sorted(glob.glob(os.path.join(D, "raw", "mgoblue_box", "*.json"))):
    b = json.load(open(f))
    b["_file"] = f
    g = box_game(b)
    if not g:
        unmatched_games.append(os.path.basename(f))
        continue
    box_games.add(g["game_id"])
    for side in ("homeTeam", "visitingTeam"):
        t = b[side]
        team = TEAM if t.get("isTenantTeam") or t.get("name") == TEAM else g["opponent"]
        for pl in t.get("players") or []:
            # checkName is the StatCrew name as typed ("GIBBONS,BRENDAN"). The roster-linked name is
            # wrong ~1% of the time (Gibbons' kicks show as "Jeremy Clark"), so use it only when surnames agree
            cn = (pl.get("checkName") or "").strip()
            name = pl.get("playerFirstLastName") or pl.get("name")
            if cn:
                cl = re.sub(r"[^A-Z]", "", cn.split(",")[0].upper())
                if not cl or cl not in re.sub(r"[^A-Z]", "", (name or "").upper()):
                    name = ", ".join(x.strip().title() for x in cn.split(",", 1))
            if not name or name.upper().startswith("TEAM"):
                name = "Team"
            for play in pl.get("plays") or []:
                ty = play.get("typeOf")
                if ty == "ScoringPlay":
                    td, fg, sf = (bnum(play.get(k)) or 0 for k in ("touchdowns", "fieldgoals", "safeties"))
                    xm, xa = bnum(play.get("patKicksMade")) or 0, bnum(play.get("patKicksAtt")) or 0
                    two = sum(bnum(play.get(k)) or 0 for k in ("patRushesMade", "patReceptions"))
                    pts = 6 * td + 3 * fg + 2 * sf + xm + 2 * two + 2 * (bnum(play.get("patDxp")) or 0)
                    if pts:
                        add(g, team, name, pl.get("uniform"), "scoring",
                            dict(td=td, made=fg, safety=sf, xp_made=xm, xp_att=xa, two_pt=two, pts=pts), "mgoblue_box")
                    continue
                if ty not in BOX_MAP:
                    continue
                cat, mp = BOX_MAP[ty]
                stats = {c: bnum(play.get(k)) for k, c in mp.items()}
                if not any(v for v in stats.values()):
                    continue
                add(g, team, name, pl.get("uniform"), cat, stats, "mgoblue_box")

# Bentley rows for games the official box covers are dropped (box is digital, Bentley is transcribed)
game_rows[:] = [r for r in game_rows if not (r["source"] == "bentley" and r["game_id"] in box_games)]

# ── 2004-2026: CFBD box scores ──────────────────────────────────────────────
CFBD_CAT = {"passing": "passing", "rushing": "rushing", "receiving": "receiving", "defensive": "defense",
            "interceptions": "interceptions", "kickReturns": "kick_returns", "puntReturns": "punt_returns",
            "kicking": "field_goals", "punting": "punting", "fumbles": "fumbles"}
CFBD_STAT = {("passing", "YDS"): "yds", ("passing", "TD"): "td", ("passing", "INT"): "int",
             ("rushing", "CAR"): "att", ("rushing", "YDS"): "yds", ("rushing", "TD"): "td", ("rushing", "LONG"): "long",
             ("receiving", "REC"): "rec", ("receiving", "YDS"): "yds", ("receiving", "TD"): "td", ("receiving", "LONG"): "long",
             ("defensive", "TOT"): "tot", ("defensive", "SOLO"): "solo", ("defensive", "SACKS"): "sacks",
             ("defensive", "TFL"): "tfl", ("defensive", "PD"): "pbu", ("defensive", "QB HUR"): "qb_hurries",
             ("defensive", "TD"): "td", ("interceptions", "INT"): "int", ("interceptions", "YDS"): "yds",
             ("interceptions", "TD"): "td", ("kickReturns", "NO"): "ret", ("kickReturns", "YDS"): "yds",
             ("kickReturns", "LONG"): "long", ("kickReturns", "TD"): "td", ("puntReturns", "NO"): "ret",
             ("puntReturns", "YDS"): "yds", ("puntReturns", "LONG"): "long", ("puntReturns", "TD"): "td",
             ("kicking", "LONG"): "long", ("kicking", "PTS"): "pts", ("punting", "NO"): "punts",
             ("punting", "YDS"): "yds", ("punting", "LONG"): "long", ("fumbles", "FUM"): "fumbles",
             ("fumbles", "LOST"): "fumbles_lost", ("fumbles", "REC"): "fum_rec"}


def num(v):
    try:
        f = float(str(v).replace(",", ""))
        return int(f) if f.is_integer() else f
    except (TypeError, ValueError):
        return None


gid = {g["game_id"]: g for g in games}
for f in sorted(glob.glob(os.path.join(D, "raw", "game_player_stats", "*.json"))):
    for gm in json.load(open(f)):
        g = gid.get(gm["id"])
        if not g or g["game_id"] in box_games:
            continue
        for t in gm["teams"]:
            per = defaultdict(dict)   # (player id, name, category) -> stats
            for c in t["categories"]:
                for ty in c["types"]:
                    for a in ty["athletes"]:
                        k = (str(a["id"]), a["name"].strip(), c["name"])
                        s = a["stat"]
                        if ty["name"] in ("C/ATT", "FG", "XP") and "/" in str(s):
                            m_, a_ = (num(x) for x in str(s).split("/"))
                            pre = {"C/ATT": ("comp", "att"), "FG": ("made", "att"), "XP": ("xp_made", "xp_att")}[ty["name"]]
                            per[k][pre[0]], per[k][pre[1]] = m_, a_
                        elif (c["name"], ty["name"]) in CFBD_STAT:
                            per[k][CFBD_STAT[(c["name"], ty["name"])]] = num(s)
            for (aid, name, cat), stats in per.items():
                if name == "Team" or aid.startswith("-"):
                    name = "Team"
                if cat == "defensive" and stats.get("tot") is not None and stats.get("solo") is not None:
                    stats["ast"] = stats["tot"] - stats["solo"]
                add(g, t["team"], name, None, CFBD_CAT[cat], stats, "cfbd")

# ── record book ─────────────────────────────────────────────────────────────
rb_path = os.path.join(D, "record_book.json")
records = []
if os.path.exists(rb_path):
    rb = json.load(open(rb_path))
    for i, r in enumerate(rb["records"], 1):
        records.append(dict(record_id=i, scope=r.get("scope"), who=r.get("who"), category=r.get("category"),
                            stat=r.get("stat"), rank=r.get("rank"), player=r.get("player"), value=r.get("value"),
                            value_text=r.get("value_text"), season=r.get("season"), opponent=r.get("opponent"),
                            date=r.get("date") or None, detail=r.get("detail"), list_name=r.get("list"),
                            page=r.get("page")))

RB_MAP = {("rushing", "yards"): ("rushing", "yds"), ("rushing", "attempts"): ("rushing", "att"),
          ("rushing", "touchdowns"): ("rushing", "td"), ("passing", "yards"): ("passing", "yds"),
          ("passing", "completions"): ("passing", "comp"), ("passing", "attempts"): ("passing", "att"),
          ("passing", "touchdowns"): ("passing", "td"), ("receiving", "yards"): ("receiving", "yds"),
          ("receiving", "receptions"): ("receiving", "rec"), ("receiving", "touchdowns"): ("receiving", "td"),
          ("tackles", "tackles"): ("defense", "tot"), ("sacks", "sacks"): ("defense", "sacks"),
          ("tackles_for_loss", "tackles_for_loss"): ("defense", "tfl"),
          ("interceptions", "interceptions"): ("interceptions", "int"),
          ("kicking", "field_goals"): ("field_goals", "made"), ("punting", "punts"): ("punting", "punts")}
# Same for single-game records: Bentley sheets predate film revisions and CFBD has small errors.
# MGoBlue box scores are the official final line and are left alone.
import datetime as _dt
grow = defaultdict(list)
for r in game_rows:
    if r["is_michigan"] and r["player_id"]:
        grow[(r["game_id"], r["player_id"], r["category"])].append(r)
g_overrides = 0
for r in records:
    if (r["scope"] != "game" or r["who"] != "individual" or r["value"] is None or not r["date"]
            or (r["category"], r["stat"]) not in RB_MAP or not r["date"][:4].isdigit() or int(r["date"][:4]) < 1986):
        continue
    cat, col = RB_MAP[(r["category"], r["stat"])]
    d0 = _dt.date.fromisoformat(r["date"][:10])
    g = next((game_by_date[str(d0 + _dt.timedelta(days=o))] for o in (0, 1) if str(d0 + _dt.timedelta(days=o)) in game_by_date), None)
    if not g:
        continue
    p = match_player(r["player"], g["season"], None, cat)
    rows_ = grow.get((g["game_id"], p["player_id"], cat)) if p else None
    if not rows_ or len(rows_) != 1 or rows_[0]["source"] == "mgoblue_box" or rows_[0][col] == r["value"]:
        continue
    rows_[0][col] = r["value"]
    rows_[0]["source"] += "; record book override"
    g_overrides += 1
print("record-book overrides on game lines:", g_overrides)

# ── season table: official reports first, else roll up games ────────────────
season_rows, official = [], set()
for f in sorted(glob.glob(os.path.join(D, "season_reports_json", "*.json"))):
    d = json.load(open(f))
    y = d["season"]
    for r in d["rows"]:
        official.add((y, r["category"]))
        p = match_player(r["name"], y, r.get("jersey"), r["category"])
        row = dict(season=y, player_id=p["player_id"] if p else None, player=display(r["name"], p),
                   name_as_printed=r["name"], jersey=r.get("jersey"), category=r["category"],
                   games=r.get("games"), source="official_report")
        for c in STAT_COLS:
            row[c] = r.get(c)
        if r["category"] == "scoring":          # report prints FG / PAT as fg, pat_made, pat_att
            row["made"], row["xp_made"], row["xp_att"] = r.get("fg"), r.get("pat_made"), r.get("pat_att")
        season_rows.append(row)

agg = {}
for r in game_rows:
    if not r["is_michigan"] or (r["season"], r["category"]) in official:
        continue
    k = (r["season"], r["player_id"] or r["player"], r["category"])
    a = agg.setdefault(k, dict(season=r["season"], player_id=r["player_id"], player=r["player"],
                               name_as_printed=r["name_as_printed"], jersey=r["jersey"], category=r["category"],
                               games=0, source=f"sum of {r['source']} game sheets", **{c: None for c in STAT_COLS}))
    a["games"] += 1
    for c in STAT_COLS:
        v = r[c]
        if v is None:
            continue
        a[c] = v if a[c] is None else (max(a[c], v) if c in MAX_COLS else a[c] + v)
season_rows += list(agg.values())

# ── record-book override for game-sheet seasons ─────────────────────────────
# 1986-1996 season totals are sums of game sheets: a missing sheet (1987 Northwestern, 1991 Rose
# Bowl) or a post-season film revision (defense) leaves them short of the official figure. Where the
# record book lists that player-season, its official value wins; the row says so in `source`.
srow = {(r["season"], r["player_id"], r["category"]): r for r in season_rows if r["player_id"]}
overrides = 0
for r in records:
    if (r["scope"] != "season" or r["who"] != "individual" or not r["season"] or r["value"] is None
            or (r["category"], r["stat"]) not in RB_MAP):
        continue
    cat, col = RB_MAP[(r["category"], r["stat"])]
    p = match_player(r["player"], r["season"])
    if not p:
        continue
    row = srow.get((r["season"], p["player_id"], cat))
    if row is None:
        if r["season"] < 1986 or any(y == r["season"] and c == cat for y, c in official):
            continue
        row = dict(season=r["season"], player_id=p["player_id"], player=p["full_name"], name_as_printed=r["player"],
                   jersey=None, category=cat, games=None, source="record_book", **{c: None for c in STAT_COLS})
        season_rows.append(row); srow[(r["season"], p["player_id"], cat)] = row
    if row["source"].startswith("official_report") or row[col] == r["value"]:
        continue
    row[col] = r["value"]
    if "record book" not in row["source"]:
        row["source"] += "; record book override"
    overrides += 1
print("record-book overrides on game-sheet seasons:", overrides)


# Common name: letterwinner list uses formal first names ("James Harbaugh", "Thomas Brady"); trivia
# should say what fans say. Take the most frequent full first name printed by the stat sources
# (season reports "Harbaugh, Jim", CFBD "Jim Harbaugh") and the record book; fall back to the formal name.
seen = defaultdict(lambda: defaultdict(int))
for r in game_rows + season_rows:
    if r.get("player_id") and r["name_as_printed"]:
        first, last_ = split_name(r["name_as_printed"])
        if len(first.strip(".")) > 1 and not r["name_as_printed"].isupper():
            seen[r["player_id"]][f"{first} {last_}".strip()] += 1
for r in records:
    if r["who"] == "individual" and r["player"] and r["season"]:
        p = match_player(r["player"], r["season"])
        if p and " " in r["player"].strip() and not re.match(r"^[A-Z]\. ", r["player"]):
            seen[p["player_id"]][r["player"]] += 3     # record book is the program's own usage
lw_by_id = {p["player_id"]: p for p in lw}
# letterwinner PDF garbles a few numbers; fill those from official box scores (most-used number per player)
box_nums = defaultdict(lambda: defaultdict(int))
for r in game_rows:
    if r["player_id"] and r["source"].startswith("mgoblue_box") and r["jersey"] and r["jersey"].isdigit():
        box_nums[r["player_id"]][int(r["jersey"])] += 1
for p in lw:
    if not p["jerseys"] and box_nums.get(p["player_id"]):
        nums = box_nums[p["player_id"]]
        p["jerseys"] = sorted(n for n, c in nums.items() if c >= 3) or [max(nums, key=nums.get)]
# still none (linemen never appear in a box score): take the season-roster number
ros = defaultdict(lambda: defaultdict(int))
for r in json.load(open(os.path.join(ROWS, "mich_roster.json"))):
    if r.get("jersey") is not None:
        ros[(norm(r["last_name"] or ""), norm((r["first_name"] or "")[:3]), r["season"])][int(r["jersey"])] += 1
for p in lw:
    if not p["jerseys"] and p["letter_years"]:
        nums = defaultdict(int)
        for y in p["letter_years"]:
            for n, c in ros.get((norm(p["last_name"]), norm((p["first_name"] or "")[:3]), y), {}).items():
                nums[n] += c
        if nums:
            p["jerseys"] = sorted(nums, key=lambda n: -nums[n])
for p in lw:
    names = seen.get(p["player_id"])
    p["common_name"] = max(names, key=names.get) if names else p["full_name"]
    p["common_name"] = re.sub(r"\b([A-Z])\.([A-Z])(?=\s)", r"\1.\2.", p["common_name"])   # "J.J McCarthy" -> "J.J. McCarthy"
    q = re.search(r"[“\"]([^”\"]+)[”\"]", p["common_name"])     # James L.“Glen” Steele -> Glen Steele
    if q:
        p["common_name"] = f"{q.group(1)} {p['last_name']}"
for r in game_rows + season_rows:
    if r.get("player_id"):
        r["player"] = lw_by_id[r["player_id"]]["common_name"]

for i, r in enumerate(game_rows, 1):
    r["row_id"] = i
for i, r in enumerate(season_rows, 1):
    r["row_id"] = i
# Draft: link each pick to its letterwinner (drafted the spring after his last season) and copy the pick
# onto the letterwinner, so "was X drafted, by whom" is one row. No draft fields = never drafted.
draft_path = os.path.join(ROWS, "mich_draft_picks.json")
draft = json.load(open(draft_path)) if os.path.exists(draft_path) else []
for p in lw:
    p.update(draft_year=None, draft_round=None, draft_overall=None, draft_team=None)
by_last_modern, by_last = by_last, by_last_all
_cache.clear()
for d in sorted(draft, key=lambda r: (r["year"], r["overall"])):
    p = match_player(d["name"], d["year"] - 1) or match_player(d["name"], d["year"] - 2)
    d["player_id"] = p["player_id"] if p else None
    if p and p["draft_year"] is None:          # first selection wins (pre-merger players could be picked twice)
        p.update(draft_year=d["year"], draft_round=d["round"], draft_overall=d["overall"], draft_team=d["nfl_team"])
json.dump(draft, open(draft_path, "w"))

# Awards: link to the letterwinner. Honors go back to 1898, so search the all-time list, not just `modern`;
# Hall of Fame rows carry the induction year, so fall back to a unique exact-name match.
awards_path = os.path.join(ROWS, "mich_awards.json")
awards = json.load(open(awards_path)) if os.path.exists(awards_path) else []

by_name = defaultdict(list)
for p in lw:
    for n in {p.get("full_name"), p.get("common_name")} - {None}:
        by_name[norm(n)].append(p)
for a in awards:
    a["player_id"] = None
    if a["category"] == "Coaching" or a.get("position") == "Coach" or not a["season"]:
        continue
    p = None if a["category"] == "Hall of Fame" else match_player(a["player"], a["season"])
    if not p and len({x["player_id"] for x in by_name.get(norm(a["player"]), [])}) == 1:
        p = by_name[norm(a["player"])][0]
    if p:
        a["player_id"], a["player"] = p["player_id"], p["common_name"]

# ── NFL careers (nflverse) — linked here while the all-time surname index is active ─────────────
import nfl_careers, hometown_geo
nfl_p = nfl_careers.players()
nfl_m = nfl_careers.michigan(nfl_p)
nfl_link = {}                                       # gsis_id -> letterwinner
for g, name, dy, rk in zip(nfl_m.gsis_id, nfl_m.display_name, nfl_m.draft_year, nfl_m.rookie_season):
    y = int(dy) if dy == dy and dy else int(rk) if rk == rk and rk else None
    if not y:
        continue
    p = next((x for x in (match_player(name, y - k) for k in (1, 2, 3)) if x), None)
    if p:
        nfl_link[g] = p
# drafted letterwinners whose nflverse college field omits Michigan: find by name + draft year
linked_ids = {p["player_id"] for p in nfl_link.values()}
nfl_by_name = defaultdict(list)
for g, name, dy in zip(nfl_p.gsis_id, nfl_p.display_name, nfl_p.draft_year):
    nfl_by_name[(norm(name), dy)].append(g)
for p in lw:
    if p["draft_year"] and p["player_id"] not in linked_ids:
        hits = nfl_by_name.get((norm(p["common_name"]), float(p["draft_year"]))) or \
               nfl_by_name.get((norm(p["full_name"]), float(p["draft_year"]))) or []
        if len(hits) == 1:
            nfl_link[hits[0]] = p
events = nfl_careers.team_seasons(nfl_link)
nfl_rows = []
for g, p in nfl_link.items():
    for i, st in enumerate(nfl_careers.stints(events.get(g, [])), 1):
        nfl_rows.append(dict(gsis_id=g, stint=i, player_id=p["player_id"], player=p["common_name"],
                             franchise=st["franchise"], team_name=nfl_careers.team_name(st["franchise"], st["first"]),
                             first_season=st["first"], last_season=st["last"], seasons=st["seasons"]))
json.dump(nfl_rows, open(os.path.join(ROWS, "mich_nfl_careers.json"), "w"))
print(f"NFL: {len(nfl_link)} Michigan players linked, {len({r['player_id'] for r in nfl_rows})} with a counted "
      f"season, {len(nfl_rows)} team stints")

by_last = by_last_modern
_cache.clear()
json.dump(awards, open(awards_path, "w"))
print(f"awards {len(awards)}, linked {sum(1 for a in awards if a['player_id'])}"
      f" (players, 1986+: {sum(1 for a in awards if a['player_id'] and a['season'] >= 1986)}/"
      f"{sum(1 for a in awards if a['season'] >= 1986 and a['category'] != 'Coaching')})")
print(f"draft picks {len(draft)}, linked to a letterwinner {sum(1 for d in draft if d['player_id'])}"
      f" (1986+: {sum(1 for d in draft if d['player_id'] and d['year'] >= 1987)}/{sum(1 for d in draft if d['year'] >= 1987)})")
# Transfers drafted from their next school (Trevor Pryce, Clemson) are not on Wikipedia's Michigan draft
# list; nflverse records every player's draft, so fill those from it and name the school.
nfl_draft = {}
for g, p in nfl_link.items():
    r = nfl_p[nfl_p.gsis_id == g].iloc[0]
    if r.draft_year == r.draft_year and r.draft_team == r.draft_team and not p["draft_year"]:
        y = int(r.draft_year)
        p.update(draft_year=y, draft_round=int(r.draft_round), draft_overall=int(r.draft_pick),
                 draft_team=nfl_careers.team_name(nfl_careers.franchise(r.draft_team, y), y))
        colleges = [c.strip() for c in str(r.college_name).split(";") if c.strip() != "Michigan"]
        nfl_draft[p["player_id"]] = f"drafted out of {colleges[-1]}" if colleges else None
print(f"draft filled from nflverse for {len(nfl_draft)} letterwinners (transfers / missing from the list)")

# Map clue: hometown -> state code + center point (Census gazetteer; foreign towns pinned by hand)
for p in lw:
    code, country, lat, lon = hometown_geo.locate(p["hometown_city"], p["hometown_state"])
    p.update(hometown_state_code=code, hometown_country=country, hometown_lat=lat, hometown_lon=lon)

# ── mich_player_clues: the progressive map clue, one row per player, clues in the order shown ──────
import zlib
best = defaultdict(int)          # fame score from honors: used to pick recognisable players, not shown
for a in awards:
    if not a["player_id"]:
        continue
    pts = {"Consensus All-American": 10}.get(a["award"], 0)
    if a["award"] == "All-American":
        pts = {"first": 6, "second": 3, "third": 2}.get(a["team"], 2)
    elif a["award"] == "All-Big Ten":
        pts = {"first": 4, "second": 2, "third": 1}.get(a["team"], 0)
    elif a["category"] in ("National award", "Big Ten award"):
        r = a["result"] or ""
        pts = (15 if a["award"] == "Heisman Trophy" and r == "winner" else 8 if r in ("winner", "co-winner")
               else 4 if a["award"] == "Heisman Trophy" else 2 if r == "finalist" else 0)
    best[a["player_id"]] += pts
pro_honor = {d["player_id"]: d for d in draft if d.get("player_id")}   # NFL fame: Pro Bowl / MVP / HOF
stints_by = defaultdict(list)
for r in nfl_rows:
    stints_by[r["player_id"]].append(r)
clues = []
for p in lw:
    if not p["first_year"]:
        continue
    # his real letter years. This used to be a fuzzed 5-year window "so it doesn't give the years away", but it
    # read as fact on the TV ("Mason Graham, 2022-2026"); owner call 2026-12-14: never show a year he didn't play.
    start = p["first_year"]
    st = sorted(stints_by.get(p["player_id"], []), key=lambda r: r["stint"])
    # "other teams" = every stint after the one he was drafted into
    first_is_draft = bool(st and p["draft_team"] and st[0]["franchise"].split()[-1] in p["draft_team"])
    others = [r["team_name"] for r in (st[1:] if first_is_draft else st)]
    nfl_seasons = sum(r["seasons"] for r in st)
    d = pro_honor.get(p["player_id"], {})
    fame = best[p["player_id"]] + ({1: 5, 2: 3, 3: 3}.get(p["draft_round"], 1) if p["draft_year"] else 0) \
        + min(nfl_seasons, 15) + 15 * bool(d.get("hall_of_fame")) + 10 * bool(d.get("mvp")) + 5 * bool(d.get("pro_bowl"))
    clues.append(dict(player_id=p["player_id"], player=p["common_name"],
                      clue1_position=p["position"], clue1_window_start=start,
                      clue1_window_end=p["last_year"],
                      clue2_high_school=p["high_school"],
                      clue2_city=hometown_geo.clean_city(p["hometown_city"], p["hometown_state"]),
                      clue2_state=p["hometown_state_code"] or p["hometown_state"], clue2_country=p["hometown_country"],
                      clue2_lat=p["hometown_lat"], clue2_lon=p["hometown_lon"],
                      clue3_jerseys=p["jerseys"],
                      clue4_drafted=bool(p["draft_year"]), clue4_draft_team=p["draft_team"],
                      clue4_draft_year=p["draft_year"], clue4_draft_round=p["draft_round"],
                      clue4_note=nfl_draft.get(p["player_id"]),
                      clue5_other_nfl_teams=others, nfl_seasons=nfl_seasons,
                      first_year=p["first_year"], last_year=p["last_year"], fame_score=fame))
json.dump(clues, open(os.path.join(ROWS, "mich_player_clues.json"), "w"))

# ── Formation game: season starting lineups -> who started where, drawn with each starter's NFL draft team ──
import difflib, lineups
by_last, by_last_modern = by_last_all, by_last     # 1986 starters lettered back to 1983
_cache.clear()
roster_jersey = {}
for r in json.load(open(os.path.join(ROWS, "mich_roster.json"))):
    if r.get("jersey") is not None:
        roster_jersey.setdefault((r["season"], norm(r["player"])), r["jersey"])


def link_starter(name, season):
    p = match_player(name, season)
    if p:
        return p
    # page typos ("Blake Courum", "Trebor Keegan"): closest letterwinner who lettered within a year
    pool = [x for x in lw if x["first_year"] and x["first_year"] - 1 <= season <= x["last_year"] + 1]
    names = {norm(x["common_name"]): x for x in pool} | {norm(x["full_name"]): x for x in pool}
    hit = difflib.get_close_matches(norm(name), list(names), n=1, cutoff=0.82)
    if hit:
        return names[hit[0]]
    # first name printed differently from the letterwinner list ("Todd Plate" = William Plate)
    same = [x for x in pool if norm(x["last_name"]) == norm(name.split()[-1])]
    return same[0] if len(same) == 1 else None


# drawing coordinates (yards-ish): offense line of scrimmage y=0, backs negative; defense y>0 upfield
def layout(spots, side):
    def spread(group, y, width):
        n = len(group)
        for i, sp in enumerate(group):
            sp["x"], sp["y"] = (round(-width / 2 + width * i / (n - 1), 1) if n > 1 else 0.0), y
    by = defaultdict(list)
    for sp in spots:
        by[sp["role"]].append(sp)
    if side == "offense":
        line = sorted(by["LT"] + by["LG"] + by["C"] + by["RG"] + by["RT"] + by["OL"],
                      key=lambda sp: ["LT", "LG", "C", "RG", "RT", "OL"].index(sp["role"]))
        spread(line, 0.0, 4.0 * (len(line) - 1) / 4 if len(line) > 1 else 0)
        for i, sp in enumerate(by["TE"]):
            sp["x"], sp["y"] = (3.0 if i == 0 else -3.0), 0.0
        for i, sp in enumerate(by["WR"]):
            sp["x"], sp["y"] = [(-7.0, 0.0), (7.0, 0.0), (5.0, -0.8), (-5.0, -0.8)][min(i, 3)]
        for sp in by["QB"]:
            sp["x"], sp["y"] = 0.0, -1.2
        backs = by["FB"] + by["RB"]
        for i, sp in enumerate(backs):
            sp["x"], sp["y"] = [(0.0, -2.6), (0.0, -3.8), (1.5, -3.2)][min(i, 2)] if len(backs) > 1 else (0.0, -3.4)
    else:
        dl = by["DE"][:1] + by["DT"] + by["NT"] + by["DE"][1:]
        spread(dl, 1.0, 5.5 if len(dl) >= 4 else 4.0)
        spread(by["LB"], 3.5, 5.0 if len(by["LB"]) > 2 else 3.0)
        dbs = by["CB"] + by["DB"] + by["S"]
        corners, safeties = dbs[:2], dbs[2:]
        for i, sp in enumerate(corners):
            sp["x"], sp["y"] = (-7.0 if i == 0 else 7.0), 2.0
        spread(safeties, 7.0 if len(safeties) <= 2 else 6.0, 5.0 if len(safeties) <= 2 else 8.0)
    for sp in spots:                     # an unrecognised label still gets drawn (and every row keeps x/y)
        sp.setdefault("x", 0.0)
        sp.setdefault("y", -5.0 if side == "offense" else 9.0)
    return spots


lineup_rows, formation_rows = [], []
for season in range(1986, 2027):
    path = os.path.join(D, "raw", "bentley_teams", f"{season}.htm")
    if os.path.exists(path):
        rows, src = lineups.bentley(season), "bentley"
    else:
        rows, src = lineups.box(season)[0], "mgoblue box"
    if not rows:
        continue
    for r in rows:
        p = link_starter(r["player"], season)
        r.update(season=season, source=src, player_id=p["player_id"] if p else None,
                 player=p["common_name"] if p else r["player"], name_as_printed=r["player"])
        lineup_rows.append(r)
    for side in ("offense", "defense"):
        spots = [dict(x) for x in lineups.formation(rows, side)]
        for i, sp in enumerate(spots, 1):
            p = lw_by_id.get(sp["player_id"])
            jersey = roster_jersey.get((season, norm(sp["player"])))
            if jersey is None and p and p["jerseys"]:
                jersey = p["jerseys"][0] if len(p["jerseys"]) == 1 else None
            formation_rows.append(dict(
                # show the name fans know as Bentley prints it ("Greg Skrepenak", not the letterwinner list's
                # "Gregory"), unless the printed surname is a typo of the linked player's ("Courum")
                season=season, side=side, spot=i, role=sp["role"], label=sp["label"],
                player=(sp["name_as_printed"] if not p or norm(sp["name_as_printed"].split()[-1]) ==
                        norm(p["last_name"].split()[-1]) else sp["player"]),
                player_id=sp["player_id"], starts=sp["starts"], jersey=jersey,
                drafted=bool(p and p["draft_year"]),
                nfl_team=p["draft_team"] if p and p["draft_year"] else "N/A",
                draft_year=p["draft_year"] if p else None, draft_round=p["draft_round"] if p else None,
                source=src))
        layout([f for f in formation_rows if f["season"] == season and f["side"] == side], side)
by_last = by_last_modern
_cache.clear()
for i, r in enumerate(lineup_rows, 1):
    r["row_id"] = i
json.dump(lineup_rows, open(os.path.join(ROWS, "mich_season_starters.json"), "w"))
json.dump(formation_rows, open(os.path.join(ROWS, "mich_formations.json"), "w"))

# ── Best player at each jersey number (points per jersey; rules in jersey_best.SCORING) ──
import jersey_best
import questions
jersey_rows, jersey_scoring, jersey_points = jersey_best.build(lw, awards, season_rows, records, draft, roster_jersey, norm,
                                                              questions.starter_seasons(lineup_rows, season_rows))
json.dump(jersey_rows, open(os.path.join(ROWS, "mich_jersey_best.json"), "w"))
json.dump(jersey_scoring, open(os.path.join(ROWS, "mich_jersey_scoring.json"), "w"))
print(f"jersey rankings: {len(jersey_rows)} player-number rows over {len({r['jersey'] for r in jersey_rows})} numbers")
unl = [(r["season"], r["name_as_printed"]) for r in lineup_rows if not r["player_id"]]
print(f"starters: {len(lineup_rows)} lineup rows, {len(unl)} unlinked; formations {len(formation_rows)} spots, "
      f"{len({r['season'] for r in formation_rows})} seasons; drafted spots {sum(r['drafted'] for r in formation_rows)}")
json.dump(unl, open(os.path.join(D, "unlinked_starters.json"), "w"))
print(f"player clues {len(clues)}; 1986+ with fame>0: {sum(1 for c in clues if c['last_year'] >= 1986 and c['fame_score'])}")
json.dump(lw, open(os.path.join(ROWS, "mich_letterwinners.json"), "w"))
json.dump(game_rows, open(os.path.join(ROWS, "mich_player_game_stats.json"), "w"))
json.dump(season_rows, open(os.path.join(ROWS, "mich_player_season_stats.json"), "w"))
json.dump(records, open(os.path.join(ROWS, "mich_records.json"), "w"))

mich = [r for r in game_rows if r["is_michigan"] and r["player"] != "Team"]
print(f"game rows {len(game_rows):,} (Michigan {len(mich):,}, matched to a letterwinner {sum(1 for r in mich if r['player_id']):,})")
print(f"season rows {len(season_rows):,}  official-report seasons {sorted({y for y, _ in official})}  records {len(records):,}")
if unmatched_games:
    print("Bentley sheets with no CFBD game match:", unmatched_games)
miss = defaultdict(int)
for r in mich:
    if not r["player_id"]:
        miss[(r["season"], r["name_as_printed"])] += 1
json.dump(sorted([list(k) + [v] for k, v in miss.items()]), open(os.path.join(D, "unmatched_players.json"), "w"))
print("unmatched Michigan names:", len(miss), "-> data/unmatched_players.json")

# ── Display names + alias table ────────────────────────────────────────────────────────────────────
# The letterwinner list prints formal names ("Gregory Skrepenak", "Zachary T. Adami"). Pick the name fans
# know from sources that print one, then rewrite every player table; keep every variant as an alias so a
# typed guess ("Chris Calloway", "Shoelace") still matches.
from collections import Counter
votes = defaultdict(Counter)
def vote(pid, name, w):
    p = lw_by_id.get(pid)
    if p and name and norm(name.split()[-1]) == norm(p["last_name"].split()[-1]) and len(name.split()) >= 2:
        votes[pid][" ".join(name.split())] += w
for pid, names in seen.items():                       # MGoBlue box scores, 1997+
    for n, c in names.items():
        vote(pid, n, 2 * c)
nfl_name = dict(zip(nfl_p.gsis_id, nfl_p.display_name))
for g, p in nfl_link.items():                         # NFL name (nflverse)
    vote(p["player_id"], nfl_name.get(g), 6)
for r in lineup_rows:                                 # Bentley lineup pages print everyday names
    if r["player_id"] and r["source"] == "bentley":
        vote(r["player_id"], r["name_as_printed"], 3)
for d in draft:
    if d.get("player_id"):
        vote(d["player_id"], d["name"], 4)
for r in json.load(open(os.path.join(ROWS, "mich_roster.json"))):
    if r.get("source") == "wikipedia" and r.get("first_name"):
        p = next((x for x in by_last_all.get(norm(r["last_name"] or ""), [])
                  if x["first_year"] <= r["season"] <= x["last_year"] and first_ok(r["first_name"], x["first_name"])), None)
        if p:
            vote(p["player_id"], r["player"], 1)


def plain_name(p):
    """Formal name without middle names/initials: 'Zachary T. Adami' -> 'Zachary Adami'."""
    q = re.search(r"[“\"]([^”\"]+)[”\"]", p["full_name"])
    first = q.group(1) if q else (p["first_name"] or "").replace(",", " ").split()[0] if p["first_name"] else ""
    if re.fullmatch(r"[A-Z]\.", first) and len((p["first_name"] or "").split()) > 1:
        first = p["first_name"].split()[1]           # "S. Troy" -> "Troy"
    return f"{first} {p['last_name']}".strip()


display = {}
for p in lw:
    v = votes.get(p["player_id"])
    name = v.most_common(1)[0][0] if v else plain_name(p)
    name = re.sub(r"\b([A-Z])\.([A-Z])(?=\s)", r"\1.\2.", name)
    name = re.sub(r"(?<=\S)\s[A-Z]\.(?=\s)", "", name)     # middle initial: "Ernest F. Bock" -> "Ernest Bock"
    display[p["player_id"]] = name
    p["common_name"] = name

# rewrite every table that carries a linked player name
merged = []
for fname, key in (("mich_player_game_stats", "player"), ("mich_player_season_stats", "player"),
                   ("mich_awards", "player"), ("mich_nfl_careers", "player"), ("mich_player_clues", "player"),
                   ("mich_jersey_best", "player"), ("mich_formations", "player"), ("mich_season_starters", "player")):
    path = os.path.join(ROWS, f"{fname}.json")
    rows = json.load(open(path))
    for r in rows:
        if r.get("player_id") in display and r.get("is_michigan", True):
            r[key] = display[r["player_id"]]
    if fname == "mich_awards":                        # award_key embeds the name; keep keys unique + stable
        for r in rows:
            r["award_key"] = "|".join(str(r[k] or "") for k in ("season", "player", "award", "detail"))
        kept = {}
        for r in rows:
            if r["award_key"] in kept:                # same honor listed under a formal and an everyday name
                k = kept[r["award_key"]]                 # (1941 "Bob"/"Robert" Westfall): merge, don't drop
                sel = [x.strip() for x in f"{k['selectors'] or ''},{r['selectors'] or ''}".split(",") if x.strip()]
                k["selectors"] = ", ".join(dict.fromkeys(sel)) or None
                k["team"] = k["team"] or r["team"]
                for c in ("result", "position"):
                    k[c] = k.get(c) or r.get(c)
                merged.append(r["award_key"])
            else:
                kept[r["award_key"]] = r
        rows = list(kept.values())
    json.dump(rows, open(path, "w"))
json.dump(lw, open(os.path.join(ROWS, "mich_letterwinners.json"), "w"))

# famous nicknames a fan would type (only ones tied unambiguously to one player)
FAMOUS = {("Robinson", "Denard"): ["Shoelace"], ("Thomas", "Anthony"): ["A-Train"],
          ("Elliott", "John"): ["Jumbo", "Jumbo Elliott"], ("Biakabutuka", "Tshimanga"): ["Touchdown Tim", "Tim Biakabutuka"],
          ("Harmon", "Tom"): ["Old 98"], ("Schulz", "Adolph"): ["Germany Schulz"]}
REV = defaultdict(set)
for short, long in NICK.items():
    REV[long].add(short)
aliases = {}
def alias(pid, text, kind):
    # Some printed names are record-book lines ("John Navarre to Jason Avant") and a few pre-1986 formal names are
    # mis-parsed roster rows; as aliases they made the game's name search match the wrong player.
    import html
    text = html.unescape(text or "")
    if kind != "famous" and (re.search(r"\bto\b|[;()\d]", text) or len(text.split()) > 4):
        return
    k = norm(text)
    if k and (pid, k) not in aliases:
        aliases[(pid, k)] = dict(player_id=pid, alias=text, alias_norm=k, kind=kind)
for p in lw:
    pid, last = p["player_id"], p["last_name"]
    alias(pid, display[pid], "display")
    alias(pid, p["full_name"], "formal")
    alias(pid, plain_name(p), "formal")
    for n in votes.get(pid, {}):
        alias(pid, n, "printed")
    first = display[pid].split()[0].lower().strip(".")
    for f in {NICK.get(first)} | REV.get(first, set()) | REV.get(NICK.get(first, ""), set()):
        if f:
            alias(pid, f"{f.capitalize()} {display[pid].split(' ', 1)[1]}", "nickname")
    q = re.search(r"[“\"]([^”\"]+)[”\"]", p["full_name"])
    if q:
        alias(pid, q.group(1), "nickname")
        alias(pid, f"{q.group(1)} {last}", "nickname")
    for (l, f), nicks in FAMOUS.items():
        if norm(last) == norm(l) and (p["first_name"] or "").startswith(f[:3]) and p["last_year"]:
            for n in nicks:
                alias(pid, n, "famous")
    alias(pid, last, "surname")                       # ambiguous by design: the game decides if surname-only counts
alias_rows = list(aliases.values())
if merged:
    print(f"award rows merged after renaming: {len(merged)}")
json.dump(alias_rows, open(os.path.join(ROWS, "mich_player_aliases.json"), "w"))
changed = sum(1 for p in lw if display[p["player_id"]] != p["full_name"])
print(f"display names: {changed} differ from the formal name; aliases {len(alias_rows)}")

# ── Question-picker tables (see questions.py and mich_next_question in schema.sql) ─────────────────
import questions
still_playing = set()        # on the 2026 roster: career not finished, so never a Guess the Player answer
for r in json.load(open(os.path.join(ROWS, "mich_roster.json"))):
    if r["season"] == 2026 and r.get("last_name"):
        for x in by_last_all.get(norm(r["last_name"]), []):
            if (x["last_year"] or 0) >= 2022 and first_ok(r.get("first_name") or "", x["first_name"] or ""):
                still_playing.add(x["player_id"])
jersey_rows = json.load(open(os.path.join(ROWS, "mich_jersey_best.json")))     # carries the display names
qtables = questions.build(lw, lineup_rows, season_rows, jersey_rows, jersey_points, still_playing)
import statline                      # Guess the Stat Line cards (see statline.py)
qtables["mich_statline_cards"], qtables["mich_statline_config"] = statline.build(
    lineup_rows, season_rows, json.load(open(os.path.join(ROWS, "mich_awards.json"))),
    questions.starter_seasons(lineup_rows, season_rows), qtables["mich_q_players"], qtables["mich_jersey_wear"],
    lw, questions.LAST_FINISHED_SEASON)
import team_games                    # Season Trivia + The Game (see team_games.py)
_g, _s = json.load(open(os.path.join(ROWS, "mich_games.json"))), json.load(open(os.path.join(ROWS, "mich_seasons.json")))
qtables["mich_season_trivia"] = team_games.season_trivia(_s, _g, questions.LAST_FINISHED_SEASON)
qtables["mich_the_game"] = team_games.the_game(_g, json.load(open(os.path.join(ROWS, "mich_game_team_stats.json"))),
                                               game_rows, _s, questions.LAST_FINISHED_SEASON)
for t, rows in qtables.items():
    json.dump(rows, open(os.path.join(ROWS, f"{t}.json"), "w"))
    print(f"  {t}: {len(rows)}")
