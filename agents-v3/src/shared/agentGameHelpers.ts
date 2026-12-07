// =============================================================================
// Agent Game Helpers — Shared Module
// Extracted from auto-generate-avatar-picks/index.ts to allow V2 workers
// to reuse game fetching, formatting, and helper functions without triggering
// V1's serve() side effect.
// =============================================================================

import { SupabaseClient } from '@supabase/supabase-js';
import { type GeneratedPick } from '../generate-avatar-picks/pickSchema';
import { fetchPublicBettingByGame } from './publicSplits';

// =============================================================================
// Types
// =============================================================================

export interface GameFetchResult {
  games: unknown[];
  formattedGames: unknown[];
}

// Which underlying tables the formatted slate is sourced from. 'legacy' = the
// in-season live tables every existing caller (incl. V2) reads. 'slate' = the
// 2026 slate staging tables (nfl_slate_feed / cfb_slate_feed), the
// production data contract. ADDITIVE + opt-in: only V3's gameSource.ts passes
// 'slate'; the default keeps legacy/V2 byte-for-byte unchanged. NFL + CFB only
// — every other sport ignores `source` and reads its legacy table.
export type GameSource = 'legacy' | 'slate';

/** Pipeline scaffolding — never treat as selective per-game betting signals. */
const NFL_BLANKET_SIGNAL_KEYS = new Set(['sides_model']);
const CFB_BLANKET_SIGNAL_KEYS = new Set([
  'model_lean',
  'opener_under',
  'rivalry_week_over',
]);

function isBlanketSignalKey(sport: 'nfl' | 'cfb', key: string): boolean {
  const normalized = String(key || '').trim();
  if (!normalized) return true;
  return sport === 'nfl'
    ? NFL_BLANKET_SIGNAL_KEYS.has(normalized)
    : CFB_BLANKET_SIGNAL_KEYS.has(normalized);
}

function filterDisplaySignalKeys(sport: 'nfl' | 'cfb', keys: unknown): string[] {
  if (!Array.isArray(keys)) return [];
  const out: string[] = [];
  const seen = new Set<string>();
  for (const raw of keys) {
    const key = String(raw || '').trim();
    if (!key || isBlanketSignalKey(sport, key) || seen.has(key)) continue;
    seen.add(key);
    out.push(key);
  }
  return out;
}

function slateFlagSignalKey(row: Record<string, unknown>): string {
  return String(row.signal_key ?? row.rule ?? '').trim();
}

// =============================================================================
// Game Fetching — Top-Level Router
// =============================================================================

export async function fetchGamesForSport(
  cfbClient: SupabaseClient,
  mainClient: SupabaseClient,
  sport: string,
  targetDate: string,
  source: GameSource = 'legacy'
): Promise<GameFetchResult> {
  switch (sport) {
    case 'nfl':
      return fetchNFLGames(cfbClient, mainClient, source);
    case 'cfb':
      return fetchCFBGames(cfbClient, mainClient, source);
    case 'nba':
      return fetchNBAGames(cfbClient, mainClient, targetDate);
    case 'ncaab':
      return fetchNCAABGames(cfbClient, mainClient, targetDate);
    case 'mlb':
      return fetchMLBGames(cfbClient, mainClient, targetDate);
    default:
      return { games: [], formattedGames: [] };
  }
}

// =============================================================================
// Sport-Specific Game Fetchers
// =============================================================================

// Live football slates span the whole week, so a late-week run would otherwise
// see (and bet) games that already kicked off. Drop rows whose kickoff is in
// the past. Fail OPEN on missing/unparseable timestamps — hiding the slate
// because a feed omitted times is worse than showing a started game. Live
// paths only: these slates are frozen 2025 data and would filter to nothing.
function excludeStartedGames<T extends Record<string, unknown>>(games: T[], tsField: string): T[] {
  const now = Date.now();
  return games.filter(g => {
    const raw = g[tsField];
    if (raw == null || raw === '') return true;
    const t = Date.parse(String(raw));
    return Number.isNaN(t) || t > now;
  });
}

async function fetchNFLGames(
  cfbClient: SupabaseClient,
  mainClient: SupabaseClient,
  source: GameSource = 'legacy'
): Promise<GameFetchResult> {
  if (source === 'slate') return fetchNFLGamesFromSlate(cfbClient, mainClient);

  const { data: latestRun } = await cfbClient
    .from('nfl_predictions_epa')
    .select('run_id')
    .order('run_id', { ascending: false })
    .limit(1)
    .single();

  if (!latestRun) {
    return { games: [], formattedGames: [] };
  }

  const { data: rawGames } = await cfbClient
    .from('nfl_predictions_epa')
    .select('*')
    .eq('run_id', latestRun.run_id);

  if (!rawGames) {
    return { games: [], formattedGames: [] };
  }
  const games = excludeStartedGames(rawGames, 'game_time_et');

  // Slate game_ids are whatever formatNFLGame assigns (training_key today; the
  // 2026 contract migrates this to the nflverse id, e.g. 2025_12_BUF_HOU). Props
  // join on that same id — see the wk12 slate spec "Join key … game_id". When the
  // feed's game_id and nfl_slate_props.game_id share a scheme, props light up.
  const gameIds = [...new Set(games.map(g => String(g.training_key || `${g.away_team}_${g.home_team}`)).filter(Boolean))];

  const [polymarketByGameKey, lineMovementByTrainingKey, h2hByGameKey, propsByGameId] = await Promise.all([
    fetchPolymarketByGameKey(mainClient, 'nfl', games),
    fetchLineMovementByTrainingKey(cfbClient, 'nfl_betting_lines', games),
    fetchNFLH2HByGameKey(cfbClient, games),
    fetchNFLPropsByGameId(cfbClient, gameIds),
  ]);

  const formattedGames = games.map(game => {
    const gameId = String(game.training_key || `${game.away_team}_${game.home_team}`);
    return formatNFLGame(
      game,
      polymarketByGameKey.get(toGameKey('nfl', game.away_team, game.home_team)) || null,
      lineMovementByTrainingKey.get(String(game.training_key || '')) || [],
      h2hByGameKey.get(toGameKey('nfl', game.away_team, game.home_team)) || [],
      propsByGameId.get(gameId) || []
    );
  });
  return { games, formattedGames };
}

async function fetchCFBGames(
  cfbClient: SupabaseClient,
  mainClient: SupabaseClient,
  source: GameSource = 'legacy'
): Promise<GameFetchResult> {
  if (source === 'slate') return fetchCFBGamesFromSlate(cfbClient, mainClient);

  const { data: rawGames } = await cfbClient
    .from('cfb_live_weekly_inputs')
    .select('*');

  if (!rawGames) {
    return { games: [], formattedGames: [] };
  }
  const games = excludeStartedGames(rawGames, 'start_date');

  const [polymarketByGameKey, lineMovementByTrainingKey] = await Promise.all([
    fetchPolymarketByGameKey(mainClient, 'cfb', games),
    fetchLineMovementByTrainingKey(cfbClient, 'cfb_betting_lines', games),
  ]);

  const formattedGames = games.map(game =>
    formatCFBGame(
      game,
      polymarketByGameKey.get(toGameKey('cfb', game.away_team, game.home_team)) || null,
      lineMovementByTrainingKey.get(String(game.training_key || '')) || []
    )
  );
  return { games, formattedGames };
}

// =============================================================================
// Slate Game Fetchers (V3-only, source='slate')
// Reads the 2026 production-contract staging tables on the research (cfb)
// project instead of the legacy live tables. Emits the SAME formatted-game
// shape as formatNFLGame/formatCFBGame so V3's tools + prompt are unchanged.
// See the wk12 slate spec (research/nfl-extreme-outcomes/) for the table contract.
// =============================================================================

async function fetchNFLGamesFromSlate(
  cfbClient: SupabaseClient,
  mainClient: SupabaseClient
): Promise<GameFetchResult> {
  // "Latest slate" = newest (season, week), mirroring the legacy latest-run idea.
  const { data: latestSlate } = await cfbClient
    .from('nfl_slate_feed')
    .select('season, week')
    .order('season', { ascending: false })
    .order('week', { ascending: false })
    .limit(1)
    .maybeSingle();

  if (!latestSlate) {
    return { games: [], formattedGames: [] };
  }

  const { data: games } = await cfbClient
    .from('nfl_slate_feed')
    .select('*')
    .eq('season', latestSlate.season)
    .eq('week', latestSlate.week);

  if (!games || games.length === 0) {
    return { games: [], formattedGames: [] };
  }

  // game_id is the nflverse id verbatim (e.g. 2025_12_BUF_HOU) — this is what
  // makes props (nfl_slate_props) and results join cleanly. See the wk12 slate spec §0.
  const gameIds = [...new Set(games.map(g => String(g.game_id || '')).filter(Boolean))];

  // season/week are uniform across the slate (it's one (season, week) pull), so
  // read them off the first row to scope the one-shot injury fetch. The slate
  // game rows carry these columns directly (e.g. 2025/12).
  const slateSeason = Number(games[0]?.season);
  const slateWeek = Number(games[0]?.week);

  // Polymarket is keyable off team display names (same as legacy). Pick cards
  // (nfl_slate_picks) and signal flags (nfl_slate_flags) join on game_id.
  // No line-movement source: slate games carry no training_key, so the legacy
  // nfl_betting_lines join key doesn't exist here → line_movement stays [].
  // signal_performance (RESEARCH project, same cfbClient) carries each signal's
  // LIVE season-to-date record; {sport}_signal_defs carries the STATIC all-time
  // validated record (typical_hit) + the human one-liner. One row-set per run
  // (not per game) for each → fetch once, build perfMap (latest season per key)
  // + defMap (one def per signal_key). Both keyed by signal_key. injuryMap is
  // keyed by nflverse abbr (same scheme as game_id) — fetched once per slate.
  // Team abbrs come from game_id parts ({season}_{wk}_{AWAY}_{HOME}) — the same
  // nflverse scheme nfl_team_trends.team_abbr and nfl_coach_trends.current_team use.
  const teamAbbrs = [...new Set(games.flatMap(g => {
    const parts = String(g.game_id || '').split('_');
    return [parts[2], parts[3]];
  }).filter(Boolean))] as string[];
  const refNames = [...new Set(games.map(g => String(g.assigned_referee || '')).filter(Boolean))];

  const [polymarketByGameKey, picksByGameId, flagsByGameId, propsByGameId, perfMap, defMap, injuryMap, trendsByAbbr, coachByTeam, refByName] = await Promise.all([
    fetchPolymarketByGameKey(mainClient, 'nfl', games),
    fetchSlateChildByGameId(cfbClient, 'nfl_slate_picks', gameIds),
    fetchSlateChildByGameId(cfbClient, 'nfl_slate_flags', gameIds),
    fetchNFLPropsByGameId(cfbClient, gameIds),
    fetchSignalPerformanceMap(cfbClient, 'nfl'),
    fetchSignalDefsMap(cfbClient, 'nfl'),
    fetchNFLInjuryMap(cfbClient, slateSeason, slateWeek),
    fetchNFLTeamTrendsByAbbr(cfbClient, teamAbbrs),
    fetchCoachTrendsByTeam(cfbClient, 'nfl_coach_trends', teamAbbrs),
    fetchRefereeTrendsByName(cfbClient, refNames),
  ]);

  const formattedGames = games.map(game => {
    const gameId = String(game.game_id || '');
    return formatNFLGameFromSlate(
      game,
      polymarketByGameKey.get(toGameKey('nfl', game.away_team, game.home_team)) || null,
      propsByGameId.get(gameId) || [],
      picksByGameId.get(gameId) || [],
      flagsByGameId.get(gameId) || [],
      perfMap,
      defMap,
      injuryMap,
      trendsByAbbr.get(String(game.game_id || '').split('_')[3] || '') || null,
      trendsByAbbr.get(String(game.game_id || '').split('_')[2] || '') || null,
      coachByTeam.get(normalizeTeamKey(String(game.game_id || '').split('_')[3] || '')) || null,
      coachByTeam.get(normalizeTeamKey(String(game.game_id || '').split('_')[2] || '')) || null,
      refByName.get(String(game.assigned_referee || '')) || null
    );
  });
  return { games, formattedGames };
}

async function fetchCFBGamesFromSlate(
  cfbClient: SupabaseClient,
  mainClient: SupabaseClient
): Promise<GameFetchResult> {
  const { data: latestSlate } = await cfbClient
    .from('cfb_slate_feed')
    .select('season, week')
    .order('season', { ascending: false })
    .order('week', { ascending: false })
    .limit(1)
    .maybeSingle();

  if (!latestSlate) {
    return { games: [], formattedGames: [] };
  }

  const { data: games } = await cfbClient
    .from('cfb_slate_feed')
    .select('*')
    .eq('season', latestSlate.season)
    .eq('week', latestSlate.week);

  if (!games || games.length === 0) {
    return { games: [], formattedGames: [] };
  }

  // game_id is the CFBD id (bigint, e.g. 401760389) verbatim. Picks + flags
  // join on it. cfb_team_trends is keyed by team_name (not game_id), so it's
  // fetched once and looked up per home/away display name.
  const gameIds = [...new Set(games.map(g => String(g.game_id ?? '')).filter(Boolean))];
  const teamNames = [...new Set(games.flatMap(g => [String(g.home_team || ''), String(g.away_team || '')]).filter(Boolean))];

  // signal_performance (season-to-date) + cfb_signal_defs (all-time validated) —
  // see the NFL fetcher. One row-set per run each; both keyed by signal_key.
  const [polymarketByGameKey, picksByGameId, flagsByGameId, trendsByTeam, perfMap, defMap, coachByTeam] = await Promise.all([
    fetchPolymarketByGameKey(mainClient, 'cfb', games),
    fetchSlateChildByGameId(cfbClient, 'cfb_slate_picks', gameIds),
    fetchSlateChildByGameId(cfbClient, 'cfb_slate_flags', gameIds),
    fetchCFBTeamTrendsByTeam(cfbClient, teamNames),
    fetchSignalPerformanceMap(cfbClient, 'cfb'),
    fetchSignalDefsMap(cfbClient, 'cfb'),
    fetchCoachTrendsByTeam(cfbClient, 'cfb_coach_trends', teamNames),
  ]);

  const formattedGames = games.map(game => {
    const gameId = String(game.game_id ?? '');
    return formatCFBGameFromSlate(
      game,
      polymarketByGameKey.get(toGameKey('cfb', game.away_team, game.home_team)) || null,
      picksByGameId.get(gameId) || [],
      flagsByGameId.get(gameId) || [],
      trendsByTeam.get(normalizeTeamKey(game.home_team)) || null,
      trendsByTeam.get(normalizeTeamKey(game.away_team)) || null,
      perfMap,
      defMap,
      coachByTeam.get(normalizeTeamKey(game.home_team)) || null,
      coachByTeam.get(normalizeTeamKey(game.away_team)) || null
    );
  });
  return { games, formattedGames };
}

// Generic child-table fetcher for the slate pick/flag tables: one `.in` query,
// grouped by game_id. game_id is text (NFL) or bigint (CFB) — we stringify both
// sides so the map keys line up with the parent's String(game.game_id).
async function fetchSlateChildByGameId(
  cfbClient: SupabaseClient,
  tableName: string,
  gameIds: string[]
): Promise<Map<string, Record<string, unknown>[]>> {
  const result = new Map<string, Record<string, unknown>[]>();
  if (gameIds.length === 0) return result;

  try {
    const { data, error } = await cfbClient
      .from(tableName)
      .select('*')
      .in('game_id', gameIds);

    if (error || !data) {
      console.warn(`[agentGameHelpers] slate child fetch failed (${tableName}):`, error?.message || 'No data');
      return result;
    }

    for (const row of data as Record<string, unknown>[]) {
      const gameId = String(row.game_id ?? '');
      if (!gameId) continue;
      if (!result.has(gameId)) result.set(gameId, []);
      result.get(gameId)!.push(row);
    }
  } catch (error) {
    console.warn(`[agentGameHelpers] slate child fetch threw (${tableName}):`, (error as Error).message);
  }

  return result;
}

// nfl_injuries_raw.team is the nflverse abbr scheme (ARI, LA=Rams, LAC=Chargers,
// NYG, NYJ) — same as the slate game_id, so that table joins by abbr directly.
// nfl_pregame_injuries_team_week.team is a CITY string ("Arizona", "NY Jets",
// "LA Rams"); this static map bridges abbr→city so the team-week digest can be
// reverse-looked-up per abbr. All 32 verified against the live distinct values.
const NFL_ABBR_TO_INJURY_CITY: Record<string, string> = {
  ARI: 'Arizona', ATL: 'Atlanta', BAL: 'Baltimore', BUF: 'Buffalo', CAR: 'Carolina', CHI: 'Chicago',
  CIN: 'Cincinnati', CLE: 'Cleveland', DAL: 'Dallas', DEN: 'Denver', DET: 'Detroit', GB: 'Green Bay',
  HOU: 'Houston', IND: 'Indianapolis', JAX: 'Jacksonville', KC: 'Kansas City', LA: 'LA Rams',
  LAC: 'LA Chargers', LV: 'Las Vegas', MIA: 'Miami', MIN: 'Minnesota', NE: 'New England',
  NO: 'New Orleans', NYG: 'NY Giants', NYJ: 'NY Jets', PHI: 'Philadelphia', PIT: 'Pittsburgh',
  SF: 'San Francisco', SEA: 'Seattle', TB: 'Tampa Bay', TEN: 'Tennessee', WAS: 'Washington',
};

// Sort order for report_status so the most impactful absences surface first.
const NFL_INJURY_STATUS_RANK: Record<string, number> = {
  Out: 0, Doubtful: 1, Questionable: 2,
};

interface NFLInjuryEntry {
  digest: Record<string, unknown> | null;
  players: Record<string, unknown>[];
}

// NFL injury map for one slate (RESEARCH project, same cfbClient as the
// slate games). Pulls both injury tables filtered by season+week and keys the
// result by nflverse ABBR — the same scheme the slate game_id uses, so the
// formatter can look up home/away directly off the parsed game_id. Mirrors
// fetchSignalPerformanceMap: one fetch per run, try/catch → empty map on error.
//   - nfl_injuries_raw joins by abbr (team col is already abbr) → per-team
//     `players` list (report_status != null, sorted Out→Doubtful→Questionable,
//     capped at 10).
//   - nfl_pregame_injuries_team_week is keyed by city → indexed by city string,
//     then reverse-looked-up per abbr via NFL_ABBR_TO_INJURY_CITY → `digest`.
// NFL-only — there is no CFB injury data, so CFB never calls this.
async function fetchNFLInjuryMap(
  cfbClient: SupabaseClient,
  season: number,
  week: number,
): Promise<Map<string, NFLInjuryEntry>> {
  const result = new Map<string, NFLInjuryEntry>();
  if (!Number.isFinite(season) || !Number.isFinite(week)) return result;

  try {
    const [rawResp, teamWeekResp] = await Promise.all([
      cfbClient
        .from('nfl_injuries_raw')
        .select('team, player_name, position, report_status, body_part')
        .eq('season', season)
        .eq('week', week),
      cfbClient
        .from('nfl_pregame_injuries_team_week')
        .select('team, qb_status, qb_out_or_doubtful, starters_out, skill_position_listed, oline_listed, dline_listed, secondary_listed, injury_severity_score')
        .eq('season', season)
        .eq('week', week),
    ]);

    if (rawResp.error) {
      console.warn('[agentGameHelpers] nfl_injuries_raw fetch failed:', rawResp.error.message);
    }
    if (teamWeekResp.error) {
      console.warn('[agentGameHelpers] nfl_pregame_injuries_team_week fetch failed:', teamWeekResp.error.message);
    }

    // Group raw rows by abbr → player list (keep only listed report statuses).
    const playersByAbbr = new Map<string, Record<string, unknown>[]>();
    for (const row of (rawResp.data ?? []) as Record<string, unknown>[]) {
      const abbr = String(row.team ?? '');
      if (!abbr) continue;
      const status = row.report_status as string | null;
      if (status == null) continue; // null status = not on the report; skip
      if (!playersByAbbr.has(abbr)) playersByAbbr.set(abbr, []);
      playersByAbbr.get(abbr)!.push({
        player: row.player_name ?? null,
        position: row.position ?? null,
        status,
        body_part: row.body_part ?? null,
      });
    }
    // Sort Out→Doubtful→Questionable, then cap at 10 per team.
    for (const [abbr, players] of playersByAbbr) {
      players.sort((a, b) =>
        (NFL_INJURY_STATUS_RANK[String(a.status)] ?? 99) - (NFL_INJURY_STATUS_RANK[String(b.status)] ?? 99)
      );
      playersByAbbr.set(abbr, players.slice(0, 10));
    }

    // Index the team-week digest by city string for reverse-lookup per abbr.
    const digestByCity = new Map<string, Record<string, unknown>>();
    for (const row of (teamWeekResp.data ?? []) as Record<string, unknown>[]) {
      const city = String(row.team ?? '');
      if (!city) continue;
      digestByCity.set(city, row);
    }

    // Build one entry per abbr that appears in either source.
    const abbrs = new Set<string>([...playersByAbbr.keys(), ...Object.keys(NFL_ABBR_TO_INJURY_CITY)]);
    for (const abbr of abbrs) {
      const players = playersByAbbr.get(abbr) ?? [];
      const city = NFL_ABBR_TO_INJURY_CITY[abbr];
      const digestRow = city ? digestByCity.get(city) : undefined;
      // Only emit an entry when there's actually injury data for the team.
      if (players.length === 0 && !digestRow) continue;
      result.set(abbr, {
        digest: digestRow
          ? {
              qb_status: digestRow.qb_status ?? null,
              qb_out_or_doubtful: digestRow.qb_out_or_doubtful ?? null,
              starters_out: digestRow.starters_out ?? null,
              skill_positions_listed: digestRow.skill_position_listed ?? null,
              oline_listed: digestRow.oline_listed ?? null,
              dline_listed: digestRow.dline_listed ?? null,
              secondary_listed: digestRow.secondary_listed ?? null,
              severity_score: digestRow.injury_severity_score ?? null,
            }
          : null,
        players,
      });
    }
  } catch (error) {
    console.warn('[agentGameHelpers] NFL injury fetch threw:', (error as Error).message);
  }

  return result;
}

