import { etDate, gameKey, normalizeName, type Bet, type SavedPick } from './bet';

/**
 * A same-game parlay saved as one Watchlist item. Port of the iOS SameGameTicket.
 * It has no combined price anywhere, because only a sportsbook can quote legs that
 * depend on each other, so it stays out of the estimate and the sportsbook review.
 */
export interface TicketLeg extends Pick<Bet, 'market' | 'side' | 'line' | 'player' | 'playerId' | 'title'> {
  /** This leg's own price when saved. */
  price: number;
}
export interface SameGameTicket {
  legs: TicketLeg[];
  /** Set when every price came from this one sportsbook. */
  book: string | null;
}

export const TICKET_MARKET = 'same_game_parlay';
export const TICKET_TITLE = 'Same Game Parlay';
const TOUCHDOWN = 'player_anytime_td';

type Priced = Bet & { price: number | null };

/** Anything between −100 and +100 is not an American price. */
export const isPrice = (price: unknown): price is number =>
  typeof price === 'number' && Number.isInteger(price) && Math.abs(price) >= 100 && Math.abs(price) <= 1_000_000;

/** Two to four legs that can all win together: one line per question, and never both teams. */
export function validLegs(legs: unknown): legs is TicketLeg[] {
  if (!Array.isArray(legs) || legs.length < 2 || legs.length > 4) return false;
  const markets = new Set<string>();
  let team: string | null = null;
  return (legs as Array<Partial<TicketLeg> | null>).every((leg) => {
    if (!leg || typeof leg.title !== 'string' || !leg.title.trim() || typeof leg.market !== 'string' || !leg.market || !isPrice(leg.price)) return false;
    if (leg.line !== null && !Number.isFinite(leg.line)) return false;
    const player = typeof leg.player === 'string' ? normalizeName(leg.player) : '';
    const key = `${leg.market}|${player}`;
    if (markets.has(key)) return false;
    markets.add(key);
    if (leg.market === 'h2h' || leg.market === 'spreads') {
      if (player || (leg.side !== 'home' && leg.side !== 'away') || (team && team !== leg.side)) return false;
      team = leg.side;
      return (leg.market === 'h2h') === (leg.line === null);
    }
    if (leg.side !== 'over' && leg.side !== 'under') return false;
    if (leg.market === 'totals') return !player && leg.line !== null && leg.line! > 0;
    return player !== '' && (leg.line !== null || leg.market === TOUCHDOWN);
  });
}

/** The exact lines, never the prices, so a price change doesn't make a second copy. */
const ticketId = (bet: Bet, legs: TicketLeg[]) => `${gameKey(bet)}|sgp|${legs
  .map((leg) => [leg.market, normalizeName(leg.player ?? ''), leg.side, leg.line ?? ''].join('/')).sort().join('|')}`;

/** Spelled out in full, because a list of legs has no column to name the stat. */
const legTitle = (leg: Priced) => (leg.player ? `${leg.player} ${leg.side === 'under' ? 'Under' : 'Over'} ${leg.line ?? ''} ${leg.marketLabel.toLowerCase()}`.replace(/\s+/g, ' ') : leg.title);

/** One item to save, or null when these legs aren't one real same-game ticket. */
export function sameGameTicket(legs: Priced[], book: string | null = null, now = new Date()): SavedPick | null {
  const [first] = legs;
  if (!first || !first.gameId.trim() || legs.some((leg) => gameKey(leg) !== gameKey(first))) return null;
  const kept = legs.map((leg) => ({
    market: leg.market, side: leg.side, line: leg.line === 0 ? 0 : leg.line, player: leg.player, playerId: leg.playerId, title: legTitle(leg), price: leg.price!,
  }));
  if (!validLegs(kept)) return null;
  const names = [first.awayTeam, first.homeTeam, first.awayAbbr, first.homeAbbr];
  if (names.some((name) => !name?.trim()) || first.awayAbbr.toLowerCase() === first.homeAbbr.toLowerCase()) return null;
  const startsAt = first.startsAt && Number.isFinite(Date.parse(first.startsAt)) ? first.startsAt : null;
  if (!/^\d{4}-\d{2}-\d{2}$/.test(first.gameDate)) return null;
  // Without a start time there is no telling whether today's game is still pregame.
  if (!startsAt && first.gameDate === etDate(now)) return null;
  return {
    sport: first.sport, gameId: first.gameId, awayTeam: first.awayTeam, homeTeam: first.homeTeam, awayAbbr: first.awayAbbr, homeAbbr: first.homeAbbr,
    gameDate: first.gameDate, startsAt, timeLabel: startsAt ? first.timeLabel : '', awayLogo: first.awayLogo, homeLogo: first.homeLogo,
    id: ticketId(first, kept), market: TICKET_MARKET, side: 'over', line: null, player: null, playerId: null,
    title: TICKET_TITLE, marketLabel: 'Parlay', price: null, book: null, savedAt: now.toISOString(), ticket: { legs: kept, book },
  };
}

/** Each leg as an ordinary pick, for grading and wording. */
export const ticketLegs = (pick: SavedPick): SavedPick[] =>
  (pick.ticket?.legs ?? []).map((leg, index) => ({ ...pick, ...leg, id: `${pick.id}#${index}`, ticket: undefined }));

export const ticketNote = (ticket: SameGameTicket) =>
  `Saved leg prices${ticket.book ? ` at ${ticket.book}` : ''}. No combined quote, so this ticket stays out of the estimate.`;
