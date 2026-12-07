// V3 read tools — projections over the cached formatted games (no DB query) +
// two query tools (editor picks, props). The terminal write tool (submit_picks)
// lives in submitPicks.ts and is routed by the loop, not here.

import { compactDeepFetch } from "../compactDeepFetch";
import type { ToolDef } from "../types";
import type { SteeringProfile } from "../deriveSteeringProfile";
import { type AgentGenContext, markGrounded, recordFacts, type Sport } from "./context";

// A grounds:"all" deep fetch makes the game bettable on every market it surfaces.
// team_total rides the same lines/model groups (vegas_lines.team_totals +
// model_predictions.team_totals), so any grounds:"all" tool grounds it too —
// notably get_team_totals, get_market_odds, get_game_data. (h1 bets need no extra
// entry: they reuse spread/moneyline/total, which are grounded here; the submit
// gate keys on bet_type, not period.) team_total markets only exist for NFL/CFB,
// where these tools fire — other sports never carry a team-total line to stake.
const ALL_BET_TYPES = ["spread", "moneyline", "total", "team_total"];

interface DeepToolDef {
  groups: string[]; // formatted-game keys this tool projects (first present wins per group)
  sports: Sport[];
  grounds: "all" | "none"; // 'all' → game becomes bettable for any bet type
  desc: string;
  /** Optional: project only this nested sub-key of each group (e.g. "first_half"
   *  inside vegas_lines/model_predictions). Lets one period get its own focused tool. */
  subkey?: string;
}

/** Deep projection tools. Each returns the named group(s) from the cached game.
 *  NFL/CFB and MLB/NBA/NCAAB all share the same group keys (vegas_lines,
 *  model_predictions, h2h_recent, …); the rewritten NFL/CFB builder adds
 *  conviction/signals/props on top. projectGroups only emits keys present on the
 *  cached game, so a group listed for a sport that lacks it is simply skipped. */
