import type { GameFeedItem } from '@/features/games/types';
import { SPORT_LABELS } from '@/features/games/types';
import type { PropCandidate } from '@/features/picks/buildPicks';
import { normalizeName } from '@/features/watchlist/bet';

const JOINERS = new Set(['vs', 'v', 'at', 'versus', 'and']);

/** The words a query must match, without the "vs" people put between two teams. */
export function searchWords(query: string): string[] {
  const words = normalizeName(query).split(' ').filter(Boolean);
  const useful = words.filter((word) => !JOINERS.has(word));
  return useful.length ? useful : words;
}

const LEAGUE_WORDS: Record<string, string> = { cfb: 'college football ncaaf', ncaab: 'college basketball cbb' };

export const gameText = (game: GameFeedItem) => normalizeName([
  game.awayTeam.name, game.awayTeam.abbrev, game.homeTeam.name, game.homeTeam.abbrev, SPORT_LABELS[game.sport], LEAGUE_WORDS[game.sport],
].filter(Boolean).join(' '));

/** Every word has to start a word in the text, so "min" finds Minnesota and not "Jasmine". */
export function matches(text: string, words: string[]): boolean {
  const parts = text.split(' ');
  return words.every((word) => parts.some((part) => part.startsWith(word)));
}

export interface SearchLine { key: string; prop: PropCandidate; text: string }

export function indexLines(props: PropCandidate[], games: GameFeedItem[]): SearchLine[] {
  const names = new Map(games.flatMap((game) => [game.awayTeam, game.homeTeam].map((team) => [`${game.sport}:${normalizeName(team.abbrev)}`, team.name] as const)));
  return props.map((prop) => ({
    key: [prop.sport, prop.gameId, normalizeName(prop.player), prop.market, prop.line].join('|'),
    prop,
    text: normalizeName([
      prop.player, prop.marketLabel, SPORT_LABELS[prop.sport],
      ...prop.teams.flatMap((team) => [team, names.get(`${prop.sport}:${normalizeName(team)}`) ?? '']),
    ].join(' ')),
  }));
}

/** Lines whose player is named in the query come first, then the soonest games. */
export function searchLines(lines: SearchLine[], words: string[], limit = 24): SearchLine[] {
  const named = (line: SearchLine) => {
    const parts = normalizeName(line.prop.player).split(' ');
    return words.filter((word) => parts.some((part) => part.startsWith(word))).length;
  };
  return lines
    .filter((line) => matches(line.text, words))
    .map((line) => ({ line, rank: named(line) }))
    .sort((a, b) => b.rank - a.rank || String(a.line.prop.startsAt ?? '').localeCompare(String(b.line.prop.startsAt ?? '')))
    .slice(0, limit)
    .map((item) => item.line);
}
