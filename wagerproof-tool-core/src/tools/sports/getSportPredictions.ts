// get_sport_predictions — unified model-prediction reader across all five
// leagues (NFL, NBA, CFB, NCAAB, MLB). Ported from the WagerBot chat tools
// (get_*_predictions.ts); the chat-only `game_cards` normalization is dropped
// (that's a presentation concern). Returns model ESTIMATES + analytics for
// research — never staking advice.

import {
  readOnly,
  asOptString,
  asSport,
  type SupabaseLikeClient,
  type Tool,
  type ToolContext,
} from "../../types.js";

export const getSportPredictions: Tool = {
  name: "get_sport_predictions",
  title: "Get model predictions",
  scope: "global",
  annotations: readOnly("Get model predictions"),
  description:
    "Get WagerProof's machine-learning model estimates for a league's games on a " +
    "given date (or the current week for NFL/CFB). Returns per-game model " +
    "win-probabilities, fair spread/total, the model's edge vs. the market line, " +
    "and league-specific analytics: NBA team efficiency ratings + L3/L5 form, " +
    "injuries and situational splits; MLB starting pitchers, Statcast signals, " +
    "park/weather and season-to-date model accuracy by day-of-week and team; " +
    "NCAAB ratings/rankings; NFL/CFB weather and public-betting splits. These are " +
    "model estimates for analysis, not betting advice.",
  inputSchema: {
    type: "object",
    properties: {
      sport: {
        type: "string",
        enum: ["nfl", "nba", "cfb", "ncaab", "mlb"],
        description: "The league to fetch model predictions for.",
      },
      date: {
        type: "string",
        description:
          "Date in YYYY-MM-DD (Eastern Time). Defaults to today. Ignored for " +
          "NFL/CFB, which return the current week's loaded slate.",
      },
      team: {
        type: "string",
        description: "Optional team-name filter (e.g. 'Lakers', 'Chiefs', 'Alabama').",
      },
    },
    required: ["sport"],
    additionalProperties: false,
  },
  async execute(input, ctx) {
    const sport = asSport(input.sport);
    if (!sport) {
      throw new Error("Invalid `sport` — must be one of nfl, nba, cfb, ncaab, mlb.");
    }
    const date = asOptString(input.date) ?? ctx.today();
    const team = asOptString(input.team);

    switch (sport) {
      case "nfl":
        return getNflCfb(ctx, "nfl", team);
      case "cfb":
        return getNflCfb(ctx, "cfb", team);
      case "nba":
        return getNba(ctx, date, team);
      case "ncaab":
        return getNcaab(ctx, date, team);
      case "mlb":
        return getMlb(ctx, date, team);
    }
  },
};

// ---- formatting helpers ----------------------------------------------------

function fmtSpread(v: unknown): string {
  if (v == null) return "N/A";
  const n = Number(v);
  return n > 0 ? `+${n}` : String(n);
}
function fmtML(v: unknown): string {
  if (v == null) return "N/A";
  const n = Number(v);
  return n > 0 ? `+${n}` : String(n);
}

function teamFilter<T extends Record<string, unknown>>(
  rows: T[],
  team: string | undefined,
  awayKey: string,
  homeKey: string,
): T[] {
  if (!team) return rows;
  const t = team.toLowerCase();
  return rows.filter(
    (g) =>
      String(g[awayKey] ?? "").toLowerCase().includes(t) ||
      String(g[homeKey] ?? "").toLowerCase().includes(t),
  );
}

// ---- NFL / CFB (current-week tables) ---------------------------------------