const DEEP_TOOLS: Record<string, DeepToolDef> = {
  get_game_data: { groups: ["vegas_lines", "model_predictions", "conviction", "signals", "signals_brief", "props", "weather", "public_betting", "team_stats", "trends", "injuries", "situational_trends", "prediction_accuracy", "accuracy_signals", "perfect_storm", "starting_pitchers", "h2h_recent", "line_movement", "polymarket", "coaches", "referee"], sports: ["nfl", "cfb", "nba", "ncaab", "mlb"], grounds: "all", desc: "Full data for a game: lines, model, conviction, signals, and all available context." },
  get_model_predictions: { groups: ["model_predictions", "prediction_accuracy", "accuracy_signals"], sports: ["nfl", "cfb", "nba", "ncaab", "mlb"], grounds: "all", desc: "Model win/cover/total probabilities and edges." },
  get_market_odds: { groups: ["vegas_lines"], sports: ["nfl", "cfb", "nba", "ncaab", "mlb"], grounds: "all", desc: "Vegas lines / odds (NFL/CFB incl. team-total + 1H markets; NBA/NCAAB incl. first_half spread + total; MLB incl. F5 + runline)." },
  get_public_betting: { groups: ["public_betting"], sports: ["nba", "ncaab", "nfl", "cfb"], grounds: "none", desc: "Action Network public betting: % of TICKETS and % of MONEY on each side for the spread, total and moneyline, with a one-line read per market. The graded read is DIVERGENCE on the total — when the ticket majority and the money majority disagree, the money side has been the better side (a tiebreaker toward the money, not a bet on its own). Agreement is not a signal; a popular side is not a fade. Null when the board has no usable split for the game." },
  get_weather: { groups: ["weather"], sports: ["nfl", "cfb", "mlb"], grounds: "none", desc: "Game-time weather." },
  get_team_ratings: { groups: ["team_stats"], sports: ["nba", "ncaab"], grounds: "none", desc: "Adjusted off/def/pace ratings (+ rankings for NCAAB)." },
  get_recent_form: { groups: ["trends", "team_stats"], sports: ["nba"], grounds: "none", desc: "Recent form / L3-L5 trends." },
  get_ats_trends: { groups: ["trends"], sports: ["nba", "ncaab", "nfl", "cfb"], grounds: "none", desc: "ATS and O/U trend percentages. NFL/CFB: SEASON-TO-DATE team records only (ATS, O/U, team-total, 1H) — early in the season these can be 0-0; do not treat an empty record as a signal." },
  get_injuries: { groups: ["injuries"], sports: ["nba", "ncaab", "nfl"], grounds: "none", desc: "Injury report with player impact. For NCAAB: the covers.com report (Out / Doubtful / Questionable with the injury and a note) — null when neither team has a listed player. For NFL: each team's injury digest (QB status, starters out, severity score, key-position counts) plus the notable Out/Doubtful/Questionable players." },
  get_situational_trends: { groups: ["situational_trends"], sports: ["nba", "ncaab"], grounds: "none", desc: "Situational splits for the matchup." },
  get_h2h_history: { groups: ["h2h_recent"], sports: ["nfl", "cfb"], grounds: "none", desc: "Cross-season head-to-head record vs this exact opponent (SU/ATS/O-U in recent meetings)." },
  get_coach_trends: { groups: ["coaches"], sports: ["nfl", "cfb"], grounds: "none", desc: "Both head coaches' career market tendencies: ATS/O-U/1H home-away splits over their last 5/10/15 games, career sample size, and the coach's record vs this opponent. Career-window data by design (coaches persist across seasons)." },
  get_referee_trends: { groups: ["referee"], sports: ["nfl"], grounds: "none", desc: "The assigned referee's historical market tendencies: O/U and ATS home-away splits over their last 5/10/15 games plus career sample. Useful for totals (penalty-heavy vs let-them-play crews)." },
  get_prediction_accuracy: { groups: ["prediction_accuracy", "accuracy_signals"], sports: ["nfl", "cfb", "nba", "ncaab", "mlb"], grounds: "none", desc: "Historical model accuracy buckets for this matchup." },
  get_mlb_perfect_storm: { groups: ["perfect_storm", "accuracy_signals"], sports: ["mlb"], grounds: "all", desc: "Perfect Storm tiers + per-bet-type accuracy buckets (DOW/team/edge)." },
  get_mlb_statcast_signals: { groups: ["signals"], sports: ["mlb"], grounds: "none", desc: "Statcast / pitcher / bullpen signal messages." },
  get_polymarket: { groups: ["polymarket"], sports: ["nfl", "cfb", "nba", "ncaab", "mlb"], grounds: "none", desc: "Polymarket prediction-market prices." },
  // get_props is dispatched by name (runProps) so it can populate
  // ctx.bettableProps, but it lives in DEEP_TOOLS so it's advertised + sport-gated
  // + budgeted like the other deep fetches. grounds:"all" → bettable props ground.
  get_props: { groups: ["props"], sports: ["nfl", "nba"], grounds: "all", desc: "Signal-backed player props (only props with a validated signal are bettable) with L3/L5/L10 form. NFL: the Fantasy-Points prop model's projection (fp_model_pred / fp_model_fires = clears its validated threshold) and the Player Prop Report's read where one exists (report_read with report_tells_for/against counts and the tells). NBA: rows from the NBA props board whose rule flag fired (cold player with a raised line; the player's points record with tonight's crew chief), each with the rule's back-test and this season's record in `signals`; bet the side the rule names. Every bettable prop carries bettable_direction — the side its signal bets. That is the ONLY side you may submit (prop_direction must equal it; the other side is rejected as prop_wrong_side). Never fade a signal: if you disagree with its side, skip the prop." },
  get_top_props: { groups: ["props"], sports: ["nfl"], grounds: "all", desc: "The week's RANKED prop shortlist across the slate (or given games): tier A = a validated model cell fired (bet these first), tier B = big model edge, context only. Rows also carry the FP model projection and the Prop Report read. Pass no game_ids for the whole slate." },

  // ── Slate-model + validated-signal tools (NFL/CFB since launch; NBA/NCAAB since 2026-11-16) ──
  get_signals: { groups: ["signals", "signals_brief", "signals_excluded"], sports: ["nfl", "cfb", "nba", "ncaab"], grounds: "all", desc: "Validated betting signals firing on this game — each with its stance (the side/market/period it triggers), tier, and TWO distinct records as flat fields (do not conflate): season_record / season_hit_rate / season_roi = THIS season's live record, and backtest_record (or validated_hit) = the validated back-test; record_brief states both in one line. Rank signals by the season record first (30+ bets and winning = strongest), the back-test second. These are proven SPOT triggers, not model output: a firing signal makes the game bettable on ITS side only — bet exactly `side` (bet_team / bet_direction / bet_line) on `market`, and if `period` is 'h1' submit the pick with period \"h1\" and the 1H line (NBA/NCAAB 1H spread signals ARE stakeable). Never bet the opposite side of a firing signal. `bettable` is the gate: true = you may stake it (active tier, or a tracking signal whose live season record is winning with a validated back-test); false = context only, with bettable_note saying why (no live record yet / not yet winning / LOSING THIS SEASON). NBA/NCAAB: `trigger` says why it fired in plain language; the model's own flags (nba_originator_*, ncaab_originator_*) ARE the model — do not count them twice against model_predictions." },
  get_conviction: { groups: ["conviction"], sports: ["nfl", "cfb", "nba", "ncaab"], grounds: "none", desc: "Our conviction read for the game: conviction tier, stake units, and the mammoth flag (the 3-unit, highest-confidence plays where the model + signals align)." },
  get_full_game: { groups: ["vegas_lines", "model_predictions"], subkey: "full_game", sports: ["nfl", "cfb"], grounds: "all", desc: "Full-game model + lines: spread cover prob, predicted margin/total, spread + total edges, predicted scores, and the model's pick + tier." },
  get_first_half: { groups: ["vegas_lines", "model_predictions"], subkey: "first_half", sports: ["nfl", "cfb", "nba", "ncaab"], grounds: "all", desc: "First-half (1H) model + 1H lines. NFL/CFB: 1H predicted margin/total, edges, cover-tilt, picks (the vaulted 1H model). NBA/NCAAB: the originator's first-half spread/total vs the 1H line with the gap and tier — the college 1H SPREAD bet band is 58.8% this season and the NBA 1H spread flag 21-16; a 1H pick is submitted with period \"h1\" and the 1H line, e.g. \"Pelicans 1H +2.5\". 1H totals are display-only in basketball." },
  get_team_totals: { groups: ["vegas_lines", "model_predictions"], subkey: "team_totals", sports: ["nfl", "cfb"], grounds: "all", desc: "Team-totals model + lines: each team's predicted points, the TT edges + picks, and over/under prices." },
};

