import { describe, expect, it } from 'vitest';
import type { GameFeedItem } from '@/features/games/types';
import { trendBets, trendGame } from './trendBets';
import type { OutliersTrendsCard, OutliersTrendsGame } from './types';

const team = (name: string, abbrev: string) => ({ name, abbrev, logoUrl: '', colors: { primary: '', secondary: '' } });
const item = {
  sport: 'nfl', id: 'KC_BUF', awayTeam: team('Kansas City', 'KC'), homeTeam: team('Buffalo', 'BUF'), gameDate: '2026-12-31', gameTimeLabel: '7:15 PM',
  timeSortKey: '2027-01-01T00:15:00Z', status: 'scheduled', lines: { homeML: -140, awayML: 120, homeSpread: -2.5, awaySpread: 2.5, total: 47.5 },
  edges: { spreadEdge: null, totalEdge: null, mlProb: null }, signalCount: 0, raw: {},
} as unknown as GameFeedItem;
const game = { id: 'x', awayAb: 'KC', homeAb: 'BUF', awayTeam: 'Kansas City Chiefs', homeTeam: 'Buffalo Bills', kickoff: '2027-01-01T00:15:00Z' } as OutliersTrendsGame;
const card = (change: Partial<OutliersTrendsCard>) => ({ gameId: 'other-id', subjectKind: 'team', teamAbbr: 'KC', marketKey: 'spread', ...change }) as OutliersTrendsCard;

describe('trend bets', () => {
  it('finds the game by its teams when the trend uses another id', () => {
    expect(trendGame('nfl', card({}), game, [item])?.id).toBe('KC_BUF');
  });
  it('offers only the side the trend is about', () => {
    expect(trendBets(card({}), game, item).map((bet) => [bet.side, bet.line])).toEqual([['away', 2.5]]);
    expect(trendBets(card({ marketKey: 'moneyline', teamAbbr: 'BUF' }), game, item).map((bet) => bet.side)).toEqual(['home']);
  });
  it('offers both sides of a total', () => {
    expect(trendBets(card({ marketKey: 'total', teamAbbr: null }), game, item).map((bet) => bet.side).sort()).toEqual(['over', 'under']);
  });
  it('offers nothing for a first-half trend, which has no matching line', () => {
    expect(trendBets(card({ marketKey: 'h1_spread' }), game, item)).toEqual([]);
  });
});
