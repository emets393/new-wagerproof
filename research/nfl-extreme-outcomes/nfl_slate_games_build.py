"""Week 12 2025 DRY RUN — games + flags staging load.

Pretend it's Wednesday of Week 12, 2025: every model number is walk-forward
(FG models trained <2025, 1H model trained 2023-24), every signal is
point-in-time (K1/P11 ranked within the Week 12 slate only), every line is the
real consensus close snapshot. Loads nfl_slate_games + nfl_slate_flags on the
research Supabase project. See SLATE_WK12_SPEC.md for the data contract.

Usage:  python3 nfl_slate_games_build.py [--no-load]
"""
import argparse
import json
import math
import os
import sys
from pathlib import Path

import numpy as np
import pandas as pd
import requests

ROOT = Path(__file__).resolve().parent
DATA = ROOT / "data"
BASE_URL = "https://jpxnjuwglavsjbgbasnl.supabase.co/rest/v1"
# Target slate — override per week via env NFL_SEASON / NFL_WEEK; defaults to the
# Wk12-2025 slate so an unparameterized run stays byte-for-byte the original.
SEASON = int(os.environ.get("NFL_SEASON", 2025))
WEEK = int(os.environ.get("NFL_WEEK", 12))


def _ensure_fresh_odds_hist(max_age_hours=2):
    """Incrementally sync data/odds_hist.parquet from nfl_historical_odds when
    stale. Same foot-gun as CFB (2026-08-30): a direct local run conditioned
    lines on a week-old committed parquet and clobbered fresh cron output."""
    import datetime as _dt
    p = DATA / "odds_hist.parquet"
    try:
        oh = pd.read_parquet(p)
        newest = pd.to_datetime(oh.snap_ts).max()
        if newest.tzinfo is None:  # tz_localize(None) on an aware ts STRIPS tz — only localize naive
            newest = newest.tz_localize("UTC")
        if pd.Timestamp.now(tz="UTC") - newest <= pd.Timedelta(hours=max_age_hours):
            return
        print(f"[odds_hist] newest capture {newest} is stale -> incremental sync")
        key = None
        for fn in (ROOT.parent.parent / ".env.local", ROOT.parent.parent / ".env"):
            if fn.exists():
                for line in fn.read_text().splitlines():
                    if line.startswith("SUPABASE_SERVICE_KEY="):
                        key = line.split("=", 1)[1].strip()
        hdr = {"apikey": key, "Authorization": f"Bearer {key}"}
        since = newest.strftime("%Y-%m-%dT%H:%M:%SZ")
        rows, off = [], 0
        while True:
            r = requests.get(f"{BASE_URL}/nfl_historical_odds?snap_ts=gt.{since}"
                             f"&limit=1000&offset={off}", headers=hdr, timeout=60)
            batch = r.json()
            if not isinstance(batch, list) or not batch:
                break
            rows += batch
            if len(batch) < 1000:
                break
            off += 1000
        if rows:
            new = pd.DataFrame(rows)[[c for c in oh.columns if c in rows[0]]]
            merged = pd.concat([oh, new], ignore_index=True).drop_duplicates(
                subset=["snap_ts", "home_team", "away_team", "book"], keep="last")
            merged.to_parquet(p)
            print(f"[odds_hist] +{len(new)} rows -> {len(merged)} total")
    except Exception as e:
        print(f"[odds_hist] freshness sync failed ({e}) — CONTINUING ON EXISTING CACHE")


_ensure_fresh_odds_hist()
GK = ["season", "week", "home_ab", "away_ab"]
# harness/odds_consensus use nflfastR-style codes; h1tt frames use Odds-API-derived
NORM = {"LAR": "LA", "WSH": "WAS", "JAC": "JAX"}
_tm = pd.read_parquet(DATA / "team_mapping.parquet")
_tm["ab"] = _tm["Team Abbrev"].replace(NORM)
NAME_AB = dict(zip(_tm.city_and_name, _tm.ab))      # "Los Angeles Rams" -> "LA"
AB_NAME = dict(zip(_tm.ab, _tm.city_and_name))
TRACKING_HARNESS = {"primetime_tight_favorite", "primetime_tight_under",
                    "bot_vs_bot_under", "bye_collision", "week1_def_under",
                    # streak/rematch signals (2026-07): only streak_long_under_over is bettable (med)
                    "streak_both_under_over", "streak_buylow_ncover",
                    "streak_cold_vs_hot_ats", "div_dog_to_roadfav"}

# NFL tier vocabulary -> shared CFB conviction enum (so one Swift component renders both)
REC = {"mammoth": "MAMMOTH Play", "high": "High Conviction", "med": "Solid Play",
       "low": "Lean", "lean": "Small Lean", "none": "No Bet"}
STAKE = {"mammoth": 3.0, "high": 1.5, "med": 1.0, "low": 0.5, "lean": 0.25, "none": 0.0}
CONV_RANK = {"none": 0, "lean": 1, "low": 2, "med": 3, "high": 4, "mammoth": 5}
# DOSE-RESPONSE FLOOR + CAP (NFL_MODEL_NOTES.md, dose_response.py, 2026-09-18). The classifier is a
# hump: |P(home cover)-.5| in .03-.06 = 50.0% at the opener (loses), .06-.15 = 58-60%, .15+ decays.
# The regression gap INVERTS at the extreme: |pred margin - line| >= 7 = 38.9% vs close, losing all
# five seasons. So a lean needs classifier confidence >= PLAY_CONF, and a regression gap >= REG_CAP
# is display-only regardless. The regression magnitude no longer sets the tier (it never ranked).
PLAY_CONF = 0.06
REG_CAP = 7.0
# ⛔ TOTALS PICK SUSPENDED 2026-10-22. The totals model has no measurable signal on 2026:
# corr(pred_total, close) = +0.04 and corr(pred_total, actual) = -0.09 against corr(close,
# actual) = +0.44, prediction sd 2.86 vs the market's 4.45, and MAE 12.12 vs the close's 10.67 —
# it is less accurate than quoting Vegas. Cause: 21 of the b15 features are team_week `_s2d`
# columns that are 8-season franchise averages, not season-to-date (within-team sd across 2026
# weeks 0.0029 vs between-team 0.2475; 19 of 31 teams never moved all season), so the model
# cannot see this year's form and its "edge" is just the market's own deviation negated.
# Published record while it was live: 28-47 (37.3%) at the close, ROI -28.7%.
# ⛔ Do NOT flip this back on until build_team_week_seasonal.py serves these features as real
# season-to-date AND a walk-forward refit clears the market on MAE and sign agreement.
# See .claude/docs/33_nfl_market_model_audit.md.
TOTALS_PICK_ENABLED = False
# ★ SPREAD CONFLUENCE GATE (2026-10-23). The sides model's entire edge lives in two
# schedule-known subgroups. Walk-forward, fresh fit per fold, graded at the opener, all bands
# pre-registered, placebo-controlled (see .claude/docs/33_nfl_market_model_audit.md):
#
#     primetime ONLY (no rest edge)     52-30   63.4%   n=82
#     rest edge ONLY (not primetime)    27-13   67.5%   n=40
#     BOTH                              11-4    73.3%   n=15
#     NEITHER                          155-153  50.3%   n=308    <- a coin flip
#     all gated picks                  245-200  55.1%   n=445
#
# The two gates select different games (overlap 15) and are additive. So the headline 55.1% was a
# blend of a real ~64% edge on 137 picks and noise on 308 — which is why it never felt like it
# worked. Publishing the 308 is the same mistake as the totals tiers: a coin flip presented as a
# play. Per season both hold 3/3 (primetime 62.5/67.6/68.0, rest 75.0/71.4/68.8) and both clear
# their placebo bands (primetime [47.4,57.3], rest [40.7,54.7]).
# ⚠ Both live in the model's own feature set (primetime_i, home_rest/away_rest), so this is
# conditional performance, not true confluence — the model sees them and still cannot price them.
# ⚠ 7 signals were tested and 2 hit, so multiple comparisons apply; what carries this is 3/3
# seasons + placebo + dose-response + mutual independence, not one p-value. rest-only n=40 is thin.
# ⛔ Set False to publish every conviction pick again (the pre-2026-10-23 behaviour).
SPREAD_GATE_ENABLED = True
SPREAD_GATE_REST_DAYS = 3
# primetime matches build.py:160 exactly — kick_hour_et >= 19. ⛔ Do NOT substitute `slot`: it
# buckets Friday afternoon into thu_fri and Saturday into sun_late_sat, so it would gate a
# different set of games than the one that was validated.
SPREAD_GATE_PRIMETIME_HOUR_ET = 19
# EARLY-SEASON SUPPRESSION (audit_nfl_prod_parity.py, 2026-10-06). forecast_harness.train_predict
# trains on `week >= 4` but predicts EVERY week, so weeks 1-3 are scored by a model that has never
# seen an early-season game. Walk-forward 2021-25 those weeks are 97-97 — exactly 50.0%, ROI -4.5%
# on 194 bets, and no season is positive (21-18, 18-23, 16-21, 19-20, 23-15). That is ~17% of all
# volume at zero edge. Suppressing them takes the full season from 51.9% to 52.3%.
# ⛔ Do NOT "fix" this by training on weeks 1-3 instead: measured, that drops wks1-3 to 48.4% AND
# wrecks wks4+ from 52.3% to 49.7% (early s2d features are unreliable and poison the fit). The
# training filter is correct; the bet is what has to go. Scoped to the SPREAD side, which is what
# was measured — the totals model is a separate fit and has not been tested for this.
MIN_PLAY_WEEK = 4
# the line a signal was computed from -> the line we GRADE against (grading framework)
GRADE_LINE = {"fg_harness": "open", "consensus_totals": "open",
              "props": "close", "h1_model": "close", "k_signal": "close", "late_defense": "close"}
# Per-RULE override of the source default. The legacy rules come from fg_harness, whose other
# rules are opener-triggered and graded at the opener — but nfl-predictions now runs DAILY on
# that morning's board (owner 2026-09-29), so a legacy trigger can first cross its threshold on
# any day of the week. Grading a Friday trigger at Monday's opener books a price that was no
# longer available; per the grade-at-the-line-the-signal-uses rule these grade at DETECTION,
# and forecast_harness writes the model's own home_spread as the line.
GRADE_LINE_BY_RULE = {"legacy_fade": "detection", "legacy_primetime": "detection"}
# default conviction per source/tier for a flag row (mirrors nfl_signal_defs.default_conviction)
ACTIVE_HIGH = {"legacy_primetime", "legacy_fade", "tight_soft_ml_fade_home",
               "top_vs_top_pt_home", "dk_heavy_home_juice", "dk_giant_fav_over",
               "receiver_over_HC", "wind_under", "consensus_totals_HC",
               "P11_atd_implied_over"}
ODDS_AB = dict(zip(_tm.team_name, _tm.ab))   # "LA Rams"/"Houston" (odds_hist names) -> ab


def best_pick(df, kind, side):
    """Most favorable line across books for (kind, side).
    Returns (book_key, best_line, best_odds). Lines: more points = better for the
    bettor on handicaps; Over takes the lowest number, Under the highest; ML/totals
    ties break to the best price. ML returns line=None."""
    if df is None or df.empty:
        return None, None, None
    cfg = {
        "spread_home": ("spread_home", "spread_home_price", "max"),
        "spread_away": ("spread_away", "spread_away_price", "max"),
        "h1_spread_home": ("h1_spread_home", "h1_spread_home_price", "max"),
        "h1_spread_away": ("h1_spread_away", "h1_spread_away_price", "max"),
        "total_over": ("total_point", "total_over_price", "min"),
        "total_under": ("total_point", "total_under_price", "max"),
        "h1_total_over": ("h1_total_point", "h1_total_over_price", "min"),
        "h1_total_under": ("h1_total_point", "h1_total_under_price", "max"),
        "tt_home_over": ("tt_home_point", "tt_home_over_price", "min"),
        "tt_home_under": ("tt_home_point", "tt_home_under_price", "max"),
        "tt_away_over": ("tt_away_point", "tt_away_over_price", "min"),
        "tt_away_under": ("tt_away_point", "tt_away_under_price", "max"),
        "ml_home": ("ml_home", None, "max"),
        "ml_away": ("ml_away", None, "max"),
        "h1_ml_home": ("h1_ml_home", None, "max"),
        "h1_ml_away": ("h1_ml_away", None, "max"),
    }
    key = f"{kind}_{side}" if kind in ("spread", "h1_spread", "total", "h1_total") else (
        f"{kind}_{side}")
    pt_col, pr_col, how = cfg[key]
    sub = df[df[pt_col].notna()].copy()
    if sub.empty:
        return None, None, None
    if pr_col is None:                       # moneyline: best price only
        r = sub.loc[sub[pt_col].idxmax()]
        return r.book, None, int(r[pt_col])
    sub = sub[sub[pr_col].notna()]
    if sub.empty:
        return None, None, None
    best_pt = sub[pt_col].min() if how == "min" else sub[pt_col].max()
    cand = sub[sub[pt_col] == best_pt]
    r = cand.loc[cand[pr_col].idxmax()]      # tie-break on price
    return r.book, float(r[pt_col]), int(r[pr_col])


def load_books(g):
    """Per-book CLOSING snapshot for each Week 12 matchup + kickoff time.
    Returns books[(home_ab, away_ab)] -> DataFrame(one row per book) and
    kickoff[(home_ab, away_ab)] -> commence_time ISO string (UTC)."""
    o = pd.read_parquet(DATA / "odds_hist.parquet")
    o = o[o.season == SEASON].copy()
    o["home_ab"] = o.home_team.map(ODDS_AB)
    o["away_ab"] = o.away_team.map(ODDS_AB)
    o = o.dropna(subset=["home_ab", "away_ab"])
    o["st"] = pd.to_datetime(o.snap_ts)
    o["ct"] = pd.to_datetime(o.commence_time)
    books, kickoff = {}, {}
    for _, r in g.iterrows():
        sub = o[(o.home_ab == r.home_ab) & (o.away_ab == r.away_ab)]
        if sub.empty:
            continue
        ct = sub.ct.iloc[0]
        kickoff[(r.home_ab, r.away_ab)] = ct.isoformat()
        pre = sub[sub.st <= ct]
        pre = pre if not pre.empty else sub
        close = pre.loc[pre.groupby("book").st.idxmax()]   # latest snap per book
        books[(r.home_ab, r.away_ab)] = close.reset_index(drop=True)
    return books, kickoff


