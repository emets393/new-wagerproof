"""Season starting lineups (position -> starters with games started) from the Bentley Historical Library's
football team pages, via the Wayback Machine's public copies (same owner-approved route as pull_bentley.py):
bentley.umich.edu/athdept/football/fbteam/<year>fbt.htm -> data/raw/bentley_teams/<year>.htm
"""
import os, time, requests

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "data", "raw", "bentley_teams")
H = {"User-Agent": "trivia-research/1.0 (single-team history pull)"}
os.makedirs(OUT, exist_ok=True)
for y in range(1986, 2027):
    p = os.path.join(OUT, f"{y}.htm")
    if os.path.exists(p):
        continue
    url = f"bentley.umich.edu/athdept/football/fbteam/{y}fbt.htm"
    try:
        snap = requests.get("https://archive.org/wayback/available", params={"url": url}, headers=H, timeout=60).json()
    except (requests.ConnectionError, ValueError):
        print(y, "availability check failed; rerun to resume")
        time.sleep(30)
        continue
    c = snap.get("archived_snapshots", {}).get("closest")
    if not c or c.get("status") != "200":
        print(y, "no capture")
        continue
    # id_ = the page as captured, without the Wayback toolbar
    raw = c["url"].replace(f"/web/{c['timestamp']}/", f"/web/{c['timestamp']}id_/").replace("http://", "https://")
    r = None
    for attempt in range(5):
        try:
            r = requests.get(raw, headers=H, timeout=60)
        except requests.ConnectionError:      # Wayback refuses bursts; back off and retry
            time.sleep(30 * (attempt + 1))
            continue
        if r.status_code == 200 and b"Starting Lineups" in r.content:
            open(p, "wb").write(r.content)
            print(y, c["timestamp"], len(r.content))
            break
        time.sleep(5 * (attempt + 1))
    else:
        print(y, "no lineup in capture", r.status_code if r is not None else "connection refused")
    time.sleep(3)
