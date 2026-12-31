import { describe, expect, it } from 'vitest';
import { thumbnailUrl } from './thumbnailUrl';

describe('thumbnailUrl', () => {
  it('asks NFL.com for a small photo', () => {
    expect(thumbnailUrl('https://static.www.nfl.com/image/upload/f_auto,q_auto/league/abc123', 36))
      .toBe('https://static.www.nfl.com/image/upload/f_auto,q_auto,w_128/league/abc123');
  });
  it('asks ESPN for a small logo or headshot', () => {
    expect(thumbnailUrl('https://a.espncdn.com/i/teamlogos/ncaa/500/295.png', 48))
      .toBe('https://a.espncdn.com/combiner/i?img=/i/teamlogos/ncaa/500/295.png&w=224');
    expect(thumbnailUrl('https://a.espncdn.com/i/headshots/nba/players/full/3112335.png', 100)).toContain('w=448');
  });
  it('leaves every other address alone, including one already resized', () => {
    for (const url of [
      'https://a.espncdn.com/combiner/i?img=/i/teamlogos/nba/500/bos.png&w=96',
      'https://static.www.nfl.com/image/upload/t_headshot_desktop/league/abc',
      'https://example.com/a.png', '/logo.svg', '',
    ]) expect(thumbnailUrl(url, 36)).toBe(url);
  });
});