// signal_performance (RESEARCH project) holds each signal's LIVE track record,
// keyed by (sport, signal_key, season). One row-set per sport per run — fetch
// once and index by signal_key, keeping the highest (latest) season per key so
// a firing flag surfaces its most recent record. signal_key here aligns with
// the slate flags' signal_key (most match; tracking signals may have no row).
async function fetchSignalPerformanceMap(
  cfbClient: SupabaseClient,
  sport: string
): Promise<Map<string, Record<string, unknown>>> {
  const result = new Map<string, Record<string, unknown>>();

  try {
    const { data, error } = await cfbClient
      .from('signal_performance')
      .select('signal_key, n, wins, losses, hit_rate, roi, season')
      .eq('sport', sport);

    if (error || !data) {
      console.warn(`[agentGameHelpers] signal_performance fetch failed (${sport}):`, error?.message || 'No data');
      return result;
    }

    for (const row of data as Record<string, unknown>[]) {
      const key = String(row.signal_key ?? '');
      if (!key) continue;
      const existing = result.get(key);
      // Keep the latest season per signal_key.
      if (!existing || Number(row.season ?? -Infinity) > Number(existing.season ?? -Infinity)) {
        result.set(key, row);
      }
    }
  } catch (error) {
    console.warn(`[agentGameHelpers] signal_performance fetch threw (${sport}):`, (error as Error).message);
  }

  return result;
}

// {sport}_signal_defs (RESEARCH project) holds each signal's STATIC validated
// definition — the all-time backtested record (`typical_hit`, TEXT e.g. "~64%")
// plus the human-readable one_liner / why_it_works / bet_direction. No season
// dimension: these are the locked definitions, keyed by signal_key alone. This
// is the all-time counterpart to fetchSignalPerformanceMap's season-to-date
// numbers — the two are kept separate so the model never conflates them. NFL +
// CFB only (nfl_signal_defs / cfb_signal_defs). undefined sport → empty map.
async function fetchSignalDefsMap(
  cfbClient: SupabaseClient,
  sport: string
): Promise<Map<string, Record<string, unknown>>> {
  const result = new Map<string, Record<string, unknown>>();
  const tableName = sport === 'nfl' ? 'nfl_signal_defs' : sport === 'cfb' ? 'cfb_signal_defs'
    : sport === 'nba' ? 'nba_signal_defs' : sport === 'ncaab' ? 'ncaab_signal_defs' : null;
  if (!tableName) return result;

  try {
    // nba/ncaab_signal_defs carry the validated record as record_text ("364-234 (60.9%) ...") and the
    // live season as season_record_text (written by the nightly grader); the football defs carry
    // typical_hit ("~64%") and get their season from signal_performance. formatSlateFlag reads either.
    // The basketball season_* counters feed the bettable gate (signalBettable), which needs numbers, not text.
    const columns: string = sport === 'nba' || sport === 'ncaab'
      ? 'signal_key, display_name, one_liner, why_it_works, bet_direction, typical_hit, tier, record_text, season_wins, season_losses, season_pushes, season_roi, season_record_text'
      : 'signal_key, display_name, one_liner, why_it_works, bet_direction, typical_hit';
    const { data, error } = await cfbClient
      .from(tableName)
      .select(columns);

    if (error || !data) {
      console.warn(`[agentGameHelpers] ${tableName} fetch failed:`, error?.message || 'No data');
      return result;
    }

    for (const row of data as unknown as Record<string, unknown>[]) {
      const key = String(row.signal_key ?? '');
      if (!key) continue;
      result.set(key, row);
    }
  } catch (error) {
    console.warn(`[agentGameHelpers] ${tableName} fetch threw:`, (error as Error).message);
  }

  return result;
}

// cfb_team_trends is keyed by team_name (one row per team for the latest week),
// not by game_id. Fetch all subject teams once and index by normalized name.
async function fetchCFBTeamTrendsByTeam(
  cfbClient: SupabaseClient,
  teamNames: string[]
): Promise<Map<string, Record<string, unknown>>> {
  const result = new Map<string, Record<string, unknown>>();
  if (teamNames.length === 0) return result;

  try {
    const { data, error } = await cfbClient
      .from('cfb_team_trends')
      .select('*')
      .in('team_name', teamNames);

    if (error || !data) {
      console.warn('[agentGameHelpers] cfb_team_trends fetch failed:', error?.message || 'No data');
      return result;
    }

    // Keep the newest (season, through_week) row per team if duplicates exist.
    // Season-aware: at 2026 week 0, a bare through_week compare would keep the
    // 2025 week-15 row and feed agents LAST season's record as "trends".
    for (const row of data as Record<string, unknown>[]) {
      const key = normalizeTeamKey(row.team_name);
      const existing = result.get(key);
      const rank = (r: Record<string, unknown>) => Number(r.season || 0) * 100 + Number(r.through_week || 0);
      if (!existing || rank(row) > rank(existing)) {
        result.set(key, row);
      }
    }
  } catch (error) {
    console.warn('[agentGameHelpers] cfb_team_trends fetch threw:', (error as Error).message);
  }

  return result;
}

// nfl_team_trends mirrors cfb_team_trends but is also keyed by team_abbr in the
// nflverse scheme — the same abbrs the slate game_id embeds ({season}_{wk}_{AWAY}_{HOME}).
async function fetchNFLTeamTrendsByAbbr(
  cfbClient: SupabaseClient,
  abbrs: string[]
): Promise<Map<string, Record<string, unknown>>> {
  const result = new Map<string, Record<string, unknown>>();
  if (abbrs.length === 0) return result;
  try {
    const { data, error } = await cfbClient
      .from('nfl_team_trends')
      .select('*')
      .in('team_abbr', abbrs);
    if (error || !data) {
      console.warn('[agentGameHelpers] nfl_team_trends fetch failed:', error?.message || 'No data');
      return result;
    }
    // Newest (season, through_week) row wins — season-aware for the same reason
    // as the CFB fetcher (week 0 of a new season vs week 15 of the old one).
    for (const row of data as Record<string, unknown>[]) {
      const key = String(row.team_abbr || '');
      const existing = result.get(key);
      const rank = (r: Record<string, unknown>) => Number(r.season || 0) * 100 + Number(r.through_week || 0);
      if (!existing || rank(row) > rank(existing)) {
        result.set(key, row);
      }
    }
  } catch (error) {
    console.warn('[agentGameHelpers] nfl_team_trends fetch threw:', (error as Error).message);
  }
  return result;
}

// nfl_coach_trends / cfb_coach_trends: one row per head coach, keyed by
// current_team (nflverse abbr for NFL, school display name for CFB).
// recent_game_log is excluded at the select — the splits already summarize it.
async function fetchCoachTrendsByTeam(
  cfbClient: SupabaseClient,
  tableName: 'nfl_coach_trends' | 'cfb_coach_trends',
  teams: string[]
): Promise<Map<string, Record<string, unknown>>> {
  const result = new Map<string, Record<string, unknown>>();
  if (teams.length === 0) return result;
  try {
    const { data, error } = await cfbClient
      .from(tableName)
      .select('coach,current_team,career_games,first_season,last_season,splits,market_coverage,matchups')
      .in('current_team', teams);
    if (error || !data) {
      console.warn(`[agentGameHelpers] ${tableName} fetch failed:`, error?.message || 'No data');
      return result;
    }
    // The coach tables hold EVERY coach who ever ran the team (current_team =
    // their team at their last game) plus multiple builder snapshots per coach.
    // Keep the row with the newest last_season, tie-broken by career_games
    // (the bigger sample = the newer snapshot) — else agents get George Seifert
    // as Carolina's coach.
    for (const row of data as Record<string, unknown>[]) {
      const key = normalizeTeamKey(row.current_team);
      const existing = result.get(key);
      const rank = (r: Record<string, unknown>) =>
        Number(r.last_season || 0) * 10_000 + Number(r.career_games || 0);
      if (!existing || rank(row) > rank(existing)) {
        result.set(key, row);
      }
    }
  } catch (error) {
    console.warn(`[agentGameHelpers] ${tableName} fetch threw:`, (error as Error).message);
  }
  return result;
}

// nfl_referee_trends keyed by referee name; slate rows carry assigned_referee.
async function fetchRefereeTrendsByName(
  cfbClient: SupabaseClient,
  names: string[]
): Promise<Map<string, Record<string, unknown>>> {
  const result = new Map<string, Record<string, unknown>>();
  if (names.length === 0) return result;
  try {
    const { data, error } = await cfbClient
      .from('nfl_referee_trends')
      .select('referee,career_games,first_season,last_season,splits,market_coverage')
      .in('referee', names);
    if (error || !data) {
      console.warn('[agentGameHelpers] nfl_referee_trends fetch failed:', error?.message || 'No data');
      return result;
    }
    for (const row of data as Record<string, unknown>[]) {
      result.set(String(row.referee || ''), row);
    }
  } catch (error) {
    console.warn('[agentGameHelpers] nfl_referee_trends fetch threw:', (error as Error).message);
  }
  return result;
}

async function fetchNBAGames(
  cfbClient: SupabaseClient,
  mainClient: SupabaseClient,
  targetDate: string
): Promise<GameFetchResult> {
  const { data: games } = await cfbClient
    .from('nba_input_values_view')
    .select('*')
    .eq('game_date', targetDate);

  if (!games) {
    return { games: [], formattedGames: [] };
  }

  // Model + signals come from the originator pipeline (nba_model_preds: one row per game per market;
  // nba_slate_flags + nba_signal_defs), the same tables the web/iOS/Android feed reads since
  // 2026-10-13. The old nba_todays_games_predictions_with_accuracy_cache was built on
  // nba_predictions.model_fair_*, which has zero correlation with results, and is being dropped.
  const gameIds = [...new Set(games.map(g => String(g.game_id || '')).filter(Boolean))];
  const [polymarketByGameKey, injuriesByTeam, modelByGameId, winProbByGameId, flagsByGameId, defMap, situationalByGameId, propsByGameId, publicByGameId] = await Promise.all([
    fetchPolymarketByGameKey(mainClient, 'nba', games),
    fetchNBAInjuriesByTeam(cfbClient, games, targetDate),
    fetchNBAModelByGameId(cfbClient, games, targetDate),
    fetchNBAWinProbByGameId(cfbClient, gameIds),
    fetchNBAFlagsByGameId(cfbClient, games, targetDate),
    fetchSignalDefsMap(cfbClient, 'nba'),
    fetchSituationalTrendsByGameId(cfbClient, 'nba_game_situational_trends_today', games),
    fetchNBAPropsByGameId(cfbClient, gameIds),
    // Action Network tickets vs money (2026-12-07): no agent code read the splits board before this.
    fetchPublicBettingByGame(cfbClient, 'nba', targetDate, games.map(g => ({ game_id: String(g.game_id || ''), home_team: String(g.home_team ?? ''), away_team: String(g.away_team ?? '') }))),
  ]);

  const formattedGames = games.map(game => {
    const gid = String(game.game_id || '');
    return formatNBAGame(
      game,
      polymarketByGameKey.get(toGameKey('nba', game.away_team, game.home_team)) || null,
      injuriesByTeam.get(normalizeTeamKey(game.away_team)) || [],
      injuriesByTeam.get(normalizeTeamKey(game.home_team)) || [],
      modelByGameId.get(gid) || null,
      winProbByGameId.get(gid) || null,
      flagsByGameId.get(gid) || [],
      defMap,
      situationalByGameId.get(gid) || null,
      propsByGameId.get(gid) || [],
      publicByGameId.get(gid) || null
    );
  });
  return { games, formattedGames };
}

// nba_model_preds (+ nba_model_preds_h1 / ncaab h1 rows) for one game, keyed by market. On the h1 rows
// the model_* / market_* columns hold FIRST-HALF numbers.
type NBAModelRows = { spread?: Record<string, unknown>; total?: Record<string, unknown>; h1_spread?: Record<string, unknown>; h1_total?: Record<string, unknown> };
const BASKETBALL_MODEL_MARKETS = new Set(['spread', 'total', 'h1_spread', 'h1_total']);

// Join key shared with the web feed (nbaGames.ts abbrKey): the model/signal jobs write balldontlie-style
// abbreviations (GSW, NYK, ...) so they line up with nba_input_values_view without a map.
function nbaAbbrKey(date: unknown, home: unknown, away: unknown): string {
  return `${String(date ?? '').slice(0, 10)}|${home ?? ''}|${away ?? ''}`;
}

// nba_model_preds for the slate date, keyed by the view's game_id. Rows whose game_id is null (the odds
// snapshot had no schedule match yet) fall back to the (date, home, away) key -- same two-key join as the web.
async function fetchNBAModelByGameId(
  cfbClient: SupabaseClient,
  games: Record<string, unknown>[],
  targetDate: string
): Promise<Map<string, NBAModelRows>> {
  const result = new Map<string, NBAModelRows>();
  try {
    const cols = 'espn_game_id, game_id, game_date, home_abbr, away_abbr, market, model_version, model_home_margin, model_total, market_home_spread, market_total, disagreement, tier, bet_side, bet_abbr, bet_line, as_of';
    // The first-half model writes its own table (market = h1_spread / h1_total, same columns). Unread by
    // agents until 2026-12-07; the 1H spread flag is the NBA market that has carried (21-16 this season).
    const [fg, h1] = await Promise.all([
      cfbClient.from('nba_model_preds').select(cols).eq('game_date', targetDate),
      cfbClient.from('nba_model_preds_h1').select(cols).eq('game_date', targetDate),
    ]);
    if (fg.error || !fg.data) {
      console.warn('[agentGameHelpers] nba_model_preds fetch failed:', fg.error?.message || 'No data');
      return result;
    }
    if (h1.error) console.warn('[agentGameHelpers] nba_model_preds_h1 fetch failed:', h1.error.message);
    const data = [...(fg.data as Record<string, unknown>[]), ...((h1.data ?? []) as Record<string, unknown>[])];
    const byAbbr = new Map<string, NBAModelRows>();
    for (const row of data) {
      const key = nbaAbbrKey(row.game_date, row.home_abbr, row.away_abbr);
      const gid = row.game_id != null ? String(row.game_id) : '';
      const entry = (gid && result.get(gid)) || byAbbr.get(key) || {};
      const market = String(row.market ?? '');
      if (BASKETBALL_MODEL_MARKETS.has(market)) entry[market as keyof NBAModelRows] = row;
      if (gid) result.set(gid, entry);
      byAbbr.set(key, entry);
    }
    for (const game of games) {
      const gid = String(game.game_id || '');
      if (!gid || result.has(gid)) continue;
      const entry = byAbbr.get(nbaAbbrKey(game.game_date, game.home_abbr, game.away_abbr));
      if (entry) result.set(gid, entry);
    }
  } catch (error) {
    console.warn('[agentGameHelpers] nba_model_preds fetch threw:', (error as Error).message);
  }
  return result;
}

// nba_predictions.home_win_prob = Phi(originator margin / 14.2), written by nba_model_nightly.py each run (2026-10-19);
// the old xgboost model that used to fill this table is deleted. Readers take the latest run_id.
// Latest run_id, then the slate's games.
async function fetchNBAWinProbByGameId(
  cfbClient: SupabaseClient,
  gameIds: string[]
): Promise<Map<string, Record<string, unknown>>> {
  const result = new Map<string, Record<string, unknown>>();
  if (gameIds.length === 0) return result;
  try {
    const { data: latestRun } = await cfbClient
      .from('nba_predictions')
      .select('run_id, as_of_ts_utc')
      .order('as_of_ts_utc', { ascending: false })
      .limit(1)
      .maybeSingle();
    if (!latestRun) return result;
    const { data, error } = await cfbClient
      .from('nba_predictions')
      .select('game_id, home_win_prob, away_win_prob, run_id')
      .eq('run_id', (latestRun as Record<string, unknown>).run_id)
      .in('game_id', gameIds);
    if (error || !data) return result;
    for (const row of data as Record<string, unknown>[]) {
      result.set(String(row.game_id ?? ''), row);
    }
  } catch (error) {
    console.warn('[agentGameHelpers] nba_predictions fetch threw:', (error as Error).message);
  }
  return result;
}

// nba_slate_flags for the slate date (football flag contract + espn_game_id + plain-language
// trigger_text/record_text). Keyed like the model rows: game_id first, "AWAY @ HOME" text as the fallback.
async function fetchNBAFlagsByGameId(
  cfbClient: SupabaseClient,
  games: Record<string, unknown>[],
  targetDate: string
): Promise<Map<string, Record<string, unknown>[]>> {
  const result = new Map<string, Record<string, unknown>[]>();
  try {
    const { data, error } = await cfbClient
      .from('nba_slate_flags')
      .select('game_id, espn_game_id, game_date, game, signal_key, market, side, tier, conviction, stake_units, line, edge, bet_team, bet_direction, bet_line, grade_line, trigger_text, record_text')
      .eq('game_date', targetDate);
    if (error || !data) {
      console.warn('[agentGameHelpers] nba_slate_flags fetch failed:', error?.message || 'No data');
      return result;
    }
    const byAbbr = new Map<string, Record<string, unknown>[]>();
    for (const row of data as Record<string, unknown>[]) {
      const gid = row.game_id != null ? String(row.game_id) : '';
      const parts = String(row.game ?? '').split('@');
      const key = parts.length === 2 ? nbaAbbrKey(row.game_date, parts[1].trim(), parts[0].trim()) : '';
      const list = (gid && result.get(gid)) || (key && byAbbr.get(key)) || [];
      list.push(row);
      if (gid) result.set(gid, list);
      if (key) byAbbr.set(key, list);
    }
    for (const game of games) {
      const gid = String(game.game_id || '');
      if (!gid || result.has(gid)) continue;
      const list = byAbbr.get(nbaAbbrKey(game.game_date, game.home_abbr, game.away_abbr));
      if (list) result.set(gid, list);
    }
  } catch (error) {
    console.warn('[agentGameHelpers] nba_slate_flags fetch threw:', (error as Error).message);
  }
  return result;
}

// nba_model_preds -> the agent-facing model block. Keys mirror the football full_game block so the deep
// tools project one shape. The model predicts the HOME MARGIN; its fair home spread is the negated margin.
// `disagreement` is the job's own number (margin + market spread; model total - market total): positive =
// the model is on the home side / the over. Tier is the job's call -- bet (8+ points, 54-56% at the
// closing line over six seasons), lean (6+, or a bet downgraded because an active signal opposes it),
// pass, warmup (total model under 10 games played: no total shown, it loses in that window), no_line.
// The originator produces margins, not probabilities, so the *_prob keys are null except ml_prob.
function formatNBAModel(
  model: NBAModelRows | null,
  winProb: Record<string, unknown> | null,
  source: string = 'nba_model_preds',
  tiers: string = NBA_MODEL_TIERS
): Record<string, unknown> | null {
  const spread = model?.spread ?? null;
  const total = model?.total ?? null;
  const h1Spread = model?.h1_spread ?? null;
  const h1Total = model?.h1_total ?? null;
  const homeWinProb = asNumber(winProb?.home_win_prob);
  if (!spread && !total && !h1Spread && !h1Total && homeWinProb === null) return null;
  const margin = asNumber(spread?.model_home_margin);
  const totalTier = total?.tier != null ? String(total.tier) : null;
  const totalLive = total !== null && totalTier !== 'warmup';
  // The college job fills bet_side on every row (pass included); a pick string only makes sense at bet/lean.
  const picks = (tier: unknown) => tier === 'bet' || tier === 'lean';
  const h1Margin = asNumber(h1Spread?.model_home_margin);
  // First-half rows carry 1H numbers in the same columns. The 1H SPREAD bet band is the best-graded
  // market we run (college 1.5-3 pts 58.8% this season; NBA 6+ flag 21-16); 1H totals are display-only.
  const firstHalf = (h1Spread || h1Total) ? {
    pred_margin: h1Margin,
    pred_spread: h1Margin === null ? null : -h1Margin,
    market_home_spread: asNumber(h1Spread?.market_home_spread),
    spread_edge: asNumber(h1Spread?.disagreement),
    spread_pick: picks(h1Spread?.tier) ? (h1Spread?.bet_side ?? null) : null,
    spread_tier: h1Spread?.tier ?? null,
    pred_total: asNumber(h1Total?.model_total),
    market_total: asNumber(h1Total?.market_total),
    total_edge: asNumber(h1Total?.disagreement),
    total_pick: null,
    total_tier: h1Total?.tier ?? null,
    note: 'First-half model. A 1H pick is submitted with period "h1" and the 1H line (e.g. "Pelicans 1H +2.5"). Only the 1H SPREAD at tier bet is a model play; 1H totals are display-only.',
  } : null;
  return {
    source,
    model_version: spread?.model_version ?? total?.model_version ?? null,
    as_of: spread?.as_of ?? total?.as_of ?? null,
    ml_prob: homeWinProb,
    spread_cover_prob: null,
    ou_prob: null,
    // The slate's model_pick falls back to this when the full game has no bet (gameSource.modelPick).
    predicted_h1_spread: firstHalf && h1Spread?.tier === 'bet' ? (h1Spread.bet_side ?? null) : null,
    first_half: firstHalf,
    full_game: {
      pred_margin: margin,
      pred_spread: margin === null ? null : -margin,
      market_home_spread: asNumber(spread?.market_home_spread),
      spread_edge: asNumber(spread?.disagreement),
      spread_pick: picks(spread?.tier) ? (spread?.bet_side ?? null) : null,
      spread_tier: spread?.tier ?? null,
      pred_total: totalLive ? asNumber(total?.model_total) : null,
      market_total: asNumber(total?.market_total),
      total_edge: totalLive ? asNumber(total?.disagreement) : null,
      total_pick: totalLive && picks(totalTier) ? (total?.bet_side ?? null) : null,
      total_tier: totalTier,
      home_win_prob: homeWinProb,
    },
    tiers,
  };
}

