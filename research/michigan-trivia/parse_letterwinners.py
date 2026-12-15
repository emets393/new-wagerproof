"""Parse MGoBlue's All-Time Letterwinners PDF (2026 media guide) -> data/rows/mich_letterwinners.json.

Entries look like:  Adami, Zachary T.; 1994-95-96-97; G/C; #68; Maumelle, Ark. (Little Rock Catholic)
This is the program's own record of every letterwinner with jersey number(s), hometown and
high school, and is the canonical source for those fields in the trivia warehouse.
"""
import json, os, re, subprocess

HERE = os.path.dirname(__file__)
PDF = os.path.join(HERE, "data", "raw", "mgoblue", "2026-fbl-media-guide-all-time-letterwinners.pdf")

# -raw keeps each entry in reading order (default/-layout interleave the four columns)
text = subprocess.run(["pdftotext", "-raw", PDF, "-"], capture_output=True, text=True).stdout
for pat in (r"ALL\s*ALL-\s*-TIME\s*TIME", r"LETTERMEN\s+LETTERMEN", r"LETTERWINNERS\s+LETTERWINNERS",
            r"ALL-TIME\s*LETTERMEN\s*\d*", r"UNIVERSITY\s*OF\s*MICHIGAN\s*FOOTBALL\s*\d*", r"CONQU.RING HEROES",
            r"Updated\s*Through \d{4} Season"):
    text = re.sub(pat, " ", text)
# typos in the source PDF itself
for bad, good in (("2107-18-19", "2017-18-19"), ("2012-14;-13", "2012-13-14;"), ("2024-2105", "2024-25"),
                  ("McCurry, Ryan, 2018", "McCurry, Ryan; 2018"), ("Del Verne; Jeff", "Del Verne, Jeff"),
                  ("Keizer. Jonathan", "Keizer, Jonathan"), ("Eubanks,Nick", "Eubanks, Nick"),
                  ("2021, \u201823-24", "2021-23-24"), ("20121-13", "2012-13"), ("Walker; Kareem", "Walker, Kareem"),
                  ("DelVerne; Jeff", "DelVerne, Jeff"), ("Zurbrugg, Christopher; -85-", "Zurbrugg, Christopher; 1985-"),
                  ("Crispin, David; 1997 ILB", "Crispin, David; 1997; ILB"), ("Potomac Md.", "Potomac, Md."),
                  ("Ada. Mich.", "Ada, Mich."), ("SeattleWash.", "Seattle, Wash."), ("Naples. Fla.", "Naples, Fla."),
                  ("Detroit, Mich./Novi Catholic)", "Detroit, Mich. (Novi Catholic)"), ("#40#34/#31", "#40/#34/#31")):
    text = text.replace(bad, good)
text = text.replace("’", "'")
text = re.sub(r"-\s*\n\s*", "-", text)                       # "1994-95-96-\n97"
text = re.sub(r"\s*\n\s*", " ", text)
text = text.split("More than any other individuals involved")[0]   # the managers list follows the letterwinners
for noise in ("UNIVERSITY OF MICHIGAN FOOTBALL", "ALL-TIME", "LETTERMEN", "CONQU'RING HEROES", "All-Time Lettermen", "Updated Through 2025 Season", "Season"):
    text = text.replace(noise, " ")
for _ in range(2):                                             # alphabet section letters ("B", "S S")
    text = re.sub(r"(?<= )[A-Z](?= +[A-Z][a-z])", " ", text)
text = re.sub(r" \d{1,3}(?: \d{1,3})* (?=[A-Z][A-Za-z'.\- ]+, [A-Z])", " ", text)  # stray page numbers before a name
text = re.sub(r"(?<=[a-z.]):\s*(?=(?:18|19|20)\d\d)", "; ", text)                    # "Barpal, Jordan: 2011"
text = re.sub(r"(?<=[A-Za-z.”\"]),\s*(?=(?:18|19|20)\d\d\s*[-;,])", "; ", text)     # "Shea, Aaron, 1996-97"
text = re.sub(r"(\d\d),\s*[‘'](\d\d)", r"\1-\2", text)                                # "2021-22,‘24" (skipped year)
text = re.sub(r"(?<=[a-z]),(?=[A-Z][a-z])", ", ", text)                              # "Jamison,Tim"
text = re.sub(r"(\d\d),\s*([A-Z][A-Z/]{0,6};)", r"\1; \2", text)                      # "2015-16-17,WR;"
text = re.sub(r"(#\d{1,2}),\s+(?=[A-Z][a-z])", r"\1; ", text)                         # "#30, Orland Park"
text = re.sub(r"\s+", " ", text)

YEARS = re.compile(r";\s*((?:18|19|20)\d\d(?:\d\d)?(?:\s*[-,]\s*\d{2,6})*)\s*(?:;|(?= [A-Z][A-Za-z'.\- ]+, [A-Z])|$)")
STATE_SPLIT = re.compile(r"^(?P<home>[^;]+?,\s*[^;()]+?(?:\s*\([^)]*\))*|\([^)]*\)) (?P<name>[A-Z][^,;()]*(?:\([^)]*\))?,\s*[^;]+)$")


def expand_years(s):
    out, cent = [], None
    # The PDF drops the hyphen where a line wraps: "1994-95-9697", "198990-91-92", "1998-99-200001".
    toks = []
    for tok in re.split(r"\s*[-,]\s*", s):
        if not tok.isdigit():
            continue
        if len(tok) == 6:
            toks += [tok[:4], tok[4:]] if 1869 <= int(tok[:4]) <= 2030 else [tok[:2], tok[2:]]
        elif len(tok) == 4 and (not (1869 <= int(tok) <= 2030) or (toks and len(toks[0]) == 4 and int(tok) < int(toks[0]))):
            toks += [tok[:2], tok[2:]]
        else:
            toks.append(tok)
    for tok in toks:
        if len(tok) == 4:
            y = int(tok)
            cent = y // 100 * 100
        else:
            y = cent + int(tok)
            if out and y < out[-1]:     # 1999-00 crosses a century
                y += 100
                cent += 100
        out.append(y)
    return out


