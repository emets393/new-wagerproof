import { etDate, type Bet } from '@/features/watchlist/bet';
import { toSavedPick } from '@/features/watchlist/watchlistStore';
import type { Row, Tables } from './fakeSupabase';

/** Invented data for the DEV demo. Nothing here is a real line, record or pick. */
export const DEMO_USER_ID = '00000000-0000-4000-8000-000000000001';
const OTHER_USER_ID = '00000000-0000-4000-8000-000000000002';

const agentId = (n: number) => `00000000-0000-4000-9000-00000000000${n}`;
export const ATLAS = agentId(1);
export const VEGA = agentId(2);
export const SCOUT = agentId(3);
export const ORBIT = agentId(4);
/** Has no tickets yet, so its profile opens on the full Agent Swarm card. */
export const COMET = agentId(5);

const DAY = 86_400_000;

/** Clock time in New York on a given ET date, whichever offset is in force. */
function etTime(date: string, clock: string): string {
  const offset = ['-04:00', '-05:00'].find((zone) => {
    const parts = new Intl.DateTimeFormat('en-GB', { timeZone: 'America/New_York', hour: '2-digit', minute: '2-digit' });
    return parts.format(new Date(`${date}T${clock}:00${zone}`)) === clock;
  });
  return new Date(`${date}T${clock}:00${offset}`).toISOString();
}

/** Tonight, or tomorrow once tonight's first game is close. The demo never opens on a finished slate. */
export function demoSlateDate(now: Date): string {
  const today = etDate(now);
  return Date.parse(etTime(today, '18:30')) - now.getTime() > 60 * 60_000 ? today : etDate(new Date(now.getTime() + DAY));
}

const PERSONALITY = {
  risk_tolerance: 3, underdog_lean: 3, over_under_lean: 3, confidence_threshold: 3, chase_value: false, parlay_appetite: 1,
  preferred_bet_type: 'any', max_favorite_odds: -200, min_underdog_odds: null, max_picks_per_day: 3, skip_weak_slates: true,
  trust_model: 4, trust_polymarket: 3, polymarket_divergence_flag: true, home_court_boost: 3,
};

export function agentDefaults(now: Date): Row {
  return {
    avatar_emoji: '🤖', sprite_index: null, archetype: null, personality_params: PERSONALITY,
    custom_insights: { betting_philosophy: null, perceived_edges: null, avoid_situations: null, target_situations: null },
    is_public: true, is_active: true, created_at: now.toISOString(), updated_at: now.toISOString(),
    auto_generate: true, auto_generate_time: '09:00', auto_generate_timezone: 'America/New_York', is_widget_favorite: false,
    last_generated_at: null, last_auto_generated_at: null, owner_last_active_at: null, daily_generation_count: 0, last_generation_date: null,
  };
}

const insights = (philosophy: string) => ({ betting_philosophy: philosophy, perceived_edges: null, avoid_situations: null, target_situations: null });

const nflPlayer = (game: Row, player: Row, markets: Array<[string, string, number, number, number]>): Row => ({
  season: 2026, week: 17, kickoff: game.start, game_label: 'KC @ BUF', ...player, highlights: [], baseline: null, ngs: null, scheme: null, projection: null,
  research: null, fp_cards: null, scheme_game_splits: null, rookie: false,
  markets: markets.map(([key, label, line, over_price, under_price]) => ({ key, label, line, over_price, under_price, status: 'posted' })),
});

const trendCard = (game: Row, card: Row, rows: string[], line: string, odds: string): Row => ({
  season: 2026, week: 17, game_id: game.id, matchup_label: 'KC @ BUF', trend_value: Number(/(\d+)%/.exec(rows[0])?.[1] ?? 0) / 100, trend_sample_n: 10, ...card,
  betting_lines: [{ id: `${card.card_id}-line`, label: card.bet_type_label, line_text: line, odds_text: odds }],
  rows: rows.map((text, index) => ({ id: `${card.card_id}-${index}`, text, dominant_pct: Number(/(\d+)%/.exec(text)![1]) / 100, sample_n: 10 })),
});

interface Slate { bos: Row; den: Row; kc: Row; duke: Row }

function slate(date: string): Slate {
  return {
    bos: { id: 90001, start: etTime(date, '18:30') },
    kc: { id: 'DEMO_KC_BUF', start: etTime(date, '19:15') },
    den: { id: 90002, start: etTime(date, '20:00') },
    duke: { id: 80001, start: etTime(date, '20:30') },
  };
}

