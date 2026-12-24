"""Merge every honors source into one mich_awards table: one row per player, honor and season.

Sources, best first:
  data/honors_json/conquering_heroes.json  official media guide honors pages (transcribed from page images)
  data/honors_json/all_big_ten_pdf.json    media guide All-Big Ten FIRST-team list (parse_all_big_ten.py)
  data/honors_json/all_big_ten_wiki.json   Wikipedia per-season All-Big Ten articles: 2nd/3rd team + selectors
  Wikipedia season articles                captains, team MVP, Michigan's own team awards (build_rows.py)

All-American and All-Big Ten selections from several selectors collapse into ONE row whose `team` is the
best team any selector gave and whose `selectors` lists each ("AP-1, Walter Camp-1, FWAA-2"), so counting
rows never double-counts a player. Consensus All-American is its own award row.
"""
import json, os, re, unicodedata
from collections import defaultdict

HERE = os.path.dirname(os.path.abspath(__file__))
HJ = os.path.join(HERE, "data", "honors_json")

# media guide misprints (kept as printed by the transcription) -> the player's real name
ALIAS = {"John Long": "Jake Long", "John Elliot": "John Elliott", "Tripp Welbourne": "Tripp Welborne",
         "Greg Skrepanek": "Greg Skrepenak", "Bob Chappius": "Bob Chappuis", "Adolph Schultz": "Adolph Schulz",
         "William Daly": "Bill Daley", "Mark Hammerstein": "Mike Hammerstein"}
AWARD_ALIAS = {"Arthur Robinsion Scholarship Award": "Arthur Robinson Scholarship Award",
               "Sporting News College Football Player of the Year": "The Sporting News Player of the Year"}
SELECTOR = {"Associated Press": "AP", "American Football Coaches Association": "AFCA",
            "Football Writers Association of America": "FWAA", "The Sporting News": "Sporting News",
            "Walter Camp Football Foundation": "Walter Camp"}
TEAM_ORDER = {"first": 1, "second": 2, "third": 3, "fourth": 4, "honorable mention": 5}
# Michigan's own annual team awards (season articles); everything else named "...Award" is national
MICHIGAN_TEAM_AWARDS = {"Hugh Rader Jr. Award", "Robert P. Ufer Award", "Dick Katcher Award", "Meyer Morton Award",
                        "Frederick Matthei Award", "Arthur Robinson Scholarship Award",
                        "Arthur Robinsion Scholarship Award", "John Maulbetsch Award", "Roger Zatkoff Award"}


def norm(s):
    s = unicodedata.normalize("NFKD", s or "").encode("ascii", "ignore").decode().lower()
    return re.sub(r"[^a-z ]", "", re.sub(r"\b(jr|sr|ii|iii|iv)\b\.?", "", s)).split()


def pkey(season, name):
    """Same person in the same season across sources: surname + first initial (Jumbo/John Elliott too)."""
    w = norm(name)
    return (season, w[-1] if w else "", w[0][0] if w else "")


def clean(name):
    name = " ".join((name or "").replace("“", '"').replace("”", '"').split())
    name = re.sub(r'\s*"[^"]+"\s*', " ", name).strip()       # Adolph "Germany" Schulz -> Adolph Schulz
    return ALIAS.get(name, name)


def row(season, player, award, category, **kw):
    r = dict(season=season, player=clean(player), award=award, category=category, team=None, result=None,
             selectors=None, position=None, detail=None, source="mgoblue media guide", player_id=None)
    r.update(kw)
    return r