async function getNflCfb(ctx: ToolContext, sport: "nfl" | "cfb", team?: string) {
  const cfb = ctx.cfb;
  let rows: Record<string, unknown>[] = [];

  if (sport === "nfl") {
    // NFL now reads the new model's weekly table nfl_slate_feed (lines from The
    // Odds API; predictions + lines live in one row — no join to nfl_betting_lines
    // and no nfl_predictions_epa run_id logic). The pipeline delete-then-inserts per
    // (season, week), so the latest (season, week) is the current slate — resolve
    // that anchor, then filter to it.
    const { data: anchor, error: anchorError } = await cfb
      .from("nfl_slate_feed")
      .select("season, week")
      .order("season", { ascending: false })
      .order("week", { ascending: false })
      .limit(1)
      .maybeSingle();
    if (ctx.strictReads && anchorError) throw Error(`Anchor failed: ${anchorError.message}`);
    if (!anchor) return { games: [], message: "No NFL predictions available" };
    const { data, error } = await cfb
      .from("nfl_slate_feed")
      .select("*")
      .eq("season", (anchor as Record<string, unknown>).season)
      .eq("week", (anchor as Record<string, unknown>).week);
    if (error) throw new Error(`NFL predictions query failed: ${error.message}`);
    rows = data ?? [];
  } else {
    // CFB now reads the new model's weekly table cfb_slate_feed (lines from The
    // Odds API). The pipeline delete-then-inserts per (season, week), so the latest
    // (season, week) is the current slate — resolve that anchor, then filter to it.
    const { data: anchor, error: anchorError } = await cfb
      .from("cfb_slate_feed")
      .select("season, week")
      .order("season", { ascending: false })
      .order("week", { ascending: false })
      .limit(1)
      .maybeSingle();
    if (ctx.strictReads && anchorError) throw Error(`Anchor failed: ${anchorError.message}`);
    if (!anchor) return { games: [], message: "No CFB games found" };
    const { data, error } = await cfb
      .from("cfb_slate_feed")
      .select("*")
      .eq("season", (anchor as Record<string, unknown>).season)
      .eq("week", (anchor as Record<string, unknown>).week);
    if (error) throw new Error(`CFB predictions query failed: ${error.message}`);
    rows = data ?? [];
  }

  if (rows.length === 0) return { games: [], message: `No ${sport.toUpperCase()} games found` };

  const filtered = teamFilter(rows, team, "away_team", "home_team");
  if (team && filtered.length === 0) {
    return { games: [], message: `No ${sport.toUpperCase()} games found matching "${team}"` };
  }

  if (sport === "cfb") {
    // Remap onto the cfb_slate_feed columns (fg_* = full-game markets from The
    // Odds API). Fields with no equivalent in the new table are set to null.
    const games = filtered.map((g) => ({
      game_id: g.game_id ?? `${g.away_team}_${g.home_team}`,
      matchup: `${g.away_team} @ ${g.home_team}`,
      away_team: g.away_team,
      home_team: g.home_team,
      conference: g.home_conf, // legacy single "conference" has no equal; home_conf is closest
      home_conference: g.home_conf,
      away_conference: g.away_conf,
      game_date: g.kickoff,
      game_time: null, // no separate time column; kickoff is a full timestamp
      vegas_lines: {
        spread: `${g.home_team} ${fmtSpread(g.fg_spread_close)}`,
        moneyline: `${g.away_team} ${g.fg_ml_away_close ?? "N/A"} / ${g.home_team} ${g.fg_ml_home_close ?? "N/A"}`,
        total: g.fg_total_close,
      },
      model_predictions: {
        ml_pick: null, // no ml_pick column; use fg_home_win_prob for ML lean
        ml_confidence: g.fg_home_win_prob,
        spread_pick: g.fg_spread_pick,
        spread_confidence: g.fg_home_cover_prob,
        ou_pick: g.fg_total_pick,
        ou_confidence: null, // no OU confidence column in cfb_slate_feed
        model_fair_spread: g.fg_pred_spread,
        model_fair_total: g.fg_pred_total,
        predicted_home_score: g.fg_pred_home_pts,
        predicted_away_score: g.fg_pred_away_pts,
        spread_edge: g.fg_spread_edge,
        total_edge: g.fg_total_edge,
      },
      weather: {
        temperature: g.wx_temp_f,
        wind_speed: g.wx_wind_mph,
        precipitation: null, // no precipitation column; wx_summary/wx_icon carry conditions
      },
    }));
    return { sport, games, count: games.length };
  }

  // Remap onto the nfl_slate_feed columns (fg_* = full-game markets from The Odds
  // API). Fields with no equivalent in the new table are set to null.
  const games = filtered.map((g) => ({
    game_id: g.game_id ?? `${g.away_team}_${g.home_team}`,
    matchup: `${g.away_team} @ ${g.home_team}`,
    away_team: g.away_team,
    home_team: g.home_team,
    game_date: g.gameday,
    game_time: g.kickoff,
    vegas_lines: {
      spread: `${g.home_team} ${fmtSpread(g.fg_spread_close)}`,
      moneyline: `${g.away_team} ${g.fg_ml_away_close ?? "N/A"} / ${g.home_team} ${g.fg_ml_home_close ?? "N/A"}`,
      total: g.fg_total_close,
    },
    model_predictions: {
      ml_pick: null, // no ml_pick column; use fg_home_win_prob for ML lean
      ml_confidence: g.fg_home_win_prob,
      spread_pick: g.fg_spread_pick,
      spread_confidence: g.fg_home_cover_prob,
      ou_pick: g.fg_total_pick,
      ou_confidence: null, // no OU confidence column in nfl_slate_feed
      model_fair_spread: g.fg_pred_spread,
      model_fair_total: g.fg_pred_total,
      predicted_home_score: g.fg_pred_home_pts,
      predicted_away_score: g.fg_pred_away_pts,
      spread_edge: g.fg_spread_edge,
      total_edge: g.fg_total_edge,
    },
    weather: {
      temperature: g.wx_temp_f,
      wind_speed: g.wx_wind_mph,
      precipitation: null, // no precipitation column; wx_icon carries conditions
    },
    public_betting: {
      spread_split: null, // no public-betting splits in nfl_slate_feed
      ml_split: null,
      total_split: null,
    },
  }));

  return { sport, games, count: games.length };
}

// ---- NBA -------------------------------------------------------------------

