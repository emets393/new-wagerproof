import { describe, expect, it } from 'vitest';
import type { GameFeedItem } from '@/features/games/types';
import type { SportsbookGameOdds } from '@/features/games/detail/sportsbooks/quotes';
import type { NflPropPlayerTrends } from '@/features/propBreakdown/types';
import { nflPropLegs } from './nflPropLegs';
import { cfbSameGame, type CfbPickRow } from './sameGame';

const START = new Date(Date.now() + 5 * 86_400_000).toISOString();
const game = (raw: Record<string, unknown> = {}): GameFeedItem => ({
  sport: 'cfb', id: '401', gameDate: START.slice(0, 10), gameTimeLabel: '7:30 PM', timeSortKey: START, status: 'scheduled', raw,
  awayTeam: { name: 'SMU', abbrev: 'SMU', logoUrl: null, colors: { primary: '', secondary: '' } },
  homeTeam: { name: 'UCLA', abbrev: 'UCLA', logoUrl: null, colors: { primary: '', secondary: '' } },
  lines: { homeML: null, awayML: null, homeSpread: 3, awaySpread: -3, total: 55 }, edges: { spreadEdge: null, totalEdge: null, mlProb: null },
});
const odds: SportsbookGameOdds = {
  capturedAt: START,
  rows: [
    { bookKey: 'draftkings', spreadHome: 3, spreadHomePrice: -110, spreadAway: -3, spreadAwayPrice: -110, totalPoint: 55.5, totalOverPrice: -110, totalUnderPrice: -110 },
    { bookKey: 'fanduel', spreadHome: 2.5, spreadHomePrice: -112, spreadAway: -2.5, spreadAwayPrice: -108, totalPoint: 55, totalOverPrice: -108, totalUnderPrice: -104 },
    // Best price anywhere, but this book has no spread, so its total can't be used.
    { bookKey: 'betmgm', totalPoint: 56.5, totalOverPrice: 100, totalUnderPrice: 105 },
  ],
};
const play = (card_group: string, pick_side: string, change: Partial<CfbPickRow> = {}): CfbPickRow => ({ card_group, pick_side, has_play: true, ...change });
const plays = [play('spread', 'AWAY'), play('total', 'UNDER')];

describe('cfbSameGame', () => {
  it('prices both legs at one book, and prefers a chosen one', () => {
    const [best] = cfbSameGame(game(), plays, odds, new Set());
    expect([best.book, best.legs.map(({ bet }) => [bet.title, bet.price])]).toEqual(['FanDuel', [['SMU −2.5', -108], ['Under 55', -104]]]);
    const [mine] = cfbSameGame(game(), plays, odds, new Set(['draftkings', 'betmgm']));
    expect([mine.book, mine.legs.map(({ bet }) => bet.title)]).toEqual(['DraftKings', ['SMU −3', 'Under 55.5']]);
  });
  it('needs two real plays', () => {
    const none = (raw: Record<string, unknown>, rows: CfbPickRow[], book: SportsbookGameOdds | null = odds) => expect(cfbSameGame(game(raw), rows, book, new Set())).toEqual([]);
    none({}, [plays[0]]);
    none({}, [plays[0], play('total', 'UNDER', { display_only: true })]);
    none({}, [plays[0], play('total', 'UNDER', { has_play: false })]);
    none({}, [plays[0], play('total', 'UNDER', { has_play: null, conviction: 'none' })]);
    none({ fg_spread_capped: true }, plays);
    none({}, plays, null);
  });
  it('falls back to the published side only when no pick row exists', () => {
    expect(cfbSameGame(game({ fg_total_pick: 'OVER' }), [plays[0]], odds, new Set())[0].legs[1].bet.title).toBe('Over 55');
  });
});

describe('nflPropLegs', () => {
  const player = (over_price = -110) => [{
    player_id: 'p1', player_name: 'Josh Allen', team: 'BUF', opponent: 'KC', is_home: true, kickoff: START, headshot_url: null,
    markets: [{ key: 'player_rush_yds', label: 'Rush Yards', line: 20.5, over_price, under_price: -110, status: 'posted' as const }],
  }];
  const log = (games: Array<[actual: number | null, line: number | null, opp?: string, letter?: string]>): Record<string, NflPropPlayerTrends> => ({
    p1: { player_id: 'p1', matchups: null, recent_game_log: games.map(([actual, line, opp = 'NE', letter], index) => ({
      season: 2026, week: 16 - index, opp, actuals: actual === null ? {} : { player_rush_yds: actual }, lines: line === null ? {} : { player_rush_yds: line }, markets: letter ? { player_rush_yds: letter } : {},
    })) },
  });
  const read = (...args: Parameters<typeof log>) => nflPropLegs(player() as never, log(...args), 'G').map((leg) => [leg.category, leg.betText, leg.streakN]);

  it('grades each game at its own line, not today’s', () => {
    expect(read([[40, 31.5], [38, 30.5], [35, 33.5]])).toEqual([['recentForm', 'Over 20.5 Rush Yards', 3]]);
    // All three clear today's 20.5, but none cleared the number posted then.
    expect(read([[30, 31.5], [29, 30.5], [28, 33.5]])).toEqual([['recentForm', 'Under 20.5 Rush Yards', 3]]);
  });
  it('is broken by a push, a missing line or too few games', () => {
    expect(read([[40, 31.5], [30, 30], [35, 33.5]])).toEqual([]);
    expect(read([[40, 31.5], [38, null], [35, 33.5]])).toEqual([]);
    expect(read([[40, 31.5], [38, 30.5]])).toEqual([]);
    expect(read([[40, 31.5], [38, null, 'NE', 'O'], [35, 33.5]])).toHaveLength(1);
  });
  it('adds a run against this opponent, and drops a price past the floor', () => {
    expect(read([[10, 31.5], [40, 30.5, 'KC'], [40, 30.5, 'KC'], [40, 30.5, 'KC']])).toEqual([['versusOpponent', 'Over 20.5 Rush Yards', 3]]);
    expect(nflPropLegs(player(-400) as never, log([[40, 31.5], [38, 30.5], [35, 33.5]]), 'G')).toEqual([]);
  });
});
