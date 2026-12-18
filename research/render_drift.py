#!/usr/bin/env python3
"""Does what Render is actually running match render.yaml?

WHY. On 2026-10-09 nfl-prop-report-daily was found running a start command from before the
2026-10-07 edit: it still ended at the retired nfl_prop_narratives.py and was missing five steps,
including the payload build and the page generator. The job ran daily, exited 0, and emailed
nothing. Every data probe stayed green because the rows it checks were being written by a
different cron. fp_cards sat at 0 of 387 for the whole week as a result.

Editing render.yaml does not deploy it. Nothing in the repo or the dashboard surfaces the gap, so
the only way to catch it is to ask the API what is deployed and diff. Three slate jobs were
drifting the same way, each missing legacy_fade_watch.py.

Exits non-zero on drift so a cron wrapper can alert. Skips cleanly when RENDER_API_KEY is absent.
"""
import json
import os
import sys
import urllib.parse
import urllib.request
from pathlib import Path

try:
    import yaml
except ModuleNotFoundError:            # pyyaml is not in every caller's build
    yaml = None

ROOT = Path(__file__).resolve().parent.parent


def key():
    k = os.environ.get("RENDER_API_KEY")
    if k:
        return k
    env = ROOT / ".env.local"
    if env.exists():
        for ln in env.read_text().splitlines():
            if ln.startswith("RENDER_API_KEY="):
                return ln.split("=", 1)[1].strip().strip('"')
    return None


def norm(s):
    """Whitespace-insensitive: render.yaml folds `>-` blocks, the API returns them re-wrapped."""
    return " ".join((s or "").split())


# Render is mid-rename on instance types: the API returns "0.5c-512mb" for services whose blueprint
# says "starter". ONLY aliases verified against the live API belong here. An unrecognised plan name
# on either side is printed but NEVER counted as drift -- a false RED the day Render renames another
# tier would fail the whole nightly sweep over a cosmetic change and teach everyone to ignore it.
PLAN_ALIAS = {"0.5c-512mb": "starter"}
KNOWN_PLANS = {"starter", "standard", "pro"}


def norm_field(f, v):
    v = norm(v)
    return PLAN_ALIAS.get(v, v) if f == "plan" else v


# EXIT CODES ARE PART OF THE CONTRACT. health_sweep.py reds only on 2.
#   0 = checked, no drift (or cleanly skipped)
#   1 = COULD NOT CHECK (missing dep/key/network) — not actionable, must not alarm
#   2 = DRIFT FOUND — actionable
# Collapsing 1 and 2 is how a missing pyyaml painted the whole daily sweep RED on
# 2026-10-10 while all 14 real checks were green.
CANNOT_CHECK, DRIFT = 1, 2

# Every field whose drift silently changes behaviour. startCommand was the original case (a
# service running a retired entrypoint); SCHEDULE is added because it was never compared,
# and a checker that diffs one field makes every other field LOOK verified -- "all match"
# read as "render.yaml is live" when it only ever meant "the start commands are live".
# WHEN a schedule drifts the failure is quiet and seasonal: these jobs are ordered against
# each other (a sweep must run AFTER the builds it inspects), so a stale slot shows up as a
# recurring false alarm on one weekday, not as an error. No schedule is drifting today --
# all 15 services match on both fields -- this closes the blind spot before it costs
# something, which is the cheap moment to do it.
# PLAN is added for the same reason, and it is the field that has actually cost something: a start
# command and schedule can both match perfectly while the service has no memory to finish the work.
# nba-props-live and ncaab-hype-signal both sat on starter's 512Mi and were OOM-killed at the END of
# runs whose logs read clean, so the NBA props board went 17h stale and the ncaab luck-storm flags
# 8 days (2026-12-10..18) while this probe printed "all match". Absence still means unmanaged -- a
# service with no `plan:` line is not compared, rather than assumed to be on starter.
FIELDS = ("startCommand", "schedule", "plan")


