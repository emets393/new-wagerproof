"""Download Bentley Historical Library official game stat sheets (1986-1999) from the Internet Archive.

Source: the Wayback Machine's public copies of bentley.umich.edu/athdept/football/fbstats/
(owner-approved 2026-12-14). These are scanned NCAA final-statistics packages — box score,
per-player stats with jersey numbers, defense, play-by-play — and the only per-player game
data for pre-2001 Michigan. Scans have no text layer; see extract_bentley.md for reading.
"""
import os, time, requests

OUT = os.path.join(os.path.dirname(__file__), "data", "raw", "bentley_pdf")
H = {"User-Agent": "trivia-research/1.0"}
os.makedirs(OUT, exist_ok=True)


def cdx():
    for a in range(6):
        r = requests.get("https://web.archive.org/cdx/search/cdx", headers=H, timeout=180, params=dict(
            url="bentley.umich.edu/athdept/football/fbstats/", matchType="prefix", output="json",
            filter="statuscode:200", collapse="urlkey", limit=5000))
        if r.text.strip().startswith("["):
            return r.json()[1:]
        time.sleep(15 * (a + 1))
    raise SystemExit("CDX unavailable")


def year_of(url):
    y = url.split("/fbstats/")[1][:4]
    return int(y) if y.isdigit() else 0


want = [(x[1], x[2]) for x in cdx() if x[2].lower().endswith(".pdf") and 1986 <= year_of(x[2]) <= 2009]
print(len(want), "pdfs", flush=True)
for ts, url in want:
    name = url.split("/fbstats/")[1].replace("/", "_")
    p = os.path.join(OUT, name)
    if os.path.exists(p) and os.path.getsize(p) > 10000:
        continue
    for a in range(5):
        try:
            r = requests.get(f"https://web.archive.org/web/{ts}id_/{url}", headers=H, timeout=180)
            if r.status_code == 200 and r.content[:4] == b"%PDF":
                open(p, "wb").write(r.content)
                print("ok", name, len(r.content) // 1024, "KB", flush=True)
                break
        except requests.RequestException:
            pass
        time.sleep(10 * (a + 1))
    else:
        print("FAILED", name, flush=True)
    time.sleep(1)
print("done")