/** Open tickets. Also the pool a demo run draws from. */
function ticketPool(date: string): Record<string, Row> {
  const games = slate(date);
  const base = { game_date: date, period: 'full', units: 1, result: 'pending', prop_player: null, prop_market: null };
  return {
    boston: {
      ...base, game_id: String(games.bos.id), sport: 'nba', matchup: 'Boston @ New York', bet_type: 'spread', pick_selection: 'Boston -3.5', odds: '-110',
      confidence: 4, reasoning_text: 'Boston has covered in 7 of its last 10 road games. New York is playing on short rest.',
      key_factors: ['Boston is 7-3 against the spread in its last 10 road games', 'New York played last night'],
      ai_decision_trace: { leaned_metrics: [
        { metric_key: 'model_fair_spread', metric_value: '-6.2', why_it_mattered: 'The fair spread sits 2.7 points past the number.' },
        { metric_key: 'road_ats_last_10', metric_value: '7-3', why_it_mattered: 'Boston has been covering on the road.' },
      ] },
    },
    brunson: {
      ...base, game_id: String(games.bos.id), sport: 'nba', matchup: 'Boston @ New York', bet_type: 'prop', pick_selection: 'Jalen Brunson Over 25.5 Points', odds: '-115',
      confidence: 4, prop_player: 'Jalen Brunson', prop_market: 'player_points',
      reasoning_text: 'Brunson cleared 25.5 in six of ten starts. His projected minutes hold steady at 36.',
    },
    under: {
      ...base, game_id: games.kc.id, sport: 'nfl', matchup: 'Kansas City @ Buffalo', bet_type: 'total', pick_selection: 'Under 48.5', odds: '-110',
      confidence: 3, reasoning_text: 'Both offenses have slowed down in the second half. Wind adds uncertainty to deep passes.',
      ai_decision_trace: { leaned_metrics: [
        { metric_key: 'model_predicted_total', metric_value: '43.9', why_it_mattered: 'The projected total is well below the number.' },
        { metric_key: 'wind_mph', metric_value: '19', why_it_mattered: 'Wind at this speed cuts deep passing.' },
      ] },
    },
    jokic: {
      ...base, game_id: String(games.den.id), sport: 'nba', matchup: 'Denver @ Phoenix', bet_type: 'prop', pick_selection: 'Nikola Jokić Over 11.5 Rebounds', odds: '+105',
      confidence: 4, prop_player: 'Nikola Jokić', prop_market: 'player_rebounds',
      reasoning_text: 'Jokić has cleared 11.5 rebounds in eight of ten games, and Phoenix gives up extra chances on the glass.',
    },
    carolina: {
      ...base, game_id: String(games.duke.id), sport: 'ncaab', matchup: 'Duke @ North Carolina', bet_type: 'moneyline', pick_selection: 'North Carolina ML', odds: '+130',
      confidence: 4, reasoning_text: 'North Carolina is a live home underdog in a rivalry game with a small projected margin.',
    },
    knicks: {
      ...base, game_id: String(games.bos.id), sport: 'nba', matchup: 'Boston @ New York', bet_type: 'spread', pick_selection: 'New York +3.5', odds: '-110',
      confidence: 3, reasoning_text: 'New York at home with more than a possession of cushion fits the underdog rules.',
    },
  };
}

const withIds = (row: Row, id: string, avatar: string, createdAt: string): Row => ({
  id, avatar_id: avatar, key_factors: null, ai_decision_trace: null, ai_audit_payload: null, archived_game_data: {},
  archived_personality: PERSONALITY, actual_result: null, graded_at: null, created_at: createdAt, ...row,
});

/** The pick a finished demo run adds: the first one in the agent's sports it doesn't already hold. */
export function nextDemoTicket(tables: Tables, agent: Row, date: string, now: Date): Row | null {
  const held = tables.avatar_picks.filter((pick) => pick.avatar_id === agent.id && pick.result === 'pending');
  const next = Object.values(ticketPool(date)).find((ticket) =>
    agent.preferred_sports.includes(ticket.sport) && !held.some((pick) => pick.game_id === ticket.game_id));
  return next ? withIds(next, `demo-run-${now.getTime()}`, agent.id, now.toISOString()) : null;
}

type Windows = [[number, number], [number, number], [number, number]];
const HISTORY: Array<{ agent: string; windows: Windows; ticket: Row }> = [
  { agent: ATLAS, windows: [[5, 2], [18, 10], [48, 35]], ticket: { sport: 'nba', bet_type: 'spread', matchup: 'Boston @ Philadelphia', pick_selection: 'Boston -2.5', odds: '-110' } },
  { agent: VEGA, windows: [[4, 3], [16, 11], [43, 34]], ticket: { sport: 'nba', bet_type: 'prop', matchup: 'New York @ Miami', pick_selection: 'Jalen Brunson Over 24.5 Points', odds: '-112' } },
  { agent: SCOUT, windows: [[3, 2], [13, 10], [39, 31]], ticket: { sport: 'nfl', bet_type: 'total', matchup: 'Miami @ New England', pick_selection: 'Under 44.5', odds: '-110' } },
  { agent: ORBIT, windows: [[6, 1], [22, 9], [56, 38]], ticket: { sport: 'ncaab', bet_type: 'moneyline', matchup: 'Kansas @ Baylor', pick_selection: 'Baylor ML', odds: '+120' } },
];

