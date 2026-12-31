import { describe, expect, it } from 'vitest';
import type { BetslipLinkRow } from '@/features/betslip/types';
import { betId, conflictBetween, formatLine, groupByGame, hasStarted, type Bet, type SavedPick } from './bet';
import { reviewBook, reviewSignature, STALE_AFTER_MS } from './bookReview';
import { gradePick, type GameFinal } from './grade';
import { parsePicks, storageKey, toSavedPick, WatchlistStore } from './watchlistStore';

const NOW = new Date('2026-12-30T17:00:00Z');
const bet = (change: Partial<Bet> = {}): Bet => ({
  sport: 'nba', gameId: 'G1', market: 'spreads', side: 'away', line: -3.5, player: null, playerId: null,
  awayTeam: 'Boston', homeTeam: 'New York', awayAbbr: 'BOS', homeAbbr: 'NYK', gameDate: '2026-12-30',
  startsAt: '2026-12-30T23:30:00Z', timeLabel: '6:30 PM', title: 'Boston −3.5', marketLabel: 'Spread', ...change,
});
const saved = (change: Partial<Bet> = {}, price: number | null = -110): SavedPick => toSavedPick({ ...bet(change), price, book: null }, NOW);
const row = (change: Partial<BetslipLinkRow> = {}): BetslipLinkRow => ({
  bookmaker_key: 'draftkings', bookmaker_title: 'DraftKings', market: 'spreads', selection: 'away', player: '', point: -3.5, price: -110,
  link: 'https://sportsbook.draftkings.com/?outcomes=a', sid: 'a', event_link: null, updated_at: NOW.toISOString(), ...change,
});
const rows = (...list: BetslipLinkRow[]) => new Map([['nba:g1', list]]);

function memory(initial: Record<string, string> = {}) {
  const data = { ...initial };
  return { data, getItem: (key: string) => data[key] ?? null, setItem: (key: string, value: string) => { data[key] = value; } };
}

describe('groupByGame', () => {
  it('keeps picks on one game together in first-saved order', () => {
    const list = [saved(), saved({ gameId: 'G2' }), saved({ market: 'totals', side: 'over', line: 220 })];
    expect(groupByGame(list).map((pick) => `${pick.gameId} ${pick.market}`)).toEqual(['G1 spreads', 'G1 totals', 'G2 spreads']);
  });
});

describe('conflicts', () => {
  it('blocks both sides of one question, including spread against moneyline', () => {
    expect(conflictBetween(bet(), bet({ side: 'home', line: 3.5 }))).toBe('opposite');
    expect(conflictBetween(bet(), bet({ market: 'h2h', side: 'home', line: null }))).toBe('opposite');
  });
  it('treats another number on the same side as a replacement and another market as separate', () => {
    expect(conflictBetween(bet(), bet({ line: -4.5 }))).toBe('other-line');
    expect(conflictBetween(bet(), bet({ market: 'h2h', line: null }))).toBeNull();
    expect(conflictBetween(bet(), bet({ market: 'totals', side: 'under', line: 220 }))).toBeNull();
    expect(conflictBetween(bet(), bet({ gameId: 'G2', side: 'home' }))).toBeNull();
  });
  it('gives accents and id case one identity', () => {
    const prop = { market: 'player_rebounds', side: 'over' as const, line: 11.5 };
    expect(betId(bet({ ...prop, player: 'Nikola Jokić' }))).toBe(betId(bet({ ...prop, player: 'Nikola Jokic', gameId: 'g1' })));
  });
  it('formats a pick\'em and starts games on time', () => {
    expect([formatLine(0), formatLine(3.5), formatLine(-3.5)]).toEqual(['PK', '+3.5', '−3.5']);
    expect(hasStarted(bet(), NOW)).toBe(false);
    expect(hasStarted(bet(), new Date('2026-12-30T23:30:00Z'))).toBe(true);
    expect(hasStarted(bet({ startsAt: null }), new Date('2026-12-31T04:00:00Z'))).toBe(false);
  });
});