/** Tools the loop should charge against the deep-fetch budget.
 *  get_prop_player_page is player-keyed (not a cached-game projection) so it
 *  lives outside DEEP_TOOLS, but it hits the DB per call → budget it like one. */
export const DEEP_TOOL_NAMES = new Set([...Object.keys(DEEP_TOOLS), "get_prop_player_page"]);

function projectGroups(fg: Record<string, unknown>, groups: string[], subkey?: string): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  for (const g of groups) {
    const v = fg[g];
    if (v == null) continue;
    out[g] = subkey ? ((v as Record<string, unknown>)[subkey] ?? null) : v;
  }
  return out;
}

export interface ReadToolResult {
  content: string;
  ok: boolean;
  summary: string;
}

/** Execute a read/query tool. Mutates ctx ledger (grounding + facts). */
export async function runReadTool(
  name: string,
  args: Record<string, unknown>,
  ctx: AgentGenContext,
): Promise<ReadToolResult> {
  if (name === "get_editor_picks") return runEditorPicks(args, ctx);
  if (name === "get_props") return runProps(args, ctx);
  if (name === "get_top_props") return runTopProps(args, ctx);
  if (name === "get_prop_player_page") return runPropPlayerPage(args, ctx);

  const def = DEEP_TOOLS[name];
  if (!def) return { content: JSON.stringify({ error: `unknown tool: ${name}` }), ok: false, summary: "unknown tool" };

  const gameIds = Array.isArray(args.game_ids) ? args.game_ids.map(String) : [];
  if (gameIds.length === 0) return { content: JSON.stringify({ error: "game_ids is required (from the slate)" }), ok: false, summary: "no game_ids" };

  const results: Record<string, unknown>[] = [];
  for (const id of gameIds) {
    const loaded = ctx.games.get(id);
    if (!loaded) { results.push({ game_id: id, error: "not_in_slate" }); continue; }
    if (!def.sports.includes(loaded.sport)) { results.push({ game_id: id, applicable: false, note: `${name} not available for ${loaded.sport}` }); continue; }
    const data = projectGroups(loaded.fg, def.groups, def.subkey);
    results.push({ game_id: id, matchup: loaded.fg.matchup, ...data });
    recordFacts(ctx, id, data);
    if (def.grounds === "all") for (const bt of ALL_BET_TYPES) markGrounded(ctx, id, bt);
  }

  return {
    content: compactDeepFetch(name, { tool: name, games: results }),
    ok: true,
    summary: `${name}: ${results.length} game(s)`,
  };
}

