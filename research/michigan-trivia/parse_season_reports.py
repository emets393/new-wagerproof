"""Transcribe Michigan's official season individual-stat reports (1997-2026, no 2018) into JSON.

Inputs: data/raw/mgoblue/<year>.txt (1997 custom layout, 1998-2001 StatCrew text),
pdftotext -layout of fbl-stats-2002/2003.pdf (StatCrew, two tables side by side per line), and
pdftotext -bbox word boxes of fbl-stats-2004..2026.pdf (three layout families: 2004-07 StatCrew caps,
2008-20 mixed-case StatCrew with "## Defensive Leaders", 2021+ "Player"-row headers). 2018's PDF is
gone from mgoblue (archive link serves an HTML error page, S3 object 404s).
Output: data/season_reports_json/<year>.json in the extract_bentley.md shape (see that doc),
plus scoring / all_purpose / total_offense / fumble_returns categories.
Usage: parse_season_reports.py [YEAR ...]
"""
import json, re, subprocess, sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
RAW = HERE / "data/raw/mgoblue"
OUT = HERE / "data/season_reports_json"

HEADERS = [("RUSHING", "rushing"), ("PASSING", "passing"), ("RECEIVING", "receiving"),
           ("PUNT RETURNS", "punt_returns"), ("INTERCEPTIONS", "interceptions"),
           ("KICK RETURNS", "kick_returns"), ("KICKOFF RETURNS", "kick_returns"),
           ("FUMBLE RETURNS", "fumble_returns"), ("TOTAL OFFENSE", "total_offense"),
           ("SCORING", "scoring"), ("FIELD GOALS", "field_goals"), ("PUNTING", "punting"),
           ("ALL PURPOSE", "all_purpose"), ("ALL-PURPOSE", "all_purpose"),
           ("DEFENSIVE LEADERS", "defense"), ("DEFENSE", "defense")]


def header_cat(line):
    s = line.strip()
    for h, c in HEADERS:
        if s.startswith(h) and not s.startswith(h + "-") and "...." not in s[:40] \
                and not s.startswith("FG SEQ"):
            rest = s[len(h):]
            if rest == "" or rest.startswith(" "):
                return c
    return None


def num(t):
    if t in (".", "-", ""):
        return 0
    if t.endswith("-") and t[:-1].isdigit():
        return -int(t[:-1])
    return float(t) if "." in t else int(t)


def pair(t):
    if t in (".", "-"):
        return 0, 0
    m = re.fullmatch(r"(-?\d+)[-/](-?\d+)", t)
    if not m:
        raise ValueError(f"bad pair {t!r}")
    return int(m.group(1)), int(m.group(2))


def kind_of(name):
    n = name.strip().rstrip(".")
    if n.startswith("Opponents") or n.startswith("OPPONENTS"):
        return "opp"
    if n.startswith("Total") or n.startswith("MICHIGAN"):
        return "total"
    return "player"


def norm_name(name):
    return "Team" if name.strip() in ("TEAM", "Team", "TM") else name.strip()


# ---------------------------------------------------------------- StatCrew (1998-2003)

def split_name(line, defense=False):
    """-> (jersey, name, tokens). Name runs until the first numeric token."""
    toks = line.split()
    jersey = None
    if defense and toks and not toks[0].startswith(("Total", "Opponents", "MICHIGAN")):
        jersey = toks.pop(0)
    i = 0
    while i < len(toks) and not re.match(r"^-?\d|^\.$|^-$", toks[i]):
        i += 1
    return jersey, " ".join(toks[:i]), toks[i:]