marks = list(YEARS.finditer(text))
entries = []
prev_end = 0
for i, m in enumerate(marks):
    lead = text[prev_end:m.start()].strip()
    if i == 0:
        name, home_prev = lead, None
    else:
        sm = STATE_SPLIT.match(lead)
        name, home_prev = (sm.group("name"), sm.group("home")) if sm else (lead, None)
        entries[-1]["_home"] = home_prev
    nxt = marks[i + 1].start() if i + 1 < len(marks) else len(text)
    # after years: "POS; [#N; ]<hometown + next name>"
    rest = text[m.end():nxt]
    parts = [p.strip() for p in rest.split(";")]
    if len(parts) > 1 and parts[0].startswith("#") and re.fullmatch(r"[A-Za-z/ ]{1,12}", parts[1]):
        # a few entries print "#76; DL" instead of "DL; #76"
        parts[0], parts[1] = parts[1], parts[0]
    def is_num(x):                                    # "#76", or a bare "32" where the PDF dropped the "#"
        return bool(re.fullmatch(r"#?\s*\d{1,2}(?:\s*[,/&]\s*#?\s*\d{1,2})*", x or ""))
    if parts and is_num(parts[0]):                    # no position printed ("Walker, Kareem; 2017; #6; ...")
        pos, jersey, tail_idx = None, parts[0], 1
    else:
        pos = parts[0] if parts else None
        jersey = parts[1] if len(parts) > 1 and is_num(parts[1]) else None
        tail_idx = 2 if jersey else 1
    consumed = ";".join(rest.split(";")[:tail_idx])
    prev_end = m.end() + len(consumed) + 1
    # an entry with nothing after its position ("McMillan, Neil; 1910-11; QB McMurtry, Gregory; 1986...")
    # runs straight into the next name: cut the position there and start the next entry at the name
    nm = re.search(r"(?:^|\s)([A-Z][a-z'][A-Za-z'.\-]*(?: [A-Z][a-z'][A-Za-z'.\-]*)*, [A-Z][^;]*)$", consumed)
    if nm and pos and "," in pos and not re.search(r"\(", nm.group(1)):
        pos = consumed[:nm.start(1)].strip(" ;") or None
        jersey = jersey if jersey and jersey in consumed[:nm.start(1)] else None
        prev_end = m.end() + nm.start(1)
    if pos and "#" in pos:                            # "TE/DL/FB: #19", "OT/ TE #70/89" (no ";" before the number)
        jersey = jersey or pos[pos.index("#"):]
        pos = pos[:pos.index("#")].strip(" :,;") or None
    segs = rest.split(";")
    if jersey is None and pos and len(segs) > 1:
        # "#73 (Waxahachie...)", "#9 Sabb, Keon": number with no ";" after it, then hometown or next name
        jm = re.match(r"\s*(#\s*\d{1,2}(?:\s*/\s*#?\d{1,2})*)\s+", segs[1])
        if jm:
            jersey = jm.group(1)
            prev_end = m.end() + len(segs[0]) + 1 + jm.end()
    entries.append(dict(_name=name.strip(), _years=m.group(1), position=pos, _jersey=jersey))
if entries:
    entries[-1]["_home"] = text[prev_end:].strip()

def unglue(s):
    """-raw extraction drops some spaces ("HuntingValley"); re-split camel case, but keep Mc/Mac/De/La names."""
    if not s:
        return s
    return re.sub(r"(?<!\bMc)(?<!\bMac)(?<!\bDe)(?<!\bLa)(?<!\bLe)(?<!\bDu)(?<=[a-z])(?=[A-Z])", " ", s)


rows = []
for e in entries:
    last, _, first = e["_name"].partition(",")
    last = re.sub(r"\s*\([^)]*\)", "", last)          # "Heuer (Boebert)", "Anoma(Okie)" -> surname only
    yrs = expand_years(e["_years"])
    home = e.get("_home") or ""
    hs = re.search(r"\(([^)]*)\)\s*$", home)
    loc = home[:hs.start()].strip() if hs else home.strip()
    city, _, state = loc.partition(",")
    city, state = city.strip(), state.strip()
    jerseys = re.findall(r"\d+", e["_jersey"] or "")
    first = re.sub(r"(?<=\w)([“\"])", r" \1", first.strip())   # Regan“Taylor” -> Regan “Taylor”
    # PDF line breaks glue initials: "JosephT." -> "Joseph T.", "S.Troy" -> "S. Troy"
    first = re.sub(r"(?<=[a-z])(?=[A-Z]\.)|(?<=[A-Z]\.)(?=[A-Z][a-z])", " ", first)
    rows.append(dict(last_name=last.strip(), first_name=first, full_name=f"{first} {last.strip()}".strip(),
                     letter_years=yrs, first_year=min(yrs) if yrs else None, last_year=max(yrs) if yrs else None,
                     position=e["position"], jerseys=[int(j) for j in jerseys] or None,
                     hometown_city=unglue(city) or None, hometown_state=unglue(state) or None,
                     high_school=unglue(hs.group(1)) if hs else None))

out = os.path.join(HERE, "data", "rows", "mich_letterwinners.json")
json.dump(rows, open(out, "w"), indent=0)
print(len(rows), "letterwinners;", sum(1 for r in rows if r["last_year"] and r["last_year"] >= 1986), "lettered 1986+")