async function getNba(ctx: ToolContext, date: string, team?: string) {
  const cfb = ctx.cfb;
  const { data: rows, error } = await cfb
    .from("nba_input_values_view")
    .select("*")
    .eq("game_date", date);
  if (error) throw new Error(`NBA predictions query failed: ${error.message}`);
  if (!rows || rows.length === 0) return { games: [], message: `No NBA games found for ${date}` };

  const filtered = teamFilter(rows, team, "away_team", "home_team");
  if (team && filtered.length === 0) {
    return { games: [], message: `No NBA games found matching "${team}" on ${date}` };
  }

  const numericGameIds = filtered.map((g) => g.game_id).filter(Boolean);
  const stringGameIds = filtered.map((g) => String(g.game_id)).filter(Boolean);
  const teams = [
    ...new Set(filtered.flatMap((g) => [g.away_team, g.home_team]).filter(Boolean)),
  ] as string[];

  // Model + signals come from the originator pipeline (nba_model_preds, nba_slate_flags,
  // nba_signal_defs), the same tables the apps read since 2026-10-13. nba_predictions is kept
  // only for home_win_prob: its model_fair_* had zero correlation with results and the accuracy
  // cache built on it is being dropped.
  const [modelMap, winProbMap, injuryData, situationalData, flagsMap] = await Promise.all([
    fetchNbaModel(cfb, filtered, date),
    fetchNbaWinProb(cfb, numericGameIds),
    fetchNbaInjuries(cfb, teams, date),
    fetchSituational(cfb, "nba_game_situational_trends_today", stringGameIds),
    fetchNbaFlags(cfb, filtered, date),
  ]);

  const games = filtered.map((game) => {
    const gid = String(game.game_id ?? "");
    const model = modelMap.get(gid) ?? null;
    const winProb = winProbMap.get(game.game_id) ?? null;
    const homeML = (game.home_moneyline as number | null) ?? null;
    const dbAwayML = (game.away_moneyline as number | null) ?? null;
    const awayML =
      dbAwayML ?? (!ctx.strictReads && homeML != null ? (homeML > 0 ? -(homeML + 100) : 100 - homeML) : null);
    const homeSpread = (game.home_spread as number | null) ?? null;
    const awaySpread = homeSpread != null ? -homeSpread : null;

    return {
      game_id: game.game_id,
      matchup: `${game.away_team} @ ${game.home_team}`,
      away_team: game.away_team,
      home_team: game.home_team,
      away_abbr: game.away_abbr,
      home_abbr: game.home_abbr,
      game_date: game.game_date,
      tipoff_time_et: game.tipoff_time_et,
      season: game.season,
      game_type: game.game_type,
      vegas_lines: {
        spread: `${game.home_team} ${fmtSpread(homeSpread)}`,
        home_spread: homeSpread,
        away_spread: awaySpread,
        moneyline: `${game.away_team} ${fmtML(awayML)} / ${game.home_team} ${fmtML(homeML)}`,
        home_ml: homeML,
        away_ml: awayML,
        total: game.total_line,
      },
      model_predictions: formatNbaModel(model, winProb),
      team_stats: {
        home: {
          overall_rating: game.home_ovr_rtg,
          adj_off_rtg: game.home_adj_off_rtg,
          adj_def_rtg: game.home_adj_def_rtg,
          adj_pace: game.home_adj_pace,
          consistency: game.home_consistency,
          luck: game.home_luck,
          fg2_pct: game.home_adj_fg2_pct,
          fg3_pct: game.home_adj_fg3_pct,
          ft_pct: game.home_ft_pct,
          oreb_pct: game.home_adj_oreb_pct,
          dreb_pct: game.home_adj_dreb_pct,
        },
        away: {
          overall_rating: game.away_ovr_rtg,
          adj_off_rtg: game.away_adj_off_rtg,
          adj_def_rtg: game.away_adj_def_rtg,
          adj_pace: game.away_adj_pace,
          consistency: game.away_consistency,
          luck: game.away_luck,
          fg2_pct: game.away_adj_fg2_pct,
          fg3_pct: game.away_adj_fg3_pct,
          ft_pct: game.away_ft_pct,
          oreb_pct: game.away_adj_oreb_pct,
          dreb_pct: game.away_adj_dreb_pct,
        },
      },
      recent_form: {
        home: {
          adj_off_rtg_l3: game.home_adj_off_rtg_l3,
          adj_def_rtg_l3: game.home_adj_def_rtg_l3,
          adj_pace_l3: game.home_adj_pace_l3,
          adj_off_rtg_l5: game.home_adj_off_rtg_l5,
          adj_def_rtg_l5: game.home_adj_def_rtg_l5,
          adj_pace_l5: game.home_adj_pace_l5,
          off_trend_l3: game.home_off_trend_l3,
          def_trend_l3: game.home_def_trend_l3,
          pace_trend_l3: game.home_pace_trend_l3,
        },
        away: {
          adj_off_rtg_l3: game.away_adj_off_rtg_l3,
          adj_def_rtg_l3: game.away_adj_def_rtg_l3,
          adj_pace_l3: game.away_adj_pace_l3,
          adj_off_rtg_l5: game.away_adj_off_rtg_l5,
          adj_def_rtg_l5: game.away_adj_def_rtg_l5,
          adj_pace_l5: game.away_adj_pace_l5,
          off_trend_l3: game.away_off_trend_l3,
          def_trend_l3: game.away_def_trend_l3,
          pace_trend_l3: game.away_pace_trend_l3,
        },
      },
      betting_trends: {
        home: {
          ats_pct: game.home_ats_pct,
          over_pct: game.home_over_pct,
          win_streak: game.home_win_streak,
          ats_streak: game.home_ats_streak,
          last_ml: game.home_last_ml,
          last_ats: game.home_last_ats,
          last_ou: game.home_last_ou,
          last_margin: game.home_last_margin,
        },
        away: {
          ats_pct: game.away_ats_pct,
          over_pct: game.away_over_pct,
          win_streak: game.away_win_streak,
          ats_streak: game.away_ats_streak,
          last_ml: game.away_last_ml,
          last_ats: game.away_last_ats,
          last_ou: game.away_last_ou,
          last_margin: game.away_last_margin,
        },
      },
      injuries: {
        away: injuryData.get(String(game.away_team).toLowerCase()) ?? null,
        home: injuryData.get(String(game.home_team).toLowerCase()) ?? null,
      },
      situational: situationalData.get(gid) ?? null,
      // Validated signals firing on this game (trigger, the bet, the all-time record). Null when none.
      signals: flagsMap.get(gid) ?? null,
    };
  });

  return { sport: "nba", games, date, count: games.length };
}