def sc_row(cat, toks, header):
    """Map StatCrew tokens after the name to canonical keys."""
    r, ex = {}, {}
    if cat == "rushing":
        g, att, gain, loss, net, _avg, td, lng, _ = toks
        r = dict(games=num(g), att=num(att), gain=num(gain), loss=num(loss), yds=num(net), td=num(td), long=num(lng))
    elif cat == "passing":
        g, _eff, aci, _pct, yds, td, lng, _ = toks
        a, c, i = (int(x) for x in re.fullmatch(r"(\d+)-(\d+)-(\d+)", aci).groups())
        r = dict(games=num(g), att=a, comp=c, int=i, yds=num(yds), td=num(td), long=num(lng))
    elif cat == "receiving":
        g, no, yds, _avg, td, lng, _ = toks
        r = dict(games=num(g), rec=num(no), yds=num(yds), td=num(td), long=num(lng))
    elif cat in ("punt_returns", "kick_returns", "interceptions", "fumble_returns"):
        no, yds, _avg, td, lng = toks
        r = {("int" if cat == "interceptions" else "ret"): num(no), "yds": num(yds), "td": num(td), "long": num(lng)}
    elif cat == "total_offense":
        g, plays, rush, pas, tot, _ = toks
        r = dict(games=num(g), plays=num(plays), rush=num(rush), **{"pass": num(pas)}, total=num(tot))
    elif cat == "all_purpose":
        cols = header.split()[2:]          # G Rush Rec PR KOR IR [FR] Tot Avg/G
        keymap = {"G": "games", "Rush": "rush", "Rec": "rec", "PR": "pr", "KOR": "kr", "IR": "ir", "FR": "fr", "Tot": "total"}
        assert len(cols) == len(toks), (cols, toks)
        r = {keymap[c]: num(t) for c, t in zip(cols, toks) if c in keymap}
    elif cat == "scoring":
        toks = [t for t in toks if t != "-"]
        td, fgs, kick, rush2, rcv2, pass2, dxp, saf, pts = toks
        fm, fa = pair(fgs); km, ka = pair(kick); rm, ra = pair(rush2); pm, pa = pair(pass2)
        r = dict(td=num(td), fg=fm, pat_made=km, pat_att=ka, two_pt=rm + num(rcv2), safety=num(saf), pts=num(pts))
        ex = dict(fg_att=fa, two_pt_rush_made=rm, two_pt_rush_att=ra, two_pt_rcv=num(rcv2),
                  two_pt_pass_made=pm, two_pt_pass_att=pa, dxp=num(dxp))
    elif cat == "field_goals":
        fga, _pct, r1, r2, r3, r4, r5, lg, blk = toks
        m, a = pair(fga)
        r = dict(made=m, att=a, long=num(lg))
        for lab, t in zip(("01_19", "20_29", "30_39", "40_49", "50_99"), (r1, r2, r3, r4, r5)):
            mm, aa = pair(t)
            ex[f"made_{lab}"], ex[f"att_{lab}"] = mm, aa
        ex["blocked"] = num(blk)
    elif cat == "punting":
        no, yds, _avg, lng, tb, fc, i20, blk = toks
        r = dict(punts=num(no), yds=num(yds), long=num(lng), blocked=num(blk))
        ex = dict(tb=num(tb), fc=num(fc), i20=num(i20))
    elif cat == "defense":
        gp, ut, at, tot, tfl, sk, iy, pbu, qbh, fr, ff, kick, saf = toks
        t1, t2 = pair(tfl); s1, s2 = pair(sk); i1, i2 = pair(iy); f1, f2 = pair(fr)
        r = dict(games=num(gp), solo=num(ut), ast=num(at), tot=num(tot), tfl=t1, tfl_yds=t2,
                 sacks=s1, sack_yds=s2, fum_rec=f1, ff=num(ff))
        ex = dict(int=i1, int_yds=i2, pbu=num(pbu), qbh=num(qbh), fum_rec_yds=f2, blk_kick=num(kick), safety=num(saf))
    else:
        raise ValueError(cat)
    if ex:
        r["extra"] = ex
    return r


def blocks(lines):
    """Yield (category, header_line, data_lines) for each table in a stream of lines."""
    i = 0
    while i < len(lines):
        cat = header_cat(lines[i])
        if not cat:
            i += 1
            continue
        header, data = lines[i].strip(), []
        i += 1
        while i < len(lines):
            s = lines[i].strip()
            if not s or header_cat(lines[i]) or "UNIVERSITY OF" in s:
                break
            if not set(s) <= set("-| "):
                data.append(lines[i].rstrip())
            i += 1
        yield cat, header, data


def parse_statcrew(lines, out):
    for cat, header, data in blocks(lines):
        for ln in data:
            ln = ln.strip()
            jersey, name, toks = split_name(ln, defense=(cat == "defense"))
            k = kind_of(name)
            if k == "opp":
                continue
            r = sc_row(cat, toks, header)
            if k == "total":
                out["totals"].append({"team": "Michigan", "category": cat, **r})
            else:
                row = {"team": "Michigan", "name": norm_name(name)}
                if jersey is not None:
                    row["jersey"] = jersey
                if name.strip() != norm_name(name) and name.strip() != "Team":
                    r.setdefault("extra", {})["printed_name"] = name.strip()
                row["category"] = cat
                row.update(r)
                out["rows"].append(row)


def two_column_streams(text):
    """Split the side-by-side individual-stat pages of the 2002+ PDFs into left and right streams."""
    left, right, cut = [], [], None
    for line in text.split("\n"):
        if "UNIVERSITY OF" in line:
            cut = None
        m = re.search(r"\S\s{3,}(PUNT RETURNS|TOTAL OFFENSE|PUNTING|KICK RETURNS|INTERCEPTIONS|FUMBLE RETURNS)\b", line)
        if m:
            cut = m.start(1)
        elif line.lstrip().startswith(("PUNTING", "TOTAL OFFENSE")) and len(line) - len(line.lstrip()) > 60:
            cut = len(line) - len(line.lstrip())
        if cut is None or len(line) <= cut:
            left.append(line)
            right.append("")
            continue
        if line[cut - 1] != " " and line[cut] != " ":
            raise ValueError(f"token straddles cut {cut}: {line!r}")
        left.append(line[:cut].rstrip())
        right.append(line[cut:])
    return left, right


