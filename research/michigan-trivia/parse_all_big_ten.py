"""Parse the All-Big Ten first-team and Academic All-Big Ten lists from the 2026 media guide's
"Conquering Heroes" section -> data/honors_json/all_big_ten_pdf.json.

Entries print as "Tom Harmon, Halfback ......1938-39-40" (first team) and "Tom Brady ......1998-99"
(academic), three or four per line across columns, so each line is scanned with findall.
"""
import json, os, re, subprocess

HERE = os.path.dirname(os.path.abspath(__file__))
PDF = os.path.join(HERE, "data", "raw", "mgoblue", "2026-fbl-media-guide-conquering-heroes.pdf")
text = subprocess.run(["pdftotext", "-layout", PDF, "-"], capture_output=True, text=True).stdout
text = text.replace("’", "'").replace("‘", "'")

# separator is usually a dot leader, but some lines print one dot or none ("Off. Guard1997-98-99-2000")
ENTRY = re.compile(r"([A-Z][A-Za-z.'\"“” \-]+?)(?:,\s*([A-Za-z/ .\-]+?))?\s*\.*\s*((?:1[89]\d\d|20\d\d|'\d\d)(?:\s*[-,]\s*'?\d{2,4})*)")


def years(tok):
    out, cent = [], None
    for t in re.findall(r"'?\d{2,4}", tok):
        t = t.lstrip("'")
        if len(t) == 4:
            y = int(t)
        else:
            y = (cent or 1900) + int(t)
            if out and y < out[-1]:
                y += 100
        cent = y // 100 * 100
        out.append(y)
    return out


def section(start, end):
    a = text.index(start)
    b = text.index(end, a) if end else len(text)
    return text[a:b]


rows = []
first = section("ALL-BIG TEN CONFERENCE", "FOUR-TIME ALL-BIG TEN SELECTIONS")
for name, pos, yrs in ENTRY.findall(first):
    if "PLAYER" in name or not pos:
        continue
    for y in years(yrs):
        rows.append(dict(award="All-Big Ten", season=y, player=" ".join(name.split()), position=pos.strip(),
                         detail="first team", source="mgoblue media guide"))
# the academic list runs until the Academic All-Americans pages; it needs a real dot leader, since
# the "First Team / Second Team, 1984" grids that follow would otherwise read as names
a = text.rindex("Academic All-Big Ten list")
academic = text[a:text.index("ACADEMIC ALL-AMERICANS", a)]
STRICT = re.compile(r"([A-Z][A-Za-z.'\"“” \-]+?)\s*\.{2,}\s*((?:1[89]\d\d|20\d\d|'\d\d)(?:\s*[-,]\s*'?\d{2,4})*)")
for name, yrs in STRICT.findall(academic):
    pos = None
    for y in years(yrs):
        rows.append(dict(award="Academic All-Big Ten", season=y, player=" ".join(name.split()), position=None,
                         detail=None, source="mgoblue media guide"))
json.dump({"rows": rows}, open(os.path.join(HERE, "data", "honors_json", "all_big_ten_pdf.json"), "w"), indent=0)
fb = [r for r in rows if r["award"] == "All-Big Ten"]
print(f"All-Big Ten first team: {len(fb)} selections, {len({r['player'] for r in fb})} players; "
      f"Academic All-Big Ten: {len(rows) - len(fb)}")