const NBA_MODEL_TIERS = 'bet = 8+ points of disagreement with the market (54-56% at the closing line over six seasons); lean = 6+ or a bet downgraded because a signal opposes it; pass / warmup / no_line = the model has no bet. The spread model is a veto target: a situational signal on the other team downgrades it.';
// College (ncaab_model_preds): the research model's spread bet is the 1.5-to-4 point band (7,640 bets, 54.9%,
// six of six seasons); outside the band the model and the market agree (pass) or the gap is too large to trust.
// The college total has no validated full-game band — its row is shown for context and never reaches `bet`.
const NCAAB_MODEL_TIERS = 'bet = the model and the market disagree by 1.5 to 4 points on the spread (54.9% at the closing line over six seasons, every season winning); pass = inside 1.5 points or beyond 4 (no bet); warmup / no_line = not enough data or no line. The full-game total is context only — it has no validated band.';

// Game-level conviction from the flags on nba_slate_flags: the highest conviction among them, and
// mammoth when the model-and-signals confluence flag fired (total model at the bet tier + an agreeing
// total signal, none opposed: 124-78 over six seasons). Null-safe for a game with no flags.
const NBA_CONVICTION_RANK: Record<string, number> = { low: 1, med: 2, medium: 2, high: 3, mammoth: 4 };
function formatNBAConviction(flags: Record<string, unknown>[]): Record<string, unknown> {
  let tier: string | null = null;
  let stake: number | null = null;
  for (const f of flags) {
    const c = String(f.conviction ?? '').toLowerCase();
    if (c && (tier === null || (NBA_CONVICTION_RANK[c] ?? 0) > (NBA_CONVICTION_RANK[tier] ?? 0))) tier = c;
    const s = asNumber(f.stake_units);
    if (s !== null && (stake === null || s > stake)) stake = s;
  }
  return {
    tier,
    stake_units: stake,
    flags_active: flags.length,
    mammoth: flags.some(f => f.signal_key === 'nba_model_signal_confluence' || String(f.conviction ?? '').toLowerCase() === 'mammoth'),
  };
}

async function fetchNCAABGames(
  cfbClient: SupabaseClient,
  mainClient: SupabaseClient,
  targetDate: string
): Promise<GameFetchResult> {
  const { data: games } = await cfbClient
    .from('v_cbb_input_values')
    .select('*')
    .eq('game_date_et', targetDate);

  if (!games) {
    return { games: [], formattedGames: [] };
  }

  // Until 2026-11-16 a college game reached the agent as lines + the accuracy cache only: no
  // signals (ncaab_slate_flags), no model tier (ncaab_model_preds), no injuries
  // (ncaab_injury_report) and no ATS/OU records (ncaab_team_trends). All four are keyed by the
  // CBBD ids the view already carries (game_id / home_team_id / away_team_id) — no abbr fallback
  // is needed, unlike the NBA tables.
  const teamIds = [...new Set(games.flatMap(g => [g.home_team_id, g.away_team_id]).filter(v => v != null).map(String))];
  const [polymarketByGameKey, trendsByGameId, accuracyByGameId, modelByGameId, flagsByGameId, defMap, injuriesByTeamId, teamTrendsByTeamId, publicByGameId] = await Promise.all([
    fetchPolymarketByGameKey(mainClient, 'ncaab', games),
    fetchSituationalTrendsByGameId(cfbClient, 'ncaab_game_situational_trends_today', games),
    fetchPredictionAccuracyByGameId(cfbClient, 'ncaab_todays_games_predictions_with_accuracy_cache', games, targetDate, false),
    fetchNCAABModelByGameId(cfbClient, targetDate),
    fetchNCAABFlagsByGameId(cfbClient, targetDate),
    fetchSignalDefsMap(cfbClient, 'ncaab'),
    fetchNCAABInjuriesByTeamId(cfbClient, teamIds, targetDate),
    fetchNCAABTeamTrendsByTeamId(cfbClient, teamIds),
    fetchPublicBettingByGame(cfbClient, 'ncaab', targetDate, games.map(g => ({ game_id: String(g.game_id || ''), home_team: String(g.home_team ?? ''), away_team: String(g.away_team ?? '') }))),
  ]);

  const formattedGames = games.map(game => {
    const gid = String(game.game_id || '');
    return formatNCAABGame(
      game,
      polymarketByGameKey.get(toGameKey('ncaab', game.away_team, game.home_team)) || null,
      trendsByGameId.get(gid) || null,
      accuracyByGameId.get(gid) || null,
      modelByGameId.get(gid) || null,
      flagsByGameId.get(gid) || [],
      defMap,
      injuriesByTeamId.get(String(game.away_team_id ?? '')) || [],
      injuriesByTeamId.get(String(game.home_team_id ?? '')) || [],
      teamTrendsByTeamId.get(String(game.home_team_id ?? '')) || null,
      teamTrendsByTeamId.get(String(game.away_team_id ?? '')) || null,
      publicByGameId.get(gid) || null
    );
  });
  return { games, formattedGames };
}

// ncaab_model_preds: one row per game per market (spread / total / h1_spread / h1_total), CBBD
// game_id. Only the full-game rows go to the agent (see BASKETBALL_AGENT_MARKETS).
async function fetchNCAABModelByGameId(
  cfbClient: SupabaseClient,
  targetDate: string
): Promise<Map<string, NBAModelRows>> {
  const result = new Map<string, NBAModelRows>();
  try {
    // h1_spread / h1_total rows included since 2026-12-07: the college 1H spread band is the
    // best-graded market we run (58.8% this season) and the agent can now submit period h1.
    const { data, error } = await cfbClient
      .from('ncaab_model_preds')
      .select('game_id, market, model_version, model_home_margin, model_total, market_home_spread, market_total, disagreement, tier, bet_side, bet_team, bet_line, home_win_prob, as_of')
      .eq('game_date', targetDate);
    if (error || !data) {
      console.warn('[agentGameHelpers] ncaab_model_preds fetch failed:', error?.message || 'No data');
      return result;
    }
    for (const row of data as Record<string, unknown>[]) {
      const gid = String(row.game_id ?? '');
      if (!gid) continue;
      const entry = result.get(gid) || {};
      const market = String(row.market ?? '');
      if (BASKETBALL_MODEL_MARKETS.has(market)) entry[market as keyof NBAModelRows] = row;
      result.set(gid, entry);
    }
  } catch (error) {
    console.warn('[agentGameHelpers] ncaab_model_preds fetch threw:', (error as Error).message);
  }
  return result;
}

// Markets an agent can stake in basketball. First-half flags (h1_spread / h1_total) are included
// since 2026-12-07: the submit schema's `h1` period is open to nba/ncaab and `all_game_results`
// carries h1_* scores, so the grader's existing h1 branch grades them. A 1H flag is surfaced with
// period 'h1' and base market 'spread' / 'total' — the owner rule is that an agent bets ONLY the
// side (and period) a signal bets, so it must be submitted as a 1H pick, never a full-game one.
// Team-total flags are still withheld (no basketball team_total bet path).
const BASKETBALL_AGENT_MARKETS = new Set(['spread', 'total', 'moneyline', 'h1_spread', 'h1_total']);
const BASKETBALL_H1_MARKETS = new Set(['h1_spread', 'h1_total']);
const BASKETBALL_EXCLUDED_NOTE = 'team-total signals exist for this game but agents cannot stake that market in basketball';

// One line per firing signal for the slate (`signals_brief` group). The deep payload's nested
// all_time / season_to_date objects sit at compaction depth 5 and were rendered as "{…}" — no
// agent ever saw a record (owner, 2026-12-07). Flat strings survive compaction.
function signalBrief(f: Record<string, unknown>): string {
  const name = String(f.display_name ?? f.name ?? f.rule ?? 'signal');
  const side = f.side != null ? String(f.side) : '';
  const period = f.period === 'h1' && !/\b1H\b/i.test(side) ? ' (1H)' : '';
  const season = f.season_record ? `season ${f.season_record}` : 'season n/a';
  const bt = f.backtest_record ? `back-test ${String(f.backtest_record).split(/[;(]/)[0].trim()}` : (f.validated_hit ? `back-test ${f.validated_hit}` : '');
  const status = f.bettable === false ? ` ⚠ ${f.bettable_note ?? 'TRACKING ONLY'}` : f.bettable === true ? ' ✓ bettable' : '';
  return `${name}: ${side}${period} — ${season}${bt ? `; ${bt}` : ''}${status}`;
}

// Whether an agent may stake a signal. The flag's `tier` alone is the wrong gate: every NBA
// situational flag is written tier 'tracking' while its def is a 'candidate', so a 19-8 TV-under
// read as "never bet" and the fleet skipped it. Rule: active/validated tiers are bettable unless
// the live season says otherwise; a tracking flag earns bettable once this season's record is
// winning on 5+ bets AND it has a validated back-test. Losing this season on 20+ bets = never.
function signalBettable(tier: unknown, seasonW: number, seasonL: number, hasBacktest: boolean): { bettable: boolean; note: string | null } {
  const n = seasonW + seasonL;
  const hit = n > 0 ? seasonW / n : null;
  if (n >= 20 && hit != null && hit < 0.5) return { bettable: false, note: `LOSING THIS SEASON (${seasonW}-${seasonL}) — context only` };
  const t = String(tier ?? '');
  if (t === 'active' || t === 'validated') return { bettable: true, note: null };
  if (n >= 5 && seasonW > seasonL && hasBacktest) return { bettable: true, note: null };
  if (n < 5) return { bettable: false, note: 'TRACKING ONLY — no live record yet' };
  return { bettable: false, note: `TRACKING ONLY — season ${seasonW}-${seasonL} not yet winning` };
}

// Project one basketball flag row to the agent shape. Mirrors formatSlateFlag, but the two records
// come from different places than football: the flag row carries record_text (the back-test) +
// trigger_text (why it fired), and {sport}_signal_defs carries the season-to-date counters (the
// nightly grader writes season_* on the def; there are no signal_performance rows for basketball).
function formatBasketballFlag(
  row: Record<string, unknown>,
  defMap?: Map<string, Record<string, unknown>>
): Record<string, unknown> {
  const signalKey = String(row.signal_key ?? '');
  const def = defMap?.get(signalKey);
  const hasSeason = !!def && (def.season_wins != null || def.season_losses != null);
  const rawMarket = String(row.market ?? '');
  const isH1 = BASKETBALL_H1_MARKETS.has(rawMarket);
  const sw = Number(def?.season_wins ?? 0), sl = Number(def?.season_losses ?? 0), sp = Number(def?.season_pushes ?? 0);
  const seasonRecord = hasSeason ? `${sw}-${sl}${sp ? `-${sp}` : ''}` : null;
  const seasonHit = hasSeason && sw + sl > 0 ? Math.round((sw / (sw + sl)) * 1000) / 10 : null;
  const seasonRoi = hasSeason && def!.season_roi != null ? Number(def!.season_roi) : null;
  const backtestRecord = (row.record_text ?? def?.record_text ?? null) as string | null;
  const gate = signalBettable(row.tier, sw, sl, backtestRecord != null || def?.typical_hit != null);
  return {
    rule: signalKey,
    name: def?.display_name ?? null,
    display_name: def?.display_name ?? null,
    bettable: gate.bettable,
    bettable_note: gate.note,
    // Base market + period: an h1_spread flag is a SPREAD bet with period 'h1'.
    market: isH1 ? rawMarket.replace('h1_', '') : (rawMarket || null),
    period: isH1 ? 'h1' : 'full',
    raw_market: rawMarket || null,
    side: row.side ?? null,
    // Flat records (survive compaction; the nested objects below may not).
    season_record: seasonRecord,
    season_hit_rate: seasonHit,
    season_roi: seasonRoi,
    season_sample: hasSeason ? sw + sl + sp : null,
    backtest_record: backtestRecord,
    record_brief: `${seasonRecord ? `season ${seasonRecord}${seasonHit != null ? ` (${seasonHit}%)` : ''}` : 'no season record yet'}; back-test ${backtestRecord ?? def?.typical_hit ?? 'n/a'}`,
    line: row.line ?? null,
    bet_team: row.bet_team ?? null,
    bet_direction: row.bet_direction ?? null,
    bet_line: row.bet_line ?? null,
    tier: row.tier ?? null,
    conviction: row.conviction ?? null,
    stake_units: row.stake_units ?? null,
    grade_line: row.grade_line ?? null,
    edge: row.edge ?? null,
    trigger: row.trigger_text ?? null,
    mammoth: false,
    all_time: {
      validated_hit: def?.typical_hit ?? null,
      record: backtestRecord,
      one_liner: def?.one_liner ?? null,
      why_it_works: def?.why_it_works ?? null,
      bet_direction: def?.bet_direction ?? null,
    },
    season_to_date: hasSeason ? {
      sample: sw + sl + sp,
      record: seasonRecord,
      hit_rate: seasonHit,
      roi: seasonRoi,
      text: def!.season_record_text ?? null,
    } : null,
  };
}

// 1H lines for the vegas_lines.first_half block. The submit tool stamps a 1H total from
// vegas_lines.first_half.total_close and a 1H spread/ML from h1_rl / h1_ml, so those keys matter.
// College: the input view's h1_* columns (Odds API per-event capture) first, the model rows' market
// columns as the fallback. NBA: the view has no 1H columns, so the model rows' consensus stands in.
function basketballFirstHalfLines(game: Record<string, unknown>, model: NBAModelRows | null): Record<string, unknown> | null {
  const h1Spread = model?.h1_spread ?? null;
  const h1Total = model?.h1_total ?? null;
  const homeSpread = asNumber(game.h1_spread) ?? asNumber(h1Spread?.market_home_spread);
  const total = asNumber(game.h1_total) ?? asNumber(h1Total?.market_total ?? h1Spread?.market_total);
  if (homeSpread === null && total === null) return null;
  return {
    home_spread: homeSpread,
    away_spread: homeSpread === null ? null : -homeSpread,
    total,
    total_close: total,
    ml_home_close: fmtML(game.h1_home_moneyline),
    ml_away_close: fmtML(game.h1_away_moneyline),
    as_of: game.h1_lines_as_of ?? h1Spread?.as_of ?? h1Total?.as_of ?? null,
    source: game.h1_spread != null ? 'Odds API 1H capture' : 'Odds API 1H consensus at the model run',
  };
}

// ncaab_slate_flags for the slate date (football flag contract + CBBD game_id + plain-language
// trigger_text / record_text). Every market is kept here; the formatter splits bettable vs excluded.
async function fetchNCAABFlagsByGameId(
  cfbClient: SupabaseClient,
  targetDate: string
): Promise<Map<string, Record<string, unknown>[]>> {
  const result = new Map<string, Record<string, unknown>[]>();
  try {
    const { data, error } = await cfbClient
      .from('ncaab_slate_flags')
      .select('game_id, game_date, game, signal_key, market, side, tier, conviction, stake_units, line, edge, bet_team, bet_direction, bet_line, grade_line, trigger_text, record_text')
      .eq('game_date', targetDate);
    if (error || !data) {
      console.warn('[agentGameHelpers] ncaab_slate_flags fetch failed:', error?.message || 'No data');
      return result;
    }
    for (const row of data as Record<string, unknown>[]) {
      const gid = String(row.game_id ?? '');
      if (!gid) continue;
      if (!result.has(gid)) result.set(gid, []);
      result.get(gid)!.push(row);
    }
  } catch (error) {
    console.warn('[agentGameHelpers] ncaab_slate_flags fetch threw:', (error as Error).message);
  }
  return result;
}

// ncaab_injury_report (covers.com, one snapshot per day, CBBD team_id). The snapshot for
// targetDate may not exist yet early in the morning, so take the newest snapshot on or before
// it, per team. Out → Doubtful → Questionable first.
async function fetchNCAABInjuriesByTeamId(
  cfbClient: SupabaseClient,
  teamIds: string[],
  targetDate: string
): Promise<Map<string, Record<string, unknown>[]>> {
  const result = new Map<string, Record<string, unknown>[]>();
  if (teamIds.length === 0) return result;
  try {
    const { data, error } = await cfbClient
      .from('ncaab_injury_report')
      .select('team_id, team_name, player, pos, status, detail, reported, note, snapshot_date')
      .in('team_id', teamIds)
      .lte('snapshot_date', targetDate)
      .order('snapshot_date', { ascending: false });
    if (error || !data) {
      console.warn('[agentGameHelpers] ncaab_injury_report fetch failed:', error?.message || 'No data');
      return result;
    }
    const snapshotByTeam = new Map<string, string>();
    for (const row of data as Record<string, unknown>[]) {
      const teamKey = String(row.team_id ?? '');
      const snap = String(row.snapshot_date ?? '');
      if (!teamKey) continue;
      const keep = snapshotByTeam.get(teamKey) ?? snap;
      snapshotByTeam.set(teamKey, keep);
      if (snap !== keep) continue;
      if (!result.has(teamKey)) result.set(teamKey, []);
      result.get(teamKey)!.push({
        player: row.player, pos: row.pos, status: row.status, injury: row.detail,
        reported: row.reported, note: row.note, as_of: row.snapshot_date,
      });
    }
    const rank: Record<string, number> = { Out: 0, Doubtful: 1, Questionable: 2 };
    for (const list of result.values()) {
      list.sort((a, b) => (rank[String(a.status)] ?? 9) - (rank[String(b.status)] ?? 9));
    }
  } catch (error) {
    console.warn('[agentGameHelpers] ncaab_injury_report fetch threw:', (error as Error).message);
  }
  return result;
}

// ncaab_team_trends: one row per team per (season, through_date), CBBD team_id. Newest row wins.
// Same column contract as cfb_team_trends, so filterSeasonTeamTrend / matchupEntry apply.
async function fetchNCAABTeamTrendsByTeamId(
  cfbClient: SupabaseClient,
  teamIds: string[]
): Promise<Map<string, Record<string, unknown>>> {
  const result = new Map<string, Record<string, unknown>>();
  if (teamIds.length === 0) return result;
  try {
    const { data, error } = await cfbClient
      .from('ncaab_team_trends')
      .select('team_id, team_name, season, through_date, games, su_record, su_w, su_l, ats_w, ats_l, ats_p, ats_pct, ou_o, ou_u, ou_p, over_pct, last5_su, last5_ats, last5_ou, matchups')
      .in('team_id', teamIds)
      .order('season', { ascending: false })
      .order('through_date', { ascending: false });
    if (error || !data) {
      console.warn('[agentGameHelpers] ncaab_team_trends fetch failed:', error?.message || 'No data');
      return result;
    }
    for (const row of data as Record<string, unknown>[]) {
      const key = String(row.team_id ?? '');
      if (key && !result.has(key)) result.set(key, row);
    }
  } catch (error) {
    console.warn('[agentGameHelpers] ncaab_team_trends fetch threw:', (error as Error).message);
  }
  return result;
}

// =============================================================================
// MLB Perfect Storm reference data — bucket boundaries + abbreviations
// MUST stay in sync with cfb_automation/scripts/mlb/mlb_daily_regression_report.py.
// If those Python constants change, mirror the change here too — the LLM
// reads the same `accuracy_signals.edge_bucket` strings the regression
// report writes, so any drift produces nonsense lookups.
// =============================================================================

const MLB_ML_EDGE_BUCKETS: ReadonlyArray<readonly [number, string]> = [
  [7, '7%+'], [4, '4-6.9%'], [2, '2-3.9%'], [0, '<2%'],
];
const MLB_OU_EDGE_BUCKETS: ReadonlyArray<readonly [number, string]> = [
  [1.5, '1.5+'], [1.0, '1.0-1.49'], [0.5, '0.5-0.99'], [0, '<0.5'],
];
const MLB_F5_ML_EDGE_BUCKETS: ReadonlyArray<readonly [number, string]> = [
  [20, '20%+'], [10, '10-19.9%'], [5, '5-9.9%'], [0, '<5%'],
];
const MLB_F5_OU_EDGE_BUCKETS: ReadonlyArray<readonly [number, string]> = [
  [1.0, '1.0+'], [0.5, '0.5-0.99'], [0, '<0.5'],
];

// Mirrors _NAME_TO_ABBR in mlb_daily_regression_report.py.
const MLB_TEAM_ABBR: Record<string, string> = {
  'arizona diamondbacks': 'AZ', 'atlanta braves': 'ATL', 'baltimore orioles': 'BAL',
  'boston red sox': 'BOS', 'chicago cubs': 'CHC', 'chicago white sox': 'CWS',
  'cincinnati reds': 'CIN', 'cleveland guardians': 'CLE', 'colorado rockies': 'COL',
  'detroit tigers': 'DET', 'houston astros': 'HOU', 'kansas city royals': 'KC',
  'los angeles angels': 'LAA', 'los angeles dodgers': 'LAD', 'miami marlins': 'MIA',
  'milwaukee brewers': 'MIL', 'minnesota twins': 'MIN', 'new york mets': 'NYM',
  'new york yankees': 'NYY', 'oakland athletics': 'ATH', 'las vegas athletics': 'ATH',
  'athletics': 'ATH', 'philadelphia phillies': 'PHI', 'pittsburgh pirates': 'PIT',
  'san diego padres': 'SD', 'san francisco giants': 'SF', 'seattle mariners': 'SEA',
  'st louis cardinals': 'STL', 'st. louis cardinals': 'STL', 'tampa bay rays': 'TB',
  'texas rangers': 'TEX', 'toronto blue jays': 'TOR', 'washington nationals': 'WSH',
};