# ---------------------------------------------------------------- 1997 custom layout

def tok_spans(line):
    return [(m.start(), m.end(), m.group()) for m in re.finditer(r"\S+", line)]


def parse_1997(text, out):
    # PAT "35-37", 2PT "0- 0", FG "7/ 7": glue so each is one token, keeping right edges aligned
    lines = [re.sub(r"(\d)([-/]) (?=\d)", r" \1\2", l) for l in text.split("\n")]
    name_end = 21
    tmpl_keys = {
        "rushing": ["games", "att", "gain", "loss", "yds", "_avg", "td", "long", "x_long_opp", "_pg"],
        "passing": ["games", "att", "comp", "int", "yds", "_pct", "td", "long", "x_long_opp", "_pg", "_eff"],
        "receiving": ["games", "rec", "yds", "_avg", "td", "long", "x_long_opp", "_pg"],
        "punting": ["games", "punts", "yds", "_avg", "long", "x_long_opp", "blocked"],
        "field_goals": ["games", "x_10_29", "x_30_39", "x_40_49", "x_50_plus", "fg_tot", "long", "x_long_opp"],
        "punt_returns": ["games", "ret", "yds", "_avg", "td", "long", "x_long_opp"],
        "kick_returns": ["games", "ret", "yds", "_avg", "td", "long", "x_long_opp"],
        "interceptions": ["games", "int", "yds", "td", "long", "x_long_opp"],
        "defense": ["games", "solo", "ast", "tot", "tfl", "tfl_yds", "sacks", "sack_yds", "fum_rec", "x_pbu", "x_sav"],
        "total_offense": ["games", "rush", "pass", "total", "_pg"],
        "all_purpose": ["games", "rush", "rec", "kr", "pr", "x_oth", "total", "_pg"],
        "scoring": ["games", "x_td_rush", "x_td_pass", "x_td_other", "pat", "two", "fgx", "safety", "pts"],
    }
    for cat, header, data in blocks(lines):
        keys = tmpl_keys[cat]
        raw = data
        # template = the row with every column filled; fields are right-aligned except OPP text
        spans_all = [tok_spans(l[name_end:]) for l in raw]
        tmpl = max(spans_all, key=len)
        assert len(tmpl) == len(keys), (cat, tmpl, keys)
        for l, spans in zip(raw, spans_all):
            name = l[:name_end].strip()
            k = kind_of(name)
            if k == "opp":
                continue
            vals = {}
            for s, e, t in spans:
                if re.match(r"^[A-Za-z]", t):
                    j = min(range(len(tmpl)), key=lambda q: abs(tmpl[q][0] - s) + (0 if re.match(r"^[A-Za-z]", tmpl[q][2]) else 99))
                else:
                    j = min(range(len(tmpl)), key=lambda q: abs(tmpl[q][1] - e) + (99 if re.match(r"^[A-Za-z]", tmpl[q][2]) else 0))
                assert keys[j] not in vals, (cat, l)
                vals[keys[j]] = t
            r, ex = {}, {}
            for key, t in vals.items():
                if key.startswith("_"):
                    continue
                if key == "x_long_opp":
                    ex["long_opp"] = t
                elif key in ("x_10_29", "x_30_39", "x_40_49", "x_50_plus"):
                    m, a = (int(v) for v in t.split("/"))
                    ex["made_" + key[2:]], ex["att_" + key[2:]] = m, a
                elif key == "fg_tot":
                    r["made"], r["att"] = (int(v) for v in t.split("/"))
                elif key == "pat":
                    r["pat_made"], r["pat_att"] = pair(t)
                elif key == "two":
                    r["two_pt"], ex["two_pt_att"] = pair(t)
                elif key == "fgx":
                    r["fg"], ex["fg_att"] = pair(t)
                elif key.startswith("x_"):
                    ex[key[2:]] = num(t)
                else:
                    r[key] = num(t)
            if cat == "scoring":
                r = {"games": r["games"], "td": ex["td_rush"] + ex["td_pass"] + ex["td_other"], **{k2: v for k2, v in r.items() if k2 != "games"}}
            if ex:
                r["extra"] = ex
            if k == "total":
                out["totals"].append({"team": "Michigan", "category": cat, **r})
            else:
                out["rows"].append({"team": "Michigan", "name": norm_name(name), "category": cat, **r})


# ---------------------------------------------------------------- 2004+ PDFs (word bounding boxes)
# From 2004 the report's two-up pages stop lining up in `pdftotext -layout` text (2006 has a token
# straddling the split, 2008+ jitter whole columns, 2021+ put Total Offense rows flush against Scoring),
# so we read word boxes (`pdftotext -bbox`) and split each page at the x of the right-hand tables' headers.
# Rows are then mapped by the header's own column names, since the column order changes by year
# (Att-Cmp-Int through 2007, comp-att-int from 2008; gp-gs in 2012-14; PAT 2-pt cells as N-N or N).