/** Build the bettable-prop ledger key. MUST stay byte-identical to the key the
 *  submit tool checks and to the format documented in context.ts:
 *  `${player_name.toLowerCase()}::${market}::${line}` (line = close_line). */
export function propKey(playerName: unknown, market: unknown, line: unknown): string {
  return `${String(playerName ?? "").toLowerCase()}::${String(market ?? "")}::${String(line ?? "")}`;
}

/** The side a bettable prop's signal bets, as the formatters put it on the row (`bettable_direction`). */
function propDir(p: Record<string, unknown>): string | null {
  const d = String(p.bettable_direction ?? "").toLowerCase();
  return d === "over" || d === "under" ? d : null;
}

/** The week's ranked prop shortlist. Slate-wide by default (no game_ids -> every loaded
 *  NFL game); ranked rows only, ordered by rank_pos (tier A block first). Registers the
 *  returned props as bettable + fills propMeta exactly like get_props, so an agent can go
 *  straight from shortlist to submit. */
function runTopProps(args: Record<string, unknown>, ctx: AgentGenContext): ReadToolResult {
  const requested = Array.isArray(args.game_ids) && args.game_ids.length > 0
    ? args.game_ids.map(String)
    : [...ctx.games.keys()];
  const market = args.market != null ? String(args.market) : null;
  const limit = Math.min(Math.max(Number(args.limit) || 15, 1), 40);

  const rows: Record<string, unknown>[] = [];
  for (const id of requested) {
    const loaded = ctx.games.get(id);
    if (!loaded || loaded.sport !== "nfl") continue;
    const props = Array.isArray(loaded.fg.props) ? (loaded.fg.props as Record<string, unknown>[]) : [];
    for (const p of props) {
      if (p.rank_tier == null || p.rank_pos == null) continue;
      if (market && String(p.market) !== market) continue;
      rows.push({ game_id: id, matchup: loaded.fg.matchup, ...p });
    }
  }
  rows.sort((a, b) => Number(a.rank_pos) - Number(b.rank_pos));
  const top = rows.slice(0, limit);

  // Register bettable + propMeta so shortlist -> submit works without a get_props hop.
  for (const p of top) {
    const id = String(p.game_id);
    if (p.is_bettable !== true) continue;
    let bettable = ctx.bettableProps.get(id);
    let meta = ctx.propMeta.get(id);
    if (!bettable) { bettable = new Set<string>(); ctx.bettableProps.set(id, bettable); }
    if (!meta) { meta = new Map(); ctx.propMeta.set(id, meta); }
    const pk = propKey(p.player_name, p.market, p.line);
    bettable.add(pk);
    meta.set(pk, { team: String(p.team ?? ""), position: String(p.position ?? ""), direction: propDir(p) });
    for (const bt of ALL_BET_TYPES) markGrounded(ctx, id, bt);
  }

  const nA = top.filter((p) => p.rank_tier === "A-validated").length;
  return {
    content: compactDeepFetch("get_top_props", {
      tool: "get_top_props",
      discipline: "Tier A props carry a validated, backtested cell — prefer them over a bigger raw edge in tier B. Tier B is context, not a bet signal.",
      n_returned: top.length, n_tier_a: nA, props: top,
    }),
    ok: true,
    summary: `get_top_props: ${top.length} ranked (${nA} validated)`,
  };
}