function mlbTeamAbbr(name: unknown): string | null {
  if (typeof name !== 'string' || !name) return null;
  const key = name.toLowerCase().replace(/\./g, '').trim();
  return MLB_TEAM_ABBR[key] ?? null;
}

// Same shape as edge_bucket() in mlb_daily_regression_report.py:
// labels carry an explicit '+' or '-' prefix so positive (model sees value)
// and negative (market is ahead) edges land in different buckets.
function edgeBucketLabel(
  val: number | null | undefined,
  buckets: ReadonlyArray<readonly [number, string]>,
): string | null {
  if (val == null || !Number.isFinite(val)) return null;
  const absVal = Math.abs(val);
  const sign = val < 0 ? '-' : '+';
  for (const [threshold, label] of buckets) {
    if (absVal >= threshold) return `${sign}${label}`;
  }
  return `${sign}${buckets[buckets.length - 1][1]}`;
}

// Day-of-week label as used by the regression report's breakdown table.
// Matches Python's date.weekday()-driven ['Mon','Tue',...] indexing.
function mlbDowLabel(targetDate: string): string {
  const labels = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
  // Use UTC parsing so the worker's TZ doesn't shift the date.
  const d = new Date(`${targetDate}T12:00:00Z`);
  return labels[d.getUTCDay()];
}

interface MLBBucketRow {
  bet_type: string;
  bucket: string | null;
  side: string | null;
  fav_dog: string | null;
  direction: string | null;
  games: number;
  win_pct: number | null;
  roi_pct: number | null;
  units_won: number | null;
}

interface MLBBreakdownRow {
  bet_type: string;
  breakdown_type: string;       // 'dow' | 'team'
  breakdown_value: string;
  games: number;
  win_pct: number | null;
  roi_pct: number | null;
}

interface MLBSuggestedPick {
  game_pk: number | string;
  bet_type: string;             // full_ml / full_rl / full_ou / f5_ml / f5_rl / f5_ou
  pick: string;
  perfect_storm_tier?: string;  // hammer / ps / lean / watch
  bucket_roi_pct?: number | null;
  bucket_win_pct?: number | null;
  edge_bucket?: string | null;
  edge_at_suggestion?: number | null;
  reasoning?: string;
}

async function fetchMLBGames(
  cfbClient: SupabaseClient,
  mainClient: SupabaseClient,
  targetDate: string
): Promise<GameFetchResult> {
  // MLB uses official_date (YYYY-MM-DD) not game_date
  const { data: strictGames, error: gamesError } = await cfbClient
    .from('mlb_games_today')
    .select('*')
    .eq('official_date', targetDate)
    .or('is_active.eq.true,is_active.is.null')
    .or('is_completed.eq.false,is_completed.is.null')
    .order('game_time_et', { ascending: true });

  let games = strictGames || [];
  if (games.length === 0 && !gamesError) {
    // Fallback: relaxed query without status filters
    const { data: relaxedGames } = await cfbClient
      .from('mlb_games_today')
      .select('*')
      .eq('official_date', targetDate)
      .order('game_time_et', { ascending: true });
    games = (relaxedGames || []).filter((g: Record<string, unknown>) =>
      g.is_postponed !== true && g.is_completed !== true
    );
  }

  if (games.length === 0) {
    return { games: [], formattedGames: [] };
  }

  // Fetch signals for today's games
  let signalsByGamePk = new Map<string, Record<string, unknown>>();
  try {
    const { data: signalRows } = await cfbClient
      .from('mlb_game_signals')
      .select('game_pk, home_signals, away_signals, game_signals');
    if (signalRows) {
      for (const row of signalRows as Record<string, unknown>[]) {
        const pk = String(Math.trunc(Number(row.game_pk)));
        signalsByGamePk.set(pk, row);
      }
    }
  } catch (err) {
    console.warn('[agentGameHelpers] MLB signals fetch failed:', (err as Error).message);
  }

  // Fetch latest odds snapshot per game so we can surface runline juice
  // (-1.5 / -0.5 odds) in the agent payload. mlb_games_today carries the
  // spread points but not the spread odds — those live in mlb_odds_snapshots.
  // Without this the agent can't reason about ML→RL swap economics.
  const latestOddsByGamePk = new Map<string, Record<string, unknown>>();
  try {
    const gamePks = games.map(g => Math.trunc(Number(g.game_pk))).filter(n => Number.isFinite(n));
    if (gamePks.length > 0) {
      const { data: oddsRows } = await cfbClient
        .from('mlb_odds_snapshots')
        .select('game_pk,fetched_at,home_spread_odds,away_spread_odds,total_over_odds,total_under_odds,f5_home_spread_odds,f5_away_spread_odds,f5_total_over_odds,f5_total_under_odds')
        .in('game_pk', gamePks)
        .order('fetched_at', { ascending: false });
      // Take the first (latest) row per game_pk.
      for (const row of (oddsRows || []) as Record<string, unknown>[]) {
        const pk = String(Math.trunc(Number(row.game_pk)));
        if (!latestOddsByGamePk.has(pk)) latestOddsByGamePk.set(pk, row);
      }
    }
  } catch (err) {
    console.warn('[agentGameHelpers] MLB odds-snapshots fetch failed:', (err as Error).message);
  }

  // Fetch the three Perfect Storm reference tables ONCE per slate. These
  // are slate-wide lookups, not per-game — re-fetching per game would be
  // ~15× wasteful. Total payload here is ~50-100 small rows.
  const bucketRows: MLBBucketRow[] = [];
  const breakdownRows: MLBBreakdownRow[] = [];
  let suggestedPicks: MLBSuggestedPick[] = [];

  try {
    const [bucketResp, breakdownResp, regReportResp] = await Promise.all([
      cfbClient.from('mlb_model_bucket_accuracy').select('*'),
      cfbClient.from('mlb_model_breakdown_accuracy').select('*'),
      cfbClient
        .from('mlb_regression_report')
        .select('suggested_picks')
        .eq('report_date', targetDate)
        .maybeSingle(),
    ]);

    if (bucketResp.data) {
      for (const r of bucketResp.data as Record<string, unknown>[]) {
        bucketRows.push({
          bet_type: String(r.bet_type || ''),
          bucket: r.bucket as string | null,
          side: (r.side as string | null) || null,
          fav_dog: (r.fav_dog as string | null) || null,
          direction: (r.direction as string | null) || null,
          games: Number(r.games || 0),
          win_pct: r.win_pct == null ? null : Number(r.win_pct),
          roi_pct: r.roi_pct == null ? null : Number(r.roi_pct),
          units_won: r.units_won == null ? null : Number(r.units_won),
        });
      }
    }
    if (breakdownResp.data) {
      for (const r of breakdownResp.data as Record<string, unknown>[]) {
        breakdownRows.push({
          bet_type: String(r.bet_type || ''),
          breakdown_type: String(r.breakdown_type || ''),
          breakdown_value: String(r.breakdown_value || ''),
          games: Number(r.games || 0),
          win_pct: r.win_pct == null ? null : Number(r.win_pct),
          roi_pct: r.roi_pct == null ? null : Number(r.roi_pct),
        });
      }
    }
    const rawSuggested = (regReportResp.data as Record<string, unknown> | null)?.suggested_picks;
    if (Array.isArray(rawSuggested)) {
      suggestedPicks = rawSuggested as MLBSuggestedPick[];
    }
  } catch (err) {
    console.warn('[agentGameHelpers] MLB Perfect Storm reference fetch failed:', (err as Error).message);
  }

  // Index the breakdown table for O(1) lookup. Bucket lookup stays as a
  // linear scan — the table is ~40 rows total so indexing isn't worth it.
  const dowRoiIdx = new Map<string, number | null>();
  const teamRoiIdx = new Map<string, number | null>();
  for (const r of breakdownRows) {
    if (r.breakdown_type === 'dow') {
      dowRoiIdx.set(`${r.bet_type}|${r.breakdown_value}`, r.roi_pct);
    } else if (r.breakdown_type === 'team') {
      teamRoiIdx.set(`${r.bet_type}|${r.breakdown_value}`, r.roi_pct);
    }
  }

  // Index suggested_picks by game_pk (a game can have multiple picks —
  // e.g. F5 RL + full O/U on the same game).
  const psPicksByGamePk = new Map<string, MLBSuggestedPick[]>();
  for (const p of suggestedPicks) {
    const pk = String(Math.trunc(Number(p.game_pk)));
    if (!psPicksByGamePk.has(pk)) psPicksByGamePk.set(pk, []);
    psPicksByGamePk.get(pk)!.push(p);
  }

  const dowLabel = mlbDowLabel(targetDate);

  // Fetch polymarket data
  const polymarketByGameKey = await fetchPolymarketByGameKey(mainClient, 'mlb', games.map(g => ({
    away_team: g.away_team_name,
    home_team: g.home_team_name,
  })));

  const formattedGames = games.map((game: Record<string, unknown>) => {
    const pk = String(Math.trunc(Number(game.game_pk)));
    return formatMLBGame(
      game,
      polymarketByGameKey.get(toGameKey('mlb', game.away_team_name, game.home_team_name)) || null,
      signalsByGamePk.get(pk) || null,
      latestOddsByGamePk.get(pk) || null,
      bucketRows,
      dowRoiIdx,
      teamRoiIdx,
      psPicksByGamePk.get(pk) || [],
      dowLabel,
    );
  });
  return { games, formattedGames };
}

// Look up a bucket-accuracy row matching every supplied filter. Mirrors
// bucket_lookup() in mlb_daily_regression_report.py — only filters with a
// non-null value participate in the match.
function findMlbBucket(
  rows: MLBBucketRow[],
  filters: { bet_type: string; bucket: string | null; side?: string | null; fav_dog?: string | null; direction?: string | null },
): MLBBucketRow | null {
  for (const r of rows) {
    if (r.bet_type !== filters.bet_type) continue;
    if (filters.bucket != null && r.bucket !== filters.bucket) continue;
    if (filters.side != null && r.side !== filters.side) continue;
    if (filters.fav_dog != null && r.fav_dog !== filters.fav_dog) continue;
    if (filters.direction != null && r.direction !== filters.direction) continue;
    return r;
  }
  return null;
}

function formatMLBGame(
  game: Record<string, unknown>,
  polymarket: Record<string, unknown> | null,
  signals: Record<string, unknown> | null,
  latestOdds: Record<string, unknown> | null,
  bucketRows: MLBBucketRow[],
  dowRoiIdx: Map<string, number | null>,
  teamRoiIdx: Map<string, number | null>,
  psPicks: MLBSuggestedPick[],
  dowLabel: string,
): Record<string, unknown> {
  const gameId = String(game.game_pk);
  const homeName = game.home_team_name as string | null;
  const awayName = game.away_team_name as string | null;
  const homeAbbr = mlbTeamAbbr(homeName);
  const awayAbbr = mlbTeamAbbr(awayName);

  const homeML = game.home_ml as number | null;
  const awayML = game.away_ml as number | null;
  const homeSpread = game.home_spread as number | null;
  const awaySpread = game.away_spread as number | null;
  const f5HomeML = game.f5_home_ml as number | null;
  const f5AwayML = game.f5_away_ml as number | null;
  const f5HomeSpread = game.f5_home_spread as number | null;
  const f5AwaySpread = game.f5_away_spread as number | null;

  // Spread odds (the runline juice) live in mlb_odds_snapshots, not
  // mlb_games_today. They're what the agent needs to evaluate ML→RL swaps.
  const homeSpreadOdds = (latestOdds?.home_spread_odds as number | null) ?? null;
  const awaySpreadOdds = (latestOdds?.away_spread_odds as number | null) ?? null;
  const totalOverOdds = (latestOdds?.total_over_odds as number | null) ?? null;
  const totalUnderOdds = (latestOdds?.total_under_odds as number | null) ?? null;
  const f5HomeSpreadOdds = (latestOdds?.f5_home_spread_odds as number | null) ?? null;
  const f5AwaySpreadOdds = (latestOdds?.f5_away_spread_odds as number | null) ?? null;
  const f5TotalOverOdds = (latestOdds?.f5_total_over_odds as number | null) ?? null;
  const f5TotalUnderOdds = (latestOdds?.f5_total_under_odds as number | null) ?? null;

  // Parse signals arrays (they may be stringified JSON)
  const parseSignals = (raw: unknown): string[] => {
    if (!raw) return [];
    const arr = Array.isArray(raw) ? raw : [];
    return arr.map((s: unknown) => {
      if (typeof s === 'string') {
        try { const p = JSON.parse(s); return p.message || String(s); } catch { return String(s); }
      }
      if (s && typeof s === 'object') return (s as Record<string, unknown>).message as string || '';
      return '';
    }).filter(Boolean);
  };

  const gameSignals = signals ? parseSignals(signals.game_signals) : [];
  const homeSignals = signals ? parseSignals(signals.home_signals) : [];
  const awaySignals = signals ? parseSignals(signals.away_signals) : [];
  const allSignals = [...gameSignals, ...homeSignals, ...awaySignals];

  // ── Compute Perfect Storm accuracy_signals for all 6 MLB bet types. ──
  // Mirrors the regression report's classifier — for each bet type we
  // surface the same three inputs that drive its `acc_score`:
  //   1. day-of-week ROI for the bet type
  //   2. team(s) ROI for the bet type
  //   3. edge bucket ROI for THIS game's edge magnitude
  // The agent then uses these alongside its `trust_model` personality
  // dial to decide how much weight to give the model's conviction.
  // RL buckets mirror their underlying ML buckets (the regression report
  // doesn't grade RL separately — it swaps ML→RL after PS classification).
  const homeMLEdge = (game.home_ml_edge_pct as number | null) ?? null;
  const awayMLEdge = (game.away_ml_edge_pct as number | null) ?? null;
  const ouEdge = (game.ou_edge as number | null) ?? null;
  const ouDirRaw = (game.ou_direction as string | null) ?? null;  // 'OVER' / 'UNDER'
  const f5HomeMLEdge = (game.f5_home_ml_edge_pct as number | null) ?? null;
  const f5AwayMLEdge = (game.f5_away_ml_edge_pct as number | null) ?? null;
  const f5OuEdge = (game.f5_ou_edge as number | null) ?? null;

  // Pick the side (home/away) the model favors and convert to bucket label.
  const fullMLBest = pickModelSide(homeMLEdge, awayMLEdge, homeML, awayML);
  const f5MLBest = pickModelSide(f5HomeMLEdge, f5AwayMLEdge, f5HomeML, f5AwayML);

  const fullMLBucket = fullMLBest
    ? edgeBucketLabel(fullMLBest.edge, MLB_ML_EDGE_BUCKETS)
    : null;
  const f5MLBucket = f5MLBest
    ? edgeBucketLabel(f5MLBest.edge, MLB_F5_ML_EDGE_BUCKETS)
    : null;

  const fullOuBucket = edgeBucketLabel(ouEdge, MLB_OU_EDGE_BUCKETS);
  const f5OuBucket = edgeBucketLabel(f5OuEdge, MLB_F5_OU_EDGE_BUCKETS);

  const f5OuDir = f5OuEdge == null ? null : (f5OuEdge > 0 ? 'over' : 'under');

  const accuracySignals: Record<string, unknown> = {
    dow: dowLabel,
    full_ml: buildAccuracyBlock({
      bet_type: 'full_ml',
      dow_label: dowLabel,
      home_abbr: homeAbbr,
      away_abbr: awayAbbr,
      bucket: fullMLBucket,
      side: fullMLBest?.side ?? null,
      fav_dog: fullMLBest?.favDog ?? null,
      direction: null,
      bucketRows,
      dowRoiIdx,
      teamRoiIdx,
      modelSide: fullMLBest?.side ?? null,
    }),
    full_rl: buildAccuracyBlock({
      bet_type: 'full_ml',  // RL inherits ML's bucket signal — see comment above
      dow_label: dowLabel,
      home_abbr: homeAbbr,
      away_abbr: awayAbbr,
      bucket: fullMLBucket,
      side: fullMLBest?.side ?? null,
      fav_dog: fullMLBest?.favDog ?? null,
      direction: null,
      bucketRows,
      dowRoiIdx,
      teamRoiIdx,
      modelSide: fullMLBest?.side ?? null,
      borrowedFrom: 'full_ml',
    }),
    full_ou: buildAccuracyBlock({
      bet_type: 'full_ou',
      dow_label: dowLabel,
      home_abbr: homeAbbr,
      away_abbr: awayAbbr,
      bucket: fullOuBucket,
      side: null,
      fav_dog: null,
      direction: ouDirRaw,
      bucketRows,
      dowRoiIdx,
      teamRoiIdx,
      modelSide: null,
    }),
    f5_ml: buildAccuracyBlock({
      bet_type: 'f5_ml',
      dow_label: dowLabel,
      home_abbr: homeAbbr,
      away_abbr: awayAbbr,
      bucket: f5MLBucket,
      side: f5MLBest?.side ?? null,
      fav_dog: null,  // f5_ml buckets aren't sliced by fav/dog in the report
      direction: null,
      bucketRows,
      dowRoiIdx,
      teamRoiIdx,
      modelSide: f5MLBest?.side ?? null,
    }),
    f5_rl: buildAccuracyBlock({
      bet_type: 'f5_ml',  // RL inherits ML's bucket signal
      dow_label: dowLabel,
      home_abbr: homeAbbr,
      away_abbr: awayAbbr,
      bucket: f5MLBucket,
      side: f5MLBest?.side ?? null,
      fav_dog: null,
      direction: null,
      bucketRows,
      dowRoiIdx,
      teamRoiIdx,
      modelSide: f5MLBest?.side ?? null,
      borrowedFrom: 'f5_ml',
    }),
    f5_ou: buildAccuracyBlock({
      bet_type: 'f5_ou',
      dow_label: dowLabel,
      home_abbr: homeAbbr,
      away_abbr: awayAbbr,
      bucket: f5OuBucket,
      side: null,
      fav_dog: null,
      direction: f5OuDir,
      bucketRows,
      dowRoiIdx,
      teamRoiIdx,
      modelSide: null,
    }),
  };

  // Perfect Storm tag(s) from today's regression report. These are the
  // post-classification, post-ML→RL-swap picks already filtered to PS-tier
  // criteria. The agent should treat these as "the regression report
  // surfaced this; weight per your trust_model setting."
  const perfectStormTags = psPicks.map(p => ({
    bet_type: p.bet_type,
    pick: p.pick,
    perfect_storm_tier: p.perfect_storm_tier ?? null,
    bucket_roi_pct: p.bucket_roi_pct ?? null,
    bucket_win_pct: p.bucket_win_pct ?? null,
    edge_bucket: p.edge_bucket ?? null,
    edge_at_suggestion: p.edge_at_suggestion ?? null,
    reasoning: p.reasoning ?? null,
  }));

  return {
    game_id: gameId,
    matchup: `${awayName} @ ${homeName}`,
    away_team: awayName,
    home_team: homeName,
    away_team_abbr: awayAbbr,
    home_team_abbr: homeAbbr,
    game_date: game.official_date,
    game_time: game.game_time_et,
    status: game.status,
    starting_pitchers: {
      away_sp: game.away_sp_name || 'TBD',
      away_sp_confirmed: game.away_sp_confirmed ?? false,
      home_sp: game.home_sp_name || 'TBD',
      home_sp_confirmed: game.home_sp_confirmed ?? false,
    },
    // Six bet shapes side-by-side. Agent picks one bet_type+period combo
    // per game (or skips). RL odds (the runline juice) come from
    // mlb_odds_snapshots; mlb_games_today only carries the spread points.
    vegas_lines: {
      // Convenience summary strings for the LLM
      spread_summary: `${awayName} ${fmtSpread(awaySpread)} / ${homeName} ${fmtSpread(homeSpread)}`,
      ml_summary: `${awayName} ${fmtML(awayML) ?? 'N/A'} / ${homeName} ${fmtML(homeML) ?? 'N/A'}`,
      // Full-game
      full_ml: { home: fmtML(homeML), away: fmtML(awayML) },
      full_rl: {
        home_spread: homeSpread, home_odds: fmtML(homeSpreadOdds),
        away_spread: awaySpread, away_odds: fmtML(awaySpreadOdds),
      },
      full_ou: {
        line: game.total_line ?? null,
        over_odds: fmtML(totalOverOdds), under_odds: fmtML(totalUnderOdds),
      },
      // First 5 innings
      f5_ml: { home: fmtML(f5HomeML), away: fmtML(f5AwayML) },
      f5_rl: {
        home_spread: f5HomeSpread, home_odds: fmtML(f5HomeSpreadOdds),
        away_spread: f5AwaySpread, away_odds: fmtML(f5AwaySpreadOdds),
      },
      f5_ou: {
        line: game.f5_total_line ?? null,
        over_odds: fmtML(f5TotalOverOdds), under_odds: fmtML(f5TotalUnderOdds),
      },
      // Legacy flat fields kept so the existing prompt language still
      // resolves them — remove only after the v1_mlb prompt is rewritten
      // to consume the structured blocks above.
      home_spread: homeSpread,
      away_spread: awaySpread,
      home_ml: fmtML(homeML),
      away_ml: fmtML(awayML),
      total: game.total_line,
    },
    model_predictions: {
      // Full game
      ml_home_win_prob: game.ml_home_win_prob,
      ml_away_win_prob: game.ml_away_win_prob,
      home_ml_edge_pct: homeMLEdge,
      away_ml_edge_pct: awayMLEdge,
      home_ml_strong_signal: game.home_ml_strong_signal,
      away_ml_strong_signal: game.away_ml_strong_signal,
      ou_direction: ouDirRaw,
      ou_edge: ouEdge,
      ou_fair_total: game.ou_fair_total,
      ou_strong_signal: game.ou_strong_signal,
      ou_moderate_signal: game.ou_moderate_signal,
      // First 5 innings
      f5_home_win_prob: game.f5_home_win_prob,
      f5_away_win_prob: game.f5_away_win_prob,
      f5_home_ml_edge_pct: f5HomeMLEdge,
      f5_away_ml_edge_pct: f5AwayMLEdge,
      f5_home_ml_strong_signal: game.f5_home_ml_strong_signal,
      f5_away_ml_strong_signal: game.f5_away_ml_strong_signal,
      f5_ou_edge: f5OuEdge,
      f5_fair_total: game.f5_fair_total,
      is_final_prediction: game.is_final_prediction,
    },
    accuracy_signals: accuracySignals,
    perfect_storm: perfectStormTags.length > 0 ? perfectStormTags : null,
    weather: {
      temperature_f: (game as Record<string, unknown>).temperature_f ?? null,
      wind_speed_mph: (game as Record<string, unknown>).wind_speed_mph ?? null,
      wind_direction: (game as Record<string, unknown>).wind_direction ?? null,
      sky: (game as Record<string, unknown>).sky ?? null,
      weather_confirmed: game.weather_confirmed ?? null,
    },
    signals: allSignals.length > 0 ? allSignals : null,
    polymarket,
    game_data_complete: {
      source_table: 'mlb_games_today',
      raw_game_data: game,
    },
  };
}