type NbaModelRows = { spread?: Record<string, unknown>; total?: Record<string, unknown> };

// Join key shared with the web feed: the model/signal jobs write balldontlie-style abbreviations
// (GSW, NYK, ...) so they line up with nba_input_values_view without a map.
function nbaAbbrKey(date: unknown, home: unknown, away: unknown): string {
  return `${String(date ?? "").slice(0, 10)}|${home ?? ""}|${away ?? ""}`;
}

function numOrNull(v: unknown): number | null {
  if (v == null || v === "") return null;
  const n = Number(v);
  return Number.isFinite(n) ? n : null;
}

/** nba_model_preds for the date: one row per game per market, keyed by the view's game_id;
 *  rows with a null game_id fall back to the (date, home, away) key. */
async function fetchNbaModel(
  client: SupabaseLikeClient,
  games: Record<string, unknown>[],
  date: string,
): Promise<Map<string, NbaModelRows>> {
  const result = new Map<string, NbaModelRows>();
  try {
    const { data } = await client
      .from("nba_model_preds")
      .select(
        "game_id, game_date, home_abbr, away_abbr, market, model_version, model_home_margin, model_total, market_home_spread, market_total, disagreement, tier, bet_side, as_of",
      )
      .eq("game_date", date);
    const byAbbr = new Map<string, NbaModelRows>();
    for (const row of (data ?? []) as Record<string, unknown>[]) {
      const key = nbaAbbrKey(row.game_date, row.home_abbr, row.away_abbr);
      const gid = row.game_id != null ? String(row.game_id) : "";
      const entry = (gid && result.get(gid)) || byAbbr.get(key) || {};
      const market = String(row.market ?? "");
      if (market === "spread" || market === "total") entry[market] = row;
      if (gid) result.set(gid, entry);
      byAbbr.set(key, entry);
    }
    for (const g of games) {
      const gid = String(g.game_id ?? "");
      if (!gid || result.has(gid)) continue;
      const entry = byAbbr.get(nbaAbbrKey(g.game_date, g.home_abbr, g.away_abbr));
      if (entry) result.set(gid, entry);
    }
  } catch {
    /* non-critical */
  }
  return result;
}

/** The model block. The model predicts the HOME MARGIN; the fair home spread is the negated margin.
 *  `disagreement` is the job's own number (margin + market spread; model total - market total):
 *  positive = model on the home side / the over. Total hidden while the total model is warming up
 *  (< 10 games played) — it loses in that window. */
function formatNbaModel(
  model: NbaModelRows | null,
  winProb: Record<string, unknown> | null,
): Record<string, unknown> | null {
  const spread = model?.spread ?? null;
  const total = model?.total ?? null;
  const homeWinProb = numOrNull(winProb?.home_win_prob);
  if (!spread && !total && homeWinProb === null) return null;
  const margin = numOrNull(spread?.model_home_margin);
  const totalLive = total != null && total.tier !== "warmup";
  return {
    source: "nba_model_preds",
    model_version: spread?.model_version ?? total?.model_version ?? null,
    as_of: spread?.as_of ?? total?.as_of ?? null,
    home_win_prob: homeWinProb,
    away_win_prob: numOrNull(winProb?.away_win_prob),
    spread: spread
      ? {
          model_home_margin: margin,
          model_fair_home_spread: margin === null ? null : -margin,
          market_home_spread: numOrNull(spread.market_home_spread),
          disagreement: numOrNull(spread.disagreement),
          pick: spread.bet_side ?? null,
          tier: spread.tier ?? null,
        }
      : null,
    total: total
      ? {
          model_total: totalLive ? numOrNull(total.model_total) : null,
          market_total: numOrNull(total.market_total),
          disagreement: totalLive ? numOrNull(total.disagreement) : null,
          pick: totalLive ? (total.bet_side ?? null) : null,
          tier: total.tier ?? null,
        }
      : null,
    tiers:
      "bet = 8+ points of disagreement (54-56% at the closing line over six seasons); lean = 6+ or a bet downgraded because a signal opposes it; pass / warmup / no_line = no model bet.",
  };
}