/** get_props — project each game's `props` array and register every bettable prop
 *  (is_bettable === true) in ctx.bettableProps so the submit tool can gate prop bets.
 *  NFL-only (DEEP_TOOLS.get_props.sports). */
function runProps(args: Record<string, unknown>, ctx: AgentGenContext): ReadToolResult {
  const def = DEEP_TOOLS.get_props;
  const gameIds = Array.isArray(args.game_ids) ? args.game_ids.map(String) : [];
  if (gameIds.length === 0) return { content: JSON.stringify({ error: "game_ids is required (from the slate)" }), ok: false, summary: "no game_ids" };

  const results: Record<string, unknown>[] = [];
  for (const id of gameIds) {
    const loaded = ctx.games.get(id);
    if (!loaded) { results.push({ game_id: id, error: "not_in_slate" }); continue; }
    if (!def.sports.includes(loaded.sport)) { results.push({ game_id: id, applicable: false, note: `get_props not available for ${loaded.sport}` }); continue; }

    const props = Array.isArray(loaded.fg.props) ? (loaded.fg.props as Record<string, unknown>[]) : [];
    // Return ONLY signal-backed (bettable) props. A game carries 70+ props but only a handful
    // are flagged; returning all of them lets compaction (MAX_ARRAY=12) silently drop the flagged
    // ones (incl. the volume markets) before the model sees them. The tool IS "signal-backed
    // props," and submit gates on bettable anyway, so surface exactly those.
    const bettableProps = props.filter((p) => p.is_bettable === true);
    results.push({ game_id: id, matchup: loaded.fg.matchup,
      n_props_total: props.length, n_signal_props: bettableProps.length, props: bettableProps });
    recordFacts(ctx, id, { props: bettableProps });

    // Register bettable props (signal-backed) so submit can gate prop bets.
    let bettable = ctx.bettableProps.get(id);
    let meta = ctx.propMeta.get(id);
    for (const p of bettableProps) {
      if (!bettable) { bettable = new Set<string>(); ctx.bettableProps.set(id, bettable); }
      if (!meta) { meta = new Map(); ctx.propMeta.set(id, meta); }
      const pk = propKey(p.player_name, p.market, p.line);
      bettable.add(pk);
      meta.set(pk, { team: String((p as Record<string, unknown>).team ?? ""), position: String(p.position ?? ""), direction: propDir(p as Record<string, unknown>) });
    }
    // grounds:"all" — a deep prop fetch grounds the game for any bet type.
    for (const bt of ALL_BET_TYPES) markGrounded(ctx, id, bt);
  }

  return {
    content: compactDeepFetch("get_props", { tool: "get_props", games: results }),
    ok: true,
    summary: `get_props: ${results.length} game(s)`,
  };
}

/** fp_cards carries ~19,000 chars per player — 3.5x this tool's whole 1-player compaction
 *  budget — so handing it over raw gets it pruned to rubble at depth. Select the families that
 *  bear on the markets this player actually has, and drop `fp_cards.scheme` outright: at 8.4k it
 *  is the single biggest family and it duplicates the `scheme` COLUMN this tool already hoists. */
