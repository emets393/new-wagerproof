import { GAMES_SPORTS, type GamesSport } from '@/features/games/types';

export interface PickTarget { sport: GamesSport; gameId: string; player: string | null; playerId: string | null; market: string; line: number | null }

/** Reads the game, or the player and market, back out of a pick id (see betId). Null for an agent's unreadable ticket. */
export function parsePickId(id: string): PickTarget | null {
  const [game, market, ...rest] = id.split('|');
  const split = game.indexOf(':');
  const sport = game.slice(0, split) as GamesSport;
  const gameId = game.slice(split + 1);
  if (split < 0 || !gameId || !market || !GAMES_SPORTS.includes(sport)) return null;
  if (market !== 'prop') return { sport, gameId, player: null, playerId: null, market, line: null };
  const [player, propMarket, , line] = rest;
  if (!player || !propMarket) return null;
  return { sport, gameId, player, playerId: null, market: propMarket, line: line && Number.isFinite(Number(line)) ? Number(line) : null };
}