def weather(r):
    """Actual Week 12 conditions from h1tt_frame (roof/temp/wind). NOTE: these are
    realized values, not a pregame forecast — acceptable for a dry run, flagged in
    the data contract."""
    roof = str(r.roof) if pd.notna(r.roof) else None
    indoors = roof in ("closed", "dome")
    temp = None if indoors or pd.isna(r.temp) else float(r.temp)
    wind = None if indoors or pd.isna(r.wind) else float(r.wind)
    if indoors:
        icon, summary = "indoor", f"Indoors ({roof})"
    elif wind is not None and wind >= 15:
        icon, summary = "wind", f"{int(temp) if temp is not None else '?'}°F, wind {int(wind)} mph"
    elif temp is not None and temp <= 32:
        icon, summary = "cold", f"{int(temp)}°F, wind {int(wind) if wind is not None else 0} mph"
    elif temp is not None:
        icon = "clear"
        summary = f"{int(temp)}°F, wind {int(wind) if wind is not None else 0} mph"
    else:
        icon, summary = "clear", "Outdoors"
    return dict(wx_indoors=indoors, wx_temp_f=temp, wx_wind_mph=wind,
                wx_precip_mm=None, wx_icon=icon, wx_summary=summary)


_FC_CACHE = {}
def forecast_wx(home_ab, away_ab):
    """Pregame forecast for UPCOMING games, from the legacy nfl-weather feed
    (production_weather, keyed HomeCity+AwayCity+season+week; dome flag from
    team_mapping). weather() above reads REALIZED conditions out of historical
    frames, which upcoming games cannot have — every 2026 wk1 card shipped
    weather-blank (2026-09-08) while the forecast cron sat green and unread.
    Returns None when no forecast exists (card stays blank, as before)."""
    try:
        if "map" not in _FC_CACHE:
            key = load_key()
            hdr = {"apikey": key, "Authorization": f"Bearer {key}"}
            rws = requests.get(f"{BASE_URL}/production_weather?select=*", headers=hdr, timeout=30).json()
            _FC_CACHE["map"] = {str(x.get("training_key")): x for x in rws} if isinstance(rws, list) else {}
            tmw = pd.read_parquet(DATA / "team_mapping.parquet")
            _FC_CACHE["city"] = {NORM.get(a, a): (n, bool(d)) for a, n, d in
                                 zip(tmw["Team Abbrev"], tmw["team_name"], tmw["dome_stadium"])}
        h = _FC_CACHE["city"].get(home_ab)
        a = _FC_CACHE["city"].get(away_ab)
        if not h or not a:
            return None
        if h[1]:
            return dict(wx_indoors=True, wx_temp_f=None, wx_wind_mph=None,
                        wx_precip_mm=None, wx_icon="indoor", wx_summary="Indoors (dome)")
        row = _FC_CACHE["map"].get(f"{h[0]}{a[0]}{SEASON}{WEEK}")
        if not row or row.get("temperature") is None:
            return None
        temp = float(row["temperature"])
        wind = float(row.get("wind_speed") or 0)
        icon = "wind" if wind >= 15 else ("cold" if temp <= 32 else "clear")
        return dict(wx_indoors=False, wx_temp_f=temp, wx_wind_mph=wind,
                    wx_precip_mm=None, wx_icon=icon,
                    wx_summary=f"{int(temp)}\u00b0F, wind {int(wind)} mph")
    except Exception as e:
        print(f"[wx] forecast fill skipped: {e}")
        return None


def load_key():
    for line in (ROOT.parent.parent / ".env.local").read_text().splitlines():
        if line.startswith("SUPABASE_SERVICE_KEY="):
            return line.split("=", 1)[1].strip()
    sys.exit("SUPABASE_SERVICE_KEY not found in .env.local")


TOTAL_ANCHOR_CAP = 6.0   # CFB's CAP_T (cfb_early_week.py:158)


def _anchor_total(pred, close, cap=TOTAL_ANCHOR_CAP):
    """Displayed total = market close + the model's deviation, capped at +/- cap.

    This is CFB's anchor (cfb_early_week.py:163, LAM=1.0 / CAP_T=6.0) applied to NFL, which
    had none: fg_pred_total was the raw ensemble output. The owner's complaint was that every
    game looked like the same game, and he was right -- across all of 2026 the raw number
    never printed above 51.5 while the market reached 55.5, and 65% of predictions sat in the
    5-point band 42.5-47.5. It is not a clip in the code; it is a gradient-boosting regressor
    with weak features collapsing toward its training mean, and the symptom is that the shown
    number stops tracking the game.

    Measured effect on how well the displayed total tracks the market:

        2025 (284 games)    corr 0.472 -> 0.568
        2026 wk5-9 ( 57)    corr 0.406 -> 0.712

    ⛔ THIS CHANGES NO PICKS, BY CONSTRUCTION, AND MUST NOT. fg_total_pick is
    `direction if tier == "HC"`, and tier/direction come from the two COMPONENT edges against
    the OPENER inside consensus_totals.predict_all -- they never read the displayed total. The
    cap is therefore display-only. Verified separately: the production HC window [3,7] is the
    best of eight tested on 2025 (29-19, 60.4%, +7.4u), so the bet rule is already tuned and
    is deliberately left alone. A LAM<1 shrink was considered and REJECTED: expressed in the
    rule the board actually uses it widens the window to [4,9.33] and grades 17-15 (53.1%).
    """
    if pred is None or pd.isna(pred):
        return None
    if close is None or pd.isna(close):
        return round(float(pred), 2)      # no close to anchor to -> ship the model's own number
    c = float(close)
    return round(c + float(np.clip(float(pred) - c, -cap, cap)), 2)


def amer(pay):
    """Decimal profit-per-1 -> American odds."""
    if pd.isna(pay) or pay <= 0 or not np.isfinite(pay):
        return None
    return int(round(pay * 100)) if pay >= 1 else int(round(-100 / pay))


def norm_ab(s):
    return s.replace(NORM)


def win_prob(margin):
    # standard NFL margin sigma ~13.86 (no walk-forward ML model exists; documented in spec)
    return 0.5 * (1 + math.erf(margin / (13.86 * math.sqrt(2))))


def _seed_universe(fall_cols):
    """Full-schedule game universe for the week (master slate + nflverse ids/kickoffs),
    shaped to the h1tt frame's columns with 1H fields NaN."""
    mm = pd.read_parquet(DATA / "master.parquet")
    slate = mm[(mm.season == SEASON) & (mm.week == WEEK)][["season", "week", "home_ab", "away_ab"]].copy()
    slate["home_ab"] = norm_ab(slate.home_ab); slate["away_ab"] = norm_ab(slate.away_ab)
    # real nflverse game_id + gameday + gametime from the schedule (join on normalized abbrs)
    sched = pd.read_parquet(DATA / "nflverse_games.parquet")
    sched = sched[(sched.season == SEASON) & (sched.week == WEEK)][
        ["season", "week", "home_team", "away_team", "game_id", "gameday", "gametime"]]
    slate = slate.merge(sched, left_on=["season", "week", "home_ab", "away_ab"],
                        right_on=["season", "week", "home_team", "away_team"], how="left")
    kick = pd.to_datetime(slate.gameday.astype(str) + " " + slate.gametime.fillna("13:00"),
                          errors="coerce").dt.tz_localize("America/New_York").dt.tz_convert("UTC")
    f = slate.reindex(columns=fall_cols)
    for c in ("season", "week", "home_ab", "away_ab", "game_id", "gameday"):
        f[c] = slate[c].values
    f["_seed_kickoff"] = kick.dt.strftime("%Y-%m-%dT%H:%M:%S+00:00").values
    return f



def _csv_or_empty(path, cols):
    """Read an out/ CSV, or return an empty frame with these columns.

    These are written by earlier steps of run_nfl_week.sh from whatever the books have posted.
    On a MONDAY PREVIEW build the next week's derivative markets are not up yet, so the writer
    produces a header-less/empty file, out/ is git-ignored so a fresh Render clone has no stale
    copy from last week, and pandas raises EmptyDataError — that killed the first
    nfl-slate-monday-preview run (2026-09-28). No rows here means no totals/ledger flags this
    run; the game rows still write, which is the whole point of a preview build.
    """
    try:
        d = pd.read_csv(path)
        if len(d.columns):
            return d
    except (FileNotFoundError, pd.errors.EmptyDataError):
        pass
    print(f"  [slate] {os.path.basename(str(path))} missing/empty — continuing without it")
    return pd.DataFrame(columns=cols)


def spread_gate(r, kick_iso, pick_side):
    """Does this game qualify for a published spread pick? -> (ok, reason).

    See SPREAD_GATE_ENABLED. The model is 50.3% on the 308 games that clear NEITHER gate and
    ~64% on the 137 that clear one, so an ungated pick is a coin flip dressed as a play.

    ⛔ FAILS CLOSED. If neither the kick hour nor the rest days can be read, the pick is held
    rather than published — an unverifiable gate is not a passed gate. main() prints the gate
    distribution every run, so a feed that silently stops supplying gametime/rest shows up as a
    board of all-NEUTRAL spreads instead of quietly reverting to publishing everything.
    """
    if not SPREAD_GATE_ENABLED:
        return True, None
    if pick_side not in ("HOME", "AWAY"):
        return False, None          # no lean to gate; fg_spread_pick is NEUTRAL anyway
    # primetime = ET kick hour >= 19, matching build.py:160's `primetime` exactly. gametime is
    # already ET on this frame (build.py:330 localizes it as such); the UTC kickoff is a fallback.
    # primetime: the study's own flag first (build.py:160, kick_hour_et >= 19), then the ET
    # gametime string, then the UTC kickoff. Three sources because only the first is guaranteed
    # to agree with the backtest, and only the last is guaranteed to be present.
    _pf = pd.to_numeric(r.get("_gate_primetime"), errors="coerce")
    if pd.notna(_pf):
        hour, gt = (19 if _pf > 0 else 12), None
    else:
        hour, gt = None, (r.get("_gate_gametime") or r.get("gametime"))
    if isinstance(gt, str) and ":" in gt:
        try:
            hour = int(gt.split(":")[0])
        except ValueError:
            hour = None
    if hour is None and kick_iso:
        try:
            hour = pd.Timestamp(kick_iso).tz_convert("America/New_York").hour
        except (ValueError, TypeError):
            hour = None
    prime = hour is not None and hour >= SPREAD_GATE_PRIMETIME_HOUR_ET
    # rest edge is measured on the side the model is BACKING, not on the home team
    hr = pd.to_numeric(r.get("home_rest"), errors="coerce")
    ar = pd.to_numeric(r.get("away_rest"), errors="coerce")
    rest = False
    if pd.notna(hr) and pd.notna(ar):
        edge = (hr - ar) if pick_side == "HOME" else (ar - hr)
        rest = edge >= SPREAD_GATE_REST_DAYS
    if prime and rest:
        return True, "primetime+rest"
    if prime:
        return True, "primetime"
    if rest:
        return True, "rest"
    if hour is None and not (pd.notna(hr) and pd.notna(ar)):
        return False, "held_unverifiable"
    return False, "held_no_gate"