const CARD_FAMILIES: Record<string, string[]> = {
  pass: ["baseline", "throw_depth", "efficiency", "trenches"],
  rush: ["baseline", "run_concept", "run_consistency", "role", "trenches"],
  // `routes` is the richest receiving family at ~3.3k and `route_overall` carries the same
  // headline in ~140 chars; a pass-catching back takes BOTH rush and recv, so the full list
  // put the worst case at 13.5k — nearly double a 5-player budget share.
  recv: ["baseline", "coverage", "route_overall", "role", "trenches"],
};
// `situational` (game-script splits) and `redzone` are deliberately out: redzone only bears on
// anytime-TD, which the owner took off the board, and situational duplicates what the agent can
// read from the game's own spread/total. Add them back if TD props return.

function slimPropStats(cards: unknown, markets: unknown): Record<string, unknown> | null {
  if (!cards || typeof cards !== "object") return null;
  const keys = Array.isArray(markets)
    ? markets.map((m) => String((m as Record<string, unknown>)?.key ?? "")).filter(Boolean)
    : [];
  const want = new Set<string>();
  for (const k of keys) {
    if (k.includes("pass")) CARD_FAMILIES.pass.forEach((f) => want.add(f));
    if (k.includes("rush")) CARD_FAMILIES.rush.forEach((f) => want.add(f));
    if (k.includes("reception") || k.includes("receptions") || k.includes("targets")) {
      CARD_FAMILIES.recv.forEach((f) => want.add(f));
    }
  }
  // anytime_td only, or an unmapped market: give the shared context rather than nothing
  if (want.size === 0) ["baseline", "role", "trenches"].forEach((f) => want.add(f));
  const src = cards as Record<string, unknown>;
  const out: Record<string, unknown> = {};
  for (const f of want) if (src[f] !== undefined && src[f] !== null) out[f] = src[f];
  return Object.keys(out).length ? out : null;
}

/** get_prop_player_page — deep dive on an NFL player from nfl_prop_player_pages
 *  (the prop-model page contract on the CFB instance; anon-readable). Serves the
 *  player's prop markets, baseline, advanced stats, scheme-matchup layer, and the
 *  prop MODEL projection bands. Informational only (grounds nothing): bettable
 *  props are still gated exclusively by get_props' is_bettable ledger.
 *  The scheme jsonb's children are hoisted onto the player object and players are
 *  keyed by name at the root — compactDeepFetch prunes objects at depth 5, and the
 *  nested layout would gut player_splits/defense before the model saw them. */