LIG = str.maketrans({"ﬀ": "ff", "ﬁ": "fi", "ﬂ": "fl", "ﬃ": "ffi", "ﬄ": "ffl"})
RIGHT_HEADS = [("punt", "returns"), ("interceptions",), ("kick", "returns"), ("kickoff", "returns"),
               ("fumble", "returns"), ("total", "offense"), ("punting",), ("kickoffs",)]
STOP_HEADS = ("kickoffs", "fg sequence", "numbers in", "team name", "michigan overall", "individual statistics",
              "overall defense", "michigan football")


def bbox_pages(pdf):
    html = subprocess.run(["pdftotext", "-bbox", str(pdf), "-"], capture_output=True, text=True, check=True).stdout
    pages = []
    for pm in re.finditer(r'<page width="([\d.]+)" height="([\d.]+)">(.*?)</page>', html, re.S):
        words = [(float(a), float(b), float(c), float(d), t.translate(LIG).replace("&amp;", "&"))
                 for a, b, c, d, t in re.findall(
                     r'<word xMin="([\d.]+)" yMin="([\d.]+)" xMax="([\d.]+)" yMax="([\d.]+)">(.*?)</word>', pm.group(3))]
        pages.append((float(pm.group(1)), words))
    return pages


def group_lines(words, tol=2.5):
    """Cluster words into text lines by vertical centre; each line = words sorted by x."""
    lines = []
    for w in sorted(words, key=lambda w: ((w[1] + w[3]) / 2, w[0])):
        yc = (w[1] + w[3]) / 2
        if lines and abs(yc - lines[-1][0]) <= tol:
            lines[-1][1].append(w)
        else:
            lines.append([yc, [w]])
    return [sorted(ws, key=lambda w: w[0]) for _, ws in lines]


def split_x(width, lines):
    """x where the right-hand column of a two-up page starts (None for one-table pages)."""
    xs = []
    for ws in lines:
        low = [w[4].lower() for w in ws]
        for i, w in enumerate(ws):
            if w[0] < 0.3 * width:
                continue
            for h in RIGHT_HEADS:
                if tuple(low[i:i + len(h)]) == h:
                    xs.append(w[0])
    return min(xs) - 3 if xs else None


GEN_HEADS = {"rushing": "rushing", "passing": "passing", "receiving": "receiving", "punt returns": "punt_returns",
             "interceptions": "interceptions", "kick returns": "kick_returns", "kickoff returns": "kick_returns",
             "fumble returns": "fumble_returns", "total offense": "total_offense", "scoring": "scoring",
             "field goals": "field_goals", "punting": "punting", "all purpose": "all_purpose",
             "all-purpose": "all_purpose", "defensive leaders": "defense", "team defense": "defense"}


def gen_header(toks):
    """-> (category, column names) if this line starts a table, else None."""
    low = [t.lower() for t in toks]
    if low[:2] == ["##", "player"]:           # 2021+ defense continuation page
        return "defense", low[2:]
    if low[:1] == ["##"]:                     # 2008-2020: "## Defensive Leaders gp ua a ..."
        return gen_header(toks[1:])
    for n in (2, 1):
        if len(low) < n:
            continue
        h = " ".join(low[:n])
        if h in GEN_HEADS and (len(low) == n or not re.match(r"^[\d.-]", low[n])):
            if n == 1 and h == "rushing" and len(low) > 1 and low[1] == "yardage":
                return None
            return GEN_HEADS[h], low[n:]
    return None


def cell(t):
    """-> number, or (made, att) for an N-N / N/N cell; '-' and '.' are zero."""
    if t in ("-", "."):
        return 0
    if re.fullmatch(r"-?\d+(\.\d+)?-", t):
        return -num(t[:-1])
    m = re.fullmatch(r"(-?\d+(?:\.\d+)?)[-/](-?\d+(?:\.\d+)?)", t)
    if m:
        return num(m.group(1)), num(m.group(2))
    if re.fullmatch(r"-?\d+(\.\d+)?", t):
        return num(t)
    if re.fullmatch(r"\d+-\d+-\d+", t):        # passing comp-att-int, decoded by gen_row
        return t
    raise ValueError(f"bad cell {t!r}")


def ma(v):
    """made/att from a cell that may print only the made count."""
    return v if isinstance(v, tuple) else (v, None)


