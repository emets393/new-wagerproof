import { describe, expect, it } from 'vitest';
import { FEED, LINE_HAWK } from './FeedData';
import { NEW_PICKS, standings } from './LeaderboardData';

describe('landing leaderboard', () => {
  const frames = Array.from({ length: NEW_PICKS + 1 }, (_, i) => standings(i));

  it('moves Line Hawk from fifth to first after the last pick settles', () => {
    const hawk = frames.map((rows) => rows.find((row) => row.id === LINE_HAWK.id)!);
    expect([...new Set(hawk.map((row) => row.rank))]).toEqual([5, 4, 3, 2, 1]);
    expect(hawk.findIndex((row) => row.rank === 1)).toBe(NEW_PICKS);
    expect(hawk[NEW_PICKS]).toMatchObject({ count: 42, record: '24–16–2', rate: '60.0%', units: '+12.40u' });
  });

  it('ranks by graded units and keeps every chart and pick list in sync', () => {
    for (const rows of frames) {
      const sorted = [...rows].sort((a, b) => b.net - a.net);
      sorted.forEach((row, index) => {
        expect(row.rank).toBe(index + 1);
        const total = row.results.slice(0, row.count).reduce((sum, result) => sum + result, 0);
        expect(row.net).toBe(total);
        expect(row.series[row.count].net).toBe(total);
        expect(row.picks).toHaveLength(3);
        for (const id of row.picks) expect(FEED[id]).toBeDefined();
      });
    }
  });
});