async function runPropPlayerPage(args: Record<string, unknown>, ctx: AgentGenContext): Promise<ReadToolResult> {
  const names = Array.isArray(args.player_names)
    ? args.player_names.map((n) => String(n).trim()).filter(Boolean).slice(0, 5)
    : [];
  if (names.length === 0) {
    return { content: JSON.stringify({ error: "player_names is required (1-5 names as they appear in get_props)" }), ok: false, summary: "no player_names" };
  }

  // The FP-era model lives in its own table, one row per (player, market). Fetch it ONCE for
  // all requested names rather than per player, and key it by player_name because that is what
  // the caller passes. `fires` = cleared the market's validated threshold on 2023-25 priced lines.
  const fpByMarket: Record<string, Record<string, unknown>> = {};
  try {
    const { data: fpRows } = await ctx.cfb
      .from("nfl_prop_model_preds")
      .select("player_name, market, line, pred, edge, threshold, tier, fires")
      .in("player_name", names)
      // ⛔ ORDER BY SEASON FIRST. The `??=` below keeps the first row per (player, market), so
      // ordering on week alone would let a prior season's week 18 outrank the live week 5 the
      // moment this table holds more than one season. It holds only 2026 today, which is exactly
      // how this would have shipped unnoticed and gone wrong next September.
      .order("season", { ascending: false })
      .order("week", { ascending: false })
      .limit(120);
    for (const r of (fpRows ?? []) as Record<string, unknown>[]) {
      const pn = String(r.player_name);
      const mk = String(r.market);
      (fpByMarket[pn] ??= {})[mk] ??= {
        pred: r.pred, edge: r.edge, threshold: r.threshold, tier: r.tier, fires: r.fires === true,
        line_modelled: r.line,
      };
    }
  } catch {
    // a missing FP table must not cost the whole page — the other layers still stand
  }

  const players: Record<string, unknown> = {};
  for (const name of names) {
    try {
      const { data, error } = await ctx.cfb
        .from("nfl_prop_player_pages")
        .select("player_name, position, team, opponent, game_label, rookie, markets, baseline, ngs, scheme, fp_cards, projection")
        .ilike("player_name", `%${name}%`)
        .order("season", { ascending: false })
        .order("week", { ascending: false })
        .limit(6);
      if (error) { players[name] = { error: error.message }; continue; }
      const rows = (data ?? []) as Record<string, unknown>[];
      if (rows.length === 0) { players[name] = { error: "not_found — use the exact player_name from get_props" }; continue; }
      const exact = rows.find((r) => String(r.player_name).toLowerCase() === name.toLowerCase());
      const distinct = new Set(rows.map((r) => String(r.player_name)));
      if (!exact && distinct.size > 1) {
        players[name] = { ambiguous: [...distinct].slice(0, 5) };
        continue;
      }
      const row = exact ?? rows[0];
      const scheme = (row.scheme ?? {}) as Record<string, unknown>;
      players[String(row.player_name)] = {
        position: row.position, team: row.team, opponent: row.opponent,
        game: row.game_label, rookie: row.rookie === true ? true : undefined,
        markets: row.markets, baseline: row.baseline, advanced_stats: row.ngs,
        // scheme layer, hoisted (see depth note above)
        opp_defense_identity: scheme.identity ?? (scheme.defense as Record<string, unknown> | undefined)?.identity ?? null,
        opp_defense_rates: (scheme.defense as Record<string, unknown> | undefined) ?? null,
        matchup_look_focus: scheme.look_focus ?? null,
        player_overall: scheme.player_overall ?? null,
        player_vs_look_splits: scheme.player_splits ?? null,
        // BOTH MODELS, ADDITIVE (owner, 2026-10-11: "add our new player prop model to the
        // existing one that agents use... the agents current prop model is actually doing well").
        // This reverses, FOR THE AGENT PATH ONLY, the 2026-10-07 call to stop surfacing a
        // projection. That call was about what the PRODUCT shows a user; agents are an internal
        // reasoning layer, and their prop record is 71-67 (51.4%) since the season started with
        // October at 26-21 (55.3%). `research`/fp_prop_layer stays gutted, so the web and native
        // clients are unchanged — nothing a user sees gains a forecast.
        //   model_projection — the ORIGINAL model (308 of 402 wk5 pages). Measured 50.5% against
        //                      the close, 336-329, so it is context and not an edge.
        //   fp_model         — the FP-era model from nfl_prop_model_preds, per market, with the
        //                      `fires` flag meaning it cleared that market's backtested threshold.
        //   prop_stats       — the granular stats layer the agent reasons over itself.
        model_projection: row.projection ?? null,
        fp_model: fpByMarket[String(row.player_name)] ?? null,
        prop_stats: slimPropStats(row.fp_cards, row.markets),
      };
    } catch (e) {
      players[name] = { error: e instanceof Error ? e.message : String(e) };
    }
  }

  const payload = {
    tool: "get_prop_player_page",
    note: "TWO models plus the stats, and they disagree often — weigh them, do not just follow one. model_projection is the ORIGINAL model and graded 50.5% against the close (336-329), so treat it as context, never as an edge on its own. fp_model is the newer Fantasy-Points model per market: `fires` means it cleared that market's backtested threshold on 2023-25 priced lines, and a market with fires=false is the model declining to call it. Neither model is surfaced to users; they are yours to reason with. prop_stats carries the granular per-market layer (usage, splits, and the opponent's allowance with its league baseline and rank); every defensive measure is paired with a league figure at the SAME denominator, so compare a defence to its league value and never to the player's own per-game rate. Ranks print as 'Nth of M' — read M, it is not always 32. markets with status 'pending' have no posted line yet. Only props returned by get_props are bettable.",
    players,
  };
  // Multi-player payloads overflow the default 4000-char compaction target and
  // would collapse to the top-level summary — scale the target per player.
  return {
    content: compactDeepFetch("get_prop_player_page", payload, 3000 + 6000 * names.length),
    ok: true,
    summary: `prop pages: ${Object.keys(players).length} player(s)`,
  };
}