def gen_row(cat, cols, toks):
    if cols and cols[0] == "gp-gs" and len(toks) > 2 and toks[1] == "-":   # 2012-14 print "8 - 1" for 8-1
        toks = [toks[0] + "-" + toks[2]] + toks[3:]
    if len(cols) != len(toks):
        raise ValueError(f"{cat}: {len(cols)} cols {cols} vs {len(toks)} tokens {toks}")
    c = {}
    for k, t in zip(cols, toks):
        c[k] = cell(t)
    r, ex = {}, {}

    def g(*names):
        for n in names:
            if n in c:
                return c[n]
        raise KeyError(f"{cat}: none of {names} in {cols}")

    def games():
        v = g("gp", "g", "gp-gs")
        if isinstance(v, tuple):
            ex["gs"] = v[1]
            return v[0]
        return v
    if cat == "rushing":
        r = dict(games=games(), att=g("att"), gain=g("gain"), loss=g("loss"), yds=g("net"), td=g("td"),
                 long=g("long", "lg"))
    elif cat == "passing":
        key = next(k for k in cols if k.count("-") == 2)
        order = key.split("-")
        trip = toks[cols.index(key)].split("-")
        v = {o: int(x) for o, x in zip(order, trip)}
        r = dict(games=games(), att=v["att"], comp=v.get("cmp", v.get("comp")), int=v["int"], yds=g("yds"),
                 td=g("td"), long=g("lng", "lg", "long"))
    elif cat == "receiving":
        r = dict(games=games(), rec=g("no.", "no"), yds=g("yds"), td=g("td"), long=g("long", "lg"))
    elif cat in ("punt_returns", "kick_returns", "interceptions", "fumble_returns"):
        r = {("int" if cat == "interceptions" else "ret"): g("no.", "no"), "yds": g("yds"), "td": g("td"),
             "long": g("long", "lg")}
    elif cat == "total_offense":
        r = dict(games=games(), plays=g("plays"), rush=g("rush"), **{"pass": g("pass")}, total=g("total"))
    elif cat == "all_purpose":
        r = dict(games=games(), rush=g("rush"), rec=g("rec", "rcv"), pr=g("pr"), kr=g("kor", "kr"), ir=g("ir"))
        if "fr" in c:
            r["fr"] = c["fr"]
        r["total"] = g("tot", "total")
    elif cat == "scoring":
        fm, fa = ma(g("fgs", "fg")); km, ka = ma(g("kick")); rm, ra = ma(g("rush")); pm, pa = ma(g("pass"))
        rcv = g("rcv")
        rcv = rcv[0] if isinstance(rcv, tuple) else rcv
        r = dict(td=g("td"), fg=fm, pat_made=km, pat_att=ka, two_pt=rm + rcv, safety=g("saf"), pts=g("points", "pts"))
        ex = dict(fg_att=fa, two_pt_rush_made=rm, two_pt_rush_att=ra, two_pt_rcv=rcv, two_pt_pass_made=pm,
                  two_pt_pass_att=pa, dxp=ma(g("dxp"))[0])
        if ka is None:                      # 2021+ never prints a single PAT count, but stay honest if it does
            del r["pat_att"]
        ex = {k: v for k, v in ex.items() if v is not None}
    elif cat == "field_goals":
        m, a = g("fgm-fga", "fg")
        r = dict(made=m, att=a, long=g("lg", "long"))
        for lab in ("01-19", "20-29", "30-39", "40-49", "50-99"):
            mm, aa = c[lab] if isinstance(c[lab], tuple) else (0, 0)
            ex[f"made_{lab.replace('-', '_')}"], ex[f"att_{lab.replace('-', '_')}"] = mm, aa
        ex["blocked"] = g("blk")
    elif cat == "punting":
        r = dict(punts=g("no.", "no"), yds=g("yds"), long=g("long", "lg"), blocked=g("blkd", "blk"))
        ex = dict(tb=g("tb"), fc=g("fc"), i20=g("i20"))
        if "50+" in c:
            ex["fifty_plus"] = c["50+"]
    elif cat == "defense":
        def pr(*n):
            v = g(*n)
            return v if isinstance(v, tuple) else (v, 0)
        t1, t2 = pr("tfl/yds"); s1, s2 = pr("no-yds"); i1, i2 = pr("int-yds"); f1, f2 = pr("rcv-yds", "fr-yds")
        r = dict(games=games(), solo=g("solo", "ua"), ast=g("ast", "a"), tot=g("total", "tot"), tfl=t1, tfl_yds=t2,
                 sacks=s1, sack_yds=s2, fum_rec=f1, ff=g("ff"))
        ex = dict(int=i1, int_yds=i2, pbu=g("brup"), qbh=g("qbh"), fum_rec_yds=f2, blk_kick=g("kick"), safety=g("saf"))
    else:
        raise ValueError(cat)
    for k in [k for k, v in r.items() if isinstance(v, tuple)]:
        raise ValueError(f"{cat}.{k}: unexpected pair in {toks}")
    if ex:
        r["extra"] = ex
    return r