def build_games():
    fall = pd.read_parquet(DATA / "h1tt_frame.parquet")
    f = fall[(fall.season == SEASON) & (fall.week == WEEK)].copy()
    # The game universe is ALWAYS the full schedule. h1tt_frame carries only PLAYED
    # games (quarter scores), so mid-week it holds a partial slate — the morning after
    # the 2026 opener it held exactly 1 game, the old empty-check kept it as the
    # universe, and the write wiped the other 15 games off the site (2026-09-10).
    # Seed rows fill every scheduled game the frame doesn't cover; played rows keep
    # their 1H data, upcoming ones stay NaN exactly as before.
    seed = _seed_universe(fall.columns)
    if f.empty:
        f = seed
    else:
        have = set(zip(norm_ab(f.home_ab), norm_ab(f.away_ab)))
        missing = seed[[not ((h, a) in have) for h, a in zip(seed.home_ab, seed.away_ab)]]
        if len(missing):
            print(f"[universe] h1tt frame covers {len(f)} played game(s); seeding {len(missing)} upcoming from schedule")
            f = pd.concat([f, missing], ignore_index=True)
    hp = pd.read_parquet(DATA / "h1m_preds.parquet")
    hp = hp[(hp.season == SEASON) & (hp.week == WEEK)]
    g = f.merge(hp[["slot", "season", "week", "home_ab", "away_ab", "fg_sp", "fg_tot",
                    "pred_tot_anch", "pred_m_anch", "prob_home_1h",
                    "resid_tot", "resid_cov"]], on=GK, how="left")
    ctx = pd.read_parquet(DATA / "h1tt_context.parquet")
    g = g.merge(ctx[GK + ["h_h1_pf_avg", "a_h1_pf_avg"]], on=GK, how="left")
    # Gate inputs come from matchup.parquet, NOT h1tt_context: build.py writes it at step 57
    # with 100% coverage on the current season, while the 1H frames are rebuilt later and
    # carried no 2026 rows at all when the gate was written. It is also the SAME frame the
    # confluence study was run on, so the gate selects exactly the games that were validated
    # rather than a near-miss set. ⛔ If these stop arriving, spread_gate() fails closed and
    # the run-end distribution print is how you find out.
    _mg = pd.read_parquet(DATA / "matchup.parquet")
    _mg = _mg[_mg.season == SEASON][GK + ["home_rest", "away_rest", "gametime", "primetime"]]
    _mg = _mg.rename(columns={"gametime": "_gate_gametime", "primetime": "_gate_primetime"})
    g = g.merge(_mg.drop_duplicates(GK), on=GK, how="left", suffixes=("", "_mg"))

    od = pd.read_parquet(DATA / "odds_consensus.parquet")
    od["home_ab"] = norm_ab(od.home_ab); od["away_ab"] = norm_ab(od.away_ab)
    g = g.merge(od[od.season == SEASON][
        ["season", "home_ab", "away_ab", "open_spread", "open_total",
         "close_spread", "close_total", "close_ml_home", "close_ml_away",
         "open_ml_home", "open_ml_away"]],
        on=["season", "home_ab", "away_ab"], how="left")
    # The displayed FG close spread/total normally come from h1tt_frame, which is empty for an upcoming
    # (unplayed) slate. Fall back to the Odds-API consensus close (owner rule: lines come from The Odds API).
    for col, src in (("spread_close_spread_home", "close_spread"), ("total_close_total_point", "close_total")):
        if col in g.columns:
            g[col] = g[col].fillna(g[src])
        else:
            g[col] = g[src]

    # FG totals model (locked consensus ensemble, strict-open artifact)
    ct = _csv_or_empty(ROOT / "out" / f"predictions_totals_{SEASON}.csv",
                       ["season", "week", "home_ab", "away_ab", "display_total",
                        "edge_open", "direction", "tier", "bet_quality"])
    ct = ct[ct.week == WEEK].copy()
    ct["home_ab"] = norm_ab(ct.home_ab); ct["away_ab"] = norm_ab(ct.away_ab)
    g = g.merge(ct[["season", "week", "home_ab", "away_ab", "display_total",
                    "edge_open", "direction", "tier", "bet_quality"]],
                on=GK, how="left")

    # ONE anchored column, computed here so every DISPLAY consumer reads the same number and
    # they cannot disagree on a card. Deliberately NOT written back over display_total:
    # pred_tot_anch falls back to 0.495 * display_total further down and the 1H total pick is
    # taken off pred_tot_anch, so overwriting the source would move a BET basis. This must stay
    # display-only -- see _anchor_total.
    g["display_total_anch"] = [_anchor_total(pv, cv) for pv, cv
                               in zip(g.display_total, g.total_close_total_point)]

    # FG sides model (locked harness BASE+21), trained on seasons < 2025
    from forecast_harness import build, train_predict, CONF, REG_EDGE
    m, BASE = build()
    te = train_predict(m, BASE, SEASON)
    te = te[te.week == WEEK][["season", "week", "home_ab", "away_ab", "ph", "pred_margin"]].copy()
    te["home_ab"] = norm_ab(te.home_ab); te["away_ab"] = norm_ab(te.away_ab)
    g = g.merge(te, on=GK, how="left")

    g["reg_edge"] = g.pred_margin - (-g.open_spread)
    g["confluence"] = (((g.ph >= 0.5 + CONF) & (g.reg_edge >= REG_EDGE)) |
                       ((g.ph <= 0.5 - CONF) & (g.reg_edge <= -REG_EDGE))).astype(int)

    def spread_pick(r):
        # SAME source of truth as the pick card (margin model, reg_edge sign; tie -> HOME).
        # Pre-2026-08-15 this used the classifier (ph) while the card used reg_edge — when
        # the two models split, header and card CONTRADICTED (the CFB Oklahoma failure).
        # NEUTRAL when the classifier disagrees with the margin side (the card shows
        # conv=none there), the classifier is under the PLAY_CONF floor, or the
        # regression gap is past REG_CAP (the inverted extreme — see constants).
        if pd.isna(r.reg_edge) or pd.isna(r.ph) or pd.isna(r.open_spread) or abs(r.ph - 0.5) < PLAY_CONF:
            return "NEUTRAL"
        if abs(r.reg_edge) >= REG_CAP:
            return "NEUTRAL"
        margin_home = r.reg_edge >= 0
        if margin_home != (r.ph >= 0.5):
            return "NEUTRAL"
        return (f"{r.home_ab} {r.open_spread:+g}" if margin_home
                else f"{r.away_ab} {-r.open_spread:+g}")
    g["fg_spread_pick"] = g.apply(spread_pick, axis=1)
    g["fg_home_win_prob"] = g.pred_margin.map(lambda x: round(win_prob(x), 4) if pd.notna(x) else None)

    # derived team totals: split FG pred total by pred margin (DISPLAY ONLY)
    # From the ANCHORED total: fg_pred_home_pts + fg_pred_away_pts must equal fg_pred_total,
    # or the card contradicts itself (slate-coherence rule).
    g["tt_home_pred"] = (g.display_total_anch + g.pred_margin) / 2
    g["tt_away_pred"] = (g.display_total_anch - g.pred_margin) / 2

    # ---- live 1H/TT close fallback (2026-08-24 incident) --------------------------------
    # h1tt_frame carries closes only for PLAYED games, so every 1H/TT card on an upcoming
    # slate rendered vegas TBD / "market taking shape" even while books had lines posted.
    # Same owner rule as the FG fallback above: fill nulls from the Odds-API capture archive
    # (odds_hist) — each book's latest non-null value per market, median across books.
    # odds_hist prices are AMERICAN; frame pay_* columns are decimal profit-per-1 (amer()
    # converts back at emit time), so convert here.
    def _a2p(a):
        # a==0 is a placeholder/bad odds row, not a price — NaN it or 100/0 -> inf
        # crashes amer() at emit time (OverflowError, 2026-09-03 slate-refresh).
        a = np.where(np.asarray(a, dtype=float) == 0, np.nan, a)
        return np.where(a > 0, a / 100.0, 100.0 / np.abs(a))
    _oh = pd.read_parquet(DATA / "odds_hist.parquet")
    _oh = _oh[_oh.season == SEASON].copy()
    _tm = pd.read_parquet(DATA / "team_mapping.parquet")
    _n2a = dict(zip(_tm["team_name"], _tm["Team Abbrev"]))
    _n2a.update(dict(zip(_tm["city_and_name"], _tm["Team Abbrev"])))
    _oh["home_ab"] = norm_ab(_oh.home_team.map(_n2a))
    _oh["away_ab"] = norm_ab(_oh.away_team.map(_n2a))
    _pts = {"h1_spread_close_h1_spread_home": "h1_spread_home",
            "h1_total_close_h1_total_point": "h1_total_point",
            "tt_home_close_tt_home_point": "tt_home_point",
            "tt_away_close_tt_away_point": "tt_away_point"}
    _pay = {"h1_spread_close_pay_h1_spread_home_price": "h1_spread_home_price",
            "h1_spread_close_pay_h1_spread_away_price": "h1_spread_away_price",
            "h1_total_close_pay_h1_total_over_price": "h1_total_over_price",
            "h1_total_close_pay_h1_total_under_price": "h1_total_under_price",
            "h1_ml_close_pay_h1_ml_home": "h1_ml_home",
            "h1_ml_close_pay_h1_ml_away": "h1_ml_away",
            "tt_home_close_pay_tt_home_over_price": "tt_home_over_price",
            "tt_home_close_pay_tt_home_under_price": "tt_home_under_price",
            "tt_away_close_pay_tt_away_over_price": "tt_away_over_price",
            "tt_away_close_pay_tt_away_under_price": "tt_away_under_price"}
    _src = sorted(set(_pts.values()) | set(_pay.values()))
    # groupby.last() takes each book's last NON-NULL per column (per-series latest — a book
    # posting only FG must not null out another book's 1H line), then median across books.
    _lb = (_oh.sort_values("snap_ts")
           .groupby(["home_ab", "away_ab", "book"])[_src].last())
    # Convert American -> decimal PER BOOK, THEN median: a cross-book median of American
    # prices straddling +/-100 is meaningless and can land at exactly 0 (-102 & +102),
    # which _a2p turned into inf and crashed amer() (2026-09-03 slate-refresh failure).
    # Same law as the closing-line warehouse: medians happen in decimal space.
    for sc in set(_pay.values()):
        _lb[sc] = _a2p(pd.to_numeric(_lb[sc], errors="coerce"))
    _live = _lb.groupby(["home_ab", "away_ab"]).median().reset_index()
    _live = _live.rename(columns={v: k for k, v in {**_pts, **_pay}.items()})
    g = g.merge(_live, on=["home_ab", "away_ab"], how="left", suffixes=("", "_lv"))
    for gc in list(_pts) + list(_pay):
        if f"{gc}_lv" in g.columns:
            g[gc] = g[gc].fillna(g[f"{gc}_lv"])
            g.drop(columns=[f"{gc}_lv"], inplace=True)

    # ---- derived 1H projections until the real 1H model has 2026 pbp --------------------
    # h1m_preds is empty preseason (nflverse pbp unpublished), which left every 1H card with
    # no projection at all — owner rule: the model ALWAYS shows its number. Derive from the
    # FG models with market-implied shares (2023-25 h1tt_frame medians, n≈850):
    # 1H total = 0.495 x FG total, 1H margin = 0.562 x FG margin. The real anchored model
    # takes precedence automatically the moment h1m_preds populates (fillna only).
    import math
    g["pred_tot_anch"] = g.pred_tot_anch.fillna((0.495 * g.display_total).round(2))
    g["pred_m_anch"] = g.pred_m_anch.fillna((0.562 * g.pred_margin).round(2))
    g["prob_home_1h"] = g.prob_home_1h.fillna(g.pred_m_anch.map(
        lambda m: round(0.5 * (1 + math.erf(m / (10.5 * math.sqrt(2)))), 4)
        if pd.notna(m) else np.nan))

    # K1 point-in-time: within-slate rank of TT-sum minus posted total
    g["tt_sum"] = g.tt_home_close_tt_home_point + g.tt_away_close_tt_away_point
    g["k1"] = ((g.tt_sum - g.total_close_total_point).rank(pct=True) >= 0.8).fillna(False)
    return g


def p11_flag(g):
    """ATD-implied total vs posted total, mapping fit on 2024 only (point-in-time)."""
    pf = pd.read_parquet(DATA / "props_frame.parquet")
    atd = pf[(pf.market == "player_anytime_td") & pf.close_yes_prob.notna()].copy()
    per_player = (atd.groupby(["season", "week", "home_team", "away_team", "player_id"])
                  .close_yes_prob.median().reset_index())
    gm = (per_player.groupby(["season", "week", "home_team", "away_team"])
          .close_yes_prob.sum().reset_index(name="atd_sum"))
    gm["home_ab"] = gm.home_team.map(NAME_AB)
    gm["away_ab"] = gm.away_team.map(NAME_AB)

    f = pd.read_parquet(DATA / "h1tt_frame.parquet")
    f["actual_total"] = f.final_home + f.final_away
    gm = gm.merge(f[GK + ["actual_total", "total_close_total_point"]], on=GK, how="inner")

    fit = gm[gm.season == 2024].dropna(subset=["atd_sum", "actual_total"])
    b, a = np.polyfit(fit.atd_sum, fit.actual_total, 1)
    wk = gm[(gm.season == SEASON) & (gm.week == WEEK)].copy()
    wk["resid"] = (a + b * wk.atd_sum) - wk.total_close_total_point
    wk["p11"] = wk.resid.rank(pct=True) >= 0.8
    return g.merge(wk[GK + ["p11", "resid"]].rename(columns={"resid": "p11_resid"}),
                   on=GK, how="left")


def tt_history():
    """Per-team prior-game TT line + points (2025 season-to-date) for K5/K6."""
    f = pd.read_parquet(DATA / "h1tt_frame.parquet")
    f = f[(f.season == SEASON) & (f.week <= WEEK)]
    rows = []
    for side, ab, tt, pts in (("h", "home_ab", "tt_home_close_tt_home_point", "final_home"),
                              ("a", "away_ab", "tt_away_close_tt_away_point", "final_away")):
        s = f[["week", ab, tt, pts]].copy()
        s.columns = ["week", "team", "tt", "pts"]
        rows.append(s)
    t = pd.concat(rows).sort_values("week")
    t["prior_tt"] = t.groupby("team").tt.shift(1)
    t["prior_pts"] = t.groupby("team").pts.shift(1)
    return t[t.week == WEEK].set_index("team")


