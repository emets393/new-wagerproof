"""Season starting lineups for the formation game.

1986-2022 and 2025: the Bentley Library team pages (data/raw/bentley_teams, pull_bentley_lineups.py) list each
lineup spot with every player who started there and his starts: "split end / Paul Jokisch (8) / Ken Higgins (4) /
Bob Perryman" (no number = 1 start). 2023, 2024, 2026 (no Bentley capture): counted from the MGoBlue box
scores' per-game starter flags.
"""
import glob, html, json, os, re
from collections import Counter, defaultdict

HERE = os.path.dirname(os.path.abspath(__file__))

# lineup label -> drawing role. Order matters: first match wins.
ROLES = [(r"tight end/fullback|fullback", "FB"), (r"tight end", "TE"), (r"quarterback", "QB"),
         (r"tailback|running back|halfback", "RB"), (r"split end|flanker|receiv|^wr|slot", "WR"),
         (r"left tackle", "LT"), (r"left guard", "LG"), (r"^center", "C"), (r"right guard", "RG"),
         (r"right tackle", "RT"), (r"o-?\s?line|offensive line|guard|tackle", "OL"),
         (r"defensive end|edge|rush end", "DE"), (r"nose|middle guard|^n\.", "NT"),
         (r"tackle|ackle|defensive line", "DT"),
         (r"linebacker|^[smwio]lbl?$|^(sam|mike|will|spur|viper|buck|hybrid)", "LB"),
         (r"corner", "CB"), (r"safety|back|rover|^nickel|^star", "S")]
OFFENSE = {"QB", "RB", "FB", "WR", "TE", "LT", "LG", "C", "RG", "RT", "OL"}


def role(label, side):
    l = label.lower().strip(" *#%")
    for pat, r in ROLES:
        if re.search(pat, l):
            if side == "defense" and r in OFFENSE - {"C"}:
                continue
            return r
    return None


def _text(path):
    s = open(path, encoding="latin-1").read()
    s = re.sub(r"(?i)<br\s*/?>|</(p|td|tr|div|li)>", "\n", s)
    t = html.unescape(re.sub(r"<[^>]+>", " ", s)).replace("\xa0", " ")
    t = re.sub(r"[ \t\r]+", " ", t)
    lines = [x.strip() for x in t.split("\n") if x.strip()]
    # a first name broken onto its own line: "Dave" / "Pearson (13)" -> "Dave Pearson (13)"
    out = []
    for ln in lines:
        if out and re.fullmatch(r"[A-Z][a-z]+", out[-1]) and re.match(r"^[A-Z][A-Za-z'\-]+\s*\(\d*\)", ln):
            out[-1] = f"{out[-1]} {ln}"
        else:
            out.append(ln)
    return out


NAME_FIX = {"Butler Tyrece": "Tyrece Butler",   # printed surname-first
            "Trebor Keegan": "Trevor Keegan", "Blake Courum": "Blake Corum", "Ben Bredseson": "Max Bredeson",
            "Zak Zintek": "Zak Zinter", "Kalid Hill": "Khalid Hill", "Mike Sainristill": "Mike Sainristil",
            "Eric All": "Erick All", "Zach Marhsall": "Zack Marshall", "Jake O 'Korn": "John O'Korn"}   # page typos


PLAYER = re.compile(r"^([A-Z][A-Za-z.'’\- ]+?(?:,\s*[A-Z][A-Za-z.'\- ]+)?)\s*(?:\((\d*)\))?\s*[*#%]*$")


def bentley(year):
    """[{side, slot, label, player, starts}] in page order."""
    lines, out, side, slot, label = _text(os.path.join(HERE, "data", "raw", "bentley_teams", f"{year}.htm")), [], None, 0, None
    pending = None                                   # "Mbem-Bosse, Elysee" with its "(1)" on the next line
    for ln in lines:
        if ln.startswith("Starting Lineups"):
            side, slot, label = ("offense" if "Offense" in ln else "defense"), 0, None
            continue
        if not side:
            continue
        if re.match(r"(?i)^(view full|seas|statistics|\d{4} team photo|-->|m goblue)", ln):
            side = None if side == "defense" else side
            if side is None:
                break
            continue
        if re.match(r"^[*#%]\s*(=|-|includes)", ln) or ln.lower() in ("position player", "position", "playe", "player", "tr>"):
            continue
        if pending and re.fullmatch(r"\((\d*)\)", ln):
            out[-1]["starts"] = int(ln.strip("()") or 1)
            pending = None
            continue
        # headings are lower-case ("split end"), with capitalised exceptions ("O-Line", "Split receiver",
        # "Nose tackle"); a player line never carries a position word and no start count
        if ln[0].islower() or ("(" not in ln and re.search(
                r"(?i)\b(receiver|tackle|guard|end|back|linebacker|safety|line|corner|center|quarterback)\b", ln)):
            label = ln.strip(" *#%")
            slot += 1
            continue
        m = PLAYER.match(ln)
        if m and label:
            name = NAME_FIX.get(m.group(1).strip(), m.group(1).strip())
            if "," in name:                               # "Mbem-Bosse, Elysee" -> "Elysee Mbem-Bosse"
                last, first = [x.strip() for x in name.split(",", 1)]
                name = f"{first} {last}"
            starts = int(m.group(2)) if m.group(2) else 1
            out.append(dict(side=side, slot=slot, label=label, role=role(label, side), player=name, starts=starts))
            pending = m.group(2) is None
    return out