def parse_bbox_stream(lines, out, log):
    """lines = token lists for one column of one page, top to bottom."""
    cat = cols = None
    for toks in lines:
        if not toks:
            continue
        low = " ".join(toks).lower()
        h = gen_header(toks)
        if h:
            cat, cols = h
            if cat == "defense" and cols and cols[0] == "player":
                cols = cols[1:]
            continue
        if cat is None:
            continue
        if low.startswith(STOP_HEADS):
            cat = None
            continue
        if toks[0].lower() in ("player", "##"):           # 2021+: columns sit under the table title
            cols = [t.lower() for t in toks if t.lower() not in ("player", "##")]
            continue
        if not any(re.search(r"\d", t) for t in toks):
            continue
        if set("".join(toks)) <= set("-|"):
            continue
        if not cols:
            raise ValueError(f"{cat}: data before column header: {toks}")
        jersey = None
        tk = list(toks)
        if cat == "defense" and not tk[0].lower().startswith(("total", "opponents")):
            jersey = tk.pop(0)
        i = 0
        while i < len(tk) and not re.match(r"^-?\d|^\.$|^-$", tk[i]):
            i += 1
        name, vals = " ".join(tk[:i]), tk[i:]
        name = name.rstrip(".").strip() if name.startswith(("Total", "Opponents")) else name
        k = kind_of(name)
        if k == "opp":                                       # Opponents is the last row of every table
            cat = None
            continue
        r = gen_row(cat, cols, vals)
        if k == "total":
            out["totals"].append({"team": "Michigan", "category": cat, **r})
        else:
            row = {"team": "Michigan", "name": norm_name(name)}
            if jersey is not None:
                row["jersey"] = jersey
            if name.strip() not in (norm_name(name), "Team"):
                r.setdefault("extra", {})["printed_name"] = name.strip()
            row["category"] = cat
            row.update(r)
            out["rows"].append(row)
        log.append(cat)


def parse_bbox_pdf(pdf, out):
    log = []
    for width, words in bbox_pages(pdf):
        lines = group_lines(words)
        head = " ".join(w[4] for ws in lines[:8] for w in ws)
        if not re.search(r"Individual Statistics|Defensive Statistics|Defense Statistics", head) \
                or re.search(r"Game-by-Game|Game Highs|Match Highs", head):
            continue
        sx = split_x(width, lines)
        if sx is None:
            parse_bbox_stream([[w[4] for w in ws] for ws in lines], out, log)
            continue
        left = group_lines([w for w in words if w[0] < sx])
        right = group_lines([w for w in words if w[0] >= sx])
        parse_bbox_stream([[w[4] for w in ws] for ws in left], out, log)
        parse_bbox_stream([[w[4] for w in ws] for ws in right], out, log)
    return log


def team_fg_total_any(text):
    m = re.search(r"FIELD GOALS-ATTEMPTS[.\s]+(\d+)-(\d+)|Field goals - attempts\s+(\d+)-(\d+)", text, re.I)
    if not m:
        return None
    g = [x for x in m.groups() if x is not None]
    return int(g[0]), int(g[1])


# ---------------------------------------------------------------- driver

COMMON = ("No individual game-by-game section or game highs in this report, so no game_highs list. "
          "Opponents rows not transcribed. Defensive '.' cells recorded as 0. ")
STATCREW = ("StatCrew FIELD GOALS table prints no Total row; the field_goals total is the team-stats line "
            "FIELD GOALS-ATTEMPTS (no team long printed). FG SEQUENCE (per-game kick list, no kicker names) "
            "not transcribed. Total offense lists only players with yards, so its plays total can exceed the "
            "listed rows. ")