/** nba_slate_flags for the date joined to nba_signal_defs, projected to a compact shape. */
async function fetchNbaFlags(
  client: SupabaseLikeClient,
  games: Record<string, unknown>[],
  date: string,
): Promise<Map<string, Record<string, unknown>[]>> {
  const result = new Map<string, Record<string, unknown>[]>();
  try {
    const [{ data: flags }, { data: defs }] = await Promise.all([
      client
        .from("nba_slate_flags")
        .select(
          "game_id, game_date, game, signal_key, market, side, tier, conviction, line, bet_team, bet_direction, bet_line, grade_line, trigger_text, record_text",
        )
        .eq("game_date", date),
      client.from("nba_signal_defs").select("signal_key, display_name, one_liner, bet_direction, record_text, tier"),
    ]);
    const defMap = new Map<string, Record<string, unknown>>();
    for (const d of (defs ?? []) as Record<string, unknown>[]) defMap.set(String(d.signal_key), d);
    const byAbbr = new Map<string, Record<string, unknown>[]>();
    for (const f of (flags ?? []) as Record<string, unknown>[]) {
      const def = defMap.get(String(f.signal_key));
      const item = {
        signal_key: f.signal_key,
        name: def?.display_name ?? f.signal_key,
        market: f.market,
        side: f.side,
        line: f.line,
        grade_line: f.grade_line,
        conviction: f.conviction,
        tier: f.tier,
        trigger: f.trigger_text ?? def?.one_liner ?? null,
        bet_direction: def?.bet_direction ?? f.bet_direction ?? null,
        record: f.record_text ?? def?.record_text ?? null,
      };
      const gid = f.game_id != null ? String(f.game_id) : "";
      const parts = String(f.game ?? "").split("@");
      const key = parts.length === 2 ? nbaAbbrKey(f.game_date, parts[1].trim(), parts[0].trim()) : "";
      const list = (gid && result.get(gid)) || (key && byAbbr.get(key)) || [];
      list.push(item);
      if (gid) result.set(gid, list);
      if (key) byAbbr.set(key, list);
    }
    for (const g of games) {
      const gid = String(g.game_id ?? "");
      if (!gid || result.has(gid)) continue;
      const list = byAbbr.get(nbaAbbrKey(g.game_date, g.home_abbr, g.away_abbr));
      if (list) result.set(gid, list);
    }
  } catch {
    /* non-critical */
  }
  return result;
}

/** home_win_prob from nba_predictions (latest run_id) — Phi(originator margin / 14.2), written by nba_model_nightly.py. */
async function fetchNbaWinProb(
  client: SupabaseLikeClient,
  gameIds: unknown[],
): Promise<Map<unknown, Record<string, unknown>>> {
  const result = new Map<unknown, Record<string, unknown>>();
  if (gameIds.length === 0) return result;
  try {
    const { data: latestRun } = await client
      .from("nba_predictions")
      .select("run_id, as_of_ts_utc")
      .order("as_of_ts_utc", { ascending: false })
      .limit(1)
      .maybeSingle();
    if (!latestRun) return result;
    const { data: preds } = await client
      .from("nba_predictions")
      .select("game_id, home_win_prob, away_win_prob, run_id")
      .eq("run_id", (latestRun as Record<string, unknown>).run_id)
      .in("game_id", gameIds);
    for (const pred of preds ?? []) result.set(pred.game_id, pred);
  } catch {
    /* non-critical */
  }
  return result;
}

async function fetchNbaInjuries(
  client: SupabaseLikeClient,
  teams: string[],
  date: string,
): Promise<Map<string, unknown[]>> {
  const result = new Map<string, unknown[]>();
  if (teams.length === 0) return result;
  try {
    const { data } = await client
      .from("nba_injury_report")
      .select("player_name, avg_pie_season, status, team_name, game_date_et, bucket")
      .in("team_name", teams)
      .eq("game_date_et", date)
      .eq("bucket", "current");
    for (const row of data ?? []) {
      const key = String(row.team_name ?? "").toLowerCase();
      if (!result.has(key)) result.set(key, []);
      result.get(key)!.push({
        player: row.player_name,
        status: row.status,
        impact: row.avg_pie_season,
      });
    }
  } catch {
    /* non-critical */
  }
  return result;
}

async function fetchSituational(
  client: SupabaseLikeClient,
  table: string,
  gameIds: string[],
): Promise<Map<string, unknown>> {
  const result = new Map<string, { away: unknown; home: unknown }>();
  if (gameIds.length === 0) return result;
  try {
    const { data } = await client.from(table).select("*").in("game_id", gameIds);
    for (const row of data ?? []) {
      const gid = String(row.game_id ?? "");
      if (!result.has(gid)) result.set(gid, { away: null, home: null });
      const entry = result.get(gid)!;
      if (row.team_side === "away") entry.away = row;
      else if (row.team_side === "home") entry.home = row;
    }
  } catch {
    /* non-critical */
  }
  return result;
}


// ---- NCAAB -----------------------------------------------------------------

