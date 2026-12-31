import { describe, expect, it } from 'vitest';
import type { GameFeedItem } from '@/features/games/types';
import { agentStatus, openWorkByAgent, pickForTicket } from '@/components/agents/split/agentStatus';
import { recordText, recordWinRate, tallyRecords } from '@/utils/agentRecords';
import { buildPicks, gameStart, withPrices, type AgentTicket, type PropCandidate } from './buildPicks';
import { DEFAULT_FILTERS, filterPicks, filtersFromParams, freePickIds, matchupOptions } from './filterPicks';

const NOW = new Date('2026-12-30T17:00:00Z');
const team = (name: string, abbrev: string) => ({ name, abbrev, logoUrl: '', colors: { primary: '', secondary: '' } });
const game = (change: Partial<GameFeedItem> = {}): GameFeedItem => ({
  sport: 'nba', id: 'G1', awayTeam: team('Boston', 'BOS'), homeTeam: team('New York', 'NYK'), gameDate: '2026-12-30', gameTimeLabel: '6:30 PM',
  timeSortKey: '2026-12-30T23:30:00Z', status: 'scheduled', lines: { homeML: null, awayML: null, homeSpread: 3.5, awaySpread: -3.5, total: 220 },
  edges: { spreadEdge: -3, totalEdge: null, mlProb: null }, signalCount: 0, raw: {}, ...change,
} as GameFeedItem);
const ticket = (change: Partial<AgentTicket> = {}): AgentTicket => ({
  id: 't1', agent: { id: 'a1', name: 'Atlas', color: null, spriteIndex: null, owned: true }, sport: 'nba', gameId: 'g1', matchup: 'Boston @ New York',
  gameDate: '2026-12-30', betType: 'spread', period: 'full', selection: 'Boston -3.5', odds: '-110', reasoning: 'Why', confidence: 4, player: null, playerMarket: null, ...change,
});
const prop = (change: Partial<PropCandidate> = {}): PropCandidate => ({
  sport: 'nba', gameId: 'G1', teams: ['NYK', 'BOS'], gameDate: '2026-12-30', startsAt: null, player: 'Jalen Brunson', playerId: '7', headshot: null, playerTeam: null, market: 'player_points',
  marketLabel: 'Points', line: 25.5, side: 'over', overPrice: -115, underPrice: -105, values: [30, 20, 28, 27, 19], reason: 'Signal.', ...change,
});
const build = (input: Partial<Parameters<typeof buildPicks>[0]> = {}) => buildPicks({ games: [game()], props: [], tickets: [], now: NOW, ...input });

describe('buildPicks', () => {
  it('shows a gap, not an invented probability, for a basketball spread', () => {
    const [pick] = build();
    expect(pick).toMatchObject({ title: 'Boston −3.5', line: -3.5, gap: '3 pt gap', probability: null });
  });
  it('drops weak edges, started games, postponed games and a side that contradicts its number', () => {
    expect(build({ games: [game({ edges: { spreadEdge: -1, totalEdge: null, mlProb: null } } as never)] })).toEqual([]);
    expect(build({ games: [game({ timeSortKey: '2026-12-30T16:00:00Z' })] })).toEqual([]);
    expect(build({ games: [game({ status: 'postponed' } as never)] })).toEqual([]);
    expect(build({ games: [game({ raw: { fg_spread_pick: 'HOME' } } as never)] })).toEqual([]);
  });
  it('reads recent form from the picked side and drops unsupported props', () => {
    const [, pick] = build({ props: [prop()] });
    expect(pick.form).toEqual({ hits: 3, games: 5, bars: [true, false, true, true, false] });
    expect(build({ props: [prop({ side: null })] })).toHaveLength(1);
  });
  it('keeps an agent on its own number', () => {
    const [same] = build({ tickets: [ticket()] });
    expect(same.agents.map((row) => row.agent.name)).toEqual(['Atlas']);
    const [moved] = build({ tickets: [ticket({ selection: 'Boston -2.5' })] });
    expect([moved.agents.length, moved.moved.length, moved.line]).toEqual([0, 1, -3.5]);
    const [, opposite] = build({ tickets: [ticket({ selection: 'New York +3.5' })] });
    expect(opposite).toMatchObject({ title: 'New York +3.5', kind: 'agent', savable: true });
  });
  it('uses real team codes when the ticket\'s game is not on the slate', () => {
    const [off] = build({ games: [], tickets: [ticket()] });
    expect(off).toMatchObject({ awayAbbr: 'BOS', homeAbbr: 'NYK' });
  });
  it('shows halves in the agent\'s words without offering to save them', () => {
    const [, half] = build({ tickets: [ticket({ period: 'h1', selection: 'Boston 1H -1.5' })] });
    expect(half).toMatchObject({ title: 'Boston 1H -1.5', savable: false });
  });
  it('prices only the exact line, at the best supported book', () => {
    const quote = (bookmaker_key: string, point: number, price: number) => ({
      game: 'nba:g1', bookmaker_key, bookmaker_title: '', market: 'spreads', selection: 'away', player: '', point, price, link: '', sid: '', event_link: null, updated_at: null,
    });
    const [pick] = withPrices(build(), [quote('draftkings', -4.5, 120), quote('fanduel', -3.5, -112), quote('fanatics', -3.5, -108), quote('elsewhere', -3.5, 200)]);
    expect(pick).toMatchObject({ price: -108, book: 'fanatics' });
  });
  it('only trusts a start time with a zone', () => {
    expect(gameStart({ sport: 'nba', gameDate: '2026-12-30', timeSortKey: '00:30' })).toBe('2026-12-31T00:30:00.000Z');
    expect(gameStart({ sport: 'nfl', gameDate: '2026-12-30', timeSortKey: '2026-12-30T19:00:00' })).toBeNull();
  });
});

