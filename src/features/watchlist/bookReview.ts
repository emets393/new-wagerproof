import type { BetslipLinkRow, LaunchBook } from '@/features/betslip/types';
import { betslipUrl } from '@/features/betslip/parlayUrl';
import { gameKey, hasStarted, normalizeName, type SavedPick } from './bet';

/** Links are captured hourly, so a price older than this missed a refresh. */
export const STALE_AFTER_MS = 90 * 60_000;

export type LegStatus = 'exact' | 'changed' | 'omitted';

export interface ReviewLeg {
  pick: SavedPick;
  status: LegStatus;
  /** The book's current selection. Null when omitted. */
  row: BetslipLinkRow | null;
  /** Same line, different price from the one saved. */
  priceMoved: boolean;
  stale: boolean;
  reason: string | null;
}

export interface BookReview {
  book: LaunchBook;
  legs: ReviewLeg[];
  available: number;
  changes: number;
  omissions: number;
  /** One link holding every available selection, or null if the book can't take them together. */
  url: string | null;
}

export type RowsByGame = Map<string, BetslipLinkRow[]>;

function rowForPick(rows: BetslipLinkRow[], book: LaunchBook, pick: SavedPick): BetslipLinkRow | null {
  const player = normalizeName(pick.player ?? '');
  const matches = rows.filter((row) =>
    row.bookmaker_key === book
    && row.market === pick.market
    && row.selection === pick.side
    && normalizeName(row.player || '') === player
    && Boolean(row.link)
    && !row.link.includes('{'));
  if (pick.market === 'h2h') return matches[0] ?? null;
  const priced = matches.filter((row) => row.point != null);
  if (pick.line == null) return null;
  // Closest number wins when a book lists several; it is still labelled a change.
  return [...priced].sort((a, b) =>
    Math.abs(Number(a.point) - pick.line!) - Math.abs(Number(b.point) - pick.line!))[0] ?? null;
}

export function reviewBook(book: LaunchBook, picks: SavedPick[], rowsByGame: RowsByGame, now = new Date()): BookReview {
  const legs = picks.map((pick): ReviewLeg => {
    const omitted = (reason: string): ReviewLeg =>
      ({ pick, status: 'omitted', row: null, priceMoved: false, stale: false, reason });
    if (hasStarted(pick, now)) return omitted('Game started');
    const row = rowForPick(rowsByGame.get(gameKey(pick)) ?? [], book, pick);
    if (!row) return omitted('Market unavailable');
    const exact = pick.market === 'h2h' || Number(row.point) === pick.line;
    const checked = row.updated_at ? Date.parse(row.updated_at) : Number.NaN;
    return {
      pick,
      status: exact ? 'exact' : 'changed',
      row,
      priceMoved: exact && pick.price != null && row.price != null && row.price !== pick.price,
      stale: !Number.isFinite(checked) || now.getTime() - checked > STALE_AFTER_MS,
      reason: null,
    };
  });
  const included = legs.flatMap((leg) => (leg.row ? [leg.row] : []));
  return {
    book,
    legs,
    available: included.length,
    changes: legs.filter((leg) => leg.status === 'changed' || leg.priceMoved).length,
    omissions: legs.filter((leg) => leg.status === 'omitted').length,
    url: included.length ? betslipUrl(book, included) : null,
  };
}

/** Changes whenever anything the user approved changes, so an old tick can't cover a new line. */
export function reviewSignature(review: BookReview): string {
  return [review.book, ...review.legs.map((leg) =>
    `${leg.pick.id}=${leg.status}:${leg.row?.point ?? ''}:${leg.row?.price ?? ''}:${leg.row?.sid ?? ''}`)].join('~');
}