async function getNcaab(ctx: ToolContext, date: string, team?: string) {
  const cfb = ctx.cfb;
  const { data: rows, error } = await cfb
    .from("v_cbb_input_values")
    .select("*")
    .eq("game_date_et", date);
  if (error) throw new Error(`NCAAB input values query failed: ${error.message}`);
  if (!rows || rows.length === 0) return { games: [], message: `No NCAAB games found for ${date}` };

  const filtered = teamFilter(rows, team, "away_team", "home_team");
  if (team && filtered.length === 0) {
    return { games: [], message: `No NCAAB games found matching "${team}" on ${date}` };
  }

  const gameIds = filtered.map((g) => g.game_id).filter(Boolean);
  const predictionsMap = await fetchNcaabPredictions(cfb, gameIds);

  const games = filtered.map((game) => {
    const preds = predictionsMap.get(game.game_id) ?? null;
    return {
      game_id: game.game_id,
      matchup: `${game.away_team} @ ${game.home_team}`,
      away_team: game.away_team,
      home_team: game.home_team,
      game_date: game.game_date_et,
      game_time: game.tipoff_time_et,
      team_stats: {
        away: {
          adj_offense: game.away_adj_offense,
          adj_defense: game.away_adj_defense,
          adj_pace: game.away_adj_pace,
          adj_offense_trend_l3: game.away_adj_offense_trend_l3 ?? null,
          adj_defense_trend_l3: game.away_adj_defense_trend_l3 ?? null,
        },
        home: {
          adj_offense: game.home_adj_offense,
          adj_defense: game.home_adj_defense,
          adj_pace: game.home_adj_pace,
          adj_offense_trend_l3: game.home_adj_offense_trend_l3 ?? null,
          adj_defense_trend_l3: game.home_adj_defense_trend_l3 ?? null,
        },
      },
      rankings: {
        away_ranking: game.away_ranking,
        home_ranking: game.home_ranking,
        away_seed: game.away_seed,
        home_seed: game.home_seed,
      },
      context: {
        conference_game: game.conference_game,
        neutral_site: game.neutral_site,
      },
      // v_cbb_input_values column names: spread (home), homeMoneyline/awayMoneyline, over_under,
      // h1_spread/h1_total/h1_*_moneyline, home_team_total/away_team_total. The view carries no
      // ATS/over trends for college. Lines are The Odds API's best available book (DK first).
      vegas_lines: {
        spread: `${game.home_team} ${fmtSpread(game.spread)}`,
        moneyline: `${game.away_team} ${fmtML(game.awayMoneyline)} / ${game.home_team} ${fmtML(game.homeMoneyline)}`,
        total: numOrNull(game.over_under),
        first_half:
          game.h1_spread != null || game.h1_total != null
            ? {
                spread: `${game.home_team} ${fmtSpread(game.h1_spread)}`,
                total: numOrNull(game.h1_total),
                moneyline: `${game.away_team} ${fmtML(game.h1_away_moneyline)} / ${game.home_team} ${fmtML(game.h1_home_moneyline)}`,
              }
            : null,
        team_totals:
          game.home_team_total != null || game.away_team_total != null
            ? { home: numOrNull(game.home_team_total), away: numOrNull(game.away_team_total) }
            : null,
      },
      model_predictions: preds ? ncaabModelBlock(preds, numOrNull(game.spread), numOrNull(game.over_under)) : null,
    };
  });

  return { sport: "ncaab", games, date, count: games.length };
}

function round2(n: number): number {
  return Math.round(n * 100) / 100;
}

/**
 * The college originator model's row for one game, shaped for the assistant. Fair lines are the
 * model's own (no market input); the edges are quoted so a reader never has to work out the sign:
 * `edge_home_pts` > 0 means the model rates the HOME side better than the market line by that many
 * points, `edge_total_pts` > 0 means the model projects MORE points than the posted total.
 */
function ncaabModelBlock(
  preds: Record<string, unknown>,
  homeSpread: number | null,
  total: number | null,
): Record<string, unknown> {
  const fairHome = numOrNull(preds.model_fair_home_spread);
  const predTotal = numOrNull(preds.pred_total_points);
  return {
    model_version: preds.model_version ?? null,
    as_of: preds.as_of_ts_utc ?? null,
    home_win_prob: numOrNull(preds.home_win_prob),
    away_win_prob: numOrNull(preds.away_win_prob),
    pred_home_margin: numOrNull(preds.pred_home_margin),
    pred_total_points: predTotal,
    home_score_pred: numOrNull(preds.home_score_pred),
    away_score_pred: numOrNull(preds.away_score_pred),
    model_fair_home_spread: fairHome,
    model_fair_away_spread: numOrNull(preds.model_fair_away_spread),
    model_fair_home_moneyline: numOrNull(preds.model_fair_home_moneyline),
    model_fair_away_moneyline: numOrNull(preds.model_fair_away_moneyline),
    // line - fair: both are home spreads, so a fair -10 against a posted -7 is +3 for the home side
    edge_home_pts: homeSpread != null && fairHome != null ? round2(homeSpread - fairHome) : null,
    edge_total_pts: total != null && predTotal != null ? round2(predTotal - total) : null,
    line_at_prediction: {
      home_spread: numOrNull(preds.vegas_home_spread),
      total: numOrNull(preds.vegas_total),
    },
  };
}