def build_flags(g):
    flags = []

    def bet_fields(market, side, line):
        """Structured direction for the UI (parity with gen_cfb_slate_flags 2026-08-15):
        bet_team -> logo, bet_direction over/under -> green arrow, bet_line signed for THAT
        bet. Parsed from the side string, whose formats the emitters own:
        spread/h1_spread 'KC -3' | total/h1_total 'UNDER 44.5' | team_total 'KC UNDER 21.5'
        | moneyline 'KC ML'. Returns (team_full_name, direction, line)."""
        tok = str(side).split()
        if not tok:
            return None, None, None
        def num(x):
            try: return float(x)
            except (TypeError, ValueError): return None
        if tok[0].upper() in ("OVER", "UNDER"):
            return None, tok[0].lower(), num(tok[1]) if len(tok) > 1 else (float(line) if pd.notna(line) else None)
        team = AB_NAME.get(tok[0])
        if team is None:
            return None, None, None
        # team_total sides read 'CAR TT UNDER 22.5' — drop the literal TT marker
        # or direction/line parse as None and the UI shows a bare team name.
        if len(tok) > 1 and tok[1].upper() == "TT":
            tok = [tok[0]] + tok[2:]
        if len(tok) > 1 and tok[1].upper() in ("OVER", "UNDER"):
            return team, tok[1].lower(), num(tok[2]) if len(tok) > 2 else (float(line) if pd.notna(line) else None)
        if len(tok) > 1 and tok[1].upper() == "ML":
            return team, None, None
        return team, None, num(tok[1]) if len(tok) > 1 else None

    def add(r, source, rule, tier, market, side, line, price, edge, mammoth=False):
        if mammoth:
            conv = "mammoth"
        elif tier == "tracking":
            conv = "low"
        elif rule in ACTIVE_HIGH:
            conv = "high"
        else:
            conv = "med"
        bt, bd, bl = bet_fields(market, side, line)
        flags.append(dict(
            bet_team=bt, bet_direction=bd, bet_line=bl,
            game_id=r.game_id, season=SEASON, week=WEEK,
            game=f"{r.away_ab}@{r.home_ab}", source=source, rule=rule, tier=tier,
            market=market, side=side,
            line=float(line) if pd.notna(line) else None,
            price=price, edge=float(edge) if pd.notna(edge) else None,
            mammoth=bool(mammoth),
            signal_key=rule, conviction=conv, stake_units=STAKE[conv],
            grade_line=GRADE_LINE_BY_RULE.get(rule, GRADE_LINE.get(source, "close"))))

    # ---- FG harness ledger (already generated walk-forward at the opener)
    led = _csv_or_empty(ROOT / "out" / f"forecast_ledger_{SEASON}.csv",
                        ["week", "game", "side", "conviction", "source"])
    led = led[led.week == WEEK]
    gmap = {f"{r.away_ab}@{r.home_ab}": r for _, r in g.iterrows()}
    for _, p in led.iterrows():
        game, side = p.game, p.side
        for k, v in NORM.items():
            game = game.replace(k, v); side = side.replace(k, v)
        p = p.copy(); p.side = side
        r = gmap.get(game)
        if r is None:            # ledger pick for a game not on the assembled board -> can't display a flag
            continue
        # sides_model is the BASE model's side pick (fires on every game) — it's the headline number,
        # not a differentiated signal. Keep it out of the flag/signal layer so the board shows only the
        # real spots. (The margin model still drives the pick + conviction via r.reg_edge / r.ph.)
        if p.rule == "sides_model":
            continue
        tier = "tracking" if p.rule in TRACKING_HARNESS else "active"
        add(r, "fg_harness", p.rule, tier, p.market, p.side, p.open_num, None,
            p.edge, mammoth=bool(p.get("mammoth", 0)))

    # ---- consensus totals HC (the locked totals bet tier)
    for _, r in g[g.bet_quality == 1].iterrows():
        add(r, "consensus_totals", "consensus_totals_HC", "active", "total",
            f"{r.direction} {r.open_total:g}", r.open_total, None, r.edge_open)

    # ---- 1H confluence flags M1-M4 (vaulted tracking tier, paper-trade 2026)
    for _, r in g.iterrows():
        h1t, h1s = r.h1_total_close_h1_total_point, r.h1_spread_close_h1_spread_home
        fav_home = r.fg_sp < 0
        if pd.notna(r.resid_tot) and 1.25 <= r.resid_tot < 2.75 and r.k1 and pd.notna(h1t):
            add(r, "h1_model", "M1_window_over_k1", "tracking", "h1_total",
                f"1H OVER {h1t:g}", h1t, amer(r.h1_total_close_pay_h1_total_over_price), r.resid_tot)
        if r.k1 and pd.notna(r.resid_tot) and r.resid_tot > 0.5:
            add(r, "h1_model", "M2_k1_model_lean", "tracking", "total",
                f"OVER {r.total_close_total_point:g}", r.total_close_total_point,
                amer(r.total_close_pay_total_over_price), r.resid_tot)
        if r.slot in ("snf", "monday") and pd.notna(r.resid_cov) and pd.notna(h1s):
            if (fav_home and r.resid_cov > 0) or (not fav_home and r.resid_cov < 0):
                side = (f"{r.home_ab} 1H {h1s:+g}" if fav_home
                        else f"{r.away_ab} 1H {-h1s:+g}")
                pay = (r.h1_spread_close_pay_h1_spread_home_price if fav_home
                       else r.h1_spread_close_pay_h1_spread_away_price)
                add(r, "h1_model", "M3_primetime_fav_tilt", "tracking", "h1_spread",
                    side, h1s, amer(pay), r.resid_cov)
        for pf_col, is_dog, bet_home in (("h_h1_pf_avg", r.fg_sp > 0, False),
                                         ("a_h1_pf_avg", r.fg_sp < 0, True)):
            pf = getattr(r, pf_col)
            if pd.notna(pf) and pf <= 8 and is_dog and pd.notna(h1s):
                agree = r.resid_cov > 0 if bet_home else r.resid_cov < 0
                if pd.notna(r.resid_cov) and agree:
                    side = (f"{r.home_ab} 1H {h1s:+g}" if bet_home
                            else f"{r.away_ab} 1H {-h1s:+g}")
                    pay = (r.h1_spread_close_pay_h1_spread_home_price if bet_home
                           else r.h1_spread_close_pay_h1_spread_away_price)
                    add(r, "h1_model", "M4_slow_start_dog_fade", "tracking", "h1_spread",
                        side, h1s, amer(pay), r.resid_cov)

    # ---- K-signals (H1TT_BRIEF1 keepers; K4 needs offshore polling -> not in dry run)
    tt_hist = tt_history()
    for _, r in g.iterrows():
        h1s, h1so = r.h1_spread_close_h1_spread_home, r.h1_spread_open_h1_spread_home
        fav_home = r.fg_sp < 0
        if r.k1:
            add(r, "k_signal", "K1_tt_sum_q5_over", "tracking", "total",
                f"OVER {r.total_close_total_point:g}", r.total_close_total_point,
                amer(r.total_close_pay_total_over_price), r.tt_sum - r.total_close_total_point)
        if pd.notna(r.fg_sp) and r.fg_sp <= -7 and pd.notna(r.tt_home_close_tt_home_point):
            add(r, "k_signal", "K2_bigfav_home_tt_over", "tracking", "team_total",
                f"{r.home_ab} TT OVER {r.tt_home_close_tt_home_point:g}",
                r.tt_home_close_tt_home_point,
                amer(r.tt_home_close_pay_tt_home_over_price), abs(r.fg_sp))
        if pd.notna(h1s) and pd.notna(h1so) and abs(h1s - h1so) >= 1.0 and abs(r.fg_sp) < 7:
            steam_home = h1s < h1so          # line moved toward home -> follow home
            side = (f"{r.home_ab} 1H {h1s:+g}" if steam_home
                    else f"{r.away_ab} 1H {-h1s:+g}")
            pay = (r.h1_spread_close_pay_h1_spread_home_price if steam_home
                   else r.h1_spread_close_pay_h1_spread_away_price)
            add(r, "k_signal", "K3_h1_steam_follow_small", "tracking", "h1_spread",
                side, h1s, amer(pay), h1s - h1so)
        for team, ab_col, tt_col, pay_col in (
                (r.home_ab, "home", "tt_home_close_tt_home_point", "tt_home_close_pay_tt_home_over_price"),
                (r.away_ab, "away", "tt_away_close_tt_away_point", "tt_away_close_pay_tt_away_over_price")):
            tt_now = getattr(r, tt_col)
            if team not in tt_hist.index or pd.isna(tt_now):
                continue
            h = tt_hist.loc[team]
            if pd.isna(h.prior_tt) or pd.isna(h.prior_pts):
                continue
            miss = h.prior_pts - h.prior_tt
            move = tt_now - h.prior_tt
            if miss <= -8 and move <= -2:
                add(r, "k_signal", "K5_tt_cut_bounceback_over", "tracking", "team_total",
                    f"{team} TT OVER {tt_now:g}", tt_now, amer(getattr(r, pay_col)), miss)
            if miss >= 10 and move >= 3:
                add(r, "k_signal", "K6_tt_raise_momentum_over", "tracking", "team_total",
                    f"{team} TT OVER {tt_now:g}", tt_now, amer(getattr(r, pay_col)), miss)
        for pf_col, is_dog, bet_home in (("h_h1_pf_avg", r.fg_sp > 0, False),
                                         ("a_h1_pf_avg", r.fg_sp < 0, True)):
            pf = getattr(r, pf_col)
            if pd.notna(pf) and pf <= 8 and is_dog and pd.notna(h1s):
                side = (f"{r.home_ab} 1H {h1s:+g}" if bet_home
                        else f"{r.away_ab} 1H {-h1s:+g}")
                pay = (r.h1_spread_close_pay_h1_spread_home_price if bet_home
                       else r.h1_spread_close_pay_h1_spread_away_price)
                add(r, "k_signal", "K7_slow_start_dog_fade_1h", "tracking", "h1_spread",
                    side, h1s, amer(pay), pf)
        if r.slot in ("snf", "monday") and pd.notna(h1s) and pd.notna(r.fg_sp) and r.fg_sp != 0:
            side = (f"{r.home_ab} 1H {h1s:+g}" if fav_home
                    else f"{r.away_ab} 1H {-h1s:+g}")
            pay = (r.h1_spread_close_pay_h1_spread_home_price if fav_home
                   else r.h1_spread_close_pay_h1_spread_away_price)
            add(r, "k_signal", "K8_primetime_1h_fav", "tracking", "h1_spread",
                side, h1s, amer(pay), abs(r.fg_sp))
        # ---- team-total trend keepers (TT_TREND_BRIEF). Home TT lines run ~0.8-1.1pt
        # soft every season (2023-25) so home OVER is the structural edge; away TTs are
        # efficiently priced and yielded nothing durable. All tracking/paper-trade.
        tt_h = r.tt_home_close_tt_home_point
        tt_h_open = r.tt_home_open_tt_home_point
        if pd.notna(tt_h) and tt_h >= 24:                            # 55.4% / +5.7% [54,60,51]
            add(r, "k_signal", "K9_home_tt_high_over", "tracking", "team_total",
                f"{r.home_ab} TT OVER {tt_h:g}", tt_h,
                amer(r.tt_home_close_pay_tt_home_over_price), tt_h - 24)
        if pd.notna(tt_h) and pd.notna(tt_h_open) and (tt_h - tt_h_open) >= 0.5:  # 55.3% / +5.5% [54,59,52]
            add(r, "k_signal", "K10_home_tt_steam_over", "tracking", "team_total",
                f"{r.home_ab} TT OVER {tt_h:g}", tt_h,
                amer(r.tt_home_close_pay_tt_home_over_price), tt_h - tt_h_open)
        ov, un = r.tt_home_close_pay_tt_home_over_price, r.tt_home_close_pay_tt_home_under_price
        if pd.notna(tt_h) and pd.notna(ov) and pd.notna(un):
            juice = 1.0 / (ov + 1) - 1.0 / (un + 1)   # >0: market juices home OVER
            if juice > 0.03:                                          # fade -> UNDER 54.6% / +4.3% [50,59,55]
                add(r, "k_signal", "K11_home_tt_over_juiced_fade", "tracking", "team_total",
                    f"{r.home_ab} TT UNDER {tt_h:g}", tt_h,
                    amer(r.tt_home_close_pay_tt_home_under_price), juice)
        # NOVEL: TTs imply home LESS dominant than the spread -> back the away side ATS
        tt_a = r.tt_away_close_tt_away_point
        csp = r.spread_close_spread_home          # close spread, neg = home favored
        if pd.notna(tt_h) and pd.notna(tt_a) and pd.notna(csp):
            tt_vs_spread = (tt_h - tt_a) + csp
            if tt_vs_spread <= -1.5:                                  # away cover 60% / +14.5% [-,57,55]
                add(r, "k_signal", "K12_tt_implies_away_cover", "tracking", "spread",
                    f"{r.away_ab} {-csp:+g}", -csp,
                    amer(r.spread_close_pay_spread_away_price), tt_vs_spread)

    # ---- ROCK-FIGHT BOUNCE (owner-shipped 2026-09-15, exp battery 1999-2025 + splits).
    # A team's previous game was LOW-SCORING AND CLOSE (<=35 combined, decided by <=7):
    # the market over-discounts stifled offenses after a competitive slog -> next game
    # OVER 53.5% (n=1751, z=+2.9); placebo (low-scoring BLOWOUT) 48.6% = closeness is
    # the ingredient. BOOST: both teams triggered AND non-divisional -> 61.8% (n=136).
    # Suppressed wk13+ (late-season rock fights are real weather: 50.6%); wk1 has no
    # prior game. Graded vs close (validation basis).
    if 2 <= WEEK <= 12:
        try:
            _sched_p = ROOT / "data" / "nflverse_games.parquet"
            if _sched_p.exists():
                _nv = pd.read_parquet(_sched_p)
            else:
                _nv = pd.read_csv("https://github.com/nflverse/nfldata/raw/master/data/games.csv")
            _nv = _nv[(_nv.season == SEASON) & (_nv.game_type == "REG")]
            _done = _nv[_nv.result.notna()]
            _last = {}
            for _, _gm in _done.sort_values("week").iterrows():
                _tot, _mar = _gm.home_score + _gm.away_score, abs(_gm.result)
                for _t in (_gm.home_team, _gm.away_team):
                    _last[_t] = (_tot <= 35) and (_mar <= 7)
            _divmap = {(str(x.away_team), str(x.home_team)): bool(x.div_game == 1)
                       for _, x in _nv[_nv.week == WEEK].iterrows()}
            for _, r in g.iterrows():
                th, ta = _last.get(r.home_ab, False), _last.get(r.away_ab, False)
                if not (th or ta):
                    continue
                tot_line = r.total_close_total_point if pd.notna(getattr(r, "total_close_total_point", np.nan)) else None
                if tot_line is None:
                    continue
                both = th and ta
                is_div = _divmap.get((r.away_ab, r.home_ab), False)
                if both and not is_div:
                    add(r, "rockfight", "rockfight_bounce_over", "active", "total",
                        f"OVER {tot_line:g}", tot_line,
                        amer(getattr(r, "total_close_pay_total_over_price", np.nan)), None)
                else:
                    add(r, "rockfight", "rockfight_bounce_lean", "tracking", "total",
                        f"OVER {tot_line:g}", tot_line,
                        amer(getattr(r, "total_close_pay_total_over_price", np.nan)), None)
        except Exception as _e:
            print(f"  [rockfight] skipped ({type(_e).__name__}: {_e})")

    # ---- FAILED-COMEBACK OVER (owner battery 2026-09-15, tracking/paper).
    # Previous game: team fell into a DEEP hole (own win prob <= .10 at some point),
    # stormed back, and lost by <=3. Their offense ended the game white-hot but the
    # box score says "loss" -> the market shades their next total down -> next game
    # OVER 54.5% (n=503, 2012-25; eras 61/47/55). DOUBLE placebo separation: close
    # loss WITHOUT the hole = 46.2% over; deep hole WITHOUT the close finish = 48.2%.
    if WEEK >= 2:
        try:
            _pbp = pd.read_parquet(
                f"https://github.com/nflverse/nflverse-data/releases/download/pbp/play_by_play_{SEASON}.parquet",
                columns=["game_id", "wp", "posteam", "home_team", "qtr"])
            # study-identical construct: possession plays only, regulation only —
            # raw min includes the final-whistle 0.0 every loser prints (2026-09-15 audit)
            _pbp = _pbp[_pbp.posteam.notna() & _pbp.wp.notna() & (_pbp.qtr <= 4)]
            _pbp["home_wp"] = np.where(_pbp.posteam == _pbp.home_team, _pbp.wp, 1 - _pbp.wp)
            _wpmin = _pbp.groupby("game_id").home_wp.agg(["min", "max"])
            _sp2 = ROOT / "data" / "nflverse_games.parquet"
            _nv2 = pd.read_parquet(_sp2) if _sp2.exists() else pd.read_csv(
                "https://github.com/nflverse/nfldata/raw/master/data/games.csv")
            _done2 = _nv2[(_nv2.season == SEASON) & (_nv2.game_type == "REG") & _nv2.result.notna()]
            _fc = set()
            for _, _gm in _done2.sort_values("week").iterrows():
                _w = _wpmin.loc[_gm.game_id] if _gm.game_id in _wpmin.index else None
                if _w is None:
                    continue
                for _t, _hm in ((_gm.home_team, True), (_gm.away_team, False)):
                    _marg = _gm.result if _hm else -_gm.result
                    _tmin = _w["min"] if _hm else 1 - _w["max"]
                    if _tmin <= 0.10 and -3 <= _marg < 0:
                        _fc.add(_t)
                    else:
                        _fc.discard(_t)                            # only the MOST RECENT game counts
            for _, r in g.iterrows():
                if r.home_ab in _fc or r.away_ab in _fc:
                    _tl = r.total_close_total_point
                    if pd.notna(_tl):
                        add(r, "rockfight", "failed_comeback_over", "tracking", "total",
                            f"OVER {_tl:g}", _tl,
                            amer(getattr(r, "total_close_pay_total_over_price", np.nan)), None)
        except Exception as _e:
            print(f"  [failed_comeback] skipped ({type(_e).__name__}: {_e})")

    # ---- LATE-SEASON DEFENSE family (NFL_LATE_SEASON_DEFENSE.md, owner-shipped 2026-08-23).
    # Entering-week league percentile ranks of defense (EPA allowed, lower=better) and offense
    # (EPA, higher=better) from team_week (= nfl_pregame_advanced_team_week, the legacy EPA feed
    # refreshed weekly). Week W uses the completed-through-W-1 row. Four rules, all graded @ close:
    #   mid_fade_good_defense (wk4-11): fade the team whose D ranks >=40 pct pts better
    #   late_bad_o_vs_good_d_tt_under (wk12+): bottom-third O facing top-25% D -> TT UNDER
    #   late_good_o_vs_bad_d_tt_over  (wk12+): top-third O facing bottom-25% D -> TT OVER
    #   late_matchup_under            (wk12+): top-25% D vs bottom-25% O either side -> UNDER
    try:
        _tw = pd.read_parquet(ROOT / "data" / "team_week.parquet")
        _tw = _tw[(_tw.season == SEASON) & (_tw.week < WEEK)]
        _tw = _tw[_tw.week == _tw.week.max()] if len(_tw) else _tw
    except Exception:
        _tw = pd.DataFrame()
    if WEEK >= 4 and len(_tw) >= 28:        # EPA convention: live from wk4 (3 weeks of games)
        _c2a = {"Arizona":"ARI","Atlanta":"ATL","Baltimore":"BAL","Buffalo":"BUF","Carolina":"CAR","Chicago":"CHI","Cincinnati":"CIN","Cleveland":"CLE","Dallas":"DAL","Denver":"DEN","Detroit":"DET","Green Bay":"GB","Houston":"HOU","Indianapolis":"IND","Jacksonville":"JAX","Kansas City":"KC","LA Rams":"LA","LA Chargers":"LAC","Las Vegas":"LV","Miami":"MIA","Minnesota":"MIN","New England":"NE","New Orleans":"NO","NY Giants":"NYG","NY Jets":"NYJ","Philadelphia":"PHI","Pittsburgh":"PIT","Seattle":"SEA","San Francisco":"SF","Tampa Bay":"TB","Tennessee":"TEN","Washington":"WAS"}
        _tw = _tw.assign(ab=_tw.team.map(_c2a).fillna(_tw.team),
                         d_epa=0.6 * _tw.def_pass_epa_allowed_neutral_s2d + 0.4 * _tw.def_rush_epa_allowed_neutral_s2d,
                         o_epa=0.6 * _tw.off_pass_epa_neutral_s2d + 0.4 * _tw.off_rush_epa_neutral_s2d)
        _tw["def_q"] = _tw.d_epa.rank(pct=True)      # low = better defense
        _tw["off_q"] = _tw.o_epa.rank(pct=True)      # high = better offense
        _rk = _tw.set_index("ab")[["def_q", "off_q"]].to_dict("index")
        for _, r in g.iterrows():
            h, a = _rk.get(r.home_ab), _rk.get(r.away_ab)
            if not h or not a:
                continue
            if 4 <= WEEK <= 11:
                gap = a["def_q"] - h["def_q"]            # + = home D ranks better
                if abs(gap) >= 0.40 and pd.notna(r.fg_sp):
                    fade_home = gap < 0                    # away D better -> bet HOME
                    ab = r.home_ab if fade_home else r.away_ab
                    ln = r.fg_sp if fade_home else -r.fg_sp
                    add(r, "late_defense", "mid_fade_good_defense", "active", "spread",
                        f"{ab} {ln:+g}", ln, -110, abs(gap))
            if WEEK >= 12:
                for ab_o, o, d_opp, ttp, over_px, under_px in (
                        (r.home_ab, h, a, r.tt_home_close_tt_home_point, r.tt_home_close_pay_tt_home_over_price, getattr(r, "tt_home_close_pay_tt_home_under_price", None)),
                        (r.away_ab, a, h, r.tt_away_close_tt_away_point, r.tt_away_close_pay_tt_away_over_price, getattr(r, "tt_away_close_pay_tt_away_under_price", None))):
                    if pd.isna(ttp):
                        continue
                    if o["off_q"] <= 1/3 and d_opp["def_q"] <= 0.25:
                        add(r, "late_defense", "late_bad_o_vs_good_d_tt_under", "active", "team_total",
                            f"{ab_o} TT UNDER {ttp:g}", ttp, amer(under_px) if under_px is not None else -110, d_opp["def_q"])
                    if o["off_q"] >= 2/3 and d_opp["def_q"] >= 0.75:
                        add(r, "late_defense", "late_good_o_vs_bad_d_tt_over", "active", "team_total",
                            f"{ab_o} TT OVER {ttp:g}", ttp, amer(over_px), d_opp["def_q"])
                if pd.notna(r.total_close_total_point) and (
                        (h["def_q"] <= 0.25 and a["off_q"] <= 0.25) or (a["def_q"] <= 0.25 and h["off_q"] <= 0.25)):
                    add(r, "late_defense", "late_matchup_under", "active", "total",
                        f"UNDER {r.total_close_total_point:g}", r.total_close_total_point,
                        amer(r.total_close_pay_total_under_price) if hasattr(r, "total_close_pay_total_under_price") else -110, 0)

    # ---- P11 (vaulted active): ATD-implied total top slate quintile -> game OVER
    for _, r in g[g.p11.fillna(False)].iterrows():
        add(r, "props", "P11_atd_implied_over", "active", "total",
            f"OVER {r.total_close_total_point:g}", r.total_close_total_point,
            amer(r.total_close_pay_total_over_price), r.p11_resid)

    # Keep the columns even with zero rows: a preview build fires no flags, and an empty frame
    # with no columns KeyErrors every downstream groupby instead of just producing nothing.
    return pd.DataFrame(flags, columns=None if flags else
                        ["bet_team", "bet_direction", "bet_line", "game_id", "season", "week",
                         "game", "source", "rule", "tier", "market", "side", "line", "price",
                         "edge", "mammoth", "signal_key", "conviction", "stake_units",
                         "grade_line"])