/** Graded rows spread over 90 days so the app's own tally lands on each stated record. */
function history(now: Date): Row[] {
  const ages = [[1, 6], [7, 29], [30, 89]];
  return HISTORY.flatMap(({ agent, windows, ticket }) => ages.flatMap(([first, last], band) => {
    const [priorWins, priorLosses] = band ? windows[band - 1] : [0, 0];
    const wins = windows[band][0] - priorWins;
    const count = wins + windows[band][1] - priorLosses;
    return Array.from({ length: count }, (_, index): Row => {
      const won = Math.ceil(((index + 1) * wins) / count) > Math.ceil((index * wins) / count);
      const day = new Date(now.getTime() - (first + Math.floor((index * (last - first + 1)) / count)) * DAY);
      const latest = agent === ATLAS && band === 0 && index === 0;
      return withIds({
        ...ticket, game_id: `past-${band}-${index}`, game_date: etDate(day), period: 'full', units: 1, confidence: 3, prop_player: null, prop_market: null,
        reasoning_text: 'Fixture history.', result: won ? 'won' : 'lost', graded_at: day.toISOString(),
        actual_result: latest ? 'Boston won by 6, covering the original spread.' : null,
      }, `past-${agent.slice(-1)}-${band}-${index}`, agent, day.toISOString());
    });
  }));
}

const profit = (pick: Row) => {
  const odds = Number(pick.odds);
  if (pick.result !== 'won') return pick.result === 'lost' ? -pick.units : 0;
  return pick.units * (odds > 0 ? odds / 100 : 100 / -odds);
};

/** Awards the fixture ledger holds. Not computed from the record. */
export const demoMedals = (id: string): Row[] => (id === ATLAS ? [
  { achievement_id: 'agent.foundation.cornerstone', grade: 1, earned_on: '2026-10-14' },
  { achievement_id: 'agent.foundation.pillar', grade: 1, earned_on: '2026-11-21' },
  { achievement_id: 'agent.treasury.seedling', grade: 1, earned_on: '2026-12-09' },
] : []);

/** Public-agent agreement, in the shape of the `get_game_agent_consensus` RPC. */
export function demoConsensus(tables: Tables, sport: string, dates: string[]): Row[] {
  const avatars = tables.avatar_profiles.filter((agent) => agent.is_public).slice(0, 3)
    .map((agent) => ({ avatarId: agent.id, name: agent.name, spriteIndex: agent.sprite_index, color: agent.avatar_color }));
  const shared = { market_label: 'spread', threshold: 13, avatars, slate_games: 2 };
  return dates.flatMap((date): Row[] => (sport === 'nba' ? [
    { ...shared, game_id: '90001', game_date: date, agents: 34, side: 'Boston -3.5', side_agents: 22, market_agents: 28, agreement: '0.79', flagged: true, runner_up_side: 'New York +3.5', runner_up_agents: 6, slate_rank: 1 },
    { ...shared, game_id: '90002', game_date: date, agents: 19, side: 'Denver -2.5', side_agents: 7, market_agents: 13, agreement: '0.54', flagged: false, runner_up_side: 'Phoenix +2.5', runner_up_agents: 6, slate_rank: 2 },
  ] : []));
}

export function performanceFor(avatar: string, picks: Row[], now: Date): Row {
  const graded = picks.filter((pick) => pick.avatar_id === avatar && pick.result !== 'pending')
    .sort((a, b) => a.created_at.localeCompare(b.created_at));
  const wins = graded.filter((pick) => pick.result === 'won').length;
  const losses = graded.filter((pick) => pick.result === 'lost').length;
  let [streak, best, worst] = [0, 0, 0];
  graded.forEach((pick) => {
    streak = pick.result === 'won' ? Math.max(streak, 0) + 1 : Math.min(streak, 0) - 1;
    best = Math.max(best, streak);
    worst = Math.min(worst, streak);
  });
  return {
    avatar_id: avatar, total_picks: graded.length, wins, losses, pushes: 0, win_rate: wins + losses ? wins / (wins + losses) : null,
    pending: picks.filter((pick) => pick.avatar_id === avatar && pick.result === 'pending').length,
    net_units: Number(graded.reduce((sum, pick) => sum + profit(pick), 0).toFixed(2)),
    current_streak: streak, best_streak: best, worst_streak: worst, stats_by_sport: {}, stats_by_bet_type: {}, last_calculated_at: now.toISOString(),
  };
}

const RUN = { run_scope: null, weak_slate: false, no_games: false, error_message: null, dry_run: false, request_idempotency_key: null };

/** The ledger row the app reads for its activity timeline. */
export const runRow = (id: string, avatar: string, at: Date, row: Row): Row => ({
  id, avatar_id: avatar, user_id: DEMO_USER_ID, created_at: at.toISOString(), started_at: at.toISOString(), completed_at: null,
  status: 'processing', generation_type: 'manual', picks_generated: 0, ...RUN, ...row,
});

