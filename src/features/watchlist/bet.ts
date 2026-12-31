import type { BetslipSelection } from '@/features/betslip/types';
import type { GamesSport } from '@/features/games/types';
import type { SameGameTicket } from './ticket';

/**
 * One bet, described the way a sportsbook would list it. Shared by the Picks
 * feed, saved picks and the sportsbook review so all three compare the same thing.
 */
export interface Bet {
  sport: GamesSport;
  gameId: string;
  /** Odds-API market key: spreads | h2h | totals | player_*. */
  market: string;
  side: BetslipSelection;
  /** Signed for the picked side on spreads; null for moneylines. */
  line: number | null;
  player: string | null;
  playerId: string | null;
  awayTeam: string;
  homeTeam: string;
  awayAbbr: string;
  homeAbbr: string;
  /** YYYY-MM-DD (ET). */
  gameDate: string;
  /** Real start timestamp, or null when the feed only carries a clock label. */
  startsAt: string | null;
  timeLabel: string;
  title: string;
  marketLabel: string;
  /** Pictures only. Absent on picks saved before logos were kept. */
  awayLogo?: string | null;
  homeLogo?: string | null;
  headshot?: string | null;
  playerSide?: 'away' | 'home' | null;
}

export interface SavedPick extends Bet {
  id: string;
  /** Price on screen when saved. Never overwritten by a later quote. */
  price: number | null;
  book: string | null;
  savedAt: string;
  /** Unticked on the Watchlist: still saved, but left out of the estimate and the slip. */
  excluded?: boolean;
  /** Set on a saved same-game parlay, whose own market, side and price mean nothing. */
  ticket?: SameGameTicket;
}

export const gameKey = (bet: Pick<Bet, 'sport' | 'gameId'>) => `${bet.sport}:${bet.gameId.toLowerCase()}`;

export function betId(bet: Bet): string {
  const subject = bet.player ? `prop|${normalizeName(bet.player)}|${bet.market}` : bet.market;
  return `${gameKey(bet)}|${subject}|${bet.side}|${bet.line ?? ''}`;
}

export function normalizeName(name: string): string {
  return name
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, ' ')
    .trim();
}

/** Spread and moneyline settle on the same question: who wins, and by how much. */
function contest(bet: Bet): string {
  if (bet.player) return `prop|${normalizeName(bet.player)}|${bet.market}`;
  return bet.market === 'totals' ? 'total' : 'result';
}

export type BetConflict = 'opposite' | 'other-line';

/** Why two bets cannot sit in one Watchlist, or null when they can. */
export function conflictBetween(a: Bet, b: Bet): BetConflict | null {
  // A saved ticket is its own item. It never replaces, or is replaced by, a single pick.
  if ('ticket' in a || 'ticket' in b) return null;
  if (gameKey(a) !== gameKey(b) || contest(a) !== contest(b)) return null;
  if (a.side !== b.side) return 'opposite';
  // Same side of a different market (Boston ML with Boston -3.5) is a distinct bet.
  return a.market === b.market && a.line !== b.line ? 'other-line' : null;
}

export function etDate(now = new Date()): string {
  return new Intl.DateTimeFormat('en-CA', { timeZone: 'America/New_York' }).format(now);
}

export function hasStarted(bet: Pick<SavedPick, 'startsAt' | 'gameDate' | 'ticket'>, now = new Date()): boolean {
  if (bet.startsAt) {
    const start = Date.parse(bet.startsAt);
    if (Number.isFinite(start)) return start <= now.getTime();
  }
  // Without a real start time, a pick only leaves the active list the next day.
  // A ticket's legs can't be checked one by one, so it leaves on game day.
  return bet.gameDate !== '' && (bet.ticket ? bet.gameDate <= etDate(now) : bet.gameDate < etDate(now));
}

export function formatLine(line: number): string {
  if (line === 0) return 'PK';
  return line > 0 ? `+${line}` : `−${Math.abs(line)}`;
}

export function formatOdds(price: number | null | undefined): string | null {
  if (price == null || !Number.isFinite(price)) return null;
  return price > 0 ? `+${price}` : `−${Math.abs(price)}`;
}

export function matchupLabel(bet: Pick<Bet, 'awayAbbr' | 'homeAbbr'>): string {
  return `${bet.awayAbbr} @ ${bet.homeAbbr}`;
}

export function betTitle(bet: Pick<Bet, 'market' | 'side' | 'line' | 'player' | 'awayTeam' | 'homeTeam'>): string {
  const team = bet.side === 'home' ? bet.homeTeam : bet.awayTeam;
  if (bet.market === 'h2h') return `${team} ML`;
  if (bet.market === 'spreads') return bet.line == null ? team : `${team} ${formatLine(bet.line)}`;
  const direction = bet.side === 'under' ? 'Under' : 'Over';
  const number = bet.line ?? '';
  return bet.player ? `${bet.player} ${direction.charAt(0)}${number}` : `${direction} ${number}`.trim();
}

export function marketName(market: string): string {
  if (market === 'h2h') return 'Moneyline';
  if (market === 'spreads') return 'Spread';
  if (market === 'totals') return 'Total';
  return market
    .replace(/^player_/, '')
    .replace(/_/g, ' ')
    .replace(/^\w/, (letter) => letter.toUpperCase());
}

/** Picks on one game sit together, in the order the games were first saved. */
export function groupByGame(picks: SavedPick[]): SavedPick[] {
  const games = new Map<string, SavedPick[]>();
  picks.forEach((pick) => games.set(gameKey(pick), [...(games.get(gameKey(pick)) ?? []), pick]));
  return [...games.values()].flat();
}