def grade_play(kind, pick_side, line, r):
    """Grade a spread/total play against `line` using finals. None if ungradeable."""
    if pd.isna(line) or pd.isna(r.final_home) or pd.isna(r.final_away):
        return None
    fh, fa = int(r.final_home), int(r.final_away)
    if kind == "spread":
        margin = (fh - fa) if pick_side == "HOME" else (fa - fh)
        m = margin + line                      # line is the picked side's number
        return "win" if m > 0 else ("loss" if m < 0 else "push")
    if kind == "total":
        tp = fh + fa
        if tp == line:
            return "push"
        over = tp > line
        return "win" if (over == (pick_side == "OVER")) else "loss"
    return None


def book_meta():
    """book_key -> (display_name, logo_url) from nfl_sportsbooks (frontend also joins this)."""
    key = load_key()
    hdr = {"apikey": key, "Authorization": f"Bearer {key}"}
    resp = requests.get(f"{BASE_URL}/nfl_sportsbooks?select=book_key,display_name,logo_url",
                        headers=hdr, timeout=30)
    return {b["book_key"]: (b["display_name"], b["logo_url"]) for b in resp.json()}


def _fired_vs_board(f, market, ab, home_ab, board_home, board_total):
    """(line the signal FIRED at, same side's line on the board NOW) — both from the bet's view.

    A signal is priced when it triggers and the market keeps moving, so a card was printing
    "Baltimore Ravens -2.5" next to a board of "Baltimore +3" with nothing saying those are two
    different moments. That reads as a bug (the owner reported it as one) even though -2.5 was
    correct at trigger time — BAL@ATL wk5 2026 moved 5.5 points on a QB change. Surface both so
    the card can say which is which instead of leaving the user to guess.
    """
    import numpy as _np
    def _n(v):
        try:
            return None if v is None or (isinstance(v, float) and _np.isnan(v)) else float(v)
        except Exception:
            return None
    if market in ("spread", "h1_spread"):
        fired = _n(getattr(f, "bet_line", None))
        if fired is None:                       # derive: `line` is home-perspective
            raw = _n(getattr(f, "line", None))
            fired = None if raw is None else (raw if ab == home_ab else -raw)
        bh = _n(board_home)
        board = None if bh is None else (bh if ab == home_ab else -bh)
        return fired, board
    if market in ("total", "h1_total"):
        return _n(getattr(f, "line", None)), _n(board_total)
    return _n(getattr(f, "line", None)), None


def sig_objs(sub, pick_side, market, home_ab, board_home=None, board_total=None):
    """Per-signal display objects for a card: which TEAM/side each fired signal backs
    and whether it agrees with the card's pick. The frontend groups these under
    'Supporting Signals' (stance=support) vs 'Contradicting Signals' (stance=counter)
    and shows the resolved team so the user knows who the signal points at."""
    out = []
    for _, f in sub.iterrows():
        side = str(f.side)
        tok = side.split()
        team = None
        half = " 1H" if market.startswith("h1_") else ""
        if market in ("spread", "h1_spread"):
            ab = tok[0]
            team = AB_NAME.get(ab, ab)
            ha = "home" if ab == home_ab else "away"
            stance = "support" if (ab == home_ab) == (pick_side == "HOME") else "counter"
            # explicit per-game directive: name the team + which side it is
            action = f"{team} ({ha}{half})"
        elif market == "team_total":
            ab = tok[0]
            team = AB_NAME.get(ab, ab)
            dirn = "OVER" if "OVER" in side else ("UNDER" if "UNDER" in side else None)
            stance = "support" if dirn == pick_side else "counter"
            action = f"{team} team total {('Over' if dirn == 'OVER' else 'Under')}".strip() if dirn else team
        else:                                    # total / h1_total: side starts with OVER/UNDER
            stance = "support" if tok[0].upper() == pick_side else "counter"
            dirn = "Over" if tok[0].upper() == "OVER" else ("Under" if tok[0].upper() == "UNDER" else None)
            action = f"{dirn}{half}" if dirn else side
        fired, board = _fired_vs_board(f, market, (tok[0] if tok else None), home_ab,
                                       board_home, board_total)
        moved = (fired is not None and board is not None and abs(fired - board) >= 0.5)
        if moved:
            # name the drift in the human-readable line so it cannot read as a wrong number
            action = f"{action} — priced at {fired:+g}, now {board:+g}"
        out.append(dict(key=f.signal_key, label=side, team=team,
                        action=action, stance=stance, tier=f.tier,
                        fired_line=fired, board_line=board, line_moved=bool(moved)))
    return sorted(out, key=lambda x: (x["stance"] != "support", x["key"]))


def split_keys(objs):
    """(agreeing, contradicting) signal keys for a card.

    signal_keys is what refresh_signal_performance grades: it joins each key to the card
    and credits the CARD's result to that signal. So a key here that points at the other
    side books the wrong bet. legacy_primetime read 2-0 in 2026 off exactly that — the
    PIT@CLE flag took Pittsburgh -3 (lost by 3) while the card was Cleveland +3 (won), and
    the roll-up counted Cleveland's win under the Pittsburgh signal.

    sig_objs already resolves stance per signal; this just keeps the two apart. CFB has
    carried counter_signal_keys since its pick build; NFL never got the port.
    """
    return ([o["key"] for o in objs if o["stance"] == "support"],
            [o["key"] for o in objs if o["stance"] != "support"])