def build(wiki_awards):
    rows, multi = [], defaultdict(lambda: dict(teams={}, rows=[]))   # multi: (award, pkey) -> selections
    ch = json.load(open(os.path.join(HJ, "conquering_heroes.json")))["rows"]

    def selection(award, season, player, team, selector, position, source, detail=None):
        m = multi[(award, pkey(season, clean(player)))]
        m["rows"].append(dict(season=season, player=clean(player), position=position, source=source, detail=detail))
        if selector:
            m["teams"][selector] = min(m["teams"].get(selector, 9), TEAM_ORDER[team])
        m.setdefault("best", 9)
        m["best"] = min(m["best"], TEAM_ORDER[team])

    gallery = []
    for x in ch:
        s, a, d, sec = x["season"], x["award"], x["detail"], x["section"]
        if s is None or sec == "Multi-time All-Americans":         # two-/three-time lists are derivable
            continue
        if sec == "All-Americans by Organization":
            if a == "Consensus All-Americans":
                rows.append(row(s, x["player"], "Consensus All-American", "All-American", result="consensus",
                                position=x["position"]))
                selection("All-American", s, x["player"], "first", None, x["position"], "mgoblue media guide")
            else:
                org, team = re.match(r"(.+) (First|Second|Third|Fourth) Team$", a).groups()
                selection("All-American", s, x["player"], team.lower(), SELECTOR[org], x["position"],
                          "mgoblue media guide")
        elif sec == "Michigan All-Americans (photo gallery)":
            gallery.append(x)
        elif sec == "Hall of Fame":
            rows.append(row(s, x["player"], a.replace("National Football Foundation & ", ""), "Hall of Fame",
                            result="inducted", position=x["position"], detail=d))
        elif sec == "Big Ten Players of the Week":
            rows.append(row(s, x["player"], "Big Ten Player of the Week", "Big Ten weekly", result="winner",
                            position=x["position"], detail=d))
        elif sec == "Big Ten MVP":
            rows.append(row(s, x["player"], "Big Ten MVP (Silver Football)", "Big Ten award", result="winner",
                            position=x["position"], detail=d))
        elif sec == "Big Ten Conference Awards":
            cat = "Coaching" if "Coach" in a else "Big Ten award"
            rows.append(row(s, x["player"], a, cat, result=d or "winner", position=x["position"]))
        elif sec in ("National Players of the Year", "National Player Awards"):
            award = "Heisman Trophy" if a.startswith("Heisman") else a
            # Heisman lists every voting finish ("2nd", "8th"); award lists print finalists and semifinalists
            rows.append(row(s, x["player"], award, "National award", result=d, position=x["position"]))
        elif sec == "National Coaching Awards":
            rows.append(row(s, x["player"], a, "Coaching", result=d or "winner", position="Coach"))
        elif sec in ("Academic All-Americans", "National Academic Honors"):
            team = "first" if "First Team" in a else "second" if "Second Team" in a else None
            award = "Academic All-American" if sec == "Academic All-Americans" else a
            rows.append(row(s, x["player"], award, "Academic", team=team, position=x["position"], detail=d))
        else:                                                      # special NCAA / NFF / Walter Camp awards
            rows.append(row(s, x["player"], a, "Special award", position=x["position"], detail=d))

    # gallery captions add All-Americans the organization tables do not list (other selectors)
    for x in gallery:
        if ("All-American", pkey(x["season"], clean(x["player"]))) not in multi:
            m = multi[("All-American", pkey(x["season"], clean(x["player"])))]
            m["rows"].append(dict(season=x["season"], player=clean(x["player"]), position=x["position"],
                                  source="mgoblue media guide", detail=None))
            m.setdefault("best", 9)

    for x in json.load(open(os.path.join(HJ, "all_big_ten_pdf.json")))["rows"]:
        if x["award"] == "All-Big Ten":
            selection("All-Big Ten", x["season"], x["player"], "first", None, x["position"], "mgoblue media guide")
        else:
            rows.append(row(x["season"], x["player"], "Academic All-Big Ten", "Academic"))
    for x in json.load(open(os.path.join(HJ, "all_big_ten_wiki.json")))["rows"]:
        m = re.match(r"(first team|second team|third team|honorable mention)(?: \((.+)\))?", x["detail"])
        team, sel = m.group(1).replace(" team", ""), m.group(2)
        selection("All-Big Ten", x["season"], x["player"], team, sel, None, "wikipedia")

    for (award, _), m in multi.items():
        pdf = [r for r in m["rows"] if r["source"] != "wikipedia"]
        base = (pdf or m["rows"])[0]
        best = m.get("best", 9)
        sels = ", ".join(f"{k}-{'HM' if v == 5 else v}" for k, v in sorted(m["teams"].items(), key=lambda kv: (kv[1], kv[0])))
        rows.append(row(base["season"], base["player"], award, award,
                        team={1: "first", 2: "second", 3: "third", 4: "fourth", 5: "honorable mention"}.get(best),
                        selectors=sels or None, position=next((r["position"] for r in pdf if r["position"]), None),
                        source="mgoblue media guide" if pdf else "wikipedia"))

    # Season articles: keep team awards; keep All-American / Big Ten / academic lines only for a player
    # the official lists above do not already cover that season.
    covered, official_cat = defaultdict(set), {r["award"]: r["category"] for r in rows}
    for r in rows:
        covered[r["category"]].add(pkey(r["season"], r["player"]))
    for a in wiki_awards:
        lab = AWARD_ALIAS.get(a["award"], a["award"])
        if "Coach" in lab or lab in ("George Munger Award", 'Paul "Bear" Bryant Award', "Broyles Award"):
            continue                       # coaching honors: the media guide's coaching pages are complete
        cat = official_cat.get(lab) or (
            "All-American" if lab == "All-American" else "All-Big Ten" if lab == "All-Big Ten"
            else "Big Ten award" if lab.startswith("Big Ten") else "Academic" if "Academic" in lab
            else "National award" if re.search(r"Trophy|Heisman|National|Award$", lab) and "Michigan" not in lab
            and lab not in MICHIGAN_TEAM_AWARDS else "Coaching" if "Coach" in lab else "Team award")
        if cat != "Team award" and pkey(a["season"], a["player"]) in covered[cat]:
            continue
        if cat != "Team award" and any(r["award"] == lab and pkey(r["season"], r["player"]) == pkey(a["season"], a["player"])
                                       for r in rows if r["source"] != "wikipedia"):
            continue
        rows.append(row(a["season"], a["player"], lab, cat, detail=a.get("detail"), source="wikipedia",
                        result="winner" if cat in ("Team award", "Big Ten award") else None))

    out = {}
    for r in rows:
        tidy_result(r)
        r["award_key"] = "|".join(str(r[k] or "") for k in ("season", "player", "award", "detail"))
        out.setdefault(r["award_key"], r)        # official rows come first and win a collision
    return list(out.values())


RESULT = re.compile(r"^(co-winner|winner|finalist|semifinalist|quarterfinalist|candidate|consensus|inducted|\d+(?:st|nd|rd|th))\b", re.I)


def tidy_result(r):
    """result is a fixed vocabulary; anything else the guide printed moves to detail."""
    res = r["result"]
    if r["category"] == "National award" and res is None:
        res = "winner"                    # player-of-the-year lists print winners with no qualifier
    if res is None or RESULT.match(res) and RESULT.match(res).group(0) == res:
        r["result"] = res
        return
    m = RESULT.match(res)
    if res.startswith("(co-c)"):
        word = "co-winner"
    elif m:
        word = m.group(1).lower()
    elif res.lower() == "winners":
        word = "winner"
    elif res.lower().startswith("top"):
        word = "finalist" if "finalist" in res.lower() else "semifinalist"
    else:                                 # "Defense" (Chevrolet), "(c) = coaches selection", Good Works note
        word = "winner"
    if res.lower() not in ("winners",):
        r["detail"] = "; ".join(x for x in (r["detail"], res) if x)
    r["result"] = word
