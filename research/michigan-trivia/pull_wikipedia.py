"""Pull Wikipedia wikitext for every Michigan season 1986-2026 plus all-time program pages.

Wikipedia is the only open source with structured pre-2004 Michigan rosters/awards
(CFBD player data starts 2004; Sports-Reference and Bentley block bots). Parsing
happens in the loader; this only snapshots raw wikitext so it is reproducible.
"""
import json, os, time, requests

OUT = os.path.join(os.path.dirname(__file__), "data", "raw", "wikipedia")
H = {"User-Agent": "trivia-research/1.0 (single-team history pull)"}
API = "https://en.wikipedia.org/w/api.php"

PAGES = [f"{y} Michigan Wolverines football team" for y in range(1986, 2027)] + [
    "Michigan Wolverines football",
    "List of Michigan Wolverines football All-Americans",
    "Michigan Wolverines football statistical leaders",
    "List of Michigan Wolverines in the NFL draft",
    "List of Michigan Wolverines head football coaches",
    "Michigan Wolverines football under Bo Schembechler",
    "Michigan Wolverines football under Gary Moeller",
    "Michigan Wolverines football under Lloyd Carr",
    "Michigan Wolverines football under Rich Rodriguez",
    "Michigan Wolverines football under Brady Hoke",
    "Michigan Wolverines football under Jim Harbaugh",
    "Michigan Wolverines football under Sherrone Moore",
    "Michigan–Ohio State football rivalry",
    "Michigan–Michigan State football rivalry",
    "Little Brown Jug (football)",
    "Michigan–Notre Dame football rivalry",
    "Michigan–Minnesota football rivalry",
    "Michigan Stadium",
    "Michigan Wolverines football bowl games",
    "List of Michigan Wolverines football seasons",
    "Michigan Wolverines football retired numbers",
    "Michigan Marching Band",
    "The Victors",
    "Michigan Wolverines football uniforms",
] + [f"{y} All-Big Ten Conference football team" for y in range(1986, 2027)]   # 2nd team / honorable mention

os.makedirs(OUT, exist_ok=True)
for title in PAGES:
    p = os.path.join(OUT, title.replace("/", "_") + ".json")
    if os.path.exists(p):
        continue
    # Wikipedia throttles bursts with a non-JSON 429 page; back off and retry
    for attempt in range(6):
        resp = requests.get(API, params=dict(action="parse", page=title, prop="wikitext|sections|revid",
                                             redirects=1, format="json", formatversion=2), headers=H, timeout=30)
        if resp.status_code == 200 and resp.text.startswith("{"):
            break
        time.sleep(5 * (attempt + 1))
    else:
        print("FAILED", title, resp.status_code)
        continue
    r = resp.json()
    if "error" in r:
        print("MISSING", title, r["error"].get("info"))
        continue
    json.dump(r["parse"], open(p, "w"))
    print(f"{title}: {len(r['parse']['wikitext'])} chars")
    time.sleep(2)