def build_picks(g, fl, books, kickoff, meta):
    """Eight normalized prediction rows per game (7 card groups; team_total = 2 rows).
    Mirrors cfb_slate_picks. team_total / moneyline / 1H cards are display-only for
    NFL (TT bets come only from tracking K-signals; the 1H model is paper-traded)."""
    picks = []

    def emit(r, **k):
        bk = k.get("best_book")
        nm, lg = meta.get(bk, (None, None)) if bk else (None, None)
        conv = k["conviction"]
        k.setdefault("recommendation", REC[conv])
        picks.append(dict(
            game_id=r.game_id, season=SEASON, week=WEEK,
            best_book_name=nm, best_book_logo=lg,
            is_mammoth=bool(k.pop("is_mammoth", False)),
            stake_units=STAKE[conv], result=k.pop("result", None), **k))

    for _, r in g.iterrows():
        bdf = books.get((r.home_ab, r.away_ab))
        gf = fl[fl.game_id == r.game_id]
        act_sp = gf[(gf.market == "spread") & (gf.tier == "active")]
        act_tot = gf[(gf.market == "total") & (gf.tier == "active")]
        home_nm, away_nm = AB_NAME.get(r.home_ab), AB_NAME.get(r.away_ab)

        # ---- 1. spread (the SCORE/MARGIN model is the prediction) ----
        # Single source of truth: the regression margin model. The pick side is whichever
        # side that model says covers the opener (reg_edge sign), and model_line is its
        # signed spread — both derived from the predicted score, so the spread can NEVER
        # conflict with the team totals / score header. The classification cover model (ph)
        # is no longer the headline; it rides along as the `sides_model` SIGNAL (support
        # when it agrees with the margin side, counter when it disagrees).
        # Conviction is gated on that agreement (walk-forward validated in bt_margin_ats.py:
        # AGREE 53.5%/+2.1%, DISAGREE 46%/-12%) and elevated when a validated spot aligns.
        side = "HOME" if (pd.notna(r.reg_edge) and r.reg_edge >= 0) else "AWAY"
        clf_home = pd.notna(r.ph) and r.ph >= 0.5
        agree = (side == "HOME") == clf_home
        re_mag = abs(float(r.reg_edge)) if pd.notna(r.reg_edge) else 0.0
        # a validated active spot (anything but the classification model) backing the SAME side
        spot_aligned = any(
            f.rule != "sides_model"
            and ((str(f.side).split()[0] == r.home_ab) == (side == "HOME"))
            for _, f in act_sp.iterrows())
        # DOSE-RESPONSE ladder (dose_response.py, 2026-09-18): the tier is the CLASSIFIER's
        # confidence, not the regression magnitude — regression size never ranked outcomes and
        # inverts past REG_CAP. .06+ classifier confidence with agreement = 58-60% at the opener.
        clf_conf = abs(float(r.ph) - 0.5) if pd.notna(r.ph) else 0.0
        _early = pd.notna(r.week) and int(r.week) < MIN_PLAY_WEEK
        if not agree or clf_conf < PLAY_CONF or re_mag >= REG_CAP or _early:
            conv = "none"                       # split / under the floor / inverted extreme /
                                                # weeks 1-3 (untrained slice) -> number only
        elif spot_aligned:
            conv = "high"
        else:
            conv = "med"
        # MARKET-SCOPED mammoth gate. `r.mammoth` is a GAME-level OR over every flag on the
        # game, so a TOTALS mammoth (>=2 MAMMOTH_TOTAL_RULES agreeing on one direction,
        # forecast_harness.py:1077) promoted the SPREAD card to 3 units with zero spread
        # signals on it. ARI@DAL wk8 2026 was the entire 2026 board's only mammoth spread
        # card and was built out of two OVER totals flags the model itself contradicts (its
        # total is 46.5 against a 54 close) -- they render as COUNTER signals on the total
        # card while tripling the stake on the spread. Spread mammoth must come from a SPREAD
        # flag, which is what the harness means by confluence=1 + an aligned
        # MAMMOTH_SPREAD_SPOTS rule (forecast_harness.py:1072).
        is_mam = bool(act_sp.mammoth.any()) and agree and conv != "none"
        if is_mam:
            conv = "mammoth"
        vline = r.open_spread if side == "HOME" else -r.open_spread
        edge = round(re_mag, 2) if conv != "none" else None
        team = home_nm if side == "HOME" else away_nm
        bbk, bln, bod = best_pick(bdf, "spread", side.lower())
        model_line = round(-r.pred_margin, 1) if side == "HOME" else round(r.pred_margin, 1)
        disp = conv == "none"
        # STANCE MUST BE AGAINST WHAT THE CARD SHOWS (owner screenshot, BAL@ATL wk5 2026).
        # `side` is the BET side and is chosen against the OPENER (reg_edge). A projection-only
        # card renders the MODEL's lean against the board instead. Those diverge whenever the line
        # moves across the model's own number — that game moved ~6.5 pts on a QB change, so the
        # card displayed "Baltimore +3" while `side` was ATL, and every Baltimore signal was
        # stamped "Contradicts" on a card that was telling the user Baltimore.
        # A play card is answerable against its bet; a projection-only card must be answered
        # against the projection it is actually displaying.
        _close_home = r.get("spread_close_spread_home", np.nan)
        _board_home = _close_home if pd.notna(_close_home) else r.open_spread
        _shown_side = side
        if disp and pd.notna(_board_home) and pd.notna(r.pred_margin):
            _shown_side = "HOME" if float(r.pred_margin) > -float(_board_home) else "AWAY"
        _sp_objs = sig_objs(act_sp, _shown_side, "spread", r.home_ab,
                            board_home=_board_home)
        _sp_sup, _sp_cnt = split_keys(_sp_objs)
        emit(r, card_group="spread", bet_type="spread", sort_order=1, pick_side=side,
             pick_team=team, pick_label=f"{team} {(bln if bln is not None else vline):+g}",
             model_number=model_line, model_line=model_line,
             vegas_line=float(vline) if pd.notna(vline) else None, vegas_price=-110.0,
             edge=edge,
             best_book=bbk, best_line=bln, best_odds=bod, conviction=conv,
             is_mammoth=is_mam,
             has_play=not disp, display_only=disp,
             signal_keys=_sp_sup, counter_signal_keys=_sp_cnt, signals=_sp_objs,
             result=None if disp else grade_play("spread", side, vline, r))

        # ---- 2. total ----
        tdir = r.direction if r.direction in ("OVER", "UNDER") else (
            "OVER" if (pd.notna(r.edge_open) and r.edge_open > 0) else "UNDER")
        agree = act_tot[act_tot.side.str.contains(tdir, case=False, na=False)]
        hc = (r.tier == "HC")
        cons = agree[agree.rule == "consensus_totals_HC"]
        if r.direction == "NEUTRAL" or r.tier in (None, "NONE"):
            conv = "none"
        elif hc or not agree.empty:
            conv = "high"
        elif r.tier == "LEAN":
            conv = "low"
        elif r.tier == "WEAK":
            conv = "lean"
        else:
            conv = "none"
        # The games row NEUTRALs fg_total_pick under TOTALS_PICK_ENABLED, but that guard never
        # reached THIS table, so the suspension shipped half-applied: week 7 published 7 live
        # totals cards (5 of them "High Conviction", 1.5 units) on games whose fg_total_pick
        # read NEUTRAL. "none" is the existing display-only semantic -- it sets disp, which
        # clears has_play/result and drops the card out of game_conviction(), so conviction_tier
        # and stake_units fall back to the spread instead of pricing a suspended market.
        if not TOTALS_PICK_ENABLED:
            conv = "none"
        vline = (cons.iloc[0].line if not cons.empty else r.open_total)
        edge = abs(r.edge_open) if pd.notna(r.edge_open) else None
        bbk, bln, bod = best_pick(bdf, "total", tdir.lower())
        disp = conv == "none"
        _tot_objs = sig_objs(act_tot, tdir, "total", r.home_ab,
                             board_total=(cons.iloc[0].line if not cons.empty else r.open_total))
        _tot_sup, _tot_cnt = split_keys(_tot_objs)
        emit(r, card_group="total", bet_type="total", sort_order=2, pick_side=tdir,
             pick_team=None,
             pick_label=f"{tdir.title()} {(bln if bln is not None else vline):g}",
             model_number=round(float(r.display_total_anch), 1) if pd.notna(r.display_total_anch) else None,
             model_line=round(float(r.display_total_anch), 1) if pd.notna(r.display_total_anch) else None,
             vegas_line=float(vline) if pd.notna(vline) else None, vegas_price=-110.0,
             edge=round(edge, 2) if edge is not None else None,
             best_book=bbk, best_line=bln, best_odds=bod, conviction=conv,
             has_play=not disp, display_only=disp,
             signal_keys=_tot_sup, counter_signal_keys=_tot_cnt, signals=_tot_objs,
             result=None if disp else grade_play("total", tdir, vline, r))

        # ---- 3-4. team totals (display-only; conviction only if a K-signal attaches) ----
        for bt, so, ab, nm, pred, close, opx, upx in (
                ("team_total_home", 3, r.home_ab, home_nm, r.tt_home_pred,
                 r.tt_home_close_tt_home_point, "tt_home_close_pay_tt_home_over_price",
                 "tt_home_close_pay_tt_home_under_price"),
                ("team_total_away", 4, r.away_ab, away_nm, r.tt_away_pred,
                 r.tt_away_close_tt_away_point, "tt_away_close_pay_tt_away_over_price",
                 "tt_away_close_pay_tt_away_under_price")):
            tside = "OVER" if (pd.notna(pred) and pd.notna(close) and pred >= close) else "UNDER"
            ksig = gf[(gf.market == "team_total") & (gf.side.str.startswith(f"{ab} TT", na=False))]
            conv = "low" if not ksig.empty else "none"
            # Suspended with the parent total: half of each team total IS fg_pred_total (they
            # rotate off it exactly), so a K-signal must not reactivate a market the full-game
            # model no longer publishes.
            if not TOTALS_PICK_ENABLED:
                conv = "none"
            side_key = ("home" if "home" in bt else "away") + "_" + tside.lower()
            bbk, bln, bod = best_pick(bdf, "tt", side_key)
            edge = (abs(pred - close) if pd.notna(pred) and pd.notna(close) else None)
            _tt_objs = sig_objs(ksig, tside, "team_total", r.home_ab)
            _tt_sup, _tt_cnt = split_keys(_tt_objs)
            emit(r, card_group="team_total", bet_type=bt, sort_order=so, pick_side=tside,
                 pick_team=nm,
                 pick_label=f"{nm} {tside.title()} {(bln if bln is not None else close):g}"
                            if pd.notna(close) else None,
                 model_number=round(float(pred), 1) if pd.notna(pred) else None,
                 model_line=round(float(pred), 1) if pd.notna(pred) else None,
                 vegas_line=float(close) if pd.notna(close) else None,
                 vegas_price=amer(getattr(r, opx)) if tside == "OVER" else amer(getattr(r, upx)),
                 edge=round(edge, 2) if edge is not None else None,
                 best_book=bbk, best_line=bln, best_odds=bod, conviction=conv,
                 recommendation=REC[conv], has_play=False, display_only=True,
                 signal_keys=_tt_sup, counter_signal_keys=_tt_cnt, signals=_tt_objs, result=None)

        # ---- 5. moneyline (display-only "Predicted Winner") ----
        ml_home = pd.notna(r.fg_home_win_prob) and r.fg_home_win_prob >= 0.5
        side = "HOME" if ml_home else "AWAY"
        bbk, bln, bod = best_pick(bdf, "ml", "home" if ml_home else "away")
        emit(r, card_group="moneyline", bet_type="moneyline", sort_order=5, pick_side=side,
             pick_team=home_nm if ml_home else away_nm,
             pick_label=f"{home_nm if ml_home else away_nm} ML",
             model_number=round(float(r.fg_home_win_prob if ml_home else 1 - r.fg_home_win_prob), 3)
                          if pd.notna(r.fg_home_win_prob) else None,
             model_line=None,
             vegas_line=None, vegas_price=(r.close_ml_home if ml_home else r.close_ml_away),
             edge=None, best_book=bbk, best_line=None, best_odds=bod, conviction="none",
             recommendation="Predicted Winner", has_play=False, display_only=True,
             signal_keys=[], counter_signal_keys=[], signals=[], result=None)

        # ---- 6. h1 spread (tracking/display-only) ----
        # Single source: the 1H margin model (pred_m_anch). Pick the side that COVERS the
        # 1H spread, never the predicted winner and never the signal's side. h1c is the home
        # 1H spread (negative = home favored); home covers iff pred_m_anch + h1c >= 0. Tracking
        # signals attach as support/counter pills but DO NOT change the pick side.
        h1c = r.h1_spread_close_h1_spread_home
        h1f = gf[gf.market == "h1_spread"]
        h1_cov = (r.pred_m_anch + h1c) if (pd.notna(r.pred_m_anch) and pd.notna(h1c)) \
            else r.pred_m_anch
        side = "HOME" if (pd.notna(h1_cov) and h1_cov >= 0) else "AWAY"
        conv = "low" if not h1f.empty else "none"
        vline = h1c if side == "HOME" else (-h1c if pd.notna(h1c) else None)
        bbk, bln, bod = best_pick(bdf, "h1_spread", side.lower())
        m_line = (round(-r.pred_m_anch, 1) if side == "HOME" else round(r.pred_m_anch, 1)) \
            if pd.notna(r.pred_m_anch) else None
        _h1s_objs = sig_objs(h1f, side, "h1_spread", r.home_ab, board_home=h1c)
        _h1s_sup, _h1s_cnt = split_keys(_h1s_objs)
        emit(r, card_group="h1_spread", bet_type="h1_spread", sort_order=6, pick_side=side,
             pick_team=home_nm if side == "HOME" else away_nm,
             pick_label=f"{home_nm if side=='HOME' else away_nm} 1H "
                        f"{(bln if bln is not None else vline):+g}" if pd.notna(vline) or bln is not None else None,
             model_number=m_line,
             model_line=m_line,
             vegas_line=float(vline) if pd.notna(vline) else None,
             vegas_price=amer(r.h1_spread_close_pay_h1_spread_home_price if side == "HOME"
                              else r.h1_spread_close_pay_h1_spread_away_price),
             edge=None, best_book=bbk, best_line=bln, best_odds=bod, conviction=conv,
             recommendation=REC[conv], has_play=False, display_only=True,
             signal_keys=_h1s_sup, counter_signal_keys=_h1s_cnt, signals=_h1s_objs,
             result=None)

        # ---- 7. h1 total (tracking/display-only) ----
        h1tf = gf[gf.market == "h1_total"]
        tside = "OVER" if (pd.notna(r.pred_tot_anch) and pd.notna(r.h1_total_close_h1_total_point)
                           and r.pred_tot_anch >= r.h1_total_close_h1_total_point) else "UNDER"
        conv = "low" if not h1tf.empty else "none"
        # Suspended with the parent total: h1_pred_total is pred_tot_anch, anchored at 0.4936 of
        # fg_pred_total, so it carries the same model and the same suspension.
        if not TOTALS_PICK_ENABLED:
            conv = "none"
        h1t = r.h1_total_close_h1_total_point
        bbk, bln, bod = best_pick(bdf, "h1_total", tside.lower())
        _h1t_objs = sig_objs(h1tf, tside, "h1_total", r.home_ab,
                             board_total=r.h1_total_close_h1_total_point)
        _h1t_sup, _h1t_cnt = split_keys(_h1t_objs)
        emit(r, card_group="h1_total", bet_type="h1_total", sort_order=7, pick_side=tside,
             pick_team=None,
             pick_label=f"1H {tside.title()} {(bln if bln is not None else h1t):g}"
                        if pd.notna(h1t) else None,
             model_number=round(float(r.pred_tot_anch), 1) if pd.notna(r.pred_tot_anch) else None,
             model_line=round(float(r.pred_tot_anch), 1) if pd.notna(r.pred_tot_anch) else None,
             vegas_line=float(h1t) if pd.notna(h1t) else None,
             vegas_price=amer(r.h1_total_close_pay_h1_total_over_price if tside == "OVER"
                              else r.h1_total_close_pay_h1_total_under_price),
             edge=None, best_book=bbk, best_line=bln, best_odds=bod, conviction=conv,
             recommendation=REC[conv], has_play=False, display_only=True,
             signal_keys=_h1t_sup, counter_signal_keys=_h1t_cnt, signals=_h1t_objs, result=None)

        # ---- 8. h1 moneyline (display-only "Predicted Winner") ----
        h1_home = pd.notna(r.prob_home_1h) and r.prob_home_1h >= 0.5
        side = "HOME" if h1_home else "AWAY"
        bbk, bln, bod = best_pick(bdf, "h1_ml", "home" if h1_home else "away")
        emit(r, card_group="h1_ml", bet_type="h1_ml", sort_order=8, pick_side=side,
             pick_team=home_nm if h1_home else away_nm,
             pick_label=f"{home_nm if h1_home else away_nm} 1H ML",
             model_number=round(float(r.prob_home_1h if h1_home else 1 - r.prob_home_1h), 3)
                          if pd.notna(r.prob_home_1h) else None,
             model_line=None, vegas_line=None,
             vegas_price=amer(r.h1_ml_close_pay_h1_ml_home if h1_home else r.h1_ml_close_pay_h1_ml_away),
             edge=None, best_book=bbk, best_line=None, best_odds=bod, conviction="none",
             recommendation="Predicted Winner", has_play=False, display_only=True,
             signal_keys=[], counter_signal_keys=[], signals=[], result=None)

    # Same reason as build_flags: zero picks is a valid preview slate, not an error.
    return pd.DataFrame(picks, columns=None if picks else
                        ["game_id", "season", "week", "best_book_name", "best_book_logo",
                         "is_mammoth", "stake_units", "result", "card_group", "bet_type",
                         "sort_order", "pick_side", "pick_team", "pick_label", "model_number",
                         "model_line", "vegas_line", "vegas_price", "edge", "conviction"])