// Pick the side (home/away) the model favors based on edge_pct, mirroring
// the regression report's `side = "home" if h_edge >= a_edge else "away"`
// logic. Returns null if both edges are missing. Also returns the
// favorite/underdog tag for the picked side (used for full_ml bucket
// lookup, which is sliced by fav/dog).
function pickModelSide(
  homeEdge: number | null,
  awayEdge: number | null,
  homeML: number | null,
  awayML: number | null,
): { side: 'home' | 'away'; edge: number; favDog: 'favorite' | 'underdog' | null } | null {
  if (homeEdge == null && awayEdge == null) return null;
  const h = homeEdge ?? -Infinity;
  const a = awayEdge ?? -Infinity;
  const side: 'home' | 'away' = h >= a ? 'home' : 'away';
  const edge = side === 'home' ? (homeEdge ?? 0) : (awayEdge ?? 0);
  const ml = side === 'home' ? homeML : awayML;
  let favDog: 'favorite' | 'underdog' | null = null;
  if (typeof ml === 'number' && Number.isFinite(ml)) {
    favDog = ml < 0 ? 'favorite' : 'underdog';
  }
  return { side, edge, favDog };
}

interface AccuracyBlockArgs {
  bet_type: string;
  dow_label: string;
  home_abbr: string | null;
  away_abbr: string | null;
  bucket: string | null;
  side: string | null;
  fav_dog: string | null;
  direction: string | null;
  bucketRows: MLBBucketRow[];
  dowRoiIdx: Map<string, number | null>;
  teamRoiIdx: Map<string, number | null>;
  modelSide: string | null;          // for ML/RL: which team the model picks
  borrowedFrom?: string;             // set when we mirror ML buckets onto RL
}

// One accuracy_signals sub-block per bet type. Surfaces the three ROI
// inputs the regression report uses to compute acc_score:
//   - dow_roi_pct: bet type performance on this day-of-week
//   - team ROI: subject team(s) performance for this bet type
//   - edge_bucket_roi_pct: bucket performance for this game's edge slice
// All ROI values are %; positive = profitable historically.
function buildAccuracyBlock(args: AccuracyBlockArgs): Record<string, unknown> {
  const isOu = args.bet_type === 'full_ou' || args.bet_type === 'f5_ou';
  const dowRoi = args.dowRoiIdx.get(`${args.bet_type}|${args.dow_label}`) ?? null;
  const homeTeamRoi = args.home_abbr
    ? args.teamRoiIdx.get(`${args.bet_type}|${args.home_abbr}`) ?? null
    : null;
  const awayTeamRoi = args.away_abbr
    ? args.teamRoiIdx.get(`${args.bet_type}|${args.away_abbr}`) ?? null
    : null;

  const bucketRow = args.bucket
    ? findMlbBucket(args.bucketRows, {
        bet_type: args.bet_type,
        bucket: args.bucket,
        side: args.side,
        fav_dog: args.fav_dog,
        direction: isOu && args.direction ? args.direction : null,
      })
    : null;

  const out: Record<string, unknown> = {
    dow_roi_pct: dowRoi,
    home_team_roi_pct: homeTeamRoi,
    away_team_roi_pct: awayTeamRoi,
    edge_bucket: args.bucket,
    edge_bucket_roi_pct: bucketRow?.roi_pct ?? null,
    edge_bucket_win_pct: bucketRow?.win_pct ?? null,
    edge_bucket_sample: bucketRow?.games ?? null,
    model_side: args.modelSide,                 // 'home' | 'away' | null (OU)
  };
  if (args.borrowedFrom) {
    out.note = `bucket signal mirrored from ${args.borrowedFrom} — RL is graded against the same edge bucket as the underlying ML pick`;
  }
  return out;
}

// =============================================================================
// Enrichment Data Fetchers
// =============================================================================

async function fetchPolymarketByGameKey(
  mainClient: SupabaseClient,
  sport: string,
  games: Record<string, unknown>[]
): Promise<Map<string, Record<string, unknown> | null>> {
  const gameKeys = [...new Set(games.map(g => toGameKey(sport, g.away_team, g.home_team)))];
  const result = new Map<string, Record<string, unknown> | null>();
  if (gameKeys.length === 0) return result;

  try {
    const { data, error } = await mainClient
      .from('polymarket_markets')
      .select('*')
      .eq('league', sport)
      .in('game_key', gameKeys);

    if (error || !data) {
      console.warn(`[agentGameHelpers] Polymarket fetch failed for ${sport}:`, error?.message || 'No data');
      return result;
    }

    const grouped = new Map<string, Record<string, unknown>[]>();
    for (const row of data as Record<string, unknown>[]) {
      const key = String(row.game_key || '');
      if (!grouped.has(key)) grouped.set(key, []);
      grouped.get(key)?.push(row);
    }

    for (const key of gameKeys) {
      result.set(key, formatPolymarketMarkets(grouped.get(key) || []));
    }
  } catch (error) {
    console.warn(`[agentGameHelpers] Polymarket fetch threw for ${sport}:`, (error as Error).message);
  }

  return result;
}

async function fetchLineMovementByTrainingKey(
  cfbClient: SupabaseClient,
  tableName: string,
  games: Record<string, unknown>[]
): Promise<Map<string, Record<string, unknown>[]>> {
  const trainingKeys = [...new Set(games.map(g => String(g.training_key || '')).filter(Boolean))];
  const result = new Map<string, Record<string, unknown>[]>();
  if (trainingKeys.length === 0) return result;

  try {
    const { data, error } = await cfbClient
      .from(tableName)
      .select('training_key, as_of_ts, home_spread, away_spread, over_line')
      .in('training_key', trainingKeys)
      .order('as_of_ts', { ascending: true });

    if (error || !data) {
      console.warn(`[agentGameHelpers] Line movement fetch failed (${tableName}):`, error?.message || 'No data');
      return result;
    }

    for (const row of data as Record<string, unknown>[]) {
      const key = String(row.training_key || '');
      if (!result.has(key)) result.set(key, []);
      result.get(key)?.push(row);
    }
  } catch (error) {
    console.warn(`[agentGameHelpers] Line movement fetch threw (${tableName}):`, (error as Error).message);
  }

  return result;
}

async function fetchNFLH2HByGameKey(
  cfbClient: SupabaseClient,
  games: Record<string, unknown>[]
): Promise<Map<string, Record<string, unknown>[]>> {
  const result = new Map<string, Record<string, unknown>[]>();

  const h2hPromises = games.map(async (game) => {
    const away = String(game.away_team || '');
    const home = String(game.home_team || '');
    const key = toGameKey('nfl', away, home);

    try {
      const { data, error } = await cfbClient
        .from('nfl_training_data')
        .select('game_date, home_team, away_team, home_score, away_score, home_spread, away_spread, over_line')
        .or(`and(home_team.eq."${home}",away_team.eq."${away}"),and(home_team.eq."${away}",away_team.eq."${home}")`)
        .order('game_date', { ascending: false })
        .limit(5);

      if (!error && data) {
        result.set(key, data as Record<string, unknown>[]);
      }
    } catch (error) {
      console.warn(`[agentGameHelpers] NFL H2H fetch failed for ${away} @ ${home}:`, (error as Error).message);
    }
  });

  await Promise.all(h2hPromises);
  return result;
}

// Player props for the slate, keyed by game_id (the slate nflverse id, e.g.
// 2025_12_BUF_HOU). Mirrors the other per-game fetchers: one `.in` query, then
// group rows by game_id. Lives on the research (cfb) client alongside
// nfl_slate_feed. NFL-only — no other sport has nfl_slate_props.
async function fetchNFLPropsByGameId(
  cfbClient: SupabaseClient,
  gameIds: string[]
): Promise<Map<string, Record<string, unknown>[]>> {
  const result = new Map<string, Record<string, unknown>[]>();
  if (gameIds.length === 0) return result;

  try {
    const { data, error } = await cfbClient
      .from('nfl_slate_props')
      .select('game_id, player_name, position, team, opponent, is_home, market, close_line, over_price, under_price, l3_avg, l5_avg, l10_avg, szn_avg, over_rate_l5, over_rate_l10, def_matchup_idx, report_status, flags, model_pred, model_edge, rank_tier, rank_pos, fp_pred, fp_edge, fp_threshold, fp_tier, fp_fires, report_read, report_score, report_for, report_against, report_tells')
      .in('game_id', gameIds);

    if (error || !data) {
      console.warn('[agentGameHelpers] NFL props fetch failed:', error?.message || 'No data');
      return result;
    }

    for (const row of data as Record<string, unknown>[]) {
      const gameId = String(row.game_id || '');
      if (!gameId) continue;
      if (!result.has(gameId)) result.set(gameId, []);
      result.get(gameId)!.push(formatNFLProp(row));
    }
  } catch (error) {
    console.warn('[agentGameHelpers] NFL props fetch threw:', (error as Error).message);
  }

  return result;
}

// Only markets that map to a realized-stat column in nfl_player_game_logs can be
// graded (see grade-avatar-picks PROP_MARKET_STAT). Volume markets (pass/rush
// attempts, completions) have no game-log column and would stay `pending` forever
// if bet — so we don't surface them as bettable. Keep this in lockstep with
// PROP_MARKET_STAT. See plan D2.
const GRADEABLE_PROP_MARKETS = new Set([
  'player_pass_yds', 'player_pass_tds', 'player_rush_yds',
  'player_reception_yds', 'player_receptions', 'player_anytime_td',
]);

// Project one nfl_slate_props row to the agent-facing prop shape. is_bettable
// is the signal gate: a non-empty `flags` array means a validated P-flag fired
// AND the market is gradeable; everything else is read-only form context.
function formatNFLProp(row: Record<string, unknown>): Record<string, unknown> {
  const flags = Array.isArray(row.flags) ? row.flags : [];
  return {
    player_name: row.player_name,
    position: row.position,
    team: row.team,
    market: row.market,
    line: row.close_line,
    over_price: row.over_price,
    under_price: row.under_price,
    l5_avg: row.l5_avg,
    l10_avg: row.l10_avg,
    szn_avg: row.szn_avg,
    over_rate_l5: row.over_rate_l5,
    over_rate_l10: row.over_rate_l10,
    def_matchup_idx: row.def_matchup_idx,
    // Shortlist fields (get_top_props): model number, edge vs the line, and the
    // deterministic tier — 'A-validated' (P14/P17/P18 cell fired, backtested) vs
    // 'B-context' (big model edge, NOT a validated bet). Injury-excluded props
    // carry no tier.
    model_pred: row.model_pred,
    model_edge: row.model_edge,
    rank_tier: row.rank_tier,
    rank_pos: row.rank_pos,
    // Fantasy-Points layer (additive, 2026-09-21): the FP-era prop model's projection and
    // whether it clears that market's validated fire threshold, plus the Player Prop
    // Report's read when this player/market made the report (n_for/n_against = independent
    // things the research counts pointing each way; tells carry seasons + counts in text).
    // Neither gates a bet — is_bettable is still the P-flag set.
    fp_model_pred: row.fp_pred ?? null,
    fp_model_edge: row.fp_edge ?? null,
    fp_model_fires: row.fp_fires ?? null,
    fp_model_tier: row.fp_tier ?? null,
    report_read: row.report_read ?? null,
    report_tells_for: row.report_for ?? null,
    report_tells_against: row.report_against ?? null,
    report_tells: Array.isArray(row.report_tells) ? row.report_tells : null,
    flags,
    is_bettable: Array.isArray(flags) && flags.length > 0 && GRADEABLE_PROP_MARKETS.has(String(row.market)),
  };
}

// NBA player props for the agents, keyed by the view's game_id (the balldontlie id; nba_slate_props.game_id is filled by
// nba_props_slate.py from nba_model_preds). SIGNAL-GATED like the NFL: is_bettable only when the board row carries a rule
// flag (a key in nba_prop_defs) and the player is not Out/Doubtful. Owner rule 2026-10-19: NBA agents wait for prop
// signals. Contract .claude/docs/23_nba_player_props.md; the two record strings .claude/docs/26_nba_signal_lifecycle.md.
async function fetchNBAPropsByGameId(
  cfbClient: SupabaseClient,
  gameIds: string[]
): Promise<Map<string, Record<string, unknown>[]>> {
  const result = new Map<string, Record<string, unknown>[]>();
  const ids = gameIds.map(Number).filter((n) => Number.isFinite(n));
  if (ids.length === 0) return result;
  try {
    const [{ data, error }, defs] = await Promise.all([
      cfbClient
        .from('nba_slate_props')
        .select('game_id, player_name, position, team, opponent, market, market_label, line, over_price, under_price, best_over_book, best_over_price, best_under_book, best_under_price, line_delta, prev_line_delta, l5_avg, l10_avg, szn_avg, gp_prior, over_rate_l5, over_rate_l10, baseline, baseline_gap, under_streak, report_status, flags, flag_detail, rank_tier, rank_pos')
        .in('game_id', ids),
      fetchNBAPropDefsMap(cfbClient),
    ]);
    if (error || !data) {
      console.warn('[agentGameHelpers] nba_slate_props fetch failed:', error?.message || 'No data');
      return result;
    }
    for (const row of data as Record<string, unknown>[]) {
      const gid = row.game_id != null ? String(row.game_id) : '';
      if (!gid) continue;
      if (!result.has(gid)) result.set(gid, []);
      result.get(gid)!.push(formatNBAProp(row, defs));
    }
  } catch (error) {
    console.warn('[agentGameHelpers] nba_slate_props fetch threw:', (error as Error).message);
  }
  return result;
}

// nba_prop_defs: the copy for every key that can appear in nba_slate_props.flags, with the back-test (record_text) and
// this season's live record (season_record_text, kept by nba_signal_grader.py).
async function fetchNBAPropDefsMap(cfbClient: SupabaseClient): Promise<Map<string, Record<string, unknown>>> {
  const result = new Map<string, Record<string, unknown>>();
  try {
    const { data, error } = await cfbClient
      .from('nba_prop_defs')
      .select('signal_key, display_name, one_liner, bet_direction, market, record_text, season_record_text');
    if (error || !data) return result;
    for (const row of data as Record<string, unknown>[]) {
      const key = String(row.signal_key ?? '');
      if (key) result.set(key, row);
    }
  } catch (error) {
    console.warn('[agentGameHelpers] nba_prop_defs fetch threw:', (error as Error).message);
  }
  return result;
}

// One nba_slate_props row -> the agent-facing prop shape (same keys the NFL prop uses where they exist). `signals`
// carries, per flag, the rule's name, the side it bets, the back-test and this season's record, plus the per-row
// detail (e.g. the player's record with tonight's crew chief). All ten NBA markets are gradeable (nba_player_box).
function formatNBAProp(row: Record<string, unknown>, defs: Map<string, Record<string, unknown>>): Record<string, unknown> {
  const flags = Array.isArray(row.flags) ? (row.flags as unknown[]).map(String) : [];
  const status = String(row.report_status ?? '');
  const available = !/^(out|doubtful)$/i.test(status.trim());
  const detail = row.flag_detail && typeof row.flag_detail === 'object' ? (row.flag_detail as Record<string, unknown>) : {};
  // The signal fixes the SIDE. Each flag's def says which way it bets and the agent may only take that side: on
  // 2026-11-02 agents took Flagg and Mobley OVER on a hot-shooter UNDER flag because recent form pointed over, and
  // nothing stopped them. Flags that disagree on direction leave the prop unbettable.
  const dirs = [...new Set(flags.map((k) => String(defs.get(k)?.bet_direction ?? '').toLowerCase()).filter((d) => d === 'over' || d === 'under'))];
  const direction = dirs.length === 1 ? dirs[0] : null;
  return {
    player_name: row.player_name,
    position: row.position,
    team: row.team,
    opponent: row.opponent,
    market: row.market,
    market_label: row.market_label,
    line: row.line,
    over_price: row.over_price,
    under_price: row.under_price,
    best_over_price: row.best_over_price,
    best_under_price: row.best_under_price,
    line_delta: row.line_delta,
    prev_line_delta: row.prev_line_delta,
    l5_avg: row.l5_avg,
    l10_avg: row.l10_avg,
    szn_avg: row.szn_avg,
    gp_prior: row.gp_prior,
    over_rate_l5: row.over_rate_l5,
    over_rate_l10: row.over_rate_l10,
    baseline: row.baseline,
    baseline_gap: row.baseline_gap,
    under_streak: row.under_streak,
    report_status: row.report_status ?? null,
    rank_tier: row.rank_tier,
    rank_pos: row.rank_pos,
    flags,
    signals: flags.map((k) => {
      const d = defs.get(k);
      return {
        key: k,
        name: d?.display_name ?? k,
        bet: d?.bet_direction ?? null,
        one_liner: d?.one_liner ?? null,
        back_test: d?.record_text ?? null,
        this_season: d?.season_record_text ?? null,
        detail: detail[k] ?? null,
      };
    }),
    bettable_direction: direction,
    is_bettable: flags.length > 0 && available && direction != null,
  };
}

async function fetchNBAInjuriesByTeam(
  cfbClient: SupabaseClient,
  games: Record<string, unknown>[],
  targetDate: string
): Promise<Map<string, Record<string, unknown>[]>> {
  const teams = [...new Set(games.flatMap(g => [String(g.away_team || ''), String(g.home_team || '')]).filter(Boolean))];
  const result = new Map<string, Record<string, unknown>[]>();
  if (teams.length === 0) return result;

  try {
    const { data, error } = await cfbClient
      .from('nba_injury_report')
      .select('player_name, avg_pie_season, status, team_id, team_name, team_abbr, game_date_et, bucket')
      .in('team_name', teams)
      .eq('game_date_et', targetDate)
      .eq('bucket', 'current');

    if (error || !data) {
      console.warn('[agentGameHelpers] NBA injury fetch failed:', error?.message || 'No data');
      return result;
    }

    for (const row of data as Record<string, unknown>[]) {
      const teamKey = normalizeTeamKey(row.team_name);
      if (!result.has(teamKey)) result.set(teamKey, []);
      result.get(teamKey)?.push(row);
    }
  } catch (error) {
    console.warn('[agentGameHelpers] NBA injury fetch threw:', (error as Error).message);
  }

  return result;
}

async function fetchSituationalTrendsByGameId(
  cfbClient: SupabaseClient,
  tableName: string,
  games: Record<string, unknown>[]
): Promise<Map<string, Record<string, unknown>>> {
  const gameIds = [...new Set(games.map(g => String(g.game_id || '')).filter(Boolean))];
  const result = new Map<string, Record<string, unknown>>();
  if (gameIds.length === 0) return result;

  try {
    const { data, error } = await cfbClient
      .from(tableName)
      .select('*')
      .in('game_id', gameIds);

    if (error || !data) {
      return result;
    }

    for (const row of data as Record<string, unknown>[]) {
      const gameId = String(row.game_id || '');
      if (!gameId) continue;

      if (!result.has(gameId)) {
        result.set(gameId, { away_team: null, home_team: null });
      }
      const entry = result.get(gameId)!;
      const teamSide = String(row.team_side || '').toLowerCase();
      if (teamSide === 'away') {
        (entry as Record<string, unknown>).away_team = row;
      } else if (teamSide === 'home') {
        (entry as Record<string, unknown>).home_team = row;
      }
    }
  } catch {
    // Optional dataset; ignore if unavailable.
  }

  return result;
}

async function fetchPredictionAccuracyByGameId(
  cfbClient: SupabaseClient,
  tableName: string,
  games: Record<string, unknown>[],
  targetDate: string,
  applyGameDateFilter: boolean
): Promise<Map<string, Record<string, unknown>>> {
  const gameIds = [...new Set(games.map(g => String(g.game_id || '')).filter(Boolean))];
  const result = new Map<string, Record<string, unknown>>();
  if (gameIds.length === 0) return result;

  try {
    let query = cfbClient
      .from(tableName)
      .select('*')
      .in('game_id', gameIds);

    if (applyGameDateFilter) {
      query = query.eq('game_date', targetDate);
    }

    const { data, error } = await query;

    if (error || !data) {
      console.warn(`[agentGameHelpers] ${tableName} fetch failed:`, error?.message || 'No data');
      return result;
    }

    for (const row of data as Record<string, unknown>[]) {
      const gameId = String(row.game_id || '');
      if (gameId) result.set(gameId, row);
    }
  } catch (error) {
    console.warn(`[agentGameHelpers] ${tableName} fetch threw:`, (error as Error).message);
  }

  return result;
}

