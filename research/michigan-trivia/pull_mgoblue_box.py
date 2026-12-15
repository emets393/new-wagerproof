"""Pull every Michigan box score (1997-2026) from MGoBlue's per-game stats pages.

Each page embeds the official StatCrew box score (both teams, every player's rushing/passing/
receiving/defense/returns/kicking with jersey numbers, plus scoring summary and drives) in its Nuxt
payload. Saved to data/raw/mgoblue_box/<year>_<boxscore id>.json. Resumable; ~1 request/second.
"""
import json, os, re, sys, time, requests

HERE = os.path.dirname(__file__)
OUT = os.path.join(HERE, "data", "raw", "mgoblue_box")
H = {"User-Agent": "Mozilla/5.0"}
src = open(os.path.join(HERE, "pull_mgoblue_stats.py")).read().split("os.makedirs(OUT")[0]
ns = {"__file__": os.path.join(HERE, "pull_mgoblue_stats.py")}
exec(src, ns)          # reuse decode() without running that script's main loop
decode = ns["decode"]


def get(url):
    for a in range(4):
        try:
            r = requests.get(url, headers=H, timeout=90)
            if r.ok:
                return r.text
        except requests.RequestException:
            pass
        time.sleep(5 * (a + 1))
    return None


os.makedirs(OUT, exist_ok=True)
for y in [int(a) for a in sys.argv[1:]] or range(1997, 2027):
    page = get(f"https://mgoblue.com/sports/football/stats/{y}")
    links = sorted(set(re.findall(rf'href="(/sports/football/stats/{y}/[^"]+/boxscore/(\d+))"', page or "")))
    print(y, len(links), "games", flush=True)
    for path, bid in links:
        p = os.path.join(OUT, f"{y}_{bid}.json")
        if os.path.exists(p):
            continue
        html = get("https://mgoblue.com" + path)
        m = re.search(r'<script[^>]*id="__NUXT_DATA__"[^>]*>(.*?)</script>', html or "", re.S)
        if not m:
            print("  no payload", path, flush=True)
            continue
        box = (decode(json.loads(m.group(1))).get("pinia", {}).get("boxscore", {}).get("boxscore") or {})
        box = next(iter(box.values()), None)
        if not box:
            print("  empty box", path, flush=True)
            continue
        box["_path"] = path
        json.dump(box, open(p, "w"))
        time.sleep(1)
print("done")