def main():
    if yaml is None:
        print("[drift] pyyaml not installed — cannot read render.yaml, skipping")
        return CANNOT_CHECK
    k = key()
    if not k:
        print("[drift] no RENDER_API_KEY — skipped")
        return CANNOT_CHECK
    blue = {}
    for s in yaml.safe_load((ROOT / "render.yaml").read_text()).get("services", []):
        # Only fields the blueprint actually declares: a web service has no schedule, and
        # absence in render.yaml means "unmanaged", not "must be empty live".
        want = {f: norm_field(f, s[f]) for f in FIELDS if s.get(f)}
        if want:
            blue[s["name"]] = want
    # ⛔ MUST PAGINATE. `?limit=100` does NOT return every service: on 2026-10-10 the account
    # had 50 cron jobs and a single limit=100 call came back with 49, omitting
    # nfl-pregame-injuries-daily. A drift checker that silently cannot see a service is worse
    # than none — the missing one lands in "not found live" and reads as a blueprint typo.
    rows, cursor = [], None
    while True:
        url = "https://api.render.com/v1/services?limit=100"
        if cursor:
            url += "&cursor=" + urllib.parse.quote(cursor)
        req = urllib.request.Request(url, headers={"Authorization": f"Bearer {k}",
                                                   "Accept": "application/json"})
        with urllib.request.urlopen(req, timeout=90) as r:
            page = json.load(r)
        if not page:
            break
        rows += [x.get("service", x) for x in page]
        cursor = page[-1].get("cursor")
        if not cursor:
            break

    drift, seen, unverified, uncovered = [], set(), [], []
    for s in rows:
        n = s["name"]
        if n not in blue:
            # The sibling cfb_automation repo has its own render.yaml, so its cron services are
            # outside this probe. Not drift -- but the summary line has to say so, see below.
            if s.get("type") == "cron_job":
                uncovered.append(n)
            continue
        seen.add(n)
        det = s.get("serviceDetails") or {}
        for f, want in sorted(blue[n].items()):
            # startCommand is nested under the env-specific block; schedule is not.
            raw = ((det.get("envSpecificDetails") or {}).get(f)
                   if f == "startCommand" else det.get(f))
            live = norm_field(f, raw)
            if live != want:
                # A plan mismatch is only actionable between two tiers we recognise; see PLAN_ALIAS.
                if f == "plan" and not {live, want} <= KNOWN_PLANS:
                    unverified.append((n, s["id"], f, live, want))
                else:
                    drift.append((n, s["id"], f, live, want))

    absent = sorted(set(blue) - seen)
    nfields = sum(len(v) for v in blue.values())
    print(f"[drift] {len(blue)} blueprint services / {nfields} managed fields "
          f"({', '.join(FIELDS)}), {len(seen)} found live")
    for n, sid, f, live, want in sorted(drift):
        print(f"  DRIFT {n} ({sid}) {f}")
        print(f"    live      : {live[:160] or '(unset)'}")
        print(f"    blueprint : {want[:160]}")
    for n, sid, f, live, want in sorted(unverified):
        print(f"  ? {n} ({sid}) {f}: live={live or '(unset)'} blueprint={want} "
              f"— unrecognised plan name, not counted as drift")
    if absent:
        print(f"  not found live: {', '.join(absent)}")
    if drift:
        print(f"\n{len(drift)} field(s) drifted — render.yaml was edited but not applied. "
              f"Sync the blueprint in Render, or PATCH the field per service.")
        return DRIFT
    # health_sweep.py shows this line verbatim, so it must not imply coverage it does not have:
    # "all match" read as "render.yaml is live" while 32 cron services from another blueprint --
    # including the two that were OOM-failing every run -- had never been looked at.
    tail = f"all match ({len(seen)} checked"
    if uncovered:
        tail += f"; {len(uncovered)} live cron(s) from another blueprint, not checked here"
    print(f"  {tail})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
