import { afterAll, beforeAll, describe, expect, it, vi } from 'vitest';
import type { FeedPick } from '@/features/picks/buildPicks';
import type { SavedPick } from '@/features/watchlist/bet';
import type { RowsByGame } from '@/features/watchlist/bookReview';
import { createDemoBackend, demoSession } from './backend';
import type { Row, Tables } from './fakeSupabase';
import { ATLAS, DEMO_USER_ID, demoSlateDate, demoWatchlist, ORBIT, SCOUT, VEGA } from './fixtures';

// Real queries and adapters, fixture network. Fixed at a time the slate is still ahead.
const NOW = new Date('2026-12-30T17:00:00Z');
const RUN_TIME = 9_500;

let picks: FeedPick[];
let tables: Tables;
const titles = () => picks.map((pick) => pick.title);
const find = (title: string) => picks.find((pick) => pick.title === title)!;
const agent = (id: string, name: string) => ({ id, name, color: null, spriteIndex: null, owned: true });

async function loadPicks() {
  const [{ fetchNbaGames }, { fetchNflGames }, { fetchNcaabGames }, data, { buildPicks, withPrices }] = await Promise.all([
    import('@/features/games/api/nbaGames'), import('@/features/games/api/nflGames'), import('@/features/games/api/ncaabGames'),
    import('@/features/picks/picksData'), import('@/features/picks/buildPicks'),
  ]);
  const feeds = await Promise.all([fetchNbaGames(), fetchNflGames(), fetchNcaabGames()]);
  const games = feeds.flatMap((feed) => feed.games as never[]);
  const nba = await data.nbaSlateQuery.queryFn();
  const props = [...nba.rows.flatMap((row) => data.nbaCandidate(row, nba.defs) ?? []), ...await data.fetchNflProps()];
  const tickets = await data.fetchAgentTickets([agent(ATLAS, 'Atlas'), agent(VEGA, 'Vega'), agent(SCOUT, 'Scout'), agent(ORBIT, 'Orbit')]);
  const built = buildPicks({ games, props, tickets, now: new Date() });
  const rows = (await Promise.all((['nba', 'nfl', 'ncaab'] as const).map((sport) => {
    const mine = built.filter((pick) => pick.sport === sport);
    return data.fetchBookRows(sport, [...new Set(mine.map((pick) => pick.gameId))], [...new Set(mine.map((pick) => pick.market))]);
  }))).flat();
  picks = withPrices(built, rows);
}

beforeAll(async () => {
  vi.useFakeTimers({ toFake: ['Date'], now: NOW });
  const backend = createDemoBackend({ now: NOW, pro: true, onChange: (next) => { tables = next; } });
  vi.stubGlobal('fetch', async (input: RequestInfo | URL, init?: RequestInit) => {
    const reply = await backend(input, init);
    if (!reply) throw new Error(`Unexpected live request: ${String(input)}`);
    return reply;
  });
  await loadPicks();
}, 60_000);

