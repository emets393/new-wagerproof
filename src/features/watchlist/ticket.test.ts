import { describe, expect, it } from 'vitest';
import { conflictBetween, hasStarted, type Bet } from './bet';
import { estimate } from './estimate';
import { gradePick, type GameFinal } from './grade';
import { sameGameTicket, ticketLegs } from './ticket';
import { parsePicks, toSavedPick, WatchlistStore } from './watchlistStore';

const NOW = new Date('2026-12-30T17:00:00Z');
type Leg = Bet & { price: number | null };
const leg = (change: Partial<Leg> = {}): Leg => ({
  sport: 'nba', gameId: 'G1', market: 'h2h', side: 'away', line: null, player: null, playerId: null,
  awayTeam: 'Boston', homeTeam: 'New York', awayAbbr: 'BOS', homeAbbr: 'NYK', gameDate: '2026-12-30',
  startsAt: '2026-12-30T23:30:00Z', timeLabel: '6:30 PM', title: 'Boston ML', marketLabel: 'Moneyline', price: -165, ...change,
});
const points = (change: Partial<Leg> = {}) => leg({ market: 'player_points', side: 'over', line: 25.5, player: 'Jalen Brunson', title: 'Jalen Brunson O25.5', marketLabel: 'Points', price: -115, ...change });
const total = (change: Partial<Leg> = {}) => leg({ market: 'totals', side: 'under', line: 221.5, title: 'Under 221.5', price: -110, ...change });
const ticket = (...legs: Leg[]) => sameGameTicket(legs, null, NOW);
const memory = () => {
  const data: Record<string, string> = {};
  return { data, getItem: (key: string) => data[key] ?? null, setItem: (key: string, value: string) => { data[key] = value; } };
};

describe('sameGameTicket', () => {
  it('keeps every leg and price, and no combined price', () => {
    const saved = sameGameTicket([leg(), points()], 'DraftKings', NOW)!;
    expect(saved).toMatchObject({ title: 'Same Game Parlay', price: null, book: null, ticket: { book: 'DraftKings' } });
    expect(saved.ticket!.legs.map((row) => [row.title, row.price])).toEqual([['Boston ML', -165], ['Jalen Brunson Over 25.5 points', -115]]);
  });
  it('is the same ticket in any leg order and at any price, but not at another line', () => {
    const id = ticket(leg(), points())!.id;
    expect(ticket(points({ price: 120 }), leg())!.id).toBe(id);
    expect(ticket(leg(), points({ line: 26.5 }))!.id).not.toBe(id);
  });
  it.each<[string, Leg[]]>([
    ['one leg', [leg()]],
    ['five legs', [leg(), points(), total(), points({ market: 'player_assists' }), points({ market: 'player_rebounds' })]],
    ['two games', [leg(), points({ gameId: 'G2' })]],
    ['both teams', [leg(), leg({ market: 'spreads', side: 'home', line: 3.5 })]],
    ['two lines on one stat', [points(), points({ line: 27.5 })]],
    ['both sides of the total', [total(), total({ side: 'over' })]],
    ['a missing price', [leg(), points({ price: null })]],
    ['a price no book quotes', [leg(), points({ price: 50 })]],
    ['a spread without a line', [points(), leg({ market: 'spreads', line: null })]],
    ['a player line without a number', [leg(), points({ line: null })]],
    ['a game today with no start time', [leg({ startsAt: null }), points({ startsAt: null })]],
    ['no date', [leg({ gameDate: '' }), points({ gameDate: '' })]],
  ])('refuses %s', (_, legs) => expect(ticket(...legs)).toBeNull());
  it('accepts a touchdown leg without a line, and a team with its own spread', () => {
    expect(ticket(leg(), points({ market: 'player_anytime_td', line: null }))).not.toBeNull();
    expect(ticket(leg(), leg({ market: 'spreads', line: -3.5, title: 'Boston −3.5', price: -110 }))).not.toBeNull();
  });
  it('leaves the open list at the start, or on game day when no start is known', () => {
    expect(hasStarted(ticket(leg(), points())!, new Date('2026-12-30T23:30:00Z'))).toBe(true);
    const later = sameGameTicket([leg({ startsAt: null, gameDate: '2026-12-31' }), points()].map((row) => ({ ...row, startsAt: null, gameDate: '2026-12-31' })), null, NOW)!;
    expect(hasStarted(later, NOW)).toBe(false);
    expect(hasStarted(later, new Date('2026-12-31T15:00:00Z'))).toBe(true);
  });
});

describe('a saved ticket', () => {
  const single = toSavedPick({ ...leg({ side: 'home', title: 'New York ML' }), book: null }, NOW);
  const saved = ticket(leg(), points())!;

  it('sits beside single picks, survives a reload, and undoes both ways', () => {
    const storage = memory();
    const store = new WatchlistStore('u1', storage);
    store.save(single);
    expect(store.save(saved)).toMatchObject({ replaced: [] });
    expect(conflictBetween(single, saved)).toBeNull();
    const reloaded = new WatchlistStore('u1', storage);
    expect(reloaded.getSnapshot().picks.map((pick) => pick.id)).toEqual([single.id, saved.id]);
    expect(reloaded.getSnapshot().picks[1]).toEqual(saved);
    store.undo();
    expect(store.getSnapshot().picks).toEqual([single]);
    store.save(saved);
    store.remove(saved.id);
    store.undo();
    expect(store.getSnapshot().picks[1].ticket).toEqual(saved.ticket);
  });
  it('drops a damaged ticket instead of showing half of it', () => {
    const damaged = [{ ...saved, ticket: undefined }, { ...saved, ticket: { legs: [saved.ticket!.legs[0]], book: null } }, { ...saved, ticket: null }, saved];
    expect(parsePicks(JSON.stringify(damaged))).toEqual([saved]);
  });
  it('stays out of the estimate', () => {
    expect(estimate([single, saved])).toEqual(estimate([single]));
  });
  it('grades on every leg', () => {
    const final = (away: number, home: number, value: number | null, voided = false): GameFinal => ({
      away, home, stats: value === null && !voided ? [] : [{ playerId: '', name: 'Jalen Brunson', market: 'player_points', value, voided }],
    });
    expect(gradePick(saved, undefined)).toBe('pending');
    expect(gradePick(saved, final(110, 104, 31))).toBe('won');
    expect(gradePick(saved, final(110, 104, 20))).toBe('lost');
    // One lost leg is enough, even while a stat is missing. A won leg is not.
    expect(gradePick(saved, final(100, 104, null))).toBe('lost');
    expect(gradePick(saved, final(110, 104, null))).toBe('pending');
    expect(gradePick(saved, final(110, 104, null, true))).toBe('won');
    expect(ticketLegs(saved).map((row) => gradePick(row, final(110, 104, 20)))).toEqual(['won', 'lost']);
  });
});