/**
 * Latest prediction PER GAME. ncaab_predictions keeps every pass (four a day) and a tipped game is
 * never re-predicted, so "the newest run" misses any game that tipped before that pass; and run_id
 * is a random uuid, so ordering by it picked an arbitrary run (this tool returned null predictions
 * for every college game from the 2026-27 tip until 2026-11-10). Order by as_of_ts_utc instead and
 * keep the first row seen for each game.
 */
async function fetchNcaabPredictions(
  client: SupabaseLikeClient,
  gameIds: unknown[],
): Promise<Map<unknown, Record<string, unknown>>> {
  const result = new Map<unknown, Record<string, unknown>>();
  if (gameIds.length === 0) return result;
  try {
    const { data: preds } = await client
      .from("ncaab_predictions")
      .select(
        "game_id, as_of_ts_utc, model_version, home_win_prob, away_win_prob, pred_home_margin, pred_total_points, " +
          "home_score_pred, away_score_pred, model_fair_home_spread, model_fair_away_spread, " +
          "model_fair_home_moneyline, model_fair_away_moneyline, vegas_home_spread, vegas_total",
      )
      .in("game_id", gameIds)
      .order("as_of_ts_utc", { ascending: false })
      .limit(gameIds.length * 12);
    for (const row of preds ?? []) {
      if (!result.has(row.game_id)) result.set(row.game_id, row);
    }
  } catch {
    /* non-critical */
  }
  return result;
}

// ---- MLB -------------------------------------------------------------------

interface BreakdownRow {
  bet_type: string;
  breakdown_type: string;
  breakdown_value: string;
  games: number;
  wins: number;
  losses: number;
  win_pct: number;
  roi_pct: number;
}

