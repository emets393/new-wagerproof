"""Michigan's All-Big Ten selections from Wikipedia's per-season "YYYY All-Big Ten Conference football team"
articles -> data/honors_json/all_big_ten_wiki.json.

The media guide lists first team only; these articles add second/third team and honorable mention, per
selector: "* [[Blake Corum]], Michigan (Coaches-1; Media-1)" under position headings.
"""
import glob, json, os, re

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "data", "raw", "wikipedia")
TEAM = {"1": "first team", "2": "second team", "3": "third team", "HM": "honorable mention"}


def plain(s):
    s = re.sub(r"\[\[(?:[^\]|]*\|)?([^\]]*)\]\]", r"\1", s)
    s = re.sub(r"<ref[^>]*/>|<ref[^>]*>.*?</ref>", "", s)
    s = re.sub(r"\{\{[^}]*\}\}", "", s)
    return s.replace("'''", "").replace("''", "").strip()


rows = []
for f in sorted(glob.glob(os.path.join(SRC, "* All-Big Ten Conference football team.json"))):
    season = int(os.path.basename(f)[:4])
    wt = json.load(open(f))["wikitext"]
    heading, hm, skip = None, False, False
    for line in wt.split("\n"):
        h = re.match(r"^=+\s*(.*?)\s*=+\s*$", line)
        if h:
            heading = plain(h.group(1))
            # player/coach-of-the-year headings repeat individual awards the media guide already lists
            skip = bool(re.search(r"of the Year|Coach", heading))
            hm = "honorable" in heading.lower()
            continue
        if skip or not line.startswith("*") or "Michigan" not in line or "Michigan State" in line.replace("Michigan State", "", 0) and "Michigan," not in line and "Michigan (" not in line:
            continue
        # one bullet can hold several players in honorable-mention lists: "Michigan: A, B"
        text = plain(line.lstrip("*").strip())
        m = re.match(r"^(.+?),\s*Michigan(?!\s*State)\s*(?:\((.*)\))?\s*$", text)
        if m:
            name, sel = m.group(1).strip(), m.group(2) or ""
            picks = re.findall(r"([A-Za-z][A-Za-z.\s&]*?)-?\s*(1|2|3|HM)\b", sel)
            if not picks:
                picks = [("", "HM" if hm else "1")]
            for selector, tm in picks:
                rows.append(dict(award="All-Big Ten", season=season, player=name, position=heading,
                                 detail=f"{TEAM[tm]}" + (f" ({selector.strip()})" if selector.strip() else ""),
                                 source="wikipedia"))
            continue
        m = re.match(r"^Michigan(?!\s*State)\s*[:\-–]\s*(.+)$", text)          # HM list grouped by school
        if m:
            for name in re.split(r",\s*|;\s*", m.group(1)):
                name = re.sub(r"\s*\(.*?\)\s*", " ", name).strip(" .")
                if name:
                    rows.append(dict(award="All-Big Ten", season=season, player=name, position=heading,
                                     detail="honorable mention", source="wikipedia"))
json.dump({"rows": rows}, open(os.path.join(HERE, "data", "honors_json", "all_big_ten_wiki.json"), "w"), indent=0)
print(len(rows), "Michigan All-Big Ten selections from Wikipedia")