async function runEditorPicks(args: Record<string, unknown>, ctx: AgentGenContext): Promise<ReadToolResult> {
  try {
    let q = ctx.main.from("editors_picks").select("game_type, game_id, selected_bet_type, bet_type, pick_value, best_price, sportsbook, editors_notes, result").eq("is_published", true).order("created_at", { ascending: false }).limit(20);
    const sport = typeof args.sport === "string" ? args.sport : undefined;
    if (sport) q = q.eq("game_type", sport);
    const { data, error } = await q;
    if (error) return { content: JSON.stringify({ error: error.message }), ok: false, summary: "editor picks failed" };
    return { content: compactDeepFetch("get_editor_picks", { picks: data ?? [] }), ok: true, summary: `editor picks: ${(data ?? []).length}` };
  } catch (e) {
    return { content: JSON.stringify({ error: e instanceof Error ? e.message : String(e) }), ok: false, summary: "editor picks error" };
  }
}

/** Build the read-tool definitions the model sees, restricted to applicable
 *  sports and ordered by steering tool affinity (preferred tools first). */
export function buildReadToolDefs(steering: SteeringProfile): ToolDef[] {
  const sports = new Set(steering.preferredSports as Sport[]);
  const defs: ToolDef[] = [];

  const order = (name: string): number => {
    const a = steering.toolAffinity[name];
    return a === "+" ? 0 : a === "-" ? 2 : 1;
  };

  const applicable = Object.entries(DEEP_TOOLS)
    .filter(([, d]) => d.sports.some((s) => sports.has(s)))
    .sort((a, b) => order(a[0]) - order(b[0]));

  for (const [name, d] of applicable) {
    defs.push({
      type: "function",
      function: {
        name,
        description: `${d.desc} (sports: ${d.sports.filter((s) => sports.has(s)).join(", ")}).`,
        parameters: {
          type: "object",
          properties: {
            game_ids: { type: "array", items: { type: "string" }, description: "game_ids from the slate (verbatim)." },
          },
          required: ["game_ids"],
        },
      },
    });
  }

  // Player-keyed (not game-keyed) so it can't ride the DEEP_TOOLS loop above.
  if (sports.has("nfl")) {
    defs.push({
      type: "function",
      function: {
        name: "get_prop_player_page",
        description: "Deep dive on NFL prop players (sports: nfl): per-market prop lines, per-game baselines, advanced stats (NGS/charting with league percentiles), the opponent-defense scheme identity + the player's splits vs those looks (man/zone, one-high/two-high, box counts, pressure), and the granular per-market stats layer (usage, route/alignment splits, and the opponent's allowance against its league baseline and rank). There is deliberately NO model projection — you reason from the stats and the line. Use AFTER get_props to research the players you're considering; context only, does not make a prop bettable.",
        parameters: {
          type: "object",
          properties: {
            player_names: { type: "array", items: { type: "string" }, description: "1-5 player names, exactly as they appear in get_props results." },
          },
          required: ["player_names"],
        },
      },
    });
  }

  defs.push({
    type: "function",
    function: {
      name: "get_editor_picks",
      description: "Published editor/expert picks with graded results (context only).",
      parameters: { type: "object", properties: { sport: { type: "string" } } },
    },
  });

  return defs;
}