// =============================================================================
// Game Formatting Functions
// =============================================================================

function formatNFLGame(
  game: Record<string, unknown>,
  polymarket: Record<string, unknown> | null,
  lineMovement: Record<string, unknown>[],
  h2hGames: Record<string, unknown>[],
  props: Record<string, unknown>[] = []
): Record<string, unknown> {
  const gameId = game.training_key || `${game.away_team}_${game.home_team}`;
  const homeSpread = game.home_spread as number | null;
  const awaySpread = game.away_spread as number | null;

  return {
    game_id: gameId,
    matchup: `${game.away_team} @ ${game.home_team}`,
    away_team: game.away_team,
    home_team: game.home_team,
    game_date: game.game_date,
    game_time: game.game_time || '00:00:00',
    vegas_lines: {
      spread_summary: `${game.away_team} ${fmtSpread(awaySpread)} / ${game.home_team} ${fmtSpread(homeSpread)}`,
      ml_summary: `${game.away_team} ${fmtML(game.away_ml) ?? 'N/A'} / ${game.home_team} ${fmtML(game.home_ml) ?? 'N/A'}`,
      home_spread: homeSpread,
      away_spread: awaySpread,
      home_ml: fmtML(game.home_ml),
      away_ml: fmtML(game.away_ml),
      total: game.over_line,
    },
    weather: {
      temperature: game.temperature,
      wind_speed: game.wind_speed,
      precipitation: game.precipitation,
      icon: game.icon,
    },
    public_betting: {
      spread_split: game.spread_splits_label,
      ml_split: game.ml_splits_label,
      total_split: game.total_splits_label,
    },
    public_betting_detailed: {
      home_ml_handle: game.home_ml_handle,
      away_ml_handle: game.away_ml_handle,
      home_ml_bets: game.home_ml_bets,
      away_ml_bets: game.away_ml_bets,
      home_spread_handle: game.home_spread_handle,
      away_spread_handle: game.away_spread_handle,
      home_spread_bets: game.home_spread_bets,
      away_spread_bets: game.away_spread_bets,
      over_handle: game.over_handle,
      under_handle: game.under_handle,
      over_bets: game.over_bets,
      under_bets: game.under_bets,
    },
    line_movement: lineMovement,
    h2h_recent: h2hGames,
    polymarket,
    model_predictions: {
      spread_cover_prob: game.home_away_spread_cover_prob,
      ml_prob: game.home_away_ml_prob,
      ou_prob: game.ou_result_prob,
      predicted_team: Number(game.home_away_spread_cover_prob || 0) > 0.5 ? game.home_team : game.away_team,
    },
    // Player props are SIGNAL-GATED: only props with a non-empty `flags` array
    // (a validated P-flag fired) are bettable. is_bettable carries that gate to
    // the agent + the submit grounding check. See nfl_slate_props.flags.
    props: props.length > 0 ? props : null,
    game_data_complete: {
      source_table: 'nfl_predictions_epa',
      raw_game_data: game,
    },
  };
}

function formatCFBGame(
  game: Record<string, unknown>,
  polymarket: Record<string, unknown> | null,
  lineMovement: Record<string, unknown>[]
): Record<string, unknown> {
  const gameId = game.training_key || game.unique_id || `${game.away_team}_${game.home_team}`;
  const spreadProb = game.pred_spread_proba || game.home_away_spread_cover_prob;
  const homeSpread = (game.api_spread || game.home_spread) as number | null;
  const awaySpread = game.api_spread ? -(game.api_spread as number) : game.away_spread as number | null;

  return {
    game_id: gameId,
    matchup: `${game.away_team} @ ${game.home_team}`,
    away_team: game.away_team,
    home_team: game.home_team,
    game_date: game.game_date || game.start_date,
    game_time: game.game_time || game.start_time || '00:00:00',
    vegas_lines: {
      spread_summary: `${game.away_team} ${fmtSpread(awaySpread)} / ${game.home_team} ${fmtSpread(homeSpread)}`,
      ml_summary: `${game.away_team} ${fmtML(game.away_moneyline || game.away_ml) ?? 'N/A'} / ${game.home_team} ${fmtML(game.home_moneyline || game.home_ml) ?? 'N/A'}`,
      home_spread: homeSpread,
      away_spread: awaySpread,
      home_ml: fmtML(game.home_moneyline || game.home_ml),
      away_ml: fmtML(game.away_moneyline || game.away_ml),
      total: game.api_over_line || game.total_line,
    },
    weather: {
      temperature: game.weather_temp_f || game.temperature,
      wind_speed: game.weather_windspeed_mph || game.wind_speed,
      precipitation: game.precipitation,
      icon: game.weather_icon_text || game.icon_code,
    },
    public_betting: {
      spread_split: game.spread_splits_label,
      ml_split: game.ml_splits_label,
      total_split: game.total_splits_label,
    },
    line_movement: lineMovement,
    opening_lines: {
      opening_spread: game.opening_spread,
      opening_total: game.opening_total,
    },
    polymarket,
    model_predictions: {
      spread_cover_prob: spreadProb,
      ml_prob: game.pred_ml_proba || game.home_away_ml_prob,
      ou_prob: game.pred_total_proba || game.ou_result_prob,
      predicted_team: Number(spreadProb || 0) > 0.5 ? game.home_team : game.away_team,
    },
    game_data_complete: {
      source_table: 'cfb_live_weekly_inputs',
      raw_game_data: game,
    },
  };
}

// =============================================================================
// Slate Game Formatters (V3-only)
// Map nfl_slate_feed / cfb_slate_feed columns onto the EXACT formatted-game
// shape that formatNFLGame / formatCFBGame emit (same top-level keys + nesting),
// so V3's deep tools (DEEP_TOOLS group projections) and prompt consume them
// identically. Legacy keys are reproduced 1:1; richer slate-only data (FG/TT/1H
// blocks, conviction, flag rows) is added under additive sub-keys that don't
// collide with any legacy key. Columns the slate table lacks are set null/[]
// (never fabricated). Column map documented in the task return.
// =============================================================================

function formatNFLGameFromSlate(
  game: Record<string, unknown>,
  polymarket: Record<string, unknown> | null,
  props: Record<string, unknown>[] = [],
  picks: Record<string, unknown>[] = [],
  flags: Record<string, unknown>[] = [],
  perfMap?: Map<string, Record<string, unknown>>,
  defMap?: Map<string, Record<string, unknown>>,
  injuryMap?: Map<string, NFLInjuryEntry>,
  homeTrends: Record<string, unknown> | null = null,
  awayTrends: Record<string, unknown> | null = null,
  homeCoach: Record<string, unknown> | null = null,
  awayCoach: Record<string, unknown> | null = null,
  refTrend: Record<string, unknown> | null = null
): Record<string, unknown> {
  // game_id = the nflverse id verbatim (text). Props + results join on it.
  const gameId = String(game.game_id || `${game.away_team}_${game.home_team}`);

  // game_id is "{season}_{week}_{AWAY}_{HOME}" (nflverse abbrs) → away = p[2],
  // home = p[3]. injuryMap is keyed by that same abbr scheme, so look up each
  // side directly. Null-safe: undefined map or missing entry → null.
  const idParts = gameId.split('_');
  const awayAbbr = idParts[2] ?? '';
  const homeAbbr = idParts[3] ?? '';

  // Slate spreads are home-relative (negative = home favored), same convention
  // as the legacy formatter's home_spread/away_spread pair.
  const homeSpread = game.fg_spread_close as number | null;
  const awaySpread = homeSpread !== null && homeSpread !== undefined ? -homeSpread : null;
  const homeML = game.fg_ml_home_close as number | null;
  const awayML = game.fg_ml_away_close as number | null;

  // Model cover prob → predicted side. ou_prob has no slate equivalent (the
  // total model emits a pick/edge/tier, not a probability) → null, and the OU
  // direction is surfaced as predicted_ou_direction + via fg_total_pick.
  const coverProb = game.fg_home_cover_prob as number | null;
  const predictedTeam = coverProb != null
    ? (Number(coverProb) > 0.5 ? game.home_team : game.away_team)
    : null;
  const ouDirection = typeof game.fg_total_pick === 'string' && game.fg_total_pick
    ? String(game.fg_total_pick).toUpperCase()
    : null;

  return {
    game_id: gameId,
    matchup: `${game.away_team} @ ${game.home_team}`,
    away_team: game.away_team,
    home_team: game.home_team,
    home_ab: game.home_ab ?? null,
    away_ab: game.away_ab ?? null,
    // gameday is a DATE; kickoff is a full tstz. Keep game_date/game_time keys
    // (consumed by the slate's game_datetime builder) sourced from gameday +
    // kickoff's time component.
    game_date: game.gameday ?? null,
    game_time: typeof game.kickoff === 'string' && game.kickoff.includes('T')
      ? String(game.kickoff).split('T')[1]?.split('+')[0] || '00:00:00'
      : '00:00:00',
    slot: game.slot ?? null,
    vegas_lines: {
      // Legacy keys (1:1 with formatNFLGame).
      spread_summary: `${game.away_team} ${fmtSpread(awaySpread)} / ${game.home_team} ${fmtSpread(homeSpread)}`,
      ml_summary: `${game.away_team} ${fmtML(awayML) ?? 'N/A'} / ${game.home_team} ${fmtML(homeML) ?? 'N/A'}`,
      home_spread: homeSpread,
      away_spread: awaySpread,
      home_ml: fmtML(homeML),
      away_ml: fmtML(awayML),
      total: game.fg_total_close ?? null,
      // Additive slate blocks: full-game open, team totals, and the 1H strip.
      // These let the agent reason about TT/1H markets the slate product ships.
      full_game: {
        spread_open: game.fg_spread_open ?? null,
        spread_close: game.fg_spread_close ?? null,
        total_open: game.fg_total_open ?? null,
        total_close: game.fg_total_close ?? null,
        ml_home_close: game.fg_ml_home_close ?? null,
        ml_away_close: game.fg_ml_away_close ?? null,
      },
      team_totals: {
        home_close: game.tt_home_close ?? null,
        home_over_price: game.tt_home_over_price ?? null,
        home_under_price: game.tt_home_under_price ?? null,
        away_close: game.tt_away_close ?? null,
        away_over_price: game.tt_away_over_price ?? null,
        away_under_price: game.tt_away_under_price ?? null,
      },
      first_half: {
        spread_close: game.h1_spread_close ?? null,
        spread_home_price: game.h1_spread_home_price ?? null,
        spread_away_price: game.h1_spread_away_price ?? null,
        total_close: game.h1_total_close ?? null,
        total_over_price: game.h1_total_over_price ?? null,
        total_under_price: game.h1_total_under_price ?? null,
        ml_home_close: game.h1_ml_home_close ?? null,
        ml_away_close: game.h1_ml_away_close ?? null,
      },
    },
    weather: {
      // Legacy keys map to wx_* columns. precipitation ← wx_precip_mm.
      temperature: game.wx_temp_f ?? null,
      wind_speed: game.wx_wind_mph ?? null,
      precipitation: game.wx_precip_mm ?? null,
      icon: game.wx_icon ?? null,
      // Additive slate extras.
      indoors: game.wx_indoors ?? null,
      summary: game.wx_summary ?? null,
    },
    // No public-betting splits in the slate contract → same key shape, null
    // values (the lens/tool reads these keys; nulls keep the projection valid).
    public_betting: {
      spread_split: null,
      ml_split: null,
      total_split: null,
    },
    public_betting_detailed: {
      home_ml_handle: null, away_ml_handle: null,
      home_ml_bets: null, away_ml_bets: null,
      home_spread_handle: null, away_spread_handle: null,
      home_spread_bets: null, away_spread_bets: null,
      over_handle: null, under_handle: null,
      over_bets: null, under_bets: null,
    },
    // Slate games carry no training_key → the legacy nfl_betting_lines join key
    // is absent, so there's no line-movement series. Opening lines DO exist on
    // the game row (fg_spread_open / fg_total_open).
    line_movement: [],
    opening_lines: {
      opening_spread: game.fg_spread_open ?? null,
      opening_total: game.fg_total_open ?? null,
    },
    // Cross-season head-to-head vs THIS opponent, prebuilt by the team-trends
    // builder (nfl_team_trends.matchups, keyed by opponent abbr).
    h2h_recent: (() => {
      const entry = matchupEntry(homeTrends, awayAbbr);
      return entry ? [{ perspective: String(game.home_team || ''), opponent: String(game.away_team || ''), ...(entry as Record<string, unknown>) }] : [];
    })(),
    polymarket,
    model_predictions: {
      // Legacy keys (1:1). ou_prob has no slate probability → null.
      spread_cover_prob: coverProb,
      ml_prob: game.fg_home_win_prob ?? null,
      ou_prob: null,
      predicted_team: predictedTeam,
      // Additive slate model detail (FG pred/edge/pick, TT, 1H, win prob).
      predicted_ou_direction: ouDirection,
      full_game: {
        pred_total: game.fg_pred_total ?? null,
        total_edge: game.fg_total_edge ?? null,
        total_pick: game.fg_total_pick ?? null,
        total_tier: game.fg_total_tier ?? null,
        home_cover_prob: game.fg_home_cover_prob ?? null,
        pred_margin: game.fg_pred_margin ?? null,
        pred_spread: game.fg_pred_spread ?? null,
        spread_edge: game.fg_spread_edge ?? null,
        spread_pick: game.fg_spread_pick ?? null,
        spread_confluence: game.fg_spread_confluence ?? null,
        home_win_prob: game.fg_home_win_prob ?? null,
        pred_home_pts: game.fg_pred_home_pts ?? null,
        pred_away_pts: game.fg_pred_away_pts ?? null,
      },
      team_totals: {
        home_pred: game.tt_home_pred ?? null,
        home_pick: game.tt_home_pick ?? null,
        home_edge: game.tt_home_edge ?? null,
        away_pred: game.tt_away_pred ?? null,
        away_pick: game.tt_away_pick ?? null,
        away_edge: game.tt_away_edge ?? null,
      },
      first_half: {
        pred_total: game.h1_pred_total ?? null,
        total_edge: game.h1_total_edge ?? null,
        pred_margin: game.h1_pred_margin ?? null,
        home_win_prob: game.h1_home_win_prob ?? null,
        cover_tilt: game.h1_cover_tilt ?? null,
        spread_pick: game.h1_spread_pick ?? null,
        total_pick: game.h1_total_pick ?? null,
        ml_pick: game.h1_ml_pick ?? null,
      },
    },
    // Per-team injury group (nfl_injuries_raw + nfl_pregame_injuries_team_week),
    // keyed off the game_id abbrs. Each side carries a `digest` (QB status,
    // starters out, severity score, key-position counts) + notable `players`
    // (Out/Doubtful/Questionable). NFL-only — no CFB injury source. Null-safe:
    // empty/undefined map or no entry → null for that side. Surfaced via the
    // get_injuries deep tool (group name "injuries", matching NBA).
    injuries: {
      home: injuryMap?.get(homeAbbr) ?? null,
      away: injuryMap?.get(awayAbbr) ?? null,
    },
    // Conviction summary + counts from the game row (additive group). The agent
    // can weight these per its trust_model dial; mirrors how MLB surfaces PS.
    conviction: {
      tier: game.conviction_tier ?? null,
      stake_units: game.stake_units ?? null,
      summary: game.conviction_summary ?? null,
      flags_active: game.flags_active ?? null,
      flags_tracking: game.flags_tracking ?? null,
      mammoth: game.mammoth ?? false,
    },
    // Signal flags for the game (nfl_slate_flags rows) projected to a compact,
    // agent-readable shape under the `signals` group (matches the deep-tool
    // group name used elsewhere). Each carries its own grade_line + tier, plus
    // season_to_date (perfMap, live record) and all_time (defMap, validated
    // backtest) — both keyed by signal_key, kept separate so they're never
    // conflated.
    signals: flags.length > 0
      ? flags
          .filter((f) => !isBlanketSignalKey('nfl', slateFlagSignalKey(f)))
          .map((f) => formatSlateFlag(f, perfMap, defMap))
      : null,
    signals_brief: flags.length > 0
      ? flags.filter((f) => !isBlanketSignalKey('nfl', slateFlagSignalKey(f))).map((f) => signalBrief(formatSlateFlag(f, perfMap, defMap)))
      : null,
    // Pick cards (nfl_slate_picks) — the per-bet-type cards the app shows.
    pick_cards: picks.length > 0 ? picks.map((p) => formatSlatePick(p, 'nfl')) : null,
    // Player props — SIGNAL-GATED exactly as in the legacy formatter:
    // is_bettable carries the gate (non-empty flags array) to the agent +
    // the submit grounding check. See nfl_slate_props.flags. Each flagged prop
    // also gets `signals` = its flag codes RESOLVED to meanings (name, stance,
    // all-time + season-to-date record) so the agent knows what P14/P17/etc. mean.
    props: props.length > 0
      ? props.map((p) => {
          const codes = Array.isArray(p.flags) ? (p.flags as string[]) : [];
          if (codes.length === 0) return p;
          // The side the flags bet, resolved from nfl_signal_defs (P-code prefix match, as formatPropSignalLine does);
          // the submit tools reject the other side. null when the codes disagree or carry no def -> no side gate.
          const dirs = [...new Set(codes.map((c) => propFlagDirection(c, defMap)).filter((d): d is string => d != null))];
          return { ...p, signal: codes.map((c) => formatPropSignalLine(c, perfMap, defMap)).join(" | "),
                   bettable_direction: dirs.length === 1 ? dirs[0] : null };
        })
      : null,
    // Season-to-date team trends (nfl_team_trends). Owner rule 2026-08-17:
    // agents weigh the CURRENT season's record only — last5 chips and last-N
    // split windows straddle the previous season early in the year, so the trim
    // (filterSeasonTeamTrend) drops them.
    trends: (homeTrends || awayTrends) ? {
      home_team: homeTrends ? filterSeasonTeamTrend(homeTrends) : null,
      away_team: awayTrends ? filterSeasonTeamTrend(awayTrends) : null,
    } : null,
    // Head-coach career market tendencies + record vs this opponent.
    coaches: (homeCoach || awayCoach) ? {
      home: homeCoach ? trimCoachTrend(homeCoach, awayAbbr) : null,
      away: awayCoach ? trimCoachTrend(awayCoach, homeAbbr) : null,
    } : null,
    // Assigned referee + historical tendencies (nfl_referee_trends). Name-only
    // when the ref has no trends row yet (new refs / early backfill gaps).
    referee: game.assigned_referee ? {
      name: game.assigned_referee,
      ...(refTrend ? trimRefereeTrend(refTrend) : {}),
    } : null,
    game_data_complete: {
      source_table: 'nfl_slate_feed',
      raw_game_data: game,
    },
  };
}

