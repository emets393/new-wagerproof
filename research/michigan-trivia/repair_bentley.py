"""Re-fetch Bentley PDFs whose Wayback capture was truncated (some captures stop at exactly 1 MiB).

A file counts as good when pdfinfo reports pages. Bad files are retried against every other
capture timestamp of the same URL.
Files still bad at the end are listed in data/bentley_unrecoverable.txt.
"""
import os, subprocess, time, requests

HERE = os.path.dirname(__file__)
DIR = os.path.join(HERE, "data", "raw", "bentley_pdf")
H = {"User-Agent": "trivia-research/1.0"}


def good(p):
    out = subprocess.run(["pdfinfo", p], capture_output=True, text=True).stdout
    return any(l.startswith("Pages:") and int(l.split()[1]) > 0 for l in out.splitlines())


def captures(url):
    for a in range(5):
        r = requests.get("https://web.archive.org/cdx/search/cdx", headers=H, timeout=120,
                         params=dict(url=url, output="json", filter="statuscode:200"))
        if r.text.strip().startswith("["):
            return [x[1] for x in r.json()[1:]][::-1]   # newest first
        if not r.text.strip():
            return []
        time.sleep(10 * (a + 1))
    return []


bad = [f for f in sorted(os.listdir(DIR)) if f.endswith(".pdf") and not good(os.path.join(DIR, f))]
print(len(bad), "bad files", flush=True)
lost = []
for f in bad:
    year, name = f.split("_", 1)
    url = f"bentley.umich.edu/athdept/football/fbstats/{year}/{name}"
    p = os.path.join(DIR, f)
    fixed = False
    for ts in captures(url):
        r = requests.get(f"https://web.archive.org/web/{ts}id_/https://{url}", headers=H, timeout=180)
        if r.ok and r.content[:4] == b"%PDF" and len(r.content) != 1048576:
            open(p, "wb").write(r.content)
            if good(p):
                fixed = True
                break
        time.sleep(2)
    print("fixed" if fixed else "LOST", f, flush=True)
    if not fixed:
        lost.append(f)
open(os.path.join(HERE, "data", "bentley_unrecoverable.txt"), "w").write("\n".join(lost))
print("unrecoverable:", len(lost))