BOX_ROLE = {"QB": "QB", "RB": "RB", "TB": "RB", "HB": "RB", "FB": "FB", "WR": "WR", "SE": "WR", "FL": "WR", "X": "WR",
            "Y": "TE", "Z": "WR", "SB": "WR", "TE": "TE", "LT": "LT", "LG": "LG", "C": "C", "OC": "C", "RG": "RG",
            "RT": "RT", "OL": "OL", "OT": "OL", "OG": "OL", "G": "OL", "T": "OL",
            "DE": "DE", "E": "DE", "LE": "DE", "RE": "DE", "BUCK": "DE", "DT": "DT", "DL": "DT", "T_D": "DT",
            "NT": "NT", "NG": "NT", "LB": "LB", "ILB": "LB", "OLB": "LB", "MLB": "LB", "WLB": "LB", "SLB": "LB",
            "RLB": "LB", "SAM": "LB", "MIKE": "LB", "WILL": "LB", "HYB": "LB", "CB": "CB", "LCB": "CB", "RCB": "CB",
            "SCB": "CB", "WCB": "CB", "LC": "CB", "RC": "CB", "DB": "DB", "S": "S", "SS": "S", "FS": "S", "SAF": "S"}


def box(year):
    """Same shape as bentley(), built from MGoBlue per-game starter flags: each role gets as many spots as it
    averaged per game, filled by the players with the most starts at it."""
    starts, per_game, games = Counter(), defaultdict(list), 0
    names = {}
    for f in sorted(glob.glob(os.path.join(HERE, "data", "raw", "mgoblue_box", f"{year}_*.json"))):
        b = json.load(open(f))
        t = b["homeTeam"] if b["homeTeam"].get("isTenantTeam") else b["visitingTeam"]
        st = [p for p in t["players"] if str(p.get("gameStarted")) == "1"]
        if len(st) < 20:
            continue
        games += 1
        cnt = Counter()
        for p in st:
            for side, code in (("offense", p.get("offensivePosition")), ("defense", p.get("defensivePosition"))):
                code = (code or "0").upper()
                if code == "0":
                    continue
                r = BOX_ROLE.get(code if not (side == "defense" and code == "T") else "T_D")
                if r:
                    key = p.get("playerFirstLastName") or " ".join(reversed([x.strip() for x in p["name"].split(",", 1)]))
                    names[key] = key
                    starts[(side, r, key)] += 1
                    cnt[(side, r)] += 1
        for k, v in cnt.items():
            per_game[k].append(v)
    # spots per role = its average starters per game, rounded so each side still totals 11
    avg = {k: sum(v) / games for k, v in per_game.items()}
    n = {k: int(a) for k, a in avg.items()}
    for side in ("offense", "defense"):
        keys = sorted((k for k in avg if k[0] == side), key=lambda k: -(avg[k] - n[k]))
        for k in keys[:max(0, 11 - sum(n[k] for k in keys))]:
            n[k] += 1
    out, slot = [], Counter()
    for (side, r), v in sorted(per_game.items()):
        n_spots = n[(side, r)]
        if not n_spots:
            continue
        ranked = sorted(((s, k[2]) for k, s in starts.items() if k[0] == side and k[1] == r), reverse=True)
        for i in range(n_spots):
            slot[side] += 1
            # spot i takes the i-th most frequent starter; the rest listed as backups of the last spot
            take = ranked[i:i + 1] if i < n_spots - 1 else ranked[i:]
            for s, name in take:
                out.append(dict(side=side, slot=slot[side], label=r, role=r, player=name, starts=s))
    return out, games


def formation(rows, side, size=11):
    """The drawn lineup: one player per spot, each player used once, at most `size` spots.
    Spots are filled in order of their leading starter's starts, so the clearest starters claim first; a
    player who led two spots (2025 Hillman at both safeties) takes one and the next starter fills the other.
    Spots beyond `size` (a 3rd receiver, a second tight end) drop the ones with the fewest starts."""
    spots = defaultdict(list)
    for r in rows:
        if r["side"] == side:
            spots[r["slot"]].append(r)
    used, picks = set(), {}
    for slot in sorted(spots, key=lambda k: -max(x["starts"] for x in spots[k])):
        for r in sorted(spots[slot], key=lambda x: -x["starts"]):
            if r["player"] not in used:
                used.add(r["player"])
                picks[slot] = r
                break
    keep = sorted(picks, key=lambda k: -picks[k]["starts"])[:size]
    return [picks[k] for k in sorted(keep)]
