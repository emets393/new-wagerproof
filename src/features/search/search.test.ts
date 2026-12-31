import { describe, expect, it } from 'vitest';
import type { GameFeedItem } from '@/features/games/types';
import type { PropCandidate } from '@/features/picks/buildPicks';
import { gameText, indexLines, matches, searchLines, searchWords } from './searchIndex';
import { withRecent } from './useRecents';

const team = (name: string, abbrev: string) => ({ name, abbrev });
const game = { sport: 'nba', id: '1', awayTeam: team('New York', 'NYK'), homeTeam: team('Minnesota', 'MIN') } as unknown as GameFeedItem;
const prop = (player: string, marketLabel: string, startsAt: string) => ({
  sport: 'nba', gameId: '1', teams: ['NYK', 'MIN'], player, market: marketLabel.toLowerCase(), marketLabel, line: 20.5, startsAt,
}) as unknown as PropCandidate;

describe('search', () => {
  it('ignores the joining word between two teams', () => {
    expect(searchWords('Knicks vs. Wolves')).toEqual(['knicks', 'wolves']);
    expect(searchWords('NYK @ MIN')).toEqual(['nyk', 'min']);
    expect(searchWords('at')).toEqual(['at']);
  });

  it('needs every word to start a word in the text', () => {
    const text = gameText(game);
    expect(matches(text, ['new', 'min'])).toBe(true);
    expect(matches(text, ['nba'])).toBe(true);
    expect(matches(text, ['ork'])).toBe(false);
    expect(matches(text, ['new', 'boston'])).toBe(false);
  });

  it('finds a player and market, and puts named players first', () => {
    const lines = indexLines([prop('Minnie Early', 'Points', '1'), prop('Karl Towns', 'Points', '0'), prop('Karl Towns', 'Rebounds', '0')], [game]);
    expect(searchLines(lines, searchWords('towns rebounds')).map((line) => line.prop.marketLabel)).toEqual(['Rebounds']);
    // "min" is every line's team, but only one player's name.
    expect(searchLines(lines, ['min'])[0].prop.player).toBe('Minnie Early');
    expect(searchLines(lines, ['minnesota'])).toHaveLength(3);
  });

  it('keeps five recents, newest first, without repeats', () => {
    expect(withRecent(['a1', 'b2', 'c3', 'd4', 'e5'], ' B2 ')).toEqual(['B2', 'a1', 'c3', 'd4', 'e5']);
    expect(withRecent(['a1'], 'x')).toEqual(['a1']);
  });
});