/** Today's check for each owned agent, plus a quiet one and a failed one. */
function runs(now: Date): Row[] {
  const at = (minutes: number) => new Date(now.getTime() - minutes * 60_000);
  const done = (id: string, avatar: string, minutes: number, row: Row) =>
    runRow(id, avatar, at(minutes), { status: 'succeeded', completed_at: at(minutes - 1).toISOString(), generation_type: 'auto', ...row });
  return [
    done('run-1', ATLAS, 1, { picks_generated: 2 }), done('run-2', VEGA, 1, { picks_generated: 1 }), done('run-3', SCOUT, 1, { picks_generated: 2, generation_type: 'manual' }),
    done('run-4', ATLAS, 2 * 1440, { weak_slate: true }),
    done('run-5', ATLAS, 3 * 1440, { status: 'failed_terminal' }),
  ];
}

/** Public-market prices, quoted the way the source does. The Bills spread is on the home team. */
function publicMarkets(now: Date): Row[] {
  const history = (from: number, to: number) => Array.from({ length: 48 }, (_, index) => ({
    t: Math.floor(now.getTime() / 1000) - (47 - index) * 3600, p: Number((from + ((to - from) * index) / 47 + Math.sin(index / 3) * 0.008 * (index < 47 ? 1 : 0)).toFixed(3)),
  }));
  return ([
    ['nba', 'Boston', 'New York', 'moneyline', 'Celtics vs. Knicks', 0.55, 0.61],
    ['nba', 'Boston', 'New York', 'spread', 'Spread: Celtics (-3.5)', 0.49, 0.52],
    ['nba', 'Boston', 'New York', 'total', 'Celtics vs. Knicks: O/U 221.5', 0.5, 0.47],
    ['nfl', 'Kansas City', 'Buffalo', 'moneyline', 'Chiefs vs. Bills', 0.44, 0.42],
    ['nfl', 'Kansas City', 'Buffalo', 'spread', 'Spread: Bills (-2.5)', 0.5, 0.56],
  ] as const).map(([league, away_team, home_team, market_type, question, from, to]) => ({
    game_key: `${league}_${away_team}_${home_team}`, league, away_team, home_team, market_type, question, price_history: history(from, to),
    current_away_odds: Math.round(to * 100), current_home_odds: 100 - Math.round(to * 100), token_id: `demo-${league}-${market_type}`, last_updated: now.toISOString(),
  }));
}