describe('WatchlistStore', () => {
  it('replaces a conflicting pick and undoes back to it', () => {
    const storage = memory();
    const store = new WatchlistStore('u1', storage);
    store.save(saved());
    expect(store.save(saved({ side: 'home', line: 3.5 })).replaced).toHaveLength(1);
    expect(store.getSnapshot().picks.map((pick) => pick.side)).toEqual(['home']);
    store.undo();
    expect(store.getSnapshot().picks.map((pick) => pick.side)).toEqual(['away']);
    store.remove(store.getSnapshot().picks[0].id);
    store.undo();
    expect(store.getSnapshot().picks).toHaveLength(1);
  });
  it('keeps accounts apart and keeps a save made in another tab', () => {
    const storage = memory();
    const [first, second] = [new WatchlistStore('u1', storage), new WatchlistStore('u1', storage)];
    first.save(saved());
    second.save(saved({ gameId: 'G2' }));
    expect(second.getSnapshot().picks).toHaveLength(2);
    expect(new WatchlistStore('u2', storage).getSnapshot().picks).toEqual([]);
    expect(Object.keys(storage.data)).toEqual([storageKey('u1')]);
  });
  it('survives damaged entries and blocked storage', () => {
    expect(parsePicks('not json')).toEqual([]);
    expect(parsePicks(JSON.stringify([saved(), { id: 1 }]))).toHaveLength(1);
    const blocked = new WatchlistStore('u1', { getItem: () => { throw new Error('blocked'); }, setItem: () => { throw new Error('blocked'); } });
    blocked.save(saved());
    blocked.save(saved({ gameId: 'G2' }));
    expect(blocked.getSnapshot()).toMatchObject({ persisted: false });
    expect(blocked.getSnapshot().picks).toHaveLength(2);
  });
});

describe('reviewBook', () => {
  it('separates exact, moved price, changed line and omission', () => {
    const review = (...list: BetslipLinkRow[]) => reviewBook('draftkings', [saved()], rows(...list), NOW).legs[0];
    expect(review(row())).toMatchObject({ status: 'exact', priceMoved: false, stale: false });
    expect(review(row({ price: -120 }))).toMatchObject({ status: 'exact', priceMoved: true });
    expect(review(row({ point: -5.5 }), row({ point: -4.5 }))).toMatchObject({ status: 'changed', row: { point: -4.5 } });
    expect(review(row({ bookmaker_key: 'fanduel' }))).toMatchObject({ status: 'omitted', reason: 'Market unavailable' });
    expect(review(row({ link: 'https://x/{state}' }))).toMatchObject({ status: 'omitted' });
  });
  it('omits started games and flags old prices', () => {
    expect(reviewBook('draftkings', [saved()], rows(row()), new Date('2026-12-31T00:00:00Z')).legs[0].reason).toBe('Game started');
    const old = row({ updated_at: new Date(NOW.getTime() - STALE_AFTER_MS - 1).toISOString() });
    expect(reviewBook('draftkings', [saved()], rows(old), NOW).legs[0].stale).toBe(true);
  });
  it('changes signature when the line the user accepted changes', () => {
    const at = (point: number) => reviewSignature(reviewBook('draftkings', [saved()], rows(row({ point })), NOW));
    expect(at(-4.5)).not.toBe(at(-5.5));
  });
});

describe('gradePick', () => {
  const final = (away: number, home: number, stats: GameFinal['stats'] = []): GameFinal => ({ away, home, stats });
  it('grades the saved number', () => {
    expect(gradePick(saved(), final(110, 104))).toBe('won');
    expect(gradePick(saved(), final(107, 104))).toBe('lost');
    expect(gradePick(saved({ line: -3 }), final(107, 104))).toBe('push');
    expect(gradePick(saved({ market: 'totals', side: 'under', line: 211.5 }), final(107, 104))).toBe('won');
    expect(gradePick(saved({ market: 'h2h', side: 'home', line: null }), final(107, 104))).toBe('lost');
  });
  it('leaves anything without a result pending', () => {
    const prop = saved({ player: 'Jalen Brunson', playerId: '7', market: 'player_points', side: 'over', line: 25.5 });
    const stat = { playerId: '7', name: '', market: 'player_points', value: 26, voided: false };
    expect(gradePick(saved(), undefined)).toBe('pending');
    expect(gradePick(prop, final(1, 2))).toBe('pending');
    expect(gradePick(prop, final(1, 2, [stat]))).toBe('won');
    expect(gradePick(prop, final(1, 2, [{ ...stat, voided: true }]))).toBe('void');
  });
});