NOTES = {
    1997: COMMON + "1997 custom layout. Long-play opponent column kept as extra.long_opp; PER GM/AVG/%EFF left out. "
          "TOTAL OFFENSE (4 players) and ALL-PURPOSE (7 players) are leader lists with no Total row printed; "
          "DEFENSE prints no Total row either. All-purpose OTH column kept as extra.oth (Woodson's 7 = his INT "
          "return yards). Defense header reads REC BRK TD SAV over 4 numbers: REC -> fum_rec, BRK -> extra.pbu, "
          "last column aligns under SAV -> extra.sav (all 0); no TD values printed. Scoring td = TDR+TDP+TDO "
          "(split kept in extra). No ff column printed.",
    1998: COMMON + STATCREW + "sheet error: defense sack yards sum to 271 vs printed Total 37-277 (sack count ties). "
          "Total offense omits DiAllo Johnson (1 pass att, 0 yds): plays 928 listed vs 929 Total.",
    1999: COMMON + STATCREW + "sheet error: defense rows sum to 31 sacks / 216 yds vs printed MICHIGAN Total 29-225 "
          "(validator FAIL on defense.sacks is the sheet, re-read and confirmed). Defense total row is labelled "
          "'MICHIGAN.......'.",
    2000: COMMON + STATCREW + "Punt-return and defense tables print the team pseudo-row as 'TM'; normalised to name 'Team' with "
          "extra.printed_name.",
    2001: COMMON + STATCREW + "Defense ForLoss printed as N/Y (e.g. 26/95). sheet error: defense rows sum to 51 sacks / "
          "303 yds vs printed Total 50-327 (validator FAIL on defense.sacks is the sheet). Total offense omits "
          "Brinton (1 pass att, 0 yds): plays 882 listed vs 883 Total.",
    2002: COMMON + STATCREW + "Source is fbl-stats-2002.pdf via pdftotext -layout; side-by-side tables split at the "
          "right table's header column. Team game-by-game pages (team-level only) not transcribed. sheet error: "
          "defense rows sum to 46 sacks vs printed Total 42-253 (the report's own team game-by-game totals say "
          "46-253, so the Total row is the typo); pass breakups sum to 74 vs printed 75. Jersey '3C' (Young, "
          "Charles) copied as printed.",
    2003: COMMON + STATCREW + "Source is fbl-stats-2003.pdf via pdftotext -layout; side-by-side tables split at the "
          "right table's header column. Team game-by-game pages not transcribed. Defense has two team pseudo-rows "
          "('TM TEAM' and 'TM TM'), both kept as name 'Team'; jersey '3D' (Leoni, Joe) copied as printed. Total "
          "offense omits Garrett Rivas (1 rush, 0 yds): plays 1013 listed vs 1014 Total.",
}

BBOX = ("Source is fbl-stats-{y}.pdf read as pdftotext -bbox word boxes; two-up pages split at the x of the "
        "right-hand tables' headers and each row mapped by the table's printed column names. Opponents rows not "
        "transcribed; '.' and '-' cells recorded as 0. Team game-by-game, game superlatives/highs, red-zone and "
        "by-quarter pages, the KICKOFFS table and FG SEQUENCE not transcribed. The FIELD GOALS table prints no "
        "Michigan Total row, so the field_goals total is the team-stats line FIELD GOALS-ATTEMPTS. Total offense "
        "lists only players with yards, so its plays total can exceed the listed rows. Scoring credits team "
        "safeties to no player. A dash PAT 2-pt cell (2008+) gives made 0 with the attempt key omitted. Record book 'passes broken up' = this report's BrUp + Int (passes defended), "
        "so it reads higher than extra.pbu. ")
B0811 = "Rushing/passing/receiving games column printed as gp-gs (e.g. 13-12): games = gp, extra.gs = starts. "
P50 = "Punting 50+ column kept as extra.fifty_plus. "
P21 = ("2021+ layout: PAT rush/rcv/pass cells print made counts only, so two_pt_rush_att / two_pt_pass_att are "
       "omitted. Defense Total row labelled 'Totals'. ")
NOTES.update({
    2004: BBOX + "Total offense: plays 894 listed vs 896 Total.",
    2005: BBOX + "sheet error: defense rows sum to 32 sacks / 202 yds vs printed Total 24-187 (the report's own team "
          "game-by-game defense totals say 32-202, agreeing with the rows; the team-stats page repeats 24-187). "
          "Record book lists LaMarr Woodley 16 TFL for 2005; this report prints 14.0-67. Total offense: plays 906 "
          "listed vs 908 Total.",
    2006: BBOX + "sheet error: defense rows sum to 42.0 sacks vs printed Total 43-333 (team game-by-game totals say "
          "42.0-325, agreeing with the rows). Total rows print gp as 0; copied as printed.",
    2007: BBOX + "Defense team pseudo-row printed with jersey 'TM'.",
    2008: BBOX + P50 + "This PDF has NO defensive statistics page (pages: results, team stats, three individual "
          "pages, game-by-game, superlatives, red zone, by quarter), so there are no defense rows or total for "
          "2008; Brandon Graham's 10 sacks / 20 TFL etc. must come from another source.",
    2009: BBOX + P50 + "Report dated Nov 24, 2009 (final; no bowl). Defense team pseudo-row jersey 'TM'.",
    2010: BBOX + P50 + "sheet error: interception rows sum to 170 yds vs printed Total 177; all-purpose credits "
          "Carvin Johnson with 7 IR yds and no interception (return after a teammate's pick), which the Total "
          "includes. Total rows print gp as 0; copied as printed.",
    2011: BBOX + P50 + B0811,
    2012: BBOX + P50 + B0811,
    2013: BBOX + P50 + B0811,
    2014: BBOX + P50 + B0811 + "Report dated Nov 29, 2014 (final; no bowl). Total offense: plays 749 listed vs 751 "
          "Total.",
    2015: BBOX + P50 + "Record book lists Jourdan Lewis 22 PBU; report prints BrUp 20 + Int 2.",
    2016: BBOX + P50 + "Record book lists Taco Charlton 10 sacks for 2016; this report prints 9.5-52.",
    2017: BBOX + P50 + "Names in the two-up tables are truncated as printed (e.g. 'Peoples-J, D.', 'Hudson, Khalek').",
    2019: BBOX + P50 + "sheet error: defense rows sum to 37.0 sacks vs printed Total 36-257 (team game-by-game "
          "Michigan totals say 37.0-269, agreeing with the rows).",
    2020: BBOX + P50 + "Six-game COVID season; report dated Nov 28, 2020.",
    2021: BBOX + P50 + P21 + "Fumble returns print only Total/Opponents rows (no players). Record book lists Jake "
          "Moody 60 PATs for 2021 and 53 for 2022; the reports print 56-56 (2021) and 60-60 (2022), each tying to "
          "his points. Total offense: plays 957 listed vs 969 Total.",
    2022: BBOX + P50 + P21 + "Record book PAT figures for Jake Moody disagree with this report (see 2021 note): "
          "report 60-60. Total offense: plays 958 listed vs 970 Total.",
    2023: BBOX + P50 + P21 + "sheet error: punt-return rows sum to 30 returns vs printed Total 31 (yards tie at "
          "312). Two team safeties (pts 538 vs 534 in rows). Total offense: plays 910 listed vs 924 Total.",
    2024: BBOX + P50 + P21 + "Fumble returns print only Total/Opponents rows. One team safety (pts 286 vs 284 in "
          "rows). Total offense: plays 785 listed vs 794 Total.",
    2025: BBOX + P50 + P21 + "Fumble returns print only Total/Opponents rows. Record book lists Derrick Moore 98 "
          "sack yds; this report prints 10-97 (his TFL are 10.5-98). Total offense: plays 832 listed vs 842 Total.",
    2026: BBOX + P50 + P21 + "Report dated Nov 28, 2026: 12 regular-season games, before any postseason, so not "
          "final if Michigan plays a bowl/CFP game. Fumble returns print only Total/Opponents rows. Total "
          "offense: plays 706 listed vs 715 Total.",
})
for _y in range(2004, 2027):
    if _y in NOTES:
        NOTES[_y] = NOTES[_y].replace("{y}", str(_y))