/** Account data. Writes made in the demo change these rows. */
export function mainTables(now: Date): Tables {
  const date = demoSlateDate(now);
  const created = (days: number) => new Date(now.getTime() - days * DAY).toISOString();
  const agent = (row: Row): Row => ({ ...agentDefaults(now), last_generated_at: now.toISOString(), ...row });
  const pool = ticketPool(date);
  const open = (id: string, avatar: string, ticket: Row) => withIds(ticket, id, avatar, now.toISOString());
  const picks = [
    open('open-1', ATLAS, pool.boston),
    open('open-7', ATLAS, { ...pool.under, pick_selection: 'Under 47.5', confidence: 5 }),
    open('open-2', VEGA, pool.brunson),
    open('open-3', SCOUT, pool.under),
    open('open-4', SCOUT, { ...pool.boston, reasoning_text: 'Boston holds New York under its usual pace, which protects a short road number.' }),
    open('open-5', ORBIT, pool.carolina),
    open('open-6', ORBIT, pool.knicks),
    ...history(now),
  ];
  return {
    profiles: [{ id: DEMO_USER_ID, user_id: DEMO_USER_ID, onboarding_completed: true, subscription_active: true, display_name: 'Demo account' }],
    site_settings: [{ id: 'demo', launch_mode: false }],
    avatar_profiles: [
      agent({ id: ATLAS, user_id: DEMO_USER_ID, name: 'Atlas', avatar_color: '#69edac', sprite_index: 0, preferred_sports: ['nba', 'nfl'], created_at: created(92), custom_insights: insights('Spread specialist. Backs the side when the number is short of the projection.') }),
      agent({ id: VEGA, user_id: DEMO_USER_ID, name: 'Vega', avatar_color: '#ba9aff', sprite_index: 4, preferred_sports: ['nba'], created_at: created(93), custom_insights: insights('Player props. Follows minutes and role before anything else.') }),
      agent({ id: SCOUT, user_id: DEMO_USER_ID, name: 'Scout', avatar_color: '#ffb45f', sprite_index: 7, preferred_sports: ['nfl', 'nba'], created_at: created(94), auto_generate: false, custom_insights: insights('Game totals. Weighs weather and second-half pace.') }),
      agent({ id: ORBIT, user_id: OTHER_USER_ID, name: 'Orbit', avatar_color: '#77caff', sprite_index: 3, preferred_sports: ['ncaab', 'nba'], created_at: created(95), custom_insights: insights('Underdogs. Only plays plus money or a home dog with points.') }),
      agent({ id: COMET, user_id: DEMO_USER_ID, name: 'Comet', avatar_color: '#ff8fa3', sprite_index: 2, preferred_sports: ['nfl', 'ncaab'], created_at: created(96), is_public: false, auto_generate: false, custom_insights: insights('Waits for the shortlist, then checks the price.') }),
    ],
    avatar_picks: picks,
    avatar_parlays: [{
      id: 'parlay-1', avatar_id: VEGA, sport: 'nba', legs_count: 2, combined_odds: '+251', units: 0.5, confidence: 3, target_date: date, result: 'pending',
      reasoning_text: 'Denver controls the glass in this matchup, so both legs lean on the same edge.', key_factors: null, ai_decision_trace: null,
      actual_result: null, graded_at: null, is_auto_generated: true, created_at: now.toISOString(),
    }],
    avatar_parlay_legs: [
      ['moneyline', 'Denver ML', '-140', null, null], ['prop', 'Nikola Jokić Over 11.5 Rebounds', '+105', 'Nikola Jokić', 'player_rebounds'],
    ].map(([bet_type, pick_selection, odds, prop_player, prop_market], index) => ({
      id: `parlay-1-${index}`, parlay_id: 'parlay-1', game_id: pool.jokic.game_id, sport: 'nba', matchup: 'Denver @ Phoenix', game_date: date, bet_type,
      period: 'full', pick_selection, odds, prop_player, prop_market, prop_line: null, prop_direction: null, leg_result: 'pending', graded_at: null,
    })),
    polymarket_markets: publicMarkets(now),
    avatar_performance_cache: [ATLAS, VEGA, SCOUT, ORBIT].map((id) => performanceFor(id, picks, now)),
    user_avatar_follows: [],
    agent_generation_runs: runs(now),
    live_scores: [{ id: 'demo', is_live: false, last_updated: '2999-01-01T00:00:00Z' }],
    preset_archetypes: [
      ['contrarian', 'The Contrarian', 'Bets against the crowd.', '🦊', '#ffb45f', ['nfl', 'cfb']],
      ['model_truther', 'The Model Truther', 'Follows the numbers and little else.', '🤖', '#69edac', ['nba', 'nfl']],
      ['weather_watcher', 'The Weather Watcher', 'Looks for wind and rain before a total.', '🌧️', '#77caff', ['nfl', 'cfb', 'mlb']],
    ].map(([id, name, description, emoji, color, sports], index) => ({
      id, name, description, emoji, color, recommended_sports: sports, philosophy: description, display_order: index, is_active: true,
      personality_params: PERSONALITY, custom_insights: insights(String(description)),
    })),
  };
}

type BookSeed = [sport: string, gameId: string, book: string, market: string, selection: string, point: number | null, price: number, player?: string];

const BOOK_LINKS: Record<string, (sid: string) => string> = {
  draftkings: (sid) => `https://sportsbook.draftkings.com/?outcomes=${sid}`,
  fanduel: (sid) => `https://sportsbook.fanduel.com/addToBetslip?marketId=${sid}&selectionId=${sid}`,
  williamhill_us: (sid) => `https://sportsbook.caesars.com/betslip?selectionIds=${sid}`,
  fanatics: (sid) => `https://sportsbook.fanatics.com/?deep_link_sub1=${encodeURIComponent(JSON.stringify({ legs: [{ id: sid }] }))}`,
};

