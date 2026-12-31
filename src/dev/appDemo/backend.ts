import { etDate } from '@/features/watchlist/bet';
import { handleSupabase, type FakeProject, type Row, type Tables } from './fakeSupabase';
import {
  agentDefaults, DEMO_USER_ID, demoSlateDate, mainTables, nextDemoTicket, performanceFor, runRow, sportsTables, demoConsensus, demoMedals,
} from './fixtures';

export const MAIN_HOST = 'gnjrklxotmbvnxbnnqgq.supabase.co';
export const SPORTS_HOST = 'jpxnjuwglavsjbgbasnl.supabase.co';

const RUN_MS = 9_000;
const PHASES = ['Reading the slate', 'Comparing lines', 'Writing up picks'];

export interface DemoOptions {
  now: Date;
  pro: boolean;
  /** Account rows from an earlier page load. */
  saved?: Tables;
  onChange?: (tables: Tables) => void;
}

export function createDemoBackend({ now, pro, saved, onChange }: DemoOptions) {
  const tables = saved ?? mainTables(now);
  tables.profiles.forEach((row) => { row.subscription_active = pro; });
  const date = demoSlateDate(now);
  const runs = new Map<string, { agentId: string; startedAt: number }>();
  const save = () => onChange?.(tables);
  const agentById = (id: string) => tables.avatar_profiles.find((agent) => agent.id === id);

  const finishRun = (runId: string, agent: Row): number => {
    const run = tables.agent_generation_runs.find((row) => row.id === runId);
    if (!run) return 0;
    if (run.status === 'succeeded') return run.picks_generated;
    const pick = nextDemoTicket(tables, agent, date, new Date());
    if (pick) tables.avatar_picks.push(pick);
    agent.last_generated_at = new Date().toISOString();
    Object.assign(run, { status: 'succeeded', completed_at: new Date().toISOString(), picks_generated: pick ? 1 : 0, error_message: null });
    save();
    return run.picks_generated;
  };

  const leaderboard = (body: Row): Row[] => {
    const days = body.p_timeframe === 'last_7_days' ? 7 : body.p_timeframe === 'last_30_days' ? 30 : 365;
    const since = etDate(new Date(Date.now() - (days - 1) * 86_400_000));
    const rows = tables.avatar_profiles
      .filter((agent) => agent.is_public && (!body.p_sport || agent.preferred_sports.includes(body.p_sport)))
      .map((agent) => ({
        ...performanceFor(agent.id, tables.avatar_picks.filter((pick) => pick.game_date >= since), new Date()),
        name: agent.name, avatar_emoji: agent.avatar_emoji, avatar_color: agent.avatar_color, user_id: agent.user_id, preferred_sports: agent.preferred_sports,
      }) as Row)
      .filter((row) => row.total_picks > (body.p_exclude_under_10_picks ? 9 : 0));
    const key = body.p_sort_mode === 'recent_run' ? 'current_streak' : body.p_sort_mode === 'longest_streak' ? 'best_streak' : 'net_units';
    rows.sort((a, b) => b[key] - a[key]);
    return body.p_sort_mode === 'bottom_100' ? rows.reverse() : rows;
  };

  const topPicks = (body: Row): Row[] => {
    const follows = tables.user_avatar_follows;
    const search = String(body.p_search_text ?? '').toLowerCase();
    const ranked = leaderboard({ p_timeframe: 'all_time' });
    return tables.avatar_picks.flatMap((pick) => {
      const agent = agentById(pick.avatar_id);
      const follow = follows.find((row) => row.avatar_id === pick.avatar_id);
      const wanted = body.p_filter_mode === 'following' ? follow : body.p_filter_mode === 'favorites' ? follow?.is_favorite : agent?.is_public;
      if (pick.result !== 'pending' || !agent || !wanted) return [];
      if (search && !`${agent.name} ${pick.matchup} ${pick.pick_selection}`.toLowerCase().includes(search)) return [];
      const performance = performanceFor(agent.id, tables.avatar_picks, new Date());
      return [{
        ...pick, api_version: 'v2', agent_name: agent.name, agent_avatar_emoji: agent.avatar_emoji, agent_avatar_color: agent.avatar_color,
        agent_wins: performance.wins, agent_losses: performance.losses, agent_pushes: 0, agent_net_units: performance.net_units,
        agent_rank: ranked.findIndex((row) => row.avatar_id === agent.id) + 1, agent_current_streak: performance.current_streak,
      }];
    });
  };

  const main: FakeProject = {
    tables,
    relations: {
      'avatar_parlays.avatar_parlay_legs': { table: 'avatar_parlay_legs', from: 'id', to: 'parlay_id', many: true },
      'user_avatar_follows.avatar_profiles': { table: 'avatar_profiles', from: 'avatar_id', to: 'id', many: false },
    },
    rpc: {
      has_role: () => false,
      user_has_access: () => pro,
      can_access_agent_picks: () => pro,
      get_leaderboard_v2: leaderboard,
      get_top_agent_picks_feed_v2: topPicks,
      get_agent_pick_overlap_batch: () => [],
      get_game_agent_consensus: (body) => demoConsensus(tables, body.p_sport, body.p_game_dates ?? []),
      get_agent_medals: (body) => demoMedals(body.p_avatar_id),
    },
    functions: {
      'resolve-my-entitlement': () => ({ hasPremiumAccess: pro, subscriptionTier: pro ? 'pro' : null }),
      'fetch-live-scores': () => ({ success: true, liveGames: 0 }),
      'polymarket-proxy': () => ({ events: [], markets: [] }),
      'trigger-v3-run': (body) => {
        const id = `demo-run-${Date.now()}`;
        runs.set(id, { agentId: body.avatar_id, startedAt: Date.now() });
        tables.agent_generation_runs.push(runRow(id, body.avatar_id, new Date(), {}));
        save();
        return { run_id: id, ledger_run_id: id, status: 'queued' };
      },
      'trigger-run-status': (body) => {
        const run = runs.get(body.run_id);
        const agent = run && agentById(run.agentId);
        if (!run || !agent) return { status: 'CANCELED', metadata: {} };
        const elapsed = Date.now() - run.startedAt;
        if (elapsed >= RUN_MS) return { status: 'COMPLETED', metadata: { phase: 'Done', picksAccepted: finishRun(body.run_id, agent) } };
        const step = Math.min(PHASES.length - 1, Math.floor((elapsed / RUN_MS) * PHASES.length));
        return { status: 'EXECUTING', metadata: { phase: PHASES[step], turn: step + 1, maxTurns: PHASES.length, toolCalls: step + 1, picksAccepted: 0 } };
      },
    },
    onInsert: (table, row) => {
      if (table === 'user_avatar_follows') return { is_favorite: false, notify_on_pick: false, ...row };
      if (table !== 'avatar_profiles') return { id: crypto.randomUUID(), created_at: new Date().toISOString(), ...row };
      const taken = tables.avatar_profiles.some((agent) => agent.user_id === row.user_id && agent.name.toLowerCase() === String(row.name).toLowerCase());
      if (taken) throw Object.assign(new Error('duplicate key value violates unique constraint "unique_avatar_name_per_user"'), { status: 409, code: '23505' });
      return { ...agentDefaults(new Date()), ...row, id: crypto.randomUUID() };
    },
    onWrite: save,
  };
  const sports: FakeProject = { tables: sportsTables(now), relations: {}, rpc: {}, functions: {} };

  return async (input: RequestInfo | URL, init?: RequestInit): Promise<Response | null> => {
    const request = input instanceof Request ? input : null;
    const url = new URL(request?.url ?? String(input), 'http://localhost');
    const project = url.host === MAIN_HOST ? main : url.host === SPORTS_HOST ? sports : null;
    if (!project) return null;
    const body = init?.body == null ? (request ? await request.clone().text() : '') : String(init.body);
    return handleSupabase(project, url, (init?.method ?? request?.method ?? 'GET').toUpperCase(), new Headers(init?.headers ?? request?.headers), body);
  };
}

const encode = (value: object) => btoa(JSON.stringify(value)).replace(/=+$/, '').replace(/\+/g, '-').replace(/\//g, '_');

/** Shaped like a session so supabase-js can hand it to the app. It is unsigned and opens nothing. */
export function demoSession() {
  const expires_at = 4_102_444_800;
  const user = {
    id: DEMO_USER_ID, aud: 'authenticated', role: 'authenticated', email: 'demo@example.invalid',
    app_metadata: {}, user_metadata: { full_name: 'Demo Account' }, created_at: '2026-01-01T00:00:00Z',
  };
  const access_token = `${encode({ alg: 'none', typ: 'JWT' })}.${encode({ sub: DEMO_USER_ID, exp: expires_at, role: 'authenticated' })}.demo`;
  return { access_token, refresh_token: 'demo', token_type: 'bearer', expires_in: 315_360_000, expires_at, user };
}