async function getMlb(ctx: ToolContext, date: string, team?: string) {
  const cfb = ctx.cfb;

  let games: Record<string, unknown>[] = [];
  const { data: strictGames, error: slateError } = await cfb
    .from("mlb_games_today")
    .select("*")
    .eq("official_date", date)
    .or("is_active.eq.true,is_active.is.null")
    .or("is_completed.eq.false,is_completed.is.null")
    .order("game_time_et", { ascending: true });
  if (ctx.strictReads && slateError) throw Error(`MLB slate failed: ${slateError.message}`);
  games = strictGames ?? [];
  if (ctx.strictReads) games = games.filter(g => g.is_postponed !== true && g.is_completed !== true);
  if (games.length === 0) {
    const { data: relaxed, error: relaxedError } = await cfb
      .from("mlb_games_today")
      .select("*")
      .eq("official_date", date)
      .order("game_time_et", { ascending: true });
    if (ctx.strictReads && relaxedError) throw Error(`MLB slate failed: ${relaxedError.message}`);
    games = (relaxed ?? []).filter(
      (g) => g.is_postponed !== true && g.is_completed !== true,
    );
  }
  if (games.length === 0) return { games: [], message: `No MLB games found for ${date}` };

  if (team) {
    const t = team.toLowerCase();
    games = games.filter(
      (g) =>
        String(g.away_team_name ?? "").toLowerCase().includes(t) ||
        String(g.home_team_name ?? "").toLowerCase().includes(t),
    );
    if (games.length === 0) {
      return { games: [], message: `No MLB games found matching "${team}" on ${date}` };
    }
  }

  // Game signals, keyed by integer game_pk.
  const gamePks = games.map((g) => g.game_pk).filter(Boolean);
  const signalsByPk = new Map<string, Record<string, unknown>>();
  if (gamePks.length > 0) {
    try {
      const { data } = await cfb
        .from("mlb_game_signals")
        .select("game_pk, home_signals, away_signals, game_signals")
        .in("game_pk", gamePks);
      for (const row of data ?? []) {
        signalsByPk.set(String(Math.trunc(Number(row.game_pk))), row);
      }
    } catch {
      /* non-critical */
    }
  }

  // Full breakdown-accuracy pull (~76 rows): DOW + team model accuracy per bet type.
  const bdMap = new Map<string, BreakdownRow>();
  try {
    const { data: bdRows } = await cfb
      .from("mlb_model_breakdown_accuracy")
      .select("bet_type, breakdown_type, breakdown_value, games, wins, losses, win_pct, roi_pct");
    for (const r of (bdRows ?? []) as unknown as BreakdownRow[]) {
      bdMap.set(`${r.bet_type}|${r.breakdown_type}|${r.breakdown_value}`, r);
    }
  } catch {
    /* non-critical */
  }

  // team_id → abbr (ARI→AZ, OAK→ATH to match mlb_game_log).
  const teamAbbrById = new Map<number, string>();
  try {
    const { data: teamRows } = await cfb.from("mlb_team_mapping").select("mlb_api_id, team");
    for (const t of (teamRows ?? []) as { mlb_api_id: number; team: string }[]) {
      const abbr = t.team === "ARI" ? "AZ" : t.team === "OAK" ? "ATH" : t.team;
      teamAbbrById.set(t.mlb_api_id, abbr);
    }
  } catch {
    /* non-critical */
  }

  const dowFromDate = (d: unknown): string | null => {
    if (!d) return null;
    const date = new Date(`${d}T12:00:00Z`);
    return ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"][date.getUTCDay()];
  };
  const lookupBD = (bet: string, type: string, val: string | null) => {
    if (!val) return null;
    const r = bdMap.get(`${bet}|${type}|${val}`);
    return r
      ? { games: r.games, record: `${r.wins}-${r.losses}`, win_pct: r.win_pct, roi_pct: r.roi_pct }
      : null;
  };

  const formatted = games.map((game) => {
    const pk = String(Math.trunc(Number(game.game_pk)));
    const signals = signalsByPk.get(pk);
    const dow = dowFromDate(game.official_date);
    const homeAbbr = teamAbbrById.get(game.home_team_id as number) ?? null;
    const awayAbbr = teamAbbrById.get(game.away_team_id as number) ?? null;

    const homeEdge = (game.home_ml_edge_pct as number) ?? -1;
    const awayEdge = (game.away_ml_edge_pct as number) ?? -1;
    const mlPickAbbr =
      homeEdge >= awayEdge && ((game.home_ml_edge_pct as number) ?? 0) > 0
        ? homeAbbr
        : ((game.away_ml_edge_pct as number) ?? 0) > 0
          ? awayAbbr
          : null;
    const f5HomeEdge = (game.f5_home_ml_edge_pct as number) ?? -1;
    const f5AwayEdge = (game.f5_away_ml_edge_pct as number) ?? -1;
    const f5MlPickAbbr =
      f5HomeEdge >= f5AwayEdge && ((game.f5_home_ml_edge_pct as number) ?? 0) > 0
        ? homeAbbr
        : ((game.f5_away_ml_edge_pct as number) ?? 0) > 0
          ? awayAbbr
          : null;

    return {
      game_id: pk,
      matchup: `${game.away_team_name} @ ${game.home_team_name}`,
      away_team: game.away_team_name,
      home_team: game.home_team_name,
      game_date: game.official_date,
      game_time: game.game_time_et,
      status: game.status,
      starting_pitchers: {
        away: { name: game.away_sp_name || "TBD", confirmed: game.away_sp_confirmed ?? false },
        home: { name: game.home_sp_name || "TBD", confirmed: game.home_sp_confirmed ?? false },
      },
      vegas_lines: {
        spread: `${game.away_team_name} ${fmtSpread(game.away_spread)} / ${game.home_team_name} ${fmtSpread(game.home_spread)}`,
        moneyline: `${game.away_team_name} ${fmtML(game.away_ml)} / ${game.home_team_name} ${fmtML(game.home_ml)}`,
        total: game.total_line,
      },
      model_predictions: {
        ml_home_win_prob: game.ml_home_win_prob,
        ml_away_win_prob: game.ml_away_win_prob,
        home_ml_edge_pct: game.home_ml_edge_pct,
        away_ml_edge_pct: game.away_ml_edge_pct,
        ou_direction: game.ou_direction,
        ou_edge: game.ou_edge,
        ou_fair_total: game.ou_fair_total,
        is_final_prediction: game.is_final_prediction,
      },
      weather: {
        temperature_f: game.temperature_f,
        wind_speed_mph: game.wind_speed_mph,
        wind_direction: game.wind_direction,
        sky: game.sky,
      },
      signal_strength: {
        home_ml_strong_signal: game.home_ml_strong_signal ?? false,
        away_ml_strong_signal: game.away_ml_strong_signal ?? false,
        ou_strong_signal: game.ou_strong_signal ?? false,
        ou_moderate_signal: game.ou_moderate_signal ?? false,
        weather_confirmed: game.weather_confirmed ?? false,
      },
      signals: signals
        ? {
            game: parseSignals(signals.game_signals),
            home: parseSignals(signals.home_signals),
            away: parseSignals(signals.away_signals),
          }
        : null,
      breakdown_context: {
        day_of_week: dow,
        dow_accuracy: {
          full_ml: lookupBD("full_ml", "dow", dow),
          full_ou: lookupBD("full_ou", "dow", dow),
          f5_ml: lookupBD("f5_ml", "dow", dow),
          f5_ou: lookupBD("f5_ou", "dow", dow),
        },
        team_accuracy: {
          full_ml_pick_team: mlPickAbbr,
          full_ml: lookupBD("full_ml", "team", mlPickAbbr),
          full_ou_home: lookupBD("full_ou", "team", homeAbbr),
          full_ou_away: lookupBD("full_ou", "team", awayAbbr),
          f5_ml_pick_team: f5MlPickAbbr,
          f5_ml: lookupBD("f5_ml", "team", f5MlPickAbbr),
          f5_ou_home: lookupBD("f5_ou", "team", homeAbbr),
          f5_ou_away: lookupBD("f5_ou", "team", awayAbbr),
        },
      },
    };
  });

  return { sport: "mlb", games: formatted, date, count: formatted.length };
}

// ---- signal parsing --------------------------------------------------------

function parseSignals(raw: unknown): string[] {
  if (!raw) return [];
  const arr = Array.isArray(raw) ? raw : [];
  return arr
    .map((s: unknown) => {
      if (typeof s === "string") {
        try {
          return (JSON.parse(s) as { message?: string }).message || s;
        } catch {
          return s;
        }
      }
      if (s && typeof s === "object") return (s as { message?: string }).message || "";
      return "";
    })
    .filter(Boolean) as string[];
}