/** The slate, models and book prices. Rebuilt on every load, so times and price ages stay current. */
export function sportsTables(now: Date): Tables {
  const date = demoSlateDate(now);
  const games = slate(date);
  const researched = new Date(now.getTime() - 42 * 60_000).toISOString();
  const bos = String(games.bos.id);
  const den = String(games.den.id);
  const duke = String(games.duke.id);
  // DraftKings moved Boston and has no Under. FanDuel has no Brunson and a worse Under price.
  const books: BookSeed[] = [
    ['nba', bos, 'draftkings', 'spreads', 'away', -4.5, -105],
    ['nba', bos, 'fanduel', 'spreads', 'away', -3.5, -110],
    ['nba', bos, 'williamhill_us', 'spreads', 'away', -3.5, -112],
    ['nba', bos, 'fanduel', 'spreads', 'home', 3.5, -110],
    ['nba', bos, 'draftkings', 'spreads', 'home', 4.5, -115],
    ['nba', bos, 'draftkings', 'player_points', 'over', 25.5, -115, 'Jalen Brunson'],
    ['nfl', games.kc.id, 'fanduel', 'totals', 'under', 47.5, -115],
    ['nfl', games.kc.id, 'fanatics', 'totals', 'under', 47.5, -105],
    ['nba', den, 'draftkings', 'player_rebounds', 'over', 11.5, 105, 'Nikola Jokic'],
    ['nba', den, 'fanatics', 'player_rebounds', 'over', 11.5, 100, 'Nikola Jokic'],
    ['ncaab', duke, 'draftkings', 'h2h', 'home', null, 130],
    ['ncaab', duke, 'fanduel', 'h2h', 'home', null, 124],
  ];
  const nbaGame = (game: Row, away: string[], home: string[], lines: Row): Row => ({
    game_id: game.id, game_date: date, season: 2026, game_type: 'regular', tipoff_time_et: game.start,
    away_team: away[0], away_abbr: away[1], home_team: home[0], home_abbr: home[1], away_team_id: game.id * 10 + 1, home_team_id: game.id * 10 + 2, ...lines,
  });
  const TRENDS = ['ovr_rtg', 'consistency', 'win_streak', 'ats_pct', 'ats_streak', 'last_margin', 'over_pct', 'adj_off_rtg_pregame_l3_trend', 'adj_def_rtg_pregame_l3_trend', 'adj_pace_pregame_l3_trend'];
  const trends = (side: 'away' | 'home', values: number[]) => Object.fromEntries(TRENDS.map((name, index) => [`${side}_${name}`, values[index]]));
  const nbaModel = (game: Row, market: string, model: Row): Row => ({ game_id: game.id, espn_game_id: null, game_date: date, market, tier: 'bet', ...model });
  const prop = (game: Row, row: Row, values: number[]): Row => ({
    game_date: date, commence_time: game.start, game_id: String(game.id), report_status: null, flags: [], flag_detail: null, headshot_url: null,
    recent_games: values.map((value, index) => ({ date: etDate(new Date(now.getTime() - (values.length - index) * 2 * DAY)), value })), ...row,
  });
  return {
    nba_input_values_view: [
      nbaGame(games.bos, ['Boston', 'BOS'], ['New York', 'NYK'], {
        home_spread: 3.5, total_line: 224.5, home_moneyline: 140, away_moneyline: -165,
        ...trends('away', [6.8, 71.2, 4, 0.61, 3, 9, 0.52, 1.8, -0.9, 0.4]), ...trends('home', [2.1, 64.5, -1, 0.47, -2, -5, 0.55, -1.2, 1.6, -0.7]),
      }),
      nbaGame(games.den, ['Denver', 'DEN'], ['Phoenix', 'PHX'], {
        home_spread: 2.5, total_line: 229.5, home_moneyline: 118, away_moneyline: -138,
        ...trends('away', [5.4, 68.9, 2, 0.54, 1, 4, 0.58, 2.2, 0.3, 1.1]), ...trends('home', [-0.6, 61.3, -2, 0.44, -3, -8, 0.49, -0.8, 1.9, 0.2]),
      }),
    ],
    nba_model_preds: [
      nbaModel(games.bos, 'spread', { away_abbr: 'BOS', home_abbr: 'NYK', model_home_margin: -6.2, home_win_prob: 0.37 }),
      nbaModel(games.den, 'spread', { away_abbr: 'DEN', home_abbr: 'PHX', model_home_margin: -3, home_win_prob: 0.42 }),
    ],
    nba_predictions: [{ run_id: 'demo', as_of_ts_utc: now.toISOString() }],
    nba_teams_master: [
      ['Boston', 'BOS', 'bos'], ['New York', 'NYK', 'ny'], ['Denver', 'DEN', 'den'], ['Phoenix', 'PHX', 'phx'],
    ].map(([name, abbr, slug], index) => ({ team_id: index + 1, team_name: name, team_abbr: abbr, logo_url: `https://a.espncdn.com/i/teamlogos/nba/500/${slug}.png` })),
    nba_slate_props: [
      prop(games.bos, {
        id: 1, athlete_id: 3934672, player_name: 'Jalen Brunson', team: 'NYK', opponent: 'BOS', away_abbr: 'BOS', home_abbr: 'NYK', game: 'BOS @ NYK',
        market: 'player_points', market_label: 'Points', line: 25.5, over_price: -115, under_price: -105, rank_pos: 1, flags: ['demo_steady_minutes'],
      }, [31, 22, 28, 27, 19, 30, 24, 26, 21, 33]),
      prop(games.den, {
        id: 2, athlete_id: 3112335, player_name: 'Nikola Jokić', team: 'DEN', opponent: 'PHX', away_abbr: 'DEN', home_abbr: 'PHX', game: 'DEN @ PHX',
        market: 'player_rebounds', market_label: 'Rebounds', line: 11.5, over_price: 105, under_price: -125, rank_pos: 2,
      }, [13, 12, 9, 15, 14, 12, 16, 10, 13, 12]),
    ],
    nba_prop_defs: [{ signal_key: 'demo_steady_minutes', display_name: 'Steady minutes', bet_direction: 'over', one_liner: 'His projected minutes hold steady at 36.' }],
    nfl_slate_feed: [{
      season: 2026, week: 17, game_id: games.kc.id, gameday: date, kickoff: games.kc.start, away_team: 'Kansas City', away_ab: 'KC', home_team: 'Buffalo', home_ab: 'BUF',
      fg_spread_close: -2.5, fg_total_close: 47.5, fg_ml_home_close: -140, fg_ml_away_close: 120, fg_home_win_prob: 0.59, fg_home_cover_prob: 0.51,
      fg_pred_spread: -2.9, fg_pred_margin: 2.9, fg_pred_total: 43.9, fg_spread_edge: 0.4, fg_total_edge: -3.6, fg_total_pick: 'UNDER',
      wx_temp_f: 31, wx_wind_mph: 19, flags_active: 1,
    }],
    nfl_prop_player_pages: [
      nflPlayer(games.kc, { player_id: 'demo-allen', player_name: 'Josh Allen', position: 'QB', team: 'BUF', opponent: 'KC', is_home: true, headshot_url: null }, [
        ['player_pass_yds', 'Pass Yards', 248.5, -112, -108], ['player_rush_yds', 'Rush Yards', 34.5, -115, -105],
      ]),
      nflPlayer(games.kc, { player_id: 'demo-kelce', player_name: 'Travis Kelce', position: 'TE', team: 'KC', opponent: 'BUF', is_home: false, headshot_url: null }, [
        ['player_receptions', 'Receptions', 4.5, -130, 104], ['player_reception_yds', 'Rec Yards', 44.5, -110, -110],
      ]),
    ],
    nfl_player_prop_trends: ([
      ['demo-allen', { player_pass_yds: [240.5, [271, 263, 302, 255, 288]], player_rush_yds: [31.5, [44, 38, 52, 35, 41]] }],
      ['demo-kelce', { player_receptions: [4.5, [6, 5, 7, 5, 6]], player_reception_yds: [46.5, [38, 61, 29, 52, 44]] }],
    ] as Array<[string, Record<string, [number, number[]]>]>).map(([player_id, markets]) => ({
      player_id, matchups: null, splits: null,
      recent_game_log: [16, 15, 14, 13, 12].map((week, index) => ({
        season: 2026, week, opp: ['NE', 'MIA', 'LAC', 'DEN', 'CIN'][index],
        actuals: Object.fromEntries(Object.entries(markets).map(([key, [, values]]) => [key, values[index]])),
        lines: Object.fromEntries(Object.entries(markets).map(([key, [line]]) => [key, line])),
      })),
    })),
    nfl_outliers_trend_cards: [
      trendCard(games.kc, { card_id: 'demo-kc-spread', subject_kind: 'team', subject_name: 'Kansas City', team_abbr: 'KC', market_key: 'spread', bet_type_label: 'Spread', sort_rank: 9 },
        ['Covered 8 of last 10 road games (80%)', 'Covered 7 of last 9 as underdogs (78%)', 'Covered 6 of last 9 night games (67%)', 'Covered 5 of last 9 division games (56%)'], '+2.5', '-110'),
      trendCard(games.kc, { card_id: 'demo-buf-total', subject_kind: 'coach', subject_name: 'Sean McDermott', team_abbr: 'BUF', market_key: 'total', bet_type_label: 'Total', sort_rank: 8 },
        ['Under in 7 of last 10 home games (70%)', 'Under in 6 of last 10 night games (60%)'], 'U 47.5', '-108'),
      trendCard(games.kc, { card_id: 'demo-allen-rush', subject_kind: 'player', subject_name: 'Josh Allen', subject_detail: 'QB · BUF', team_abbr: 'BUF', player_id: 'demo-allen', market_key: 'player_rush_yds', bet_type_label: 'Rush Yards', sort_rank: 7 },
        ['Over in 8 of last 10 home games (80%)', 'Over in 7 of last 10 as favorites (70%)'], 'O 34.5', '-115'),
    ],
    nfl_teams: [
      { team_abbr: 'KC', team_name: 'Kansas City Chiefs', team_nick: 'Chiefs', logo_espn: 'https://a.espncdn.com/i/teamlogos/nfl/500/kc.png' },
      { team_abbr: 'BUF', team_name: 'Buffalo Bills', team_nick: 'Bills', logo_espn: 'https://a.espncdn.com/i/teamlogos/nfl/500/buf.png' },
    ],
    // What Agent Swarm counts: every published row, with the qualifying ones shortlisted.
    nba_slate_flags: [
      { game_id: games.bos.id, game_date: date, market: 'spread', side: 'away', tier: 'active', updated_at: researched },
      { game_id: games.den.id, game_date: date, market: 'total', side: 'over', tier: 'watch', updated_at: researched },
    ],
    ncaab_slate_flags: [{ game_id: String(games.duke.id), game_date: date, market: 'spread', side: 'home', tier: 'active', updated_at: researched }],
    nfl_slate_picks: [
      ['total', 'UNDER 47.5', true], ['spread', 'no bet', false], ['h1_total', 'UNDER 23.5', true], ['moneyline', 'no bet', false],
    ].map(([bet_type, recommendation, has_play], index) => ({
      id: index + 1, season: 2026, week: 17, game_id: games.kc.id, bet_type, recommendation, has_play, display_only: false, created_at: researched,
    })),
    nfl_slate_props: [
      ['demo-allen', 'player_rush_yds', 'A-validated', 1], ['demo-allen', 'player_pass_yds', 'B', null],
      ['demo-kelce', 'player_receptions', 'A-validated', 2], ['demo-kelce', 'player_reception_yds', 'B', null],
    ].map(([player_id, market, rank_tier, rank_pos], index) => ({
      id: index + 1, season: 2026, week: 17, game_id: games.kc.id, player_id, market, rank_tier, rank_pos, created_at: researched,
    })),
    v_cbb_input_values: [{
      game_id: games.duke.id, game_date_et: date, tipoff_time_et: games.duke.start, start_utc: games.duke.start, away_team: 'Duke', home_team: 'North Carolina',
      away_team_id: 72, home_team_id: 216, spread: 3, over_under: 151.5, homeMoneyline: 130, awayMoneyline: -155, conference_game: true, neutral_site: false,
    }],
    ncaab_predictions: [{
      run_id: 'demo', as_of_ts_utc: now.toISOString(), game_id: games.duke.id, home_win_prob: 0.51, away_win_prob: 0.49, model_fair_home_spread: 2, pred_home_margin: -2,
      pred_total_points: 151.9, vegas_home_spread: 3, vegas_total: 151.5, vegas_home_moneyline: 130, vegas_away_moneyline: -155,
    }],
    ncaab_team_mapping: [
      { api_team_id: 72, espn_team_id: 150, team_abbrev: 'DUKE' }, { api_team_id: 216, espn_team_id: 153, team_abbrev: 'UNC' },
    ],
    all_game_results: [{ league: 'NBA', game_id: '89999', home_score: 106, away_score: 112 }],
    betslip_links_live: books.map(([sport, gameId, book, market, selection, point, price, player], index) => {
      const sid = `demo-${index + 1}`;
      return {
        sport, game_id: gameId, bookmaker_key: book, bookmaker_title: book, market, selection, player: player ?? '', point, price, sid,
        link: BOOK_LINKS[book](sid), event_link: null, updated_at: new Date(now.getTime() - 8 * 60_000).toISOString(),
      };
    }),
  };
}

