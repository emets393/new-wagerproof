import type { GameFeedItem, GamesSport } from '@/features/games/types';
import { gameBets, resolveGame, type FeedPick } from '@/features/picks/buildPicks';
import { etDate, normalizeName } from '@/features/watchlist/bet';
import type { OutliersTrendsCard, OutliersTrendsGame, OutliersTrendsSport } from './types';

export const feedSport = (sport: OutliersTrendsSport): GamesSport => (sport === 'ncaaf' ? 'cfb' : sport);

// Full-game markets only. A first-half, F5 or team-total trend has no matching line in the feed.
const MARKETS: Record<string, string> = { spread: 'spreads', rl: 'spreads', moneyline: 'h2h', ml: 'h2h', total: 'totals', ou: 'totals' };

/** The feed's row for a trend's game. */
export function trendGame(sport: OutliersTrendsSport, card: OutliersTrendsCard, game: OutliersTrendsGame | undefined, games: GameFeedItem[]): GameFeedItem | null {
  const target = { sport: feedSport(sport), gameId: card.gameId, gameDate: game?.kickoff ? etDate(new Date(game.kickoff)) : '' };
  return resolveGame({ ...target, teams: [game?.awayAb ?? '', game?.homeAb ?? ''] }, games)
    ?? resolveGame({ ...target, teams: [game?.awayTeam ?? '', game?.homeTeam ?? ''] }, games);
}

/** Today's lines a trend is about: the team's own side, or both sides of a total. */
export function trendBets(card: OutliersTrendsCard, game: OutliersTrendsGame | undefined, item: GameFeedItem): FeedPick[] {
  const market = MARKETS[card.marketKey];
  if (!market) return [];
  const bets = gameBets(item).filter((bet) => bet.market === market);
  if (market === 'totals') return bets;
  const team = normalizeName(card.teamAbbr ?? '');
  if (!team) return [];
  const plays = (names: Array<string | undefined>) => names.some((name) => name && normalizeName(name) === team);
  const side = plays([item.homeTeam.abbrev, item.homeTeam.name, game?.homeAb, game?.homeTeam]) ? 'home'
    : plays([item.awayTeam.abbrev, item.awayTeam.name, game?.awayAb, game?.awayTeam]) ? 'away' : null;
  return bets.filter((bet) => bet.side === side);
}
