import { describe, expect, it, vi } from 'vitest';

vi.mock('@/integrations/supabase/client', () => ({ supabase: {} }));
import { readCachedMarkets, spreadSide, type CachedMarketRow } from './polymarketService';
import { seriesLabels } from '@/features/games/detail/sections/MarketOddsChart';

const NOW = Date.parse('2026-12-30T17:00:00Z');
const row = (market_type: string, question: string, prices: number[], last_updated = '2026-12-30T16:00:00Z'): CachedMarketRow => ({
  market_type, question, token_id: market_type, last_updated, price_history: prices.map((p, index) => ({ t: 1798000000 + index * 3600, p })),
});

describe('Polymarket cache', () => {
  it('puts a home-quoted spread price on the home team', () => {
    // Question wording and prices as the live cache held them.
    const read = readCachedMarkets([
      row('moneyline', 'Maryland Eastern Shore Hawks vs. Virginia Tech Hokies', [0.01, 0]),
      row('spread', 'Spread: Virginia Tech Hokies (-36.5)', [0.5, 0.44]),
    ], 'Maryland Eastern Shore', 'Virginia Tech', 'ncaab', NOW)!;
    expect(read.spread).toMatchObject({ currentHomeOdds: 44, currentAwayOdds: 56, line: 36.5 });
    expect(read.spread!.data[0]).toMatchObject({ homeTeamOdds: 50, awayTeamOdds: 50 });
    // Zero is a real price, not a missing one.
    expect(read.moneyline).toMatchObject({ currentAwayOdds: 0, currentHomeOdds: 100, line: null });
  });
  it('keeps an away-quoted spread and reads the total from the question', () => {
    const read = readCachedMarkets([
      row('moneyline', 'Spurs vs. Celtics', [0.5, 0.56]), row('spread', 'Spread: Spurs (-2.5)', [0.5, 0.49]), row('total', 'Spurs vs. Celtics: O/U 231.5', [0.5, 0.53]),
    ], 'San Antonio Spurs', 'Boston Celtics', 'nba', NOW)!;
    expect(read.spread).toMatchObject({ currentAwayOdds: 49, line: -2.5 });
    expect(read.total).toMatchObject({ currentAwayOdds: 53, line: 231.5 });
    expect(seriesLabels('spread', 'SA', 'BOS', read.spread!.line)).toEqual({ a: 'SA −2.5', b: 'BOS +2.5' });
    expect(seriesLabels('total', 'SA', 'BOS', read.total!.line)).toEqual({ a: 'Over 231.5', b: 'Under 231.5' });
    expect(seriesLabels('moneyline', 'SA', 'BOS', null)).toEqual({ a: 'SA', b: 'BOS' });
  });
  it('finds the side by team name when there is no moneyline title', () => {
    expect(spreadSide('Spread: Bills (-2.5)', null, 'Kansas City', 'Buffalo', 'nfl')).toEqual({ isAway: false, line: -2.5 });
    expect(spreadSide('Spread: Lakers (-6.5)', null, 'Utah Jazz', 'Los Angeles Lakers', 'nba')).toEqual({ isAway: false, line: -6.5 });
    expect(spreadSide('Spread: Someone Else (-1.5)', null, 'Utah Jazz', 'Los Angeles Lakers', 'nba')).toBeNull();
  });
  it('ignores rows left over from an earlier meeting, and a spread it cannot place', () => {
    expect(readCachedMarkets([row('moneyline', 'Nuggets vs. Warriors', [0.5], '2026-12-10T19:00:02Z')], 'Denver', 'Golden State', 'nba', NOW)).toBeNull();
    expect(readCachedMarkets([row('spread', 'Spread: Someone Else (-1.5)', [0.5])], 'Denver', 'Golden State', 'nba', NOW)).toBeNull();
  });
});