def game_conviction(pk):
    """Game-level conviction from its has_play picks (top by CONV_RANK).
    Returns (tier, stake_units, summary_jsonb). 'none' if no actionable play."""
    plays = [p for p in pk if p.get("has_play")]
    if not plays:
        return "none", 0.0, {"top_card": None, "top_conviction": "none", "plays": []}
    top = max(plays, key=lambda p: CONV_RANK.get(p["conviction"], 0))
    summary = {
        "top_card": top["bet_type"], "top_conviction": top["conviction"],
        "plays": sorted(
            ({"card_group": p["card_group"], "conviction": p["conviction"],
              "recommendation": p["recommendation"], "pick_label": p.get("pick_label")}
             for p in plays),
            key=lambda x: -CONV_RANK.get(x["conviction"], 0)),
    }
    return top["conviction"], STAKE[top["conviction"]], summary


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--no-load", action="store_true", help="print only, skip Supabase load")
    args = ap.parse_args()

    g = build_games()
    g = p11_flag(g)
    fl = build_flags(g)

    # A preview build can legitimately produce ZERO flags — next week's derivative markets are not
    # posted yet, so the totals/ledger inputs are empty and nothing fires. An empty frame has no
    # columns, so grouping by game_id raises KeyError; zero flags is a valid slate, not an error.
    if len(fl):
        counts = fl.groupby(["game_id", "tier"]).size().unstack(fill_value=0)
        g["flags_active"] = g.game_id.map(counts.get("active", pd.Series(dtype=int))).fillna(0).astype(int)
        g["flags_tracking"] = g.game_id.map(counts.get("tracking", pd.Series(dtype=int))).fillna(0).astype(int)
        g["mammoth"] = g.game_id.isin(fl[fl.mammoth].game_id.unique())
    else:
        print("  [slate] no flags fired this build — writing game rows with zero flags")
        g["flags_active"] = 0
        g["flags_tracking"] = 0
        g["mammoth"] = False

    books, kickoff = load_books(g)
    meta = book_meta() if not args.no_load else {}
    picks = build_picks(g, fl, books, kickoff, meta)
    pk_by_game = {gid: sub.to_dict("records") for gid, sub in picks.groupby("game_id")}

    def best_tt(bdf, side_key):
        _, ln, _ = best_pick(bdf, "tt", side_key)
        return ln

    rows = []
    for _, r in g.iterrows():
        pk = pk_by_game.get(r.game_id, [])
        bm = {p["bet_type"]: p for p in pk}
        conv_tier, stake_u, summary = game_conviction(pk)
        bdf = books.get((r.home_ab, r.away_ab))
        wx = weather(r)
        if wx.get("wx_temp_f") is None and not wx.get("wx_indoors"):
            wx = forecast_wx(r.home_ab, r.away_ab) or wx
        _kick = kickoff.get((r.home_ab, r.away_ab)) or r.get("_seed_kickoff")
        _gate_ok, _gate_why = spread_gate(r, _kick, (bm.get("spread") or {}).get("pick_side"))
        rows.append(dict(
            game_id=r.game_id, season=SEASON, week=WEEK, gameday=r.gameday,
            kickoff=kickoff.get((r.home_ab, r.away_ab)) or r.get("_seed_kickoff"),
            slot=r.slot, home_ab=r.home_ab, away_ab=r.away_ab,
            home_team=AB_NAME.get(r.home_ab), away_team=AB_NAME.get(r.away_ab),
            fg_spread_open=r.open_spread, fg_spread_close=r.spread_close_spread_home,
            fg_total_open=r.open_total, fg_total_close=r.total_close_total_point,
            fg_ml_home_close=r.close_ml_home, fg_ml_away_close=r.close_ml_away,
            fg_ml_home_open=getattr(r, 'open_ml_home', None), fg_ml_away_open=getattr(r, 'open_ml_away', None),
            tt_home_close=r.tt_home_close_tt_home_point,
            tt_home_over_price=amer(r.tt_home_close_pay_tt_home_over_price),
            tt_home_under_price=amer(r.tt_home_close_pay_tt_home_under_price),
            tt_away_close=r.tt_away_close_tt_away_point,
            tt_away_over_price=amer(r.tt_away_close_pay_tt_away_over_price),
            tt_away_under_price=amer(r.tt_away_close_pay_tt_away_under_price),
            h1_spread_close=r.h1_spread_close_h1_spread_home,
            h1_spread_home_price=amer(r.h1_spread_close_pay_h1_spread_home_price),
            h1_spread_away_price=amer(r.h1_spread_close_pay_h1_spread_away_price),
            h1_total_close=r.h1_total_close_h1_total_point,
            h1_total_over_price=amer(r.h1_total_close_pay_h1_total_over_price),
            h1_total_under_price=amer(r.h1_total_close_pay_h1_total_under_price),
            h1_ml_home_close=amer(r.h1_ml_close_pay_h1_ml_home),
            h1_ml_away_close=amer(r.h1_ml_close_pay_h1_ml_away),
            fg_pred_total=round(float(r.display_total_anch), 2) if pd.notna(r.display_total_anch) else None,
            fg_total_edge=r.edge_open,
            # TOTALS PICK = THE DOCUMENTED BET ONLY (2026-10-06). consensus_totals.py is explicit:
            # HC is "THE BET"; EXTREME / LEAN / WEAK / LEAN_EARLY are all "display only" — EXTREME
            # because the model is overconfident past edge 7 and historically ~50%, the rest because
            # the edge is too small to mean anything. The slate published r.direction for ALL of
            # them, so 58 of 61 directional totals picks on the 2026 board were tiers the model says
            # not to bet, and they graded 11-31 (26.2%) at the open vs 1-2 for HC. Nine rows even
            # carried tier NONE with a direction, which predict_all cannot emit — that is pinned
            # verdict columns drifting apart (same family as the fg_spread_edge basis flip).
            # This mirrors what fg_spread_pick already does: carry a side only when it is a play,
            # and let fg_total_tier + the display total speak for everything else.
            # ⛔ AND SUSPENDED ENTIRELY (2026-10-22) — see TOTALS_PICK_ENABLED.
            fg_total_pick=((r.direction if (r.tier == "HC" and r.direction in ("OVER", "UNDER"))
                            else "NEUTRAL") if TOTALS_PICK_ENABLED else "NEUTRAL"),
            fg_total_tier=r.tier,
            fg_home_cover_prob=round(float(r.ph), 4) if pd.notna(r.ph) else None,
            fg_pred_margin=round(float(r.pred_margin), 2) if pd.notna(r.pred_margin) else None,
            # slate spread pick = the margin model's covering side (matches the spread card).
            # fg_home_cover_prob (classification) is the agreement signal, not the headline.
            # The card always carries a side (the model's lean) but only a card with conviction
            # is a play; a no-bet card (under the PLAY_CONF floor, models split, past REG_CAP)
            # must read NEUTRAL here or the header shows a lean the card refuses (2026-09-18:
            # 16/16 headers had a pick while 9 cards were "No Bet").
            fg_spread_pick=(
                f"{(r.home_ab if bm['spread']['pick_side'] == 'HOME' else r.away_ab)} "
                f"{(r.open_spread if bm['spread']['pick_side'] == 'HOME' else -r.open_spread):+g}"
                if bm.get("spread") and pd.notna(r.open_spread)
                and bm["spread"].get("conviction", "none") != "none"
                and _gate_ok else "NEUTRAL"),
            # which gate let this pick through (primetime / rest / both), or why it was held.
            # Display + post-hoc grading by gate reason; never read back as an input.
            fg_spread_gate=_gate_why,
            fg_spread_confluence=int(r.confluence),
            fg_home_win_prob=r.fg_home_win_prob,
            # FG predicted box score (DISPLAY): split of pred total by pred margin
            fg_pred_home_pts=round(float(r.tt_home_pred), 1) if pd.notna(r.tt_home_pred) else None,
            fg_pred_away_pts=round(float(r.tt_away_pred), 1) if pd.notna(r.tt_away_pred) else None,
            fg_pred_spread=round(float(-r.pred_margin), 1) if pd.notna(r.pred_margin) else None,
            fg_spread_edge=round(float(r.reg_edge), 2) if pd.notna(r.reg_edge) else None,
            tt_home_pred=round(float(r.tt_home_pred), 2) if pd.notna(r.tt_home_pred) else None,
            tt_away_pred=round(float(r.tt_away_pred), 2) if pd.notna(r.tt_away_pred) else None,
            # ⛔ SUSPENDED WITH THE TOTAL (2026-10-22). A team total is not a third market: it is
            # an exact algebraic rotation of the two we already publish. Measured on the 2026
            # board, tt_home_pred + tt_away_pred == fg_pred_total and tt_home_pred -
            # tt_away_pred == fg_pred_margin on 106 of 107 rows, so each team total is
            # (total +/- margin)/2 and HALF of it is the dead totals model. That is why home TT
            # scores corr(pred, actual) = +0.001 — no relationship at all — while its parent
            # margin model manages +0.146. These come back when the total does, not before.
            tt_home_pick=(bm.get("team_total_home", {}).get("pick_side")
                          if TOTALS_PICK_ENABLED else None),
            tt_away_pick=(bm.get("team_total_away", {}).get("pick_side")
                          if TOTALS_PICK_ENABLED else None),
            tt_home_edge=bm.get("team_total_home", {}).get("edge"),
            tt_away_edge=bm.get("team_total_away", {}).get("edge"),
            tt_home_best_over=best_tt(bdf, "home_over"),
            tt_home_best_under=best_tt(bdf, "home_under"),
            tt_away_best_over=best_tt(bdf, "away_over"),
            tt_away_best_under=best_tt(bdf, "away_under"),
            h1_pred_total=round(float(r.pred_tot_anch), 2) if pd.notna(r.pred_tot_anch) else None,
            h1_total_edge=round(float(r.resid_tot), 2) if pd.notna(r.resid_tot) else None,
            h1_pred_margin=round(float(r.pred_m_anch), 2) if pd.notna(r.pred_m_anch) else None,
            h1_home_win_prob=round(float(r.prob_home_1h), 4) if pd.notna(r.prob_home_1h) else None,
            h1_cover_tilt=round(float(r.resid_cov), 2) if pd.notna(r.resid_cov) else None,
            h1_spread_pick=bm.get("h1_spread", {}).get("pick_label"),
            # ⛔ SUSPENDED WITH THE TOTAL (2026-10-22) — on the anchor, not on a measured record.
            # h1_pred_total is pred_tot_anch: anchored on fg_pred_total, running at 0.4936 of it
            # (sd 0.039) with corr +0.384, so a large part of its variation is inherited from a
            # model with no signal. ⚠ Unlike the full-game total this was NOT graded: the local
            # 2026 pbp only reaches week 3, so there is no honest 1H result set to score it
            # against. It is suspended because its anchor is dead and it has no validation of its
            # own — if a 1H grade later clears it, turn it back on independently.
            h1_total_pick=(bm.get("h1_total", {}).get("pick_label")
                           if TOTALS_PICK_ENABLED else None),
            h1_ml_pick=bm.get("h1_ml", {}).get("pick_label"),
            conviction_tier=conv_tier, stake_units=stake_u, conviction_summary=summary,
            flags_active=int(r.flags_active), flags_tracking=int(r.flags_tracking),
            mammoth=bool(r.mammoth),
            **wx,
            # actual scores are validation-only and NaN for an upcoming (unplayed) slate
            final_home=int(r.final_home) if pd.notna(r.final_home) else None,
            final_away=int(r.final_away) if pd.notna(r.final_away) else None,
            h1_home=int(r.h1_home) if pd.notna(r.h1_home) else None,
            h1_away=int(r.h1_away) if pd.notna(r.h1_away) else None))
    games = pd.DataFrame(rows)
    # Gate distribution, every run. The failure this catches: h1tt_context stops supplying
    # gametime/rest, spread_gate() fails closed on every game, and the board silently goes to
    # all-NEUTRAL spreads. "held_unverifiable" > 0 means the FEED broke, not that the slate was
    # quiet — those are different problems and they look identical on the site.
    if SPREAD_GATE_ENABLED and "fg_spread_gate" in games.columns:
        gd = games.fg_spread_gate.fillna("no_lean").value_counts().to_dict()
        passed = sum(v for k, v in gd.items() if k in ("primetime", "rest", "primetime+rest"))
        print(f"[spread gate] {passed}/{len(games)} published; {gd}")
        if gd.get("held_unverifiable"):
            print(f"  ⛔ {gd['held_unverifiable']} game(s) had NO readable kick hour AND no rest "
                  f"days — the gate could not be evaluated. Check h1tt_context.parquet.")
    # int + None in one column re-floats it (10 -> 10.0 -> 22P02 on the DB's integer
    # cols once the slate mixes played and seeded games); nullable Int64 keeps ints ints
    for c in ("final_home", "final_away", "h1_home", "h1_away",
              "fg_spread_confluence", "flags_active", "flags_tracking"):
        if c in games.columns:
            games[c] = games[c].astype("Int64")
    fl = fl.replace({np.nan: None})

    print(f"{len(games)} games, {len(fl)} flags "
          f"({(fl.tier == 'active').sum()} active / {(fl.tier == 'tracking').sum()} tracking), "
          f"{len(picks)} picks")
    print(fl[["game", "source", "rule", "tier", "side"]].to_string(index=False))
    print(picks.groupby(["card_group", "conviction"]).size().to_string())

    if args.no_load:
        return
    key = load_key()
    hdr = {"apikey": key, "Authorization": f"Bearer {key}",
           "Content-Type": "application/json", "Prefer": "return=minimal"}
    # idempotent reload: children first (FK), then games.
    # Props have their own loader (nfl_slate_props_build.py) — don't delete them here
    # or a games-only reload leaves the Props tab empty until props are re-run.
    # SIGN GUARD (parity with gen_cfb_picks 2026-08-15): a non-NEUTRAL games-table header
    # must name the SAME team as the spread card's pick. Refuse the whole write on mismatch
    # — a contradicting card shipped to the app is worse than a failed run.
    _hdr = {str(r.game_id): str(r.fg_spread_pick).split()[0]
            for _, r in games.iterrows() if str(r.fg_spread_pick) not in ("NEUTRAL", "None", "nan")}
    _bad = []
    for _, p_ in picks[picks.card_group == "spread"].iterrows():
        h = _hdr.get(str(p_.game_id))
        if h is None or pd.isna(p_.pick_team):
            continue
        pick_ab = next((ab for ab, nm in AB_NAME.items() if nm == p_.pick_team), p_.pick_team)
        if pick_ab != h:
            _bad.append((p_.game_id, h, pick_ab))
    if _bad:
        raise SystemExit(f"[SIGN GUARD] {len(_bad)} spread pick(s) contradict the games header — REFUSING TO WRITE: {_bad}")
    print(f"  sign guard: {len(_hdr)} non-neutral spread headers agree with pick cards")

    # COMPLETED games keep their existing pick rows — a full wipe+reinsert nulls the
    # grader's results every regen (CFB had the same bug, health_sweep 2026-09-03) and
    # re-derives cards from post-game odds. Games/flags still rebuild (games carry the
    # finals forward; flags hold no results).
    # ⛔ PICKS FREEZE AT KICKOFF, not when the final score arrives. This used to key on
    # `final_home=not.is.null`, which leaves a window as wide as the grader's lag — a game
    # kicks off, the slate is rebuilt, and a PUBLISHED pick is silently rewritten on a game
    # already in progress. PIT@CLE wk4-2026 fell straight into it: it kicked at 00:15 UTC and
    # 23 hours later, with the final still unwritten, a rebuild flipped its pick from
    # "PIT -2.5" to NEUTRAL. That erases a live bet from the record and is the same hindsight
    # problem the flag freeze below was already written to prevent — so both now use the same
    # kickoff basis. Finals stay in the set too, in case a final ever lands without a kickoff.
    import datetime as _dtmod
    # ⛔ THE VERDICT LOCKS BEFORE KICKOFF, NOT AT IT. Everything below used to key on
    # `kickoff < now`, so a game was free to be re-verdicted every single run right up to the
    # moment it started. BUF@LAR wk5-2026 is the case: the owner watched it go from 23-23 to
    # 25-22 Rams during the afternoon with no new information. Nothing market-side moved it —
    # the spread sat at -3.0/-3.5 and the total at 54.5 the whole week — and it was not
    # injuries. The sides model takes the legacy EPA model's cover probability as a feature via
    # forecast_harness.load_legacy(), which deliberately reads the LATEST run; that model
    # re-FITS itself on every invocation (nfl_predict_with_epa.py) and scores from
    # v_input_values_with_epa, a rolling CURRENT-WEEK view rebuilt from live upstream tables.
    # Its output for that one game across seven daily runs: 0.743, 0.735, 0.207, 0.283, 0.365,
    # 0.383, 0.468 — a 53-point swing between 10-07 and 10-08 on an IDENTICAL line with no
    # games played in between. It is seeded (random_state=42), so that is input drift and a
    # fresh fit, not randomness, and a coin-flip spread amplifies both.
    # So: pin the verdict once a game is inside NFL_VERDICT_FREEZE_HOURS of kickoff (default
    # 24h — past the final injury report for a Sunday game, and past Wednesday's practice
    # report for TNF). Market lines, finals, weather, referee and kickoff keep refreshing; only
    # the model's own verdict stops moving.
    # ⛔ PICKS AND FLAGS MUST LOCK ON THE SAME BASIS. fg_spread_pick / fg_total_pick are in
    # _VERDICT_COLS, so pinning the row while letting nfl_slate_picks regenerate from fresh
    # model output would let a card's pick_side drift away from the row it renders under —
    # which is precisely the contradiction that took the CFB board down on 2026-10-12. One
    # basis for all three.
    _FREEZE_H = float(os.environ.get("NFL_VERDICT_FREEZE_HOURS", "24"))
    _utc_now = _dtmod.datetime.now(_dtmod.timezone.utc)
    _now_iso = _utc_now.strftime("%Y-%m-%dT%H:%M:%S")
    _kick_now = (_utc_now + _dtmod.timedelta(hours=_FREEZE_H)).strftime("%Y-%m-%dT%H:%M:%S")

    def _slate_gids(pred):
        r = requests.get(f"{BASE_URL}/nfl_slate_games?season=eq.{SEASON}&week=eq.{WEEK}"
                         f"&{pred}&select=game_id", headers=hdr, timeout=30)
        return {str(x["game_id"]) for x in (r.json() if r.ok else [])}

    _final_ids = _slate_gids("final_home=not.is.null")
    _ko_ids = _slate_gids(f"kickoff=lt.{_kick_now}")        # kicked off OR inside the window
    # ALREADY UNDER WAY is a different question from INSIDE THE WINDOW, and flags treat the
    # two differently (see the carve-out below). Finals ride along in case a final ever
    # lands without a kickoff.
    _started_ids = _slate_gids(f"kickoff=lt.{_now_iso}") | _final_ids
    _fin_ids = _final_ids | _ko_ids
    if _fin_ids:
        picks = picks[~picks.game_id.astype(str).isin(_fin_ids)]
        print(f"  freezing picks on {len(_fin_ids)} game(s) kicked off or within {_FREEZE_H:g}h of kickoff")
    _pick_scope = f"season=eq.{SEASON}&week=eq.{WEEK}"
    if _fin_ids:
        _pick_scope += "&game_id=not.in.(" + ",".join(sorted(_fin_ids)) + ")"
    # ⛔ FLAGS FREEZE IN TWO TIERS, BECAUSE A FLAG IS NOT A VERDICT.
    # A game inside the freeze window keeps every flag row it already carries — that pin
    # stays exactly as it was. What it must ALSO do is accept a signal that first crosses
    # inside the window, because the old single-tier freeze cut such a game out of both the
    # delete scope and the insert, so a late crossing had nowhere to land at all.
    # wk13 2026 JAX@CHI is the case. Its legacy probability went 0.2314 -> 0.1877 on the
    # 12-06 10:32 prediction run, T-7.5h from an 18:00 kickoff, so legacy_fade qualified
    # (<=0.20 -> bet HOME). signal_alerts.py reads nfl_predictions_epa directly — by design,
    # so a held flag can never silence a push — and alerted "🚨 CHI -3" at 14:15. The flag
    # itself was frozen out ("nfl_slate_flags carries only 0 of these" in that run's own
    # log), and grade_nfl_sharp_flags.py grades FLAG ROWS, so the win was never counted:
    # legacy_fade published 6-1-1 when it was 7-1-1 (CHI won 27-9). The fade is the signal
    # MOST likely to cross late — wk8 MIA +7 crossed the 0.20 line six times in six days.
    # So: a game already UNDER WAY stays fully frozen, because regenerating a played game's
    # flags uses post-game inputs and turns later grading into hindsight (CFB regime_*
    # audit, 2026-09-16). A game still to kick accepts a signal_key it does not already
    # carry. ADDITIONS ONLY — an existing (game_id, signal_key) is never rewritten, so no
    # published chip moves, and the one-basis rule above is untouched: a new flag row
    # changes no pick side and no pinned verdict column. flags_active / flags_tracking are
    # counted off the freshly built frame and are NOT in _VERDICT_COLS, so the games row was
    # already advertising the frozen-out flag — letting the row land makes the card agree
    # with itself rather than less.
    _flag_hold = _ko_ids | _started_ids       # never delete these games' existing rows
    _soon_ids = _flag_hold - _started_ids     # pinned, but open to a new signal_key
    if _started_ids and len(fl):
        fl = fl[~fl.game_id.astype(str).isin(_started_ids)]
        print(f"  freezing flags on {len(_started_ids)} game(s) already under way")
    if _soon_ids and len(fl):
        _hq = requests.get(f"{BASE_URL}/nfl_slate_flags?season=eq.{SEASON}&week=eq.{WEEK}"
                           "&game_id=in.(" + ",".join(sorted(_soon_ids)) + ")"
                           "&select=game_id,signal_key", headers=hdr, timeout=30)
        # ⛔ Never swallow a failed read into an empty set: "no held rows" would let every
        # flag on every in-window game re-insert as a DUPLICATE beside the row already there.
        if not _hq.ok:
            sys.exit(f"read held flags: {_hq.status_code} {_hq.text[:300]}")
        _held = {(str(x["game_id"]), str(x.get("signal_key"))) for x in _hq.json()}
        _before = len(fl)
        fl = fl[[not (str(r.game_id) in _soon_ids
                      and (str(r.game_id), str(r.signal_key)) in _held)
                 for r in fl.itertuples(index=False)]]
        _new = fl[fl.game_id.astype(str).isin(_soon_ids)]
        _names = sorted({f"{r.game_id}:{r.signal_key}" for r in _new.itertuples(index=False)})
        print(f"  flags inside {_FREEZE_H:g}h of kickoff on {len(_soon_ids)} game(s): "
              f"{_before - len(fl)} held, {len(_new)} new signal(s) landing"
              + (f" — {', '.join(_names)}" if _names else ""))
    _flag_scope = f"season=eq.{SEASON}&week=eq.{WEEK}"
    if _flag_hold:
        _flag_scope += "&game_id=not.in.(" + ",".join(sorted(_flag_hold)) + ")"
    for t, scope in (("nfl_slate_picks", _pick_scope),
                     ("nfl_slate_flags", _flag_scope)):
        resp = requests.delete(f"{BASE_URL}/{t}?{scope}", headers=hdr, timeout=60)
        if resp.status_code not in (200, 204):
            sys.exit(f"delete {t}: {resp.status_code} {resp.text[:300]}")
    # nfl_slate_props FK-references games with NO cascade, so games can NOT be
    # wipe+reinserted once props exist (23503 on 2026-09-10). UPSERT in place and
    # delete only rows that fell out of the build.
    _allq = requests.get(f"{BASE_URL}/nfl_slate_games?season=eq.{SEASON}&week=eq.{WEEK}"
                         f"&select=game_id", headers=hdr, timeout=30)
    _stale = sorted({str(x["game_id"]) for x in (_allq.json() if _allq.ok else [])}
                    - set(games.game_id.astype(str)))
    if _stale:
        resp = requests.delete(f"{BASE_URL}/nfl_slate_games?season=eq.{SEASON}&week=eq.{WEEK}"
                               "&game_id=in.(" + ",".join(_stale) + ")", headers=hdr, timeout=60)
        if resp.status_code not in (200, 204):
            sys.exit(f"delete stale nfl_slate_games: {resp.status_code} {resp.text[:300]}")
    # A kicked-off game's PREGAME VERDICT is history — carry the STORED values forward rather
    # than upserting freshly-computed ones. The picks/flags tables are protected by the freeze
    # above, but `games` is a merge-duplicates upsert that rewrites every column, so without
    # this the row's verdict is still rewritten after kickoff: PIT@CLE wk4-2026 went from a
    # published "PIT -2.5" to NEUTRAL 23 hours after it kicked. Market lines, finals, weather,
    # referee and kickoff all keep refreshing — only the model's own verdict is pinned.
    _VERDICT_COLS = [
        # ⛔ THE LINES BELONG IN THE PINNED SET. The verdict (edge, margin, pick) froze at kickoff
        # while fg_spread_open / fg_spread_close kept refreshing, so a frozen edge sat beside live
        # line columns and `fg_spread_edge` reconciled to NO published line: on the 64 rows where
        # the line moved it matched pred_margin + open on 59%, + close on 16%, and NEITHER on
        # weeks 4-5 (12 of 16, 7 of 15). Nobody could reconstruct a published edge, and conviction
        # tiers key off it. Once a game has KICKED OFF its close is final by definition, so
        # freezing the lines with the verdict is not a loss of information — it is what makes the
        # row self-consistent and auditable: edge == pred_margin + fg_spread_open, always.
        # This matters more now that build_odds.py bounds the opener (OPEN_MAX_DAYS): rebuilding
        # odds_consensus legitimately MOVES historical openers, which would silently break every
        # already-published edge if the lines were not pinned alongside it.
        "fg_spread_open", "fg_spread_close", "fg_total_open", "fg_total_close",
        "fg_spread_pick", "fg_pred_spread", "fg_pred_margin", "fg_spread_edge",
        "fg_pred_home_pts", "fg_pred_away_pts", "fg_pred_total",
        "fg_home_cover_prob", "fg_home_win_prob", "fg_spread_confluence",
        "fg_total_pick", "fg_total_edge", "fg_total_tier", "fg_spread_gate",
        "conviction_tier", "conviction_summary", "stake_units", "mammoth",
        "tt_home_pick", "tt_away_pick", "tt_home_pred", "tt_away_pred",
        "tt_home_edge", "tt_away_edge",
        "h1_spread_pick", "h1_total_pick", "h1_ml_pick",
        "h1_pred_margin", "h1_pred_total", "h1_home_win_prob", "h1_cover_tilt",
    ]
    if _ko_ids:
        _vcols = [c for c in _VERDICT_COLS if c in games.columns]
        _exq = requests.get(f"{BASE_URL}/nfl_slate_games?season=eq.{SEASON}&week=eq.{WEEK}"
                            f"&select=game_id,{','.join(_vcols)}", headers=hdr, timeout=30)
        _ex = {str(x["game_id"]): x for x in (_exq.json() if _exq.ok else [])}
        for _c in _vcols:                      # object dtype so None / list values assign cleanly
            games[_c] = games[_c].astype(object)
        _pinned = 0
        for _i, _r in games.iterrows():
            _gid = str(_r.game_id)
            if _gid not in _ko_ids or _gid not in _ex:
                continue
            for _c in _vcols:
                games.at[_i, _c] = _ex[_gid].get(_c)
            _pinned += 1
        if _pinned:
            print(f"  pinning the pregame verdict on {_pinned} kicked-off game(s) "
                  f"({len(_vcols)} columns held)")
    _up_hdr = {**hdr, "Prefer": "resolution=merge-duplicates,return=minimal"}
    for t, df, url, h in (
            ("nfl_slate_games", games, f"{BASE_URL}/nfl_slate_games?on_conflict=game_id", _up_hdr),
            ("nfl_slate_flags", fl, f"{BASE_URL}/nfl_slate_flags", hdr),
            ("nfl_slate_picks", picks, f"{BASE_URL}/nfl_slate_picks", hdr)):
        recs = json.loads(df.to_json(orient="records"))   # to_json handles numpy types
        resp = requests.post(url, headers=h, json=recs, timeout=60)
        # 201 = rows created; 200 = upsert that only updated existing rows
        if resp.status_code not in (200, 201):
            sys.exit(f"insert {t}: {resp.status_code} {resp.text[:300]}")
        print(f"loaded {len(recs)} rows -> {t}")


if __name__ == "__main__":
    main()
