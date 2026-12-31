import { describe, expect, it } from 'vitest';
import { bookList, decimals, full, legs, money, parlayQuotes, price, stops, timeline, top } from './ParlayScript';

describe('landing watchlist', () => {
  it('compares identical picks and distinguishes individual prices from the combined payout', () => {
    expect(legs.map((p) => p.title)).toEqual(['Celtics −3.5', 'Brunson O27.5 pts', 'Dodgers ML']);
    expect(top.map((q, i) => bookList.find((_, j) => decimals[j][i] === q)?.name)).toEqual([
      'DraftKings',
      'FanDuel',
      'Caesars',
    ]);
    const quotes = parlayQuotes(full.saved);
    expect(quotes.map(price)).toEqual(['+671', '+634', '+654', '+647']);
    expect(quotes.map((q) => money((q - 1) * stops[full.stop]))).toEqual([
      '$670.50',
      '$633.77',
      '$654.06',
      '$647.19',
    ]);
  });
  it('adds one leg per swipe and never opens a partial slip on autoplay', () => {
    expect(timeline[0].saved.some(Boolean)).toBe(false);
    expect(timeline.filter((v) => v.slide).map((v) => v.target)).toEqual([0, 1, 2]);
    expect(timeline.some((v) => v.open)).toBe(true);
    for (const frame of timeline) {
      if (frame.open || frame.press) expect(frame.saved).toEqual(full.saved);
      if (frame.slide) expect(frame.saved[frame.target!]).toBe(false);
    }
    expect(parlayQuotes([false, true, false]).map(price)).toEqual(['−114', '−120', '−120', '−118']);
    expect(parlayQuotes([false, false, false])).toEqual([1, 1, 1, 1]);
  });
});