function formatCFBGameFromSlate(
  game: Record<string, unknown>,
  polymarket: Record<string, unknown> | null,
  picks: Record<string, unknown>[] = [],
  flags: Record<string, unknown>[] = [],
  homeTrends: Record<string, unknown> | null = null,
  awayTrends: Record<string, unknown> | null = null,
  perfMap?: Map<string, Record<string, unknown>>,
  defMap?: Map<string, Record<string, unknown>>,
  homeCoach: Record<string, unknown> | null = null,
  awayCoach: Record<string, unknown> | null = null
): Record<string, unknown> {
  // game_id = the CFBD id verbatim (bigint → string). Picks/flags join on it.
  const gameId = String(game.game_id ?? `${game.away_team}_${game.home_team}`);

  const homeSpread = game.fg_spread_close as number | null;
  const awaySpread = homeSpread !== null && homeSpread !== undefined ? -homeSpread : null;
  const homeML = game.fg_ml_home_close as number | null;
  const awayML = game.fg_ml_away_close as number | null;

  // CFB slate spread model: fg_home_cover_prob is frequently null (the CFB
  // model leads with margin/edge, not a cover probability). Fall back to the
  // spread pick text for predicted_team when the prob is absent.
  const coverProb = game.fg_home_cover_prob as number | null;
  let predictedTeam: unknown = null;
  if (coverProb != null) {
    predictedTeam = Number(coverProb) > 0.5 ? game.home_team : game.away_team;
  } else if (typeof game.fg_spread_pick === 'string') {
    const pick = String(game.fg_spread_pick).toUpperCase();
    if (pick === 'HOME') predictedTeam = game.home_team;
    else if (pick === 'AWAY') predictedTeam = game.away_team;
  }
  const ouDirection = typeof game.fg_total_pick === 'string' && game.fg_total_pick
    ? String(game.fg_total_pick).toUpperCase()
    : null;

  return {
    game_id: gameId,
    matchup: `${game.away_team} @ ${game.home_team}`,
    away_team: game.away_team,
    home_team: game.home_team,
    // CFB slate has only `kickoff` (tstz) — derive date + time from it.
    game_date: typeof game.kickoff === 'string' && game.kickoff.includes('T')
      ? String(game.kickoff).split('T')[0]
      : null,
    game_time: typeof game.kickoff === 'string' && game.kickoff.includes('T')
      ? String(game.kickoff).split('T')[1]?.split('+')[0] || '00:00:00'
      : '00:00:00',
    neutral_site: game.neutral_site ?? null,
    home_conf: game.home_conf ?? null,
    away_conf: game.away_conf ?? null,
    home_rank: game.home_rank ?? null,
    away_rank: game.away_rank ?? null,
    vegas_lines: {
      spread_summary: `${game.away_team} ${fmtSpread(awaySpread)} / ${game.home_team} ${fmtSpread(homeSpread)}`,
      ml_summary: `${game.away_team} ${fmtML(awayML) ?? 'N/A'} / ${game.home_team} ${fmtML(homeML) ?? 'N/A'}`,
      home_spread: homeSpread,
      away_spread: awaySpread,
      home_ml: fmtML(homeML),
      away_ml: fmtML(awayML),
      total: game.fg_total_close ?? null,
      full_game: {
        spread_open: game.fg_spread_open ?? null,
        spread_close: game.fg_spread_close ?? null,
        total_open: game.fg_total_open ?? null,
        total_close: game.fg_total_close ?? null,
        ml_home_close: game.fg_ml_home_close ?? null,
        ml_away_close: game.fg_ml_away_close ?? null,
      },
      team_totals: {
        home_close: game.tt_home_close ?? null,
        home_best_over: game.tt_home_best_over ?? null,
        home_best_under: game.tt_home_best_under ?? null,
        away_close: game.tt_away_close ?? null,
        away_best_over: game.tt_away_best_over ?? null,
        away_best_under: game.tt_away_best_under ?? null,
      },
      first_half: {
        spread_close: game.h1_spread_close ?? null,
        total_close: game.h1_total_close ?? null,
        ml_home_close: game.h1_ml_home_close ?? null,
        ml_away_close: game.h1_ml_away_close ?? null,
      },
    },
    weather: {
      temperature: game.wx_temp_f ?? null,
      wind_speed: game.wx_wind_mph ?? null,
      precipitation: game.wx_precip_mm ?? null,
      icon: game.wx_icon ?? null,
      indoors: game.wx_indoors ?? null,
      summary: game.wx_summary ?? null,
    },
    public_betting: {
      spread_split: null,
      ml_split: null,
      total_split: null,
    },
    // No keyable line-movement (no training_key on slate rows).
    line_movement: [],
    opening_lines: {
      opening_spread: game.fg_spread_open ?? null,
      opening_total: game.fg_total_open ?? null,
    },
    polymarket,
    model_predictions: {
      spread_cover_prob: coverProb,
      ml_prob: game.fg_home_win_prob ?? null,
      ou_prob: null,
      predicted_team: predictedTeam,
      predicted_ou_direction: ouDirection,
      full_game: {
        pred_margin: game.fg_pred_margin ?? null,
        pred_spread: game.fg_pred_spread ?? null,
        spread_edge: game.fg_spread_edge ?? null,
        spread_pick: game.fg_spread_pick ?? null,
        pred_total: game.fg_pred_total ?? null,
        total_edge: game.fg_total_edge ?? null,
        total_pick: game.fg_total_pick ?? null,
        home_cover_prob: game.fg_home_cover_prob ?? null,
        home_win_prob: game.fg_home_win_prob ?? null,
        pred_home_pts: game.fg_pred_home_pts ?? null,
        pred_away_pts: game.fg_pred_away_pts ?? null,
      },
      team_totals: {
        home_pred: game.tt_home_pred ?? null,
        home_pick: game.tt_home_pick ?? null,
        away_pred: game.tt_away_pred ?? null,
        away_pick: game.tt_away_pick ?? null,
      },
      first_half: {
        pred_total: game.h1_pred_total ?? null,
        pred_margin: game.h1_pred_margin ?? null,
        spread_pick: game.h1_spread_pick ?? null,
        total_pick: game.h1_total_pick ?? null,
        ml_pick: game.h1_ml_pick ?? null,
      },
    },
    conviction: {
      tier: game.conviction_tier ?? null,
      stake_units: game.stake_units ?? null,
      summary: game.conviction_summary ?? null,
      flags_active: game.n_flags_active ?? null,
      flags_tracking: game.n_flags_tracking ?? null,
      mammoth: game.mammoth ?? false,
    },
    // Each flag carries season_to_date (perfMap) + all_time (defMap), kept
    // separate so the two records are never conflated.
    signals: flags.length > 0
      ? flags
          .filter((f) => !isBlanketSignalKey('cfb', slateFlagSignalKey(f)))
          .map((f) => formatSlateFlag(f, perfMap, defMap))
      : null,
    signals_brief: flags.length > 0
      ? flags.filter((f) => !isBlanketSignalKey('cfb', slateFlagSignalKey(f))).map((f) => signalBrief(formatSlateFlag(f, perfMap, defMap)))
      : null,
    pick_cards: picks.length > 0 ? picks.map((p) => formatSlatePick(p, 'cfb')) : null,
    // Season-to-date ATS/OU/TT + 1H trends per team (cfb_team_trends). Keyed by
    // team_name; surfaced under `trends` so it's a stable named group.
    trends: (homeTrends || awayTrends) ? {
      home_team: homeTrends ? filterSeasonTeamTrend(homeTrends) : null,
      away_team: awayTrends ? filterSeasonTeamTrend(awayTrends) : null,
    } : null,
    // Head-coach career market tendencies + record vs this opponent.
    coaches: (homeCoach || awayCoach) ? {
      home: homeCoach ? trimCoachTrend(homeCoach, String(game.away_team || '')) : null,
      away: awayCoach ? trimCoachTrend(awayCoach, String(game.home_team || '')) : null,
    } : null,
    // Cross-season head-to-head vs THIS opponent (cfb_team_trends.matchups).
    h2h_recent: (() => {
      const entry = matchupEntry(homeTrends, String(game.away_team || ''));
      return entry ? [{ perspective: String(game.home_team || ''), opponent: String(game.away_team || ''), ...(entry as Record<string, unknown>) }] : [];
    })(),
    game_data_complete: {
      source_table: 'cfb_slate_feed',
      raw_game_data: game,
    },
  };
}

// Project one slate flag row (nfl_slate_flags / cfb_slate_flags) to a compact
// agent-facing shape. grade_line is load-bearing: the line on the row is the
// line the signal was computed from (open vs close vs best) — grade against it.
// Two records ride along, kept STRICTLY separate so the model never conflates
// them (both keyed by signal_key, both optional → both null when absent):
//   - season_to_date: this season's LIVE numeric record from signal_performance
//     via perfMap (sample/record/hit_rate/roi). No row → null (some tracking
//     signals have no perf row yet).
//   - all_time: the STATIC validated backtest from {sport}_signal_defs via
//     defMap (validated_hit = typical_hit TEXT, plus the human one-liner /
//     why-it-works / bet-direction). No def → null.
function formatSlateFlag(
  row: Record<string, unknown>,
  perfMap?: Map<string, Record<string, unknown>>,
  defMap?: Map<string, Record<string, unknown>>
): Record<string, unknown> {
  const signalKey = String(row.signal_key ?? row.rule ?? '');
  const perf = perfMap?.get(signalKey);
  const def = defMap?.get(signalKey);
  const gate = signalBettable(row.tier, Number(perf?.wins ?? 0), Number(perf?.losses ?? 0), def?.typical_hit != null);
  return {
    source: row.source ?? null,
    rule: row.rule ?? row.signal_key ?? null,
    name: def?.display_name ?? null,
    display_name: def?.display_name ?? null,
    market: row.market ?? null,
    side: row.side ?? null,
    period: String(row.market ?? '').startsWith('h1') ? 'h1' : 'full',
    bettable: gate.bettable,
    bettable_note: gate.note,
    line: row.line ?? null,
    price: row.price ?? null,
    edge: row.edge ?? null,
    tier: row.tier ?? null,
    conviction: row.conviction ?? null,
    stake_units: row.stake_units ?? null,
    grade_line: row.grade_line ?? null,
    // Plain-language trigger for this game (NBA flags carry it; football flags do not).
    trigger: row.trigger_text ?? null,
    mammoth: row.mammoth ?? false,
    // Flat copies of the two records: the nested objects below sit at compaction depth 5 inside
    // get_signals / get_game_data and render as "{…}".
    validated_hit: def?.typical_hit ?? null,
    season_record: perf ? `${perf.wins ?? 0}-${perf.losses ?? 0}` : null,
    season_hit_rate: perf?.hit_rate != null ? Number(perf.hit_rate) : null,
    season_roi: perf?.roi != null ? Number(perf.roi) : null,
    record_brief: `${perf ? `season ${perf.wins ?? 0}-${perf.losses ?? 0}${perf.hit_rate != null ? ` (${Number(perf.hit_rate)}%)` : ''}` : 'no season record yet'}; back-test ${def?.typical_hit ?? 'n/a'}`,
    // All-time validated record (static, from the signal definition).
    all_time: def ? {
      validated_hit: def.typical_hit ?? def.record_text ?? null,
      one_liner: def.one_liner ?? null,
      why_it_works: def.why_it_works ?? null,
      bet_direction: def.bet_direction ?? null,
    } : null,
    // This season's live record to date (renamed from track_record so the two
    // records are unambiguous).
    season_to_date: perf ? {
      sample: perf.n ?? null,
      record: `${perf.wins ?? 0}-${perf.losses ?? 0}`,
      hit_rate: perf.hit_rate != null ? Number(perf.hit_rate) : null,
      roi: perf.roi != null ? Number(perf.roi) : null,
    // NBA: the live season record is kept on the def itself by nba_signal_grader.py (season_record_text,
    // e.g. "4-1 (80.0%) in 2026-27, +52.7% ROI"); no signal_performance table.
    } : def?.season_record_text ? { record_text: def.season_record_text } : null,
  };
}

// Resolve a PROP flag CODE (e.g. "P14") to its signal meaning + records, mirroring
// formatSlateFlag for game signals. nfl_slate_props.flags stores the SHORT code, but
// nfl_signal_defs / signal_performance key on the full signal_key
// ("P14_attempts_model_under"), so match by "<code>_" prefix — the underscore
// disambiguates P1 from P14 (same rule as the DB rollup's split_part). Gives the agent
// the stance (bet_direction), the all-time validated record, and the live season-to-date
// so it can reason about WHY a prop is flagged instead of seeing a bare "P14".
function formatPropSignalLine(
  code: string,
  perfMap?: Map<string, Record<string, unknown>>,
  defMap?: Map<string, Record<string, unknown>>
): string {
  const prefix = `${code}_`;
  let def: Record<string, unknown> | undefined;
  let fullKey: string | undefined;
  if (defMap) {
    for (const [k, v] of defMap) { if (k.startsWith(prefix)) { def = v; fullKey = k; break; } }
  }
  const perf = fullKey && perfMap ? perfMap.get(fullKey) : undefined;
  // Flat STRING (not a nested object). The deep-fetch compactor prunes at depth 5, so a nested
  // `signals` array rendered as "[1 items]" and hid the meaning from the model — but strings are
  // capped at 240 chars and never depth-pruned, so the signal's name + records survive to the agent.
  const name = String(def?.display_name ?? code);
  const dir = def?.bet_direction ? ` — bet ${def.bet_direction}` : "";
  const validated = def?.typical_hit ? ` · all-time ${def.typical_hit}` : "";
  const szn = perf ? ` · season ${perf.wins ?? 0}-${perf.losses ?? 0}` : "";
  return `${code} ${name}${dir}${validated}${szn}`;
}

// The side a prop flag bets ("over" | "under"), from the same prefix match formatPropSignalLine uses; null when
// the code has no def or the def carries no direction.
function propFlagDirection(code: string, defMap?: Map<string, Record<string, unknown>>): string | null {
  if (!defMap) return null;
  const prefix = `${code}_`;
  for (const [k, v] of defMap) {
    if (k.startsWith(prefix)) {
      const d = String(v.bet_direction ?? '').toLowerCase();
      return d === 'over' || d === 'under' ? d : null;
    }
  }
  return null;
}

// Project one slate pick-card row (nfl_slate_picks / cfb_slate_picks). These
// are the per-bet-type cards the app renders. has_play / display_only mark
// whether the card is an actual recommendation vs display-only context.
function formatSlatePick(
  row: Record<string, unknown>,
  sport: 'nfl' | 'cfb' = 'nfl',
): Record<string, unknown> {
  return {
    card_group: row.card_group ?? null,
    bet_type: row.bet_type ?? null,
    pick_side: row.pick_side ?? null,
    pick_team: row.pick_team ?? null,
    pick_label: row.pick_label ?? null,
    model_number: row.model_number ?? null,
    model_line: row.model_line ?? null,
    vegas_line: row.vegas_line ?? null,
    vegas_price: row.vegas_price ?? null,
    edge: row.edge ?? null,
    best_book_name: row.best_book_name ?? null,
    best_line: row.best_line ?? null,
    best_odds: row.best_odds ?? null,
    conviction: row.conviction ?? null,
    recommendation: row.recommendation ?? null,
    is_mammoth: row.is_mammoth ?? false,
    stake_units: row.stake_units ?? null,
    has_play: row.has_play ?? false,
    display_only: row.display_only ?? false,
    signal_keys: filterDisplaySignalKeys(sport, row.signal_keys),
  };
}

// SEASON-TO-DATE trim of a {nfl,cfb}_team_trends row (identical column shape).
// Owner rule 2026-08-17: agents weigh the current season's record only — the
// last5_* chips and last-N split windows straddle the PREVIOUS season early in
// the year and are deliberately excluded. game_log jsonb is dropped for size.
// season/through_week ride along so the agent can see "0 games so far" early
// and weight accordingly.
function filterSeasonTeamTrend(row: Record<string, unknown>): Record<string, unknown> {
  const rec = (w: unknown, l: unknown, p: unknown) =>
    w != null || l != null ? `${Number(w ?? 0)}-${Number(l ?? 0)}-${Number(p ?? 0)}` : null;
  return {
    season: row.season ?? null,
    through_week: row.through_week ?? null,
    games: row.games ?? null,
    su_record: row.su_record ?? rec(row.su_w, row.su_l, 0),
    ats_record: rec(row.ats_w, row.ats_l, row.ats_p),
    ats_pct: row.ats_pct ?? null,
    ou_record_over_under_push: rec(row.ou_o, row.ou_u, row.ou_p),
    over_pct: row.over_pct ?? null,
    tt_over_pct: row.tt_over_pct ?? null,
    h1_ats_pct: row.h1_ats_pct ?? null,
    h1_over_pct: row.h1_over_pct ?? null,
  };
}

// Look up the cross-season H2H entry for an opponent inside a trends/coach row's
// matchups jsonb. NFL keys by abbr, CFB by school name → exact hit first, then
// a normalized scan (name punctuation drifts between sources).
function matchupEntry(row: Record<string, unknown> | null, oppKey: string): unknown {
  const m = row?.matchups;
  if (!m || typeof m !== 'object' || !oppKey) return null;
  const rec = m as Record<string, unknown>;
  if (rec[oppKey] != null) return rec[oppKey];
  const want = normalizeTeamKey(oppKey);
  for (const [k, v] of Object.entries(rec)) {
    if (normalizeTeamKey(k) === want) return v;
  }
  return null;
}

// Coach/referee splits are inherently multi-season career windows — that IS
// their value (unlike team trends, which reset each season) — so they keep the
// last-5/10/15 windows. recent_game_log stays excluded at the fetch.
function trimCoachTrend(row: Record<string, unknown>, oppKey?: string): Record<string, unknown> {
  return {
    coach: row.coach ?? null,
    team: row.current_team ?? null,
    career_games: row.career_games ?? null,
    seasons: row.first_season != null ? `${row.first_season}-${row.last_season ?? 'now'}` : null,
    splits: row.splits ?? null,
    market_coverage: row.market_coverage ?? null,
    vs_opponent: oppKey ? matchupEntry(row, oppKey) : null,
  };
}

function trimRefereeTrend(row: Record<string, unknown>): Record<string, unknown> {
  return {
    career_games: row.career_games ?? null,
    seasons: row.first_season != null ? `${row.first_season}-${row.last_season ?? 'now'}` : null,
    splits: row.splits ?? null,
    market_coverage: row.market_coverage ?? null,
  };
}

function formatNBAGame(
  game: Record<string, unknown>,
  polymarket: Record<string, unknown> | null,
  awayInjuries: Record<string, unknown>[],
  homeInjuries: Record<string, unknown>[],
  model: NBAModelRows | null,
  winProb: Record<string, unknown> | null,
  flags: Record<string, unknown>[],
  defMap: Map<string, Record<string, unknown>>,
  situationalTrends: Record<string, unknown> | null = null,
  props: Record<string, unknown>[] = [],
  publicBetting: Record<string, unknown> | null = null
): Record<string, unknown> {
  const gameId = String(game.game_id);
  const agentFlags = flags.filter(f => BASKETBALL_AGENT_MARKETS.has(String(f.market ?? '')));
  const signals = agentFlags.length > 0 ? agentFlags.map(f => formatBasketballFlag(f, defMap)) : null;
  // Prefer the explicit away_moneyline column from nba_input_values_view;
  // fall back to the complement formula only if the DB value is missing.
  const homeML = game.home_moneyline as number | null;
  const dbAwayML = game.away_moneyline as number | null;
  const awayML: number | null = dbAwayML
    ?? (homeML != null ? (homeML > 0 ? -(homeML + 100) : 100 - homeML) : null);
  const homeSpread = game.home_spread as number | null;
  const awaySpread = homeSpread !== null && homeSpread !== undefined ? -homeSpread : null;

  return {
    game_id: gameId,
    matchup: `${game.away_team} @ ${game.home_team}`,
    away_team: game.away_team,
    home_team: game.home_team,
    game_date: game.game_date,
    game_time: game.tipoff_time_et,
    vegas_lines: {
      spread_summary: `${game.away_team} ${fmtSpread(awaySpread)} / ${game.home_team} ${fmtSpread(homeSpread)}`,
      ml_summary: `${game.away_team} ${fmtML(awayML) ?? 'N/A'} / ${game.home_team} ${fmtML(homeML) ?? 'N/A'}`,
      home_spread: homeSpread,
      away_spread: awaySpread,
      home_ml: fmtML(homeML),
      away_ml: fmtML(awayML),
      total: game.total_line,
      first_half: basketballFirstHalfLines(game, model),
    },
    // Action Network tickets vs money per market (publicSplits.ts); null when the board has no match.
    public_betting: publicBetting,
    team_stats: {
      home_pace: game.home_adj_pace ?? game.home_adj_pace_pregame,
      away_pace: game.away_adj_pace ?? game.away_adj_pace_pregame,
      home_offense: game.home_adj_offense ?? game.home_adj_off_rtg_pregame,
      away_offense: game.away_adj_offense ?? game.away_adj_off_rtg_pregame,
      home_defense: game.home_adj_defense ?? game.home_adj_def_rtg_pregame,
      away_defense: game.away_adj_defense ?? game.away_adj_def_rtg_pregame,
    },
    trends: {
      home_ats_pct: game.home_ats_pct,
      away_ats_pct: game.away_ats_pct,
      home_over_pct: game.home_over_pct,
      away_over_pct: game.away_over_pct,
    },
    injuries: {
      away_team: awayInjuries,
      home_team: homeInjuries,
    },
    situational_trends: filterSituationalTrends(situationalTrends),
    // Originator model (nba_model_preds) + home_win_prob (nba_predictions). No prediction_accuracy
    // group: the old accuracy cache was built on dead numbers, so the deep tool simply skips NBA.
    model_predictions: formatNBAModel(model, winProb),
    conviction: formatNBAConviction(agentFlags),
    // Signals (nba_slate_flags) with FLAT season / back-test records and the bettable gate
    // (formatBasketballFlag); 1H flags carry period 'h1'. Team-total flags are withheld.
    signals,
    signals_brief: signals ? signals.map(signalBrief) : null,
    signals_excluded: flags.length - agentFlags.length > 0
      ? { count: flags.length - agentFlags.length, note: BASKETBALL_EXCLUDED_NOTE }
      : null,
    // Player props from the NBA board, SIGNAL-GATED: is_bettable only on rows whose `flags` carry a rule key
    // (nba_prop_defs). get_props returns exactly those; submit grounds against them. See nba_slate_props.flags.
    props: props.length > 0 ? props : null,
    polymarket,
    game_data_complete: {
      source_table: 'nba_input_values_view',
      raw_game_data: filterNBARawGame(game),
    },
  };
}

