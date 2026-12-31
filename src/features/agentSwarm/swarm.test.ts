import { afterEach, describe, expect, it, vi } from 'vitest';
import { buildSportReport, footballSlate, instant, isPropPick, stamp, swarmReport, todaySlate, unavailableSport, type SwarmRow } from './swarm';

const NOW = new Date('2026-12-30T17:00:00Z');
const later = '2026-12-31T00:15:00+00:00';
const nfl = (games: SwarmRow[], picks: SwarmRow[] | 'failed', props: SwarmRow[] | 'failed' = []) =>
  buildSportReport({ sport: 'nfl', slate: footballSlate(games, NOW), picks, props, now: NOW });
const game = (id: string, start: string, week = 17): SwarmRow => ({ game: id, start, season: 2026, week });
const play = (id: string, market: string, extra: Partial<SwarmRow> = {}): SwarmRow => ({ game: id, market, has_play: true, display_only: false, recommendation: 'UNDER 47.5', updated: '2026-12-30T16:00:00+00:00', ...extra });

describe('the football slate', () => {
  it('is the earliest Tuesday-to-Monday week with games left', () => {
    const slate = footballSlate([game('next', '2027-01-07T01:00:00+00:00', 18), game('mon', '2027-01-05T01:15:00+00:00'), game('done', '2026-12-30T16:00:00+00:00'), game('sun', '2027-01-03T18:00:00+00:00')], NOW);
    expect(slate.games.map((item) => item.id)).toEqual(['sun', 'mon']);
    expect(slate.period).toBe('Week 17');
  });
  it('shows dates when one week number runs past the window, as in bowl season', () => {
    expect(footballSlate([game('a', '2026-12-31T18:00:00+00:00', 1), game('b', '2027-01-09T18:00:00+00:00', 1)], NOW).period).toBe('Dec 31');
    expect(footballSlate([game('a', '2026-12-31T18:00:00+00:00', 1), game('c', '2027-01-02T18:00:00+00:00', 1), game('b', '2027-01-09T18:00:00+00:00', 1)], NOW).period).toBe('Dec 31–Jan 2');
  });
});

describe('what counts', () => {
  it('counts real plays once and skips leans, display rows and started games', () => {
    const report = nfl([game('A', later), game('B', '2026-12-30T16:00:00+00:00')], [
      play('A', 'total'), play('A', 'total'), play('A', 'spread', { recommendation: ' No Bet ' }), play('A', 'moneyline', { display_only: true }),
      play('A', 'h1_total', { has_play: false }), play('B', 'spread'),
    ]);
    expect(report.gameBoard.screened.reduce((sum, line) => sum + line.count, 0)).toBe(4);
    expect(report.gameBoard.shortlisted).toEqual([{ id: 'totals', label: 'Totals', count: 1, phrase: '1 total' }]);
  });
  it('keeps each side’s team total and drops props whose own start has passed', () => {
    const slate = todaySlate([{ game: 1, start: later }], NOW);
    const report = buildSportReport({
      sport: 'nba', slate, now: NOW,
      picks: ['home', 'away'].map((side) => ({ game: 1, market: 'team_total', side, tier: 'active' })),
      props: [{ game: '1', player: 7, market: 'player_points', market_label: 'points', flags: ['x_over'] }, { game: '1', player: 8, market: 'player_points', start: '2026-12-30T16:59:00Z' }],
    });
    expect(report.gameBoard.shortlisted[0].phrase).toBe('2 team totals');
    expect(report.propBoard.screened).toEqual([{ id: 'points', label: 'Points', count: 1, phrase: '1 points' }]);
  });
  it('needs NBA signals to agree and the player to be available', () => {
    expect(isPropPick({ flags: ['a', 'b_over'] }, 'nba', { a: 'over' })).toBe(true);
    expect(isPropPick({ flags: ['a_under', 'b_over'] }, 'nba', {})).toBe(false);
    expect(isPropPick({ flags: ['b_over'], status: 'Doubtful' }, 'nba', {})).toBe(false);
    expect(isPropPick({ flags: ['mystery'] }, 'nba', {})).toBe(false);
    expect(isPropPick({ tier: 'A-validated', rank: null }, 'nfl', {})).toBe(false);
  });
});

describe('the report', () => {
  it('never shows a failed source as zero', () => {
    const failed = swarmReport([unavailableSport('nfl')]);
    expect(failed).toMatchObject({ unavailable: true, partial: true, counts: { games: null, props: null, shortlist: null }, headline: 'Agent Swarm research is unavailable' });
    const partial = swarmReport([nfl([game('A', later)], [play('A', 'total')], 'failed')]);
    expect(partial).toMatchObject({ partial: true, counts: { games: 1, props: null, shortlist: 1 }, headline: 'Agent Swarm shortlisted 1 pick' });
  });
  it('tells an empty slate, an unposted board and an empty shortlist apart', () => {
    expect(swarmReport([nfl([], [])]).headline).toBe('No upcoming games to research');
    expect(swarmReport([nfl([game('A', later)], [])]).headline).toBe('Agent Swarm research isn’t posted yet');
    expect(swarmReport([nfl([game('A', later)], [play('A', 'total', { has_play: false })])]).headline).toBe('Agent Swarm has nothing shortlisted');
  });
  it('is dated by its oldest board', () => {
    const report = swarmReport([nfl([game('A', later)], [play('A', 'total')], [{ game: 'A', player: 'x', market: 'player_rush_yds', tier: 'A-validated', rank: 1, updated: '2026-12-30T09:00:00+00:00' }])]);
    expect(report.asOf?.toISOString()).toBe('2026-12-30T09:00:00.000Z');
    expect(report.summary('Atlas')).toBe('WagerProof’s models flagged 1 game pick and 1 player prop for Atlas to review.');
    expect(stamp(report.asOf!, 'America/Chicago')).toBe('Dec 30, 3:00 AM CT');
  });
  it('ignores a start time without a zone', () => expect(instant('2026-12-30T19:00:00')).toBeNull());
});

describe('reading the boards', () => {
  afterEach(() => { vi.useRealTimers(); vi.unstubAllGlobals(); vi.resetModules(); });
  it('counts the fixture boards through the real queries', async () => {
    vi.useFakeTimers({ toFake: ['Date'], now: NOW });
    const { createDemoBackend } = await import('@/dev/appDemo/backend');
    const backend = createDemoBackend({ now: NOW, pro: true });
    const calls: string[] = [];
    vi.stubGlobal('fetch', async (input: RequestInfo | URL, init?: RequestInit) => {
      const url = new URL(input instanceof Request ? input.url : String(input));
      calls.push(`${init?.method ?? 'GET'} ${url.pathname}`);
      return url.pathname.endsWith('/ncaab_slate_flags') ? new Response('{"message":"down"}', { status: 500 }) : (await backend(input, init))!;
    });
    vi.resetModules();
    const { fetchSportReport } = await import('./fetchSwarm');
    const report = swarmReport(await Promise.all([fetchSportReport('nfl', NOW), fetchSportReport('nba', NOW), fetchSportReport('ncaab', NOW)]));
    expect(report.counts).toEqual({ games: 4, props: 6, shortlist: 6 });
    expect(report.partial).toBe(true);
    expect(calls.every((call) => call.startsWith('GET '))).toBe(true);
  });
});
