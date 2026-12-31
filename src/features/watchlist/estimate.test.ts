import { expect, it } from 'vitest';
import type { SavedPick } from './bet';
import { americanOdds, estimate } from './estimate';

const pick = (gameId: string, price: number | null, excluded = false) =>
  ({ id: `${gameId}${price}`, sport: 'nba', gameId, date: '2026-12-30', matchup: gameId, away: gameId, home: 'X', price, excluded }) as unknown as SavedPick;

it('multiplies separate games, and refuses to price the rest', () => {
  expect(estimate([pick('a', 100), pick('b', 100)]).decimal).toBe(4);
  expect(estimate([pick('a', 100), pick('b', 100, true)])).toMatchObject({ count: 1, decimal: 2 });
  expect(estimate([pick('a', 100), pick('b', null)]).decimal).toBeNull();
  expect(americanOdds(4)).toBe('+300');
});