afterAll(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe('fixture demo', () => {
  it('feeds the approved slate through the real adapters', () => {
    expect(titles().sort()).toEqual([
      'Boston −3.5', 'Denver ML', 'Jalen Brunson O25.5', 'New York +3.5', 'Nikola Jokić O11.5', 'North Carolina ML', 'Under 47.5', 'Under 48.5',
    ]);
    expect(Object.fromEntries(picks.map((pick) => [pick.title, pick.price]))).toEqual({
      'Boston −3.5': -110, 'Denver ML': find('Denver ML').price, 'Jalen Brunson O25.5': -115, 'New York +3.5': -110, 'Nikola Jokić O11.5': 105, 'North Carolina ML': 130, 'Under 47.5': -105, 'Under 48.5': find('Under 48.5').price,
    });
    expect(find('Under 48.5')).toMatchObject({ kind: 'agent', boardLine: 47.5 });
    expect(find('Boston −3.5').startsAt).toBe('2026-12-30T23:30:00.000Z');
  });

  it('puts agents on the line they took and marks moved numbers', () => {
    expect(find('Boston −3.5').agents.map((row) => row.agent.name).sort()).toEqual(['Atlas', 'Scout']);
    expect(find('Jalen Brunson O25.5').agents.map((row) => row.agent.name)).toEqual(['Vega']);
    expect(find('North Carolina ML').agents.map((row) => row.agent.name)).toEqual(['Orbit']);
    expect(find('Under 47.5').agents.map((row) => row.agent.name)).toEqual(['Atlas']);
    expect(find('Under 47.5').moved.map((row) => [row.agent.name, row.selection])).toEqual([['Scout', 'Under 48.5']]);
  });

  it('seeds a Watchlist whose picks are the same bets as the feed, with a gradable result', async () => {
    const saved = JSON.parse(demoWatchlist(NOW)) as SavedPick[];
    expect(saved.slice(0, 3).map((pick) => pick.id)).toEqual(['Boston −3.5', 'Jalen Brunson O25.5', 'Under 47.5'].map((title) => find(title).id));
    const { fetchFinals } = await import('@/features/watchlist/fetchFinals');
    const { gradePick } = await import('@/features/watchlist/grade');
    const finals = await fetchFinals([saved[3]]);
    expect(gradePick(saved[3], finals[`nba:${saved[3].gameId}`])).toBe('won');
  });

  it('shows a changed line and an omission at DraftKings', async () => {
    const { fetchBookRows } = await import('@/features/picks/picksData');
    const { reviewBook } = await import('@/features/watchlist/bookReview');
    const saved = (JSON.parse(demoWatchlist(NOW)) as SavedPick[]).slice(0, 3);
    const rows: RowsByGame = new Map();
    for (const pick of saved) {
      for (const row of await fetchBookRows(pick.sport, [pick.gameId], [pick.market])) rows.set(row.game, [...(rows.get(row.game) ?? []), row]);
    }
    const draftkings = reviewBook('draftkings', saved, rows);
    expect(draftkings.legs.map((leg) => [leg.status, leg.row?.point ?? null])).toEqual([['changed', -4.5], ['exact', 25.5], ['omitted', null]]);
    expect(draftkings.url).toContain('outcomes=demo-');
    expect(reviewBook('fanduel', saved, rows).legs.map((leg) => [leg.status, leg.priceMoved])).toEqual([['exact', false], ['omitted', false], ['exact', true]]);
  });

  it('builds savable same-game tickets for the NBA and NFL games from the real queries', async () => {
    const [{ fetchNbaGames }, { fetchNflGames }, { nbaSlateQuery }, { nbaSameGame, nflSameGame }, { nflPropLegs }, { sameGameTicket }, { collegeFootballSupabase }] = await Promise.all([
      import('@/features/games/api/nbaGames'), import('@/features/games/api/nflGames'), import('@/features/picks/picksData'), import('@/features/parlayGod/sameGame'),
      import('@/features/parlayGod/nflPropLegs'), import('@/features/watchlist/ticket'), import('@/integrations/supabase/college-football-client'),
    ]);
    const { rows, defs } = await nbaSlateQuery.queryFn();
    const nba = (await fetchNbaGames()).games as never[];
    const cards = nba.flatMap((game) => nbaSameGame(game, rows, defs));
    // Denver's price is worse than the model's chance, so only Boston gets a card.
    expect(cards.map((card) => card.legs.map(({ bet }) => [bet.title, bet.price]))).toEqual([[['Boston ML', -165], ['Jalen Brunson O25.5', -115]]]);

    const [game] = (await fetchNflGames()).games;
    const pages = (await collegeFootballSupabase.from('nfl_prop_player_pages').select('*')).data!;
    const trends = Object.fromEntries((await collegeFootballSupabase.from('nfl_player_prop_trends').select('*')).data!.map((row) => [row.player_id, row]));
    const [ticket, ...rest] = nflSameGame(game as never, nflPropLegs(pages as never, trends, game.id));
    expect(rest).toEqual([]);
    expect(ticket.legs.map(({ bet, note }) => [bet.title, bet.price, note]).sort()).toEqual([
      ['Josh Allen O248.5', -112, 'Hit in 5 straight — 2026 wks 12-16'], ['Josh Allen O34.5', -115, 'Hit in 5 straight — 2026 wks 12-16'], ['Travis Kelce O4.5', -130, 'Hit in 5 straight — 2026 wks 12-16'],
    ]);
    expect(sameGameTicket(ticket.legs.map((leg) => leg.bet), null, NOW)).toMatchObject({ title: 'Same Game Parlay', ticket: { legs: { length: 3 } } });
  });

  it('reads an agent parlay on one game as one savable ticket', async () => {
    const [{ ticketBet }, { sameGameTicket }] = await Promise.all([import('@/features/picks/buildPicks'), import('@/features/watchlist/ticket')]);
    const { supabase } = await import('@/integrations/supabase/client');
    const { data } = await supabase.from('avatar_parlay_legs' as never).select('*');
    const legs = (data as unknown as Row[]).map((leg) => ticketBet({
      id: leg.id, agent: agent(VEGA, 'Vega'), sport: leg.sport, gameId: leg.game_id, matchup: leg.matchup, gameDate: '2026-12-31', betType: leg.bet_type,
      period: leg.period, selection: leg.pick_selection, odds: leg.odds, reasoning: '', confidence: null, player: leg.prop_player, playerMarket: leg.prop_market,
    })!);
    expect(sameGameTicket(legs, null, NOW)?.ticket?.legs.map((leg) => [leg.title, leg.price])).toEqual([['Denver ML', -140], ['Nikola Jokić Over 11.5 rebounds', 105]]);
  });

  it('adds up to the approved records', async () => {
    const { tallyRecords, recordText } = await import('@/utils/agentRecords');
    const { supabase } = await import('@/integrations/supabase/client');
    const { data } = await supabase.from('avatar_picks' as never).select('*').in('result' as never, ['won', 'lost'] as never);
    const graded = (data as unknown as Array<{ avatar_id: string; result: string; game_date: string }>)
      .map((row) => ({ agentId: row.avatar_id, result: row.result, date: row.game_date }));
    const records = tallyRecords([ATLAS, VEGA, SCOUT, ORBIT], graded, '2026-12-30');
    expect([ATLAS, VEGA, SCOUT, ORBIT].map((id) => ([7, 30, 90] as const).map((days) => recordText(records[id][days])))).toEqual([
      ['5–2', '18–10', '48–35'], ['4–3', '16–11', '43–34'], ['3–2', '13–10', '39–31'], ['6–1', '22–9', '56–38'],
    ]);
  });

  it('runs agent writes against fixture rows only', async () => {
    const { createAgent, fetchUserAgents, updateAgent } = await import('@/services/agentService');
    const { DEFAULT_CUSTOM_INSIGHTS, DEFAULT_PERSONALITY_PARAMS } = await import('@/types/agent');
    const input = {
      name: 'Nova', avatar_emoji: '⭐', avatar_color: '#69edac', sprite_index: 5, preferred_sports: ['ncaab' as const], archetype: null,
      personality_params: DEFAULT_PERSONALITY_PARAMS, custom_insights: DEFAULT_CUSTOM_INSIGHTS,
    };
    const created = await createAgent(DEMO_USER_ID, input);
    expect(created.sprite_index).toBe(5);
    await expect(createAgent(DEMO_USER_ID, input)).rejects.toThrow('already have an agent named');
    await updateAgent(created.id, { sprite_index: 2 });
    const mine = await fetchUserAgents(DEMO_USER_ID);
    expect(mine.map((row) => row.name)).toEqual(['Nova', 'Atlas', 'Vega', 'Scout', 'Comet']);
    expect(mine[0].sprite_index).toBe(2);

    const { supabase } = await import('@/integrations/supabase/client');
    const start = await supabase.functions.invoke('trigger-v3-run', { body: { avatar_id: created.id } });
    const poll = () => supabase.functions.invoke('trigger-run-status', { body: { run_id: start.data.run_id } });
    expect((await poll()).data.status).toBe('EXECUTING');
    vi.setSystemTime(NOW.getTime() + RUN_TIME);
    expect((await poll()).data).toMatchObject({ status: 'COMPLETED', metadata: { picksAccepted: 1 } });
    expect(tables.avatar_picks.filter((row) => row.avatar_id === created.id).map((row) => row.pick_selection)).toEqual(['North Carolina ML']);
  });

  it('follows, ranks and unfollows a public agent', async () => {
    const { supabase } = await import('@/integrations/supabase/client');
    const { fetchLeaderboard } = await import('@/services/agentPerformanceService');
    const { fetchTopAgentPicksFeed } = await import('@/services/agentPicksService');
    expect((await fetchLeaderboard(100, undefined, 'overall', false, 'last_30_days'))[0]).toMatchObject({ name: 'Orbit', wins: 22, losses: 9 });
    const follows = () => supabase.from('user_avatar_follows' as never).select('avatar_id, avatar_profiles(name)').eq('user_id' as never, DEMO_USER_ID as never);
    await supabase.from('user_avatar_follows' as never).insert({ user_id: DEMO_USER_ID, avatar_id: ORBIT } as never);
    expect((await follows()).data).toMatchObject([{ avatar_profiles: { name: 'Orbit' } }]);
    expect((await fetchTopAgentPicksFeed('following', DEMO_USER_ID)).map((row) => row.agent_name)).toEqual(['Orbit', 'Orbit']);
    await supabase.from('user_avatar_follows' as never).delete().eq('avatar_id' as never, ORBIT as never);
    expect((await follows()).data).toEqual([]);
  });

  it('always opens on games that have not started, across both clock changes', () => {
    expect(demoSlateDate(new Date('2026-12-30T22:00:00Z'))).toBe('2026-12-30');
    expect(demoSlateDate(new Date('2026-12-30T23:00:00Z'))).toBe('2026-12-31');
    expect(demoSlateDate(new Date('2026-07-01T21:00:00Z'))).toBe('2026-07-01');
    expect(demoSession().user.id).toBe(DEMO_USER_ID);
  });
});
