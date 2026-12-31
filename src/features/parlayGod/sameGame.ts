import type { GameFeedItem } from '@/features/games/types';
import { quotesForMarket, type SportsbookGameOdds, type SportsbookMarket } from '@/features/games/detail/sportsbooks/quotes';
import type { NbaPropDef, NbaSlateProp } from '@/features/nbaProps/nbaPropsApi';
import { gameBet, impliedProbability, propBets, resolveGame, type FeedPick } from '@/features/picks/buildPicks';
import { nbaCandidate } from '@/features/picks/picksData';
import { formatLine } from '@/features/watchlist/bet';
import { isPrice, sameGameTicket } from '@/features/watchlist/ticket';
import { decimalOdds, gameTickets } from './engine';
import type { ParlayLeg } from './types';

/** One suggested parlay on one game. Nothing here is a sportsbook's combined price. */
export interface SameGameCard {
  legs: Array<{ bet: FeedPick; note: string }>;
  /** Set when one book quoted every leg. */
  book: string | null;
}

/** Only cards the Watchlist would accept, so every card shown can be saved. */
const usable = (card: SameGameCard) => sameGameTicket(card.legs.map((leg) => leg.bet), card.book) !== null;

/** The projected winner, when its price is good value, with the best flagged player line. */
export function nbaSameGame(game: GameFeedItem, rows: NbaSlateProp[], defs: Record<string, NbaPropDef>): SameGameCard[] {
  const chance = game.edges.mlProb;
  if (chance === null) return [];
  const home = chance >= 0.5;
  const price = home ? game.lines.homeML : game.lines.awayML;
  const wins = home ? chance : 1 - chance;
  if (!isPrice(price) || wins <= impliedProbability(price)) return [];
  for (const row of rows) {
    const prop = nbaCandidate(row, defs);
    if (!prop?.side || !resolveGame(prop, [game])) continue;
    const bet = propBets(prop, [game])![prop.side];
    if (!isPrice(bet.price)) continue;
    const card: SameGameCard = {
      legs: [
        { bet: gameBet(game, 'h2h', home ? 'home' : 'away', null, price), note: `Model gives a ${Math.round(wins * 100)}% chance to win` },
        { bet, note: prop.reason ?? 'Backed by an active signal' },
      ],
      book: null,
    };
    return usable(card) ? [card] : [];
  }
  return [];
}

export interface CfbPickRow {
  card_group?: string | null;
  pick_side?: string | null;
  conviction?: string | null;
  has_play?: boolean | null;
  display_only?: boolean | null;
  is_mammoth?: boolean | null;
}

/** The side the model really plays, never a display-only lean. */
function cfbPlay(raw: Record<string, unknown>, rows: CfbPickRow[], group: 'spread' | 'total'): string | null {
  // A capped spread is the model hitting its own limit, not a read on the game.
  if (group === 'spread' && raw.fg_spread_capped) return null;
  const listed = rows.filter((row) => String(row.card_group).toLowerCase() === group);
  const allowed = group === 'spread' ? ['HOME', 'AWAY'] : ['OVER', 'UNDER'];
  const side = listed.length
    ? listed.find((row) => row.has_play !== false && !row.display_only
      && (row.has_play || row.is_mammoth || ['high', 'med', 'low'].includes(String(row.conviction).toLowerCase())))?.pick_side
    : raw[`fg_${group}_pick`];
  const found = String(side ?? '').trim().toUpperCase();
  return allowed.includes(found) ? found : null;
}

/** The model's spread and total plays, both priced at the same sportsbook. */
export function cfbSameGame(game: GameFeedItem, rows: CfbPickRow[], odds: SportsbookGameOdds | null, preferred: Set<string>): SameGameCard[] {
  const raw = (game.raw ?? {}) as Record<string, unknown>;
  const [spread, total] = [cfbPlay(raw, rows, 'spread'), cfbPlay(raw, rows, 'total')];
  if (!spread || !total || !odds) return [];
  const quotes = (market: SportsbookMarket) => quotesForMarket(odds, market).quotes.filter((quote) => quote.line !== null && isPrice(quote.price));
  const totals = quotes({ kind: 'total', isOver: total === 'OVER' });
  const pairs = quotes({ kind: 'spread', isHome: spread === 'HOME' }).flatMap((first) => {
    const second = totals.find((quote) => quote.bookKey === first.bookKey);
    return second ? [{ first, second, pays: decimalOdds(first.price!) * decimalOdds(second.price!) }] : [];
  }).sort((a, b) => b.pays - a.pays);
  const pair = pairs.find((row) => preferred.has(row.first.bookKey)) ?? pairs[0];
  if (!pair) return [];
  const { first, second } = pair;
  const card: SameGameCard = {
    legs: [
      { bet: gameBet(game, 'spreads', spread === 'HOME' ? 'home' : 'away', first.line, first.price, first.bookKey), note: `Model play at ${formatLine(first.line!)}` },
      { bet: gameBet(game, 'totals', total === 'OVER' ? 'over' : 'under', second.line, second.price, second.bookKey), note: `Model play at ${second.line}` },
    ],
    book: first.bookName,
  };
  return usable(card) ? [card] : [];
}

/** Up to three tickets of three or four player lines, each on a perfect run. */
export function nflSameGame(game: GameFeedItem, pool: ParlayLeg[]): SameGameCard[] {
  return gameTickets(pool, game.id).flatMap((ticket) => {
    const legs = ticket.legs.flatMap((leg) => {
      const prop = leg.prop;
      const bets = prop && propBets({
        sport: 'nfl', gameId: game.id, teams: [game.awayTeam.abbrev, game.homeTeam.abbrev], gameDate: game.gameDate.slice(0, 10), startsAt: null,
        player: prop.player, playerId: prop.playerId, headshot: leg.headshotUrl, playerTeam: leg.teamAbbr, market: leg.marketKey, marketLabel: prop.label,
        line: prop.line, side: null, overPrice: leg.odds, underPrice: leg.odds, values: [], reason: null,
      }, [game]);
      return bets ? [{ bet: bets[prop.over ? 'over' : 'under'], note: leg.evidence }] : [];
    });
    const card: SameGameCard = { legs, book: null };
    return legs.length === ticket.legs.length && usable(card) ? [card] : [];
  });
}