describe('filterPicks', () => {
  const later = game({ id: 'G2', awayTeam: team('Denver', 'DEN'), homeTeam: team('Phoenix', 'PHX'), timeSortKey: '2026-12-31T01:00:00Z' } as never);
  const picks = build({ games: [later, game()], props: [prop()], tickets: [ticket()] });
  const titles = (change: object) => filterPicks(picks, { ...DEFAULT_FILTERS, ...change }, NOW.getTime()).map((pick) => pick.title);
  it('narrows by tab, matchup and search', () => {
    expect(titles({ tab: 'props' })).toEqual(['Jalen Brunson O25.5']);
    expect(titles({ tab: 'agents' })).toEqual(['Boston −3.5']);
    expect(titles({ game: 'nba:g2' })).toEqual(['Denver −3.5']);
    expect(titles({ query: 'brun' })).toEqual(['Jalen Brunson O25.5']);
    expect(titles({ sport: 'nfl' })).toEqual([]);
  });
  it('sorts by start and lists matchups in that order', () => {
    expect(titles({ sort: 'time' }).at(-1)).toBe('Denver −3.5');
    expect(matchupOptions(picks, 'all').map((option) => option.label)).toEqual(['BOS @ NYK', 'DEN @ PHX']);
  });
  it('unlocks two picks and ignores junk in the URL', () => {
    expect(freePickIds(picks, NOW.getTime()).size).toBe(2);
    expect(filtersFromParams(new URLSearchParams('tab=x&sort=y&sport=z'))).toEqual(DEFAULT_FILTERS);
  });
});

describe('agent status and records', () => {
  it('counts open and moved tickets and links to the pick', () => {
    const tickets = [ticket(), ticket({ id: 't2', selection: 'Boston -2.5', agent: { ...ticket().agent, id: 'a2' } })];
    const picks = build({ tickets });
    const work = openWorkByAgent(tickets, picks);
    expect(agentStatus({ isActive: true, autopilot: true, work: work.get('a1') }).text).toBe('1 pick ready');
    expect(agentStatus({ isActive: true, autopilot: true, work: work.get('a2') }).text).toBe('1 pick · 1 moved');
    expect(agentStatus({ isActive: false, autopilot: false }).text).toBe('Paused');
    expect(pickForTicket(picks, ['t2'])?.id).toBe('nba:g1|spreads|away|-2.5');
  });
  it('tallies rolling windows and keeps pushes out of the win rate', () => {
    const graded = [['won', '2026-12-30'], ['lost', '2026-12-24'], ['push', '2026-12-23'], ['won', '2026-10-01']]
      .map(([result, date]) => ({ agentId: 'a1', result, date }));
    const records = tallyRecords(['a1', 'a2'], graded, '2026-12-30');
    expect(recordText(records.a1[7])).toBe('1–1');
    expect(recordText(records.a1[30])).toBe('1–1–1');
    expect(recordWinRate(records.a1[30])).toBe(0.5);
    expect(recordWinRate(records.a2[90])).toBeNull();
  });
});