def team_fg_total(text):
    m = re.search(r"FIELD GOALS-ATTEMPTS\.+\s+(\d+)-(\d+)", text)
    return (int(m.group(1)), int(m.group(2))) if m else None


def build(year):
    out = {"season": year, "source": "", "rows": [], "totals": [], "notes": NOTES.get(year, "")}
    if year == 1997:
        out["source"] = "data/raw/mgoblue/1997.txt"
        parse_1997((RAW / "1997.txt").read_text(), out)
        text = ""
    elif year <= 2001:
        out["source"] = f"data/raw/mgoblue/{year}.txt"
        text = (RAW / f"{year}.txt").read_text()
        parse_statcrew(text.split("\n"), out)
    elif year >= 2004:
        pdf = RAW / f"fbl-stats-{year}.pdf"
        out["source"] = f"data/raw/mgoblue/fbl-stats-{year}.pdf"
        parse_bbox_pdf(pdf, out)
        text = subprocess.run(["pdftotext", "-layout", str(pdf), "-"], capture_output=True, text=True,
                              check=True).stdout
        if not any(t["category"] == "field_goals" for t in out["totals"]):
            fg = team_fg_total_any(text)
            if fg:
                out["totals"].append({"team": "Michigan", "category": "field_goals", "made": fg[0], "att": fg[1],
                                      "extra": {"source_line": "TEAM STATISTICS: FIELD GOALS-ATTEMPTS"}})
        return out
    else:
        out["source"] = f"data/raw/mgoblue/fbl-stats-{year}.pdf"
        text = subprocess.run(["pdftotext", "-layout", str(RAW / f"fbl-stats-{year}.pdf"), "-"],
                              capture_output=True, text=True, check=True).stdout
        # individual pages only (team game-by-game pages follow the defensive page)
        start = text.index("Overall Individual Statistics")
        end = text.index("Game-by-Game")
        indiv = text[text.rfind("\n", 0, start):end]
        left, right = two_column_streams(indiv)
        parse_statcrew(left, out)
        parse_statcrew(right, out)
    # FG table has no Total row in StatCrew; the report prints the team figure on the team-stats page
    have = {t["category"] for t in out["totals"]}
    if "field_goals" not in have and year >= 1998:
        fg = team_fg_total(text)
        if fg:
            out["totals"].append({"team": "Michigan", "category": "field_goals", "made": fg[0], "att": fg[1],
                                  "extra": {"source_line": "TEAM STATISTICS: FIELD GOALS-ATTEMPTS"}})
    return out


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    for y in [int(a) for a in sys.argv[1:]] or [y for y in range(1997, 2027) if y != 2018]:
        d = build(y)
        (OUT / f"{y}.json").write_text(json.dumps(d, indent=1))
        print(y, len(d["rows"]), "rows", len(d["totals"]), "totals")
