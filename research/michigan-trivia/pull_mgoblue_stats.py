"""Pull MGoBlue's season stats pages (mgoblue.com/sports/football/stats/YYYY) and save the embedded data.

The page ships its stats as a Nuxt devalue payload (__NUXT_DATA__): official season individual stats
with jersey numbers, plus a per-player game-by-game section. Saved decoded to
data/raw/mgoblue_stats/<year>.json (the pinia statsSeason.cumulativeStats object).
Usage: pull_mgoblue_stats.py [YEAR ...]   (default 1997-2026)
"""
import json, os, re, sys, time, requests

OUT = os.path.join(os.path.dirname(__file__), "data", "raw", "mgoblue_stats")
H = {"User-Agent": "Mozilla/5.0"}
sys.setrecursionlimit(100000)


def decode(arr):
    """Nuxt 3 devalue: values are indices into arr; negative indices are sentinels (undefined/null/NaN)."""
    memo = {}

    def R(i):
        if not isinstance(i, int) or isinstance(i, bool):
            return i
        if i < 0:
            return None
        if i in memo:
            return memo[i]
        v = arr[i]
        if isinstance(v, list):
            if v and isinstance(v[0], str) and v[0] in ("Reactive", "ShallowReactive", "Ref", "ShallowRef"):
                out = R(v[1])
            elif v and v[0] in ("EmptyRef", "EmptyShallowRef"):
                out = None
            elif v and v[0] == "Set":
                out = [R(x) for x in v[1:]]
            elif v and v[0] == "Map":
                out = {str(R(v[j])): R(v[j + 1]) for j in range(1, len(v), 2)}
            elif v and v[0] == "Date":
                out = v[1]
            else:
                out = [R(x) for x in v]
        elif isinstance(v, dict):
            out = {}
            memo[i] = out
            for k, x in v.items():
                out[k] = R(x)
            return out
        else:
            out = v
        memo[i] = out
        return out
    return R(0)


os.makedirs(OUT, exist_ok=True)
for y in [int(a) for a in sys.argv[1:]] or range(1997, 2027):
    t = requests.get(f"https://mgoblue.com/sports/football/stats/{y}", headers=H, timeout=90).text
    m = re.search(r'<script[^>]*id="__NUXT_DATA__"[^>]*>(.*?)</script>', t, re.S)
    if not m:
        print(y, "no payload"); continue
    root = decode(json.loads(m.group(1)))
    cs = root.get("pinia", {}).get("statsSeason", {}).get("cumulativeStats") or {}
    json.dump(cs, open(os.path.join(OUT, f"{y}.json"), "w"))
    for k, v in cs.items():
        if not v:
            print(y, "no stats"); continue
        ind = (v.get("overallIndividualStats") or {}).get("individualStats") or {}
        gbg = (v.get("gameByGameStats") or {}).get("playerGameByGameStats") or []
        print(y, k, {kk: len(vv or []) for kk, vv in ind.items() if isinstance(vv, list)}, "gbg players", len(gbg))
    time.sleep(1)