/** Three open picks and one finished one, in the shape the Watchlist stores. */
export function demoWatchlist(now: Date): string {
  const date = demoSlateDate(now);
  const games = slate(date);
  const yesterday = etDate(new Date(now.getTime() - DAY));
  const save = (bet: Partial<Bet>, price: number, book: string) => toSavedPick({
    player: null, playerId: null, gameDate: date, timeLabel: '', line: null, startsAt: null,
    sport: 'nba', gameId: '', market: '', side: 'away', awayTeam: '', homeTeam: '', awayAbbr: '', homeAbbr: '', title: '', marketLabel: '', ...bet, price, book,
  }, now);
  const bosNyk = {
    sport: 'nba' as const, gameId: String(games.bos.id), startsAt: games.bos.start, timeLabel: '6:30 PM EST',
    awayTeam: 'Boston', homeTeam: 'New York', awayAbbr: 'BOS', homeAbbr: 'NYK',
  };
  return JSON.stringify([
    save({ ...bosNyk, market: 'spreads', side: 'away', line: -3.5, title: 'Boston −3.5', marketLabel: 'Spread' }, -110, 'fanduel'),
    save({ ...bosNyk, market: 'player_points', side: 'over', line: 25.5, player: 'Jalen Brunson', playerId: '3934672', title: 'Jalen Brunson O25.5', marketLabel: 'Points' }, -115, 'draftkings'),
    save({
      sport: 'nfl', gameId: games.kc.id, startsAt: games.kc.start, timeLabel: '7:15 PM EST', awayTeam: 'Kansas City', homeTeam: 'Buffalo', awayAbbr: 'KC', homeAbbr: 'BUF',
      market: 'totals', side: 'under', line: 47.5, title: 'Under 47.5', marketLabel: 'Total',
    }, -105, 'fanatics'),
    save({
      sport: 'nba', gameId: '89999', gameDate: yesterday, startsAt: etTime(yesterday, '19:00'), timeLabel: '7:00 PM EST', awayTeam: 'Boston', homeTeam: 'Philadelphia',
      awayAbbr: 'BOS', homeAbbr: 'PHI', market: 'spreads', side: 'away', line: -2.5, title: 'Boston −2.5', marketLabel: 'Spread',
    }, -110, 'draftkings'),
  ]);
}