function formatNCAABGame(
  game: Record<string, unknown>,
  polymarket: Record<string, unknown> | null,
  situationalTrends: Record<string, unknown> | null,
  predictionAccuracy: Record<string, unknown> | null,
  model: NBAModelRows | null = null,
  flags: Record<string, unknown>[] = [],
  defMap?: Map<string, Record<string, unknown>>,
  awayInjuries: Record<string, unknown>[] = [],
  homeInjuries: Record<string, unknown>[] = [],
  homeTrends: Record<string, unknown> | null = null,
  awayTrends: Record<string, unknown> | null = null,
  publicBetting: Record<string, unknown> | null = null
): Record<string, unknown> {
  const gameId = String(game.game_id);
  const homeSpread = game.spread as number | null;
  const awaySpread = homeSpread !== null && homeSpread !== undefined ? -homeSpread : null;
  const agentFlags = flags.filter(f => BASKETBALL_AGENT_MARKETS.has(String(f.market ?? '')));
  const excluded = flags.length - agentFlags.length;
  const signals = agentFlags.length > 0 ? agentFlags.map(f => formatBasketballFlag(f, defMap)) : null;
  // home_win_prob rides on the model rows (Φ(margin / σ), the same number ncaab_predictions carries).
  const winProb = model?.spread ?? model?.total ?? null;

  return {
    game_id: gameId,
    matchup: `${game.away_team} @ ${game.home_team}`,
    away_team: game.away_team,
    home_team: game.home_team,
    game_date: game.game_date_et,
    game_time: game.start_utc || game.tipoff_time_et,
    conference_game: game.conference_game,
    neutral_site: game.neutral_site,
    vegas_lines: {
      spread_summary: `${game.away_team} ${fmtSpread(awaySpread)} / ${game.home_team} ${fmtSpread(homeSpread)}`,
      ml_summary: `${game.away_team} ${fmtML(game.awayMoneyline) ?? 'N/A'} / ${game.home_team} ${fmtML(game.homeMoneyline) ?? 'N/A'}`,
      home_spread: homeSpread,
      away_spread: awaySpread,
      home_ml: fmtML(game.homeMoneyline),
      away_ml: fmtML(game.awayMoneyline),
      total: game.over_under,
      first_half: basketballFirstHalfLines(game, model),
    },
    public_betting: publicBetting,
    team_stats: {
      home_pace: game.home_adj_pace,
      away_pace: game.away_adj_pace,
      home_offense: game.home_adj_offense,
      away_offense: game.away_adj_offense,
      home_defense: game.home_adj_defense,
      away_defense: game.away_adj_defense,
      home_ranking: game.home_ranking,
      away_ranking: game.away_ranking,
    },
    // Season SU / ATS / O/U records + last-5 per team (ncaab_team_trends, CBBD team_id). Named
    // `trends` so get_ats_trends projects it — college had no trends group before 2026-11-16.
    trends: (homeTrends || awayTrends) ? {
      home_team: homeTrends ? { ...filterSeasonTeamTrend(homeTrends), through_date: homeTrends.through_date ?? null, last5_ats: homeTrends.last5_ats ?? null, last5_ou: homeTrends.last5_ou ?? null } : null,
      away_team: awayTrends ? { ...filterSeasonTeamTrend(awayTrends), through_date: awayTrends.through_date ?? null, last5_ats: awayTrends.last5_ats ?? null, last5_ou: awayTrends.last5_ou ?? null } : null,
    } : null,
    h2h_recent: (() => {
      const entry = matchupEntry(homeTrends, String(game.away_team || ''));
      return entry ? [{ perspective: String(game.home_team || ''), opponent: String(game.away_team || ''), ...(entry as Record<string, unknown>) }] : [];
    })(),
    // covers.com report (ncaab_injury_report), newest snapshot per team, Out first. Null when
    // neither team lists anyone, so the deep tool skips it instead of printing two empty lists.
    injuries: (awayInjuries.length || homeInjuries.length) ? {
      away_team: awayInjuries,
      home_team: homeInjuries,
    } : null,
    situational_trends: filterSituationalTrends(situationalTrends),
    // The originator's spread/total rows with their tier (ncaab_model_preds). prediction_accuracy
    // below repeats the raw numbers from the cache but has no notion of the 1.5–4 point band.
    model_predictions: formatNBAModel(model, winProb, 'ncaab_model_preds', NCAAB_MODEL_TIERS),
    prediction_accuracy: predictionAccuracy,
    conviction: agentFlags.length > 0 ? formatNBAConviction(agentFlags) : null,
    // Signals (ncaab_slate_flags) with FLAT season / back-test records and the bettable gate
    // (formatBasketballFlag); 1H flags carry period 'h1'. Team-total flags are withheld.
    signals,
    signals_brief: signals ? signals.map(signalBrief) : null,
    signals_excluded: excluded > 0
      ? { count: excluded, note: BASKETBALL_EXCLUDED_NOTE }
      : null,
    polymarket,
    game_data_complete: {
      source_table: 'v_cbb_input_values',
      raw_game_data: filterNCAABRawGame(game),
    },
  };
}

// =============================================================================
// Formatting Utilities
// =============================================================================

function fmtSpread(val: unknown): string {
  if (val === null || val === undefined) return 'N/A';
  const n = Number(val);
  if (isNaN(n)) return 'N/A';
  return n > 0 ? `+${n}` : String(n);
}

function fmtML(val: unknown): string | null {
  if (val === null || val === undefined) return null;
  const n = Number(val);
  if (isNaN(n)) return null;
  return n > 0 ? `+${n}` : String(n);
}

function formatPolymarketMarkets(markets: Record<string, unknown>[]): Record<string, unknown> | null {
  if (!markets.length) return null;
  const polymarket: Record<string, unknown> = {};

  for (const market of markets) {
    const marketType = String(market.market_type || '');
    const awayOdds = market.current_away_odds;
    const homeOdds = market.current_home_odds;
    if (!marketType) continue;

    if (marketType === 'total') {
      polymarket.total = {
        over_odds: awayOdds,
        under_odds: homeOdds,
        updated_at: market.last_updated || null,
      };
      continue;
    }

    polymarket[marketType] = {
      away_odds: awayOdds,
      home_odds: homeOdds,
      updated_at: market.last_updated || null,
    };
  }

  return Object.keys(polymarket).length > 0 ? polymarket : null;
}

function toGameKey(sport: string, awayTeam: unknown, homeTeam: unknown): string {
  return `${sport}_${String(awayTeam || '').trim()}_${String(homeTeam || '').trim()}`;
}

function normalizeTeamKey(team: unknown): string {
  return String(team || '').trim().toLowerCase();
}

// =============================================================================
// Data Filters
// =============================================================================

const NBA_RAW_EXCLUDE = new Set([
  'away_last_ml', 'away_last_ou', 'home_last_ml', 'home_last_ou',
  'away_last_ats', 'home_last_ats',
  'away_ats_streak', 'away_win_streak', 'home_ats_streak', 'home_win_streak',
  'home_last_margin',
]);

function filterNBARawGame(game: Record<string, unknown>): Record<string, unknown> {
  return Object.fromEntries(
    Object.entries(game).filter(([key]) => !NBA_RAW_EXCLUDE.has(key) && !key.includes('_pregame'))
  );
}

const NCAAB_RAW_EXCLUDE = new Set([
  'away_adj_pace', 'home_adj_pace',
  'away_adj_margin', 'home_adj_margin',
  'away_adj_defense', 'away_adj_offense', 'home_adj_defense', 'home_adj_offense',
  'away_ws_prev_all_z', 'away_ws_prev_ret_z', 'home_ws_prev_all_z', 'home_ws_prev_ret_z',
  'away_roster_count_z', 'home_roster_count_z',
  'away_continuity_index', 'away_experience_index', 'home_continuity_index', 'home_experience_index',
  'away_adj_pace_trend_l3', 'home_adj_pace_trend_l3',
  'away_adj_defense_trend_l3', 'away_adj_offense_trend_l3',
  'home_adj_defense_trend_l3', 'home_adj_offense_trend_l3',
]);

function filterNCAABRawGame(game: Record<string, unknown>): Record<string, unknown> {
  return Object.fromEntries(
    Object.entries(game).filter(([key]) => !NCAAB_RAW_EXCLUDE.has(key))
  );
}

function filterSituationalTrends(trends: Record<string, unknown> | null): Record<string, unknown> | null {
  if (!trends) return null;
  const filtered: Record<string, unknown> = {};
  for (const [side, data] of Object.entries(trends)) {
    if (data && typeof data === 'object') {
      filtered[side] = Object.fromEntries(
        Object.entries(data as Record<string, unknown>).filter(([key]) => !key.endsWith('_record'))
      );
    } else {
      filtered[side] = data;
    }
  }
  return filtered;
}

// =============================================================================
// OpenAI Response Extraction
// =============================================================================

export function extractAssistantContent(openaiData: Record<string, unknown>): string | null {
  // Check for output_text shortcut first (OpenAI Responses API)
  const outputText = openaiData.output_text;
  if (typeof outputText === 'string' && outputText.trim().length > 0) {
    return outputText.trim();
  }

  // Check for Chat Completions API format
  const choices = openaiData.choices;
  if (Array.isArray(choices) && choices.length > 0) {
    const first = choices[0] as Record<string, unknown>;
    const message = (first.message || {}) as Record<string, unknown>;
    const content = message.content;

    if (typeof content === 'string' && content.trim().length > 0) {
      return content;
    }

    if (Array.isArray(content)) {
      const joined = content
        .map((part) => {
          if (!part || typeof part !== 'object') return '';
          const p = part as Record<string, unknown>;
          if (p.json && typeof p.json === 'object') return JSON.stringify(p.json);
          if (typeof p.text === 'string') return p.text;
          if (typeof p.content === 'string') return p.content;
          return '';
        })
        .join('\n')
        .trim();
      if (joined.length > 0) return joined;
    }
  }

  // Check for Responses API output array
  const output = openaiData.output;
  if (Array.isArray(output)) {
    const joined = output
      .map((item) => {
        if (!item || typeof item !== 'object') return '';
        const outputItem = item as Record<string, unknown>;
        const outputContent = outputItem.content;
        if (!Array.isArray(outputContent)) return '';
        return outputContent
          .map((part) => {
            if (!part || typeof part !== 'object') return '';
            const p = part as Record<string, unknown>;
            if (p.json && typeof p.json === 'object') return JSON.stringify(p.json);
            if (typeof p.text === 'string') return p.text;
            if (typeof p.content === 'string') return p.content;
            return '';
          })
          .filter(Boolean)
          .join('\n');
      })
      .filter(Boolean)
      .join('\n')
      .trim();
    if (joined.length > 0) return joined;
  }

  return null;
}

// =============================================================================
// Game Matching Helpers
// =============================================================================

export function gameMatchesPickId(game: unknown, pickGameId: string): boolean {
  const g = game as Record<string, unknown>;
  const normalizedPickId = String(pickGameId || '').trim();
  const gameId =
    g.game_id ||
    g.training_key ||
    g.unique_id ||
    `${String(g.away_team || '').trim()}_${String(g.home_team || '').trim()}`;

  return String(gameId || '').trim() === normalizedPickId;
}

export function gameMatchesRawGame(formattedGame: unknown, rawGame: Record<string, unknown>): boolean {
  const fg = formattedGame as Record<string, unknown>;
  const rawAway = String(rawGame.away_team || '').trim().toLowerCase();
  const rawHome = String(rawGame.home_team || '').trim().toLowerCase();
  const fgAway = String(fg.away_team || '').trim().toLowerCase();
  const fgHome = String(fg.home_team || '').trim().toLowerCase();

  if (rawAway && rawHome && fgAway === rawAway && fgHome === rawHome) {
    return true;
  }

  const rawTrainingKey = String(rawGame.training_key || '');
  const rawUniqueId = String(rawGame.unique_id || '');
  const fgTrainingKey = String(fg.training_key || '');
  const fgUniqueId = String(fg.unique_id || '');

  return (
    (rawTrainingKey && fgTrainingKey && rawTrainingKey === fgTrainingKey) ||
    (rawUniqueId && fgUniqueId && rawUniqueId === fgUniqueId)
  );
}

// =============================================================================
// Game Snapshot Helpers
// =============================================================================

export function ensureFormattedGameSnapshot(
  snapshot: Record<string, unknown>,
  sport: 'nfl' | 'cfb' | 'nba' | 'ncaab' | 'mlb',
  fallbackGameId: string
): Record<string, unknown> {
  if (isFormattedGameSnapshot(snapshot)) return snapshot;

  const homeSpread = asNumber(snapshot.home_spread) ?? asNumber(snapshot.api_spread) ?? asNumber(snapshot.spread);
  const awaySpread = asNumber(snapshot.away_spread) ?? (homeSpread !== null ? -homeSpread : null);
  const awayTeam = String(snapshot.away_team || 'Away');
  const homeTeam = String(snapshot.home_team || 'Home');
  const spreadSummary =
    homeSpread !== null
      ? `${awayTeam} ${fmtSpread(awaySpread)} / ${homeTeam} ${fmtSpread(homeSpread)}`
      : `${awayTeam} vs ${homeTeam}`;

  const spreadProb =
    asNumber(snapshot.home_away_spread_cover_prob) ??
    asNumber(snapshot.pred_spread_proba) ??
    null;

  return {
    game_id: String(snapshot.game_id || snapshot.training_key || snapshot.unique_id || fallbackGameId),
    matchup: `${awayTeam} @ ${homeTeam}`,
    away_team: awayTeam,
    home_team: homeTeam,
    game_date: String(snapshot.game_date || snapshot.game_date_et || snapshot.start_date || ''),
    game_time: String(snapshot.game_time || snapshot.tipoff_time_et || snapshot.start_utc || '00:00:00'),
    vegas_lines: {
      spread_summary: spreadSummary,
      ml_summary: `${awayTeam} ${fmtML(snapshot.away_ml ?? snapshot.away_moneyline ?? snapshot.awayMoneyline) ?? 'N/A'} / ${homeTeam} ${fmtML(snapshot.home_ml ?? snapshot.home_moneyline ?? snapshot.homeMoneyline) ?? 'N/A'}`,
      home_spread: homeSpread,
      away_spread: awaySpread,
      home_ml: fmtML(snapshot.home_ml ?? snapshot.home_moneyline ?? snapshot.homeMoneyline),
      away_ml: fmtML(snapshot.away_ml ?? snapshot.away_moneyline ?? snapshot.awayMoneyline),
      total: snapshot.over_line ?? snapshot.total_line ?? snapshot.over_under ?? null,
    },
    model_predictions: {
      spread_cover_prob: spreadProb,
      ml_prob: snapshot.home_away_ml_prob ?? snapshot.pred_ml_proba ?? null,
      ou_prob: snapshot.ou_result_prob ?? snapshot.pred_total_proba ?? null,
    },
    game_data_complete: {
      source_table: `raw_fallback_${sport}`,
      raw_game_data: snapshot,
    },
  };
}

function isFormattedGameSnapshot(snapshot: Record<string, unknown>): boolean {
  return (
    Object.prototype.hasOwnProperty.call(snapshot, 'vegas_lines') ||
    Object.prototype.hasOwnProperty.call(snapshot, 'model_predictions') ||
    Object.prototype.hasOwnProperty.call(snapshot, 'game_data_complete')
  );
}

function asRecord(value: unknown): Record<string, unknown> {
  return value && typeof value === 'object' ? (value as Record<string, unknown>) : {};
}

function asNumber(value: unknown): number | null {
  if (typeof value === 'number' && Number.isFinite(value)) return value;
  if (typeof value === 'string' && value.trim().length > 0) {
    const parsed = Number(value);
    if (Number.isFinite(parsed)) return parsed;
  }
  return null;
}

// =============================================================================
// Decision Trace Normalization
// =============================================================================

export function normalizeDecisionTrace(
  pick: GeneratedPick,
  gameSnapshot: Record<string, unknown>,
  personality: Record<string, unknown>
): Record<string, unknown> {
  const raw = (pick as unknown as { decision_trace?: unknown }).decision_trace;

  let leanedMetrics = normalizeLeanedMetrics(raw);
  if (leanedMetrics.length === 0) {
    leanedMetrics = deriveLeanedMetricsFromGameSnapshot(pick, gameSnapshot);
  }
  if (leanedMetrics.length === 0) {
    leanedMetrics = (pick.key_factors || []).slice(0, 5).map((factor, idx) => ({
      metric_key: `key_factor_${idx + 1}`,
      metric_value: factor,
      why_it_mattered: factor,
      personality_trait: 'General model preference',
    }));
  }

  const rationaleSummary = normalizeTraceString(
    raw,
    ['rationale_summary', 'rationaleSummary', 'summary', 'reasoning_summary'],
    pick.reasoning
  );
  const personalityAlignment = normalizeTraceString(
    raw,
    ['personality_alignment', 'personalityAlignment', 'alignment'],
    buildPersonalityAlignmentFromSettings(personality, pick.bet_type)
  );
  const otherMetrics = normalizeTraceStringArray(raw, [
    'other_metrics_considered',
    'otherMetricsConsidered',
    'secondary_metrics',
  ]);

  return {
    leaned_metrics: leanedMetrics,
    rationale_summary: rationaleSummary,
    personality_alignment: personalityAlignment,
    other_metrics_considered: otherMetrics,
  };
}

function normalizeLeanedMetrics(rawTrace: unknown): Array<Record<string, unknown>> {
  if (!rawTrace || typeof rawTrace !== 'object') return [];
  const trace = rawTrace as Record<string, unknown>;
  const candidates =
    (trace.leaned_metrics as unknown[]) ||
    (trace.leanedMetrics as unknown[]) ||
    (trace.metrics_used as unknown[]) ||
    [];

  if (!Array.isArray(candidates)) return [];

  return candidates
    .map((entry) => {
      if (!entry || typeof entry !== 'object') return null;
      const m = entry as Record<string, unknown>;
      const metricKey = String(m.metric_key ?? m.metricKey ?? m.key ?? m.name ?? '').trim();
      const metricValue = String(m.metric_value ?? m.metricValue ?? m.value ?? '').trim();
      const whyItMattered = String(m.why_it_mattered ?? m.whyItMattered ?? m.why ?? m.reason ?? '').trim();
      const personalityTrait = String(m.personality_trait ?? m.personalityTrait ?? m.trait ?? '').trim();
      const weightRaw = m.weight;
      const weight = typeof weightRaw === 'number' ? weightRaw : undefined;

      if (!metricKey || !metricValue || !whyItMattered) return null;
      return {
        metric_key: metricKey,
        metric_value: metricValue,
        why_it_mattered: whyItMattered,
        personality_trait: personalityTrait || 'Model preference',
        ...(weight !== undefined ? { weight } : {}),
      };
    })
    .filter((v): v is NonNullable<typeof v> => !!v);
}

function normalizeTraceString(
  rawTrace: unknown,
  keys: string[],
  fallback: string
): string {
  if (rawTrace && typeof rawTrace === 'object') {
    const trace = rawTrace as Record<string, unknown>;
    for (const key of keys) {
      const value = trace[key];
      if (typeof value === 'string' && value.trim().length > 0) {
        return value.trim();
      }
    }
  }
  return fallback;
}

function normalizeTraceStringArray(rawTrace: unknown, keys: string[]): string[] {
  if (!rawTrace || typeof rawTrace !== 'object') return [];
  const trace = rawTrace as Record<string, unknown>;
  for (const key of keys) {
    const value = trace[key];
    if (Array.isArray(value)) {
      return value
        .map(v => (typeof v === 'string' ? v.trim() : ''))
        .filter(Boolean)
        .slice(0, 12);
    }
  }
  return [];
}

function buildPersonalityAlignmentFromSettings(
  personality: Record<string, unknown>,
  betType: string
): string {
  const preferredBetType = String(personality.preferred_bet_type || 'any');
  const riskTolerance = Number(personality.risk_tolerance || 3);
  const confidenceThreshold = Number(personality.confidence_threshold || 3);
  const trustModel = Number(personality.trust_model || 3);
  const trustPolymarket = Number(personality.trust_polymarket || 3);
  const skipWeakSlates = Boolean(personality.skip_weak_slates);
  return `Aligned with profile: selected a ${betType} angle with preferred_bet_type=${preferredBetType}, risk_tolerance=${riskTolerance}/5, confidence_threshold=${confidenceThreshold}/5, trust_model=${trustModel}/5, trust_polymarket=${trustPolymarket}/5, skip_weak_slates=${skipWeakSlates}.`;
}

function deriveLeanedMetricsFromGameSnapshot(
  pick: GeneratedPick,
  gameSnapshot: Record<string, unknown>
): Array<Record<string, unknown>> {
  const metrics: Array<Record<string, unknown>> = [];
  const vegas = asRecord(gameSnapshot.vegas_lines);
  const teamStats = asRecord(gameSnapshot.team_stats);
  const model = asRecord(gameSnapshot.model_predictions);
  const raw = asRecord(asRecord(gameSnapshot.game_data_complete).raw_game_data);
  const awayTeam = String(gameSnapshot.away_team || raw.away_team || 'Away');
  const homeTeam = String(gameSnapshot.home_team || raw.home_team || 'Home');

  const homeSpread = asNumber(vegas.home_spread) ?? asNumber(raw.home_spread) ?? asNumber(raw.api_spread) ?? asNumber(raw.spread);
  if (homeSpread !== null) {
    metrics.push({
      metric_key: 'vegas_lines.home_spread',
      metric_value: String(homeSpread),
      why_it_mattered: `The spread baseline was ${homeTeam} ${fmtSpread(homeSpread)} / ${awayTeam} ${fmtSpread(-homeSpread)}.`,
      personality_trait: 'Preferred market pricing context',
    });
  }

  const homeOff = asNumber(teamStats.home_offense) ?? asNumber(raw.home_adj_offense);
  const awayOff = asNumber(teamStats.away_offense) ?? asNumber(raw.away_adj_offense);
  if (homeOff !== null && awayOff !== null) {
    metrics.push({
      metric_key: 'team_stats.offense_delta',
      metric_value: `${homeTeam} ${homeOff.toFixed(2)} vs ${awayTeam} ${awayOff.toFixed(2)}`,
      why_it_mattered: 'Relative offensive efficiency shaped expected scoring margin.',
      personality_trait: 'Model-driven team quality weighting',
    });
  }

  const homeDef = asNumber(teamStats.home_defense) ?? asNumber(raw.home_adj_defense);
  const awayDef = asNumber(teamStats.away_defense) ?? asNumber(raw.away_adj_defense);
  if (homeDef !== null && awayDef !== null) {
    metrics.push({
      metric_key: 'team_stats.defense_delta',
      metric_value: `${homeTeam} ${homeDef.toFixed(2)} vs ${awayTeam} ${awayDef.toFixed(2)}`,
      why_it_mattered: 'Defensive efficiency impacted expected cover probability and variance.',
      personality_trait: 'Risk-managed side selection',
    });
  }

  const spreadProb =
    asNumber(model.spread_cover_prob) ??
    asNumber(raw.home_away_spread_cover_prob) ??
    asNumber(raw.pred_spread_proba);
  if (spreadProb !== null) {
    metrics.push({
      metric_key: 'model_predictions.spread_cover_prob',
      metric_value: spreadProb.toFixed(3),
      why_it_mattered: 'Model cover probability was used as a primary confidence anchor.',
      personality_trait: 'trust_model',
      weight: 0.8,
    });
  }

  return metrics.slice(0, 8);
}
