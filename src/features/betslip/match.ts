import type { BetslipLinkRow, BetslipSelection, BetslipTarget } from './types';
import { BOOK_ORDER, isLaunchBook } from './types';

const HALF = /\b(1h|h1|f5|first half)\b/i;

export function hidesBetslipButton(input: {
  betType?: string | null;
  period?: string | null;
  selection?: string | null;
  label?: string | null;
}): boolean {
  const betType = (input.betType || '').toLowerCase().replace(/_/g, ' ');
  if (betType === 'team total' || betType === 'team_total') return true;
  const period = (input.period || '').toLowerCase();
  if (period && !['', 'full'].includes(period)) return true;
  const text = `${input.selection || ''} ${input.label || ''}`;
  return HALF.test(text);
}

export function marketFromBetType(betType: string): string | null {
  const kind = betType.toLowerCase().replace(/_/g, ' ');
  if (kind === 'spread' || kind === 'run line' || kind === 'runline') return 'spreads';
  if (kind === 'moneyline' || kind === 'ml') return 'h2h';
  if (kind === 'total') return 'totals';
  if (kind === 'prop') return null;
  return null;
}

export function selectionFromPick(input: {
  betType: string;
  selection: string;
  homeTeam?: string | null;
  awayTeam?: string | null;
}): BetslipSelection | null {
  const text = input.selection.replace(/−/g, '-').trim();
  const lower = text.toLowerCase();
  const kind = input.betType.toLowerCase();
  if (kind === 'total' || kind === 'prop') {
    if (lower.startsWith('over') || lower.includes(' over')) return 'over';
    if (lower.startsWith('under') || lower.includes(' under')) return 'under';
    if (kind === 'prop' && (lower === 'yes' || lower.includes('anytime'))) return 'over';
    if (kind === 'prop' && lower === 'no') return 'under';
    return null;
  }
  const home = (input.homeTeam || '').trim();
  const away = (input.awayTeam || '').trim();
  const mentions = (team: string) => team.length > 0 && lower.includes(team.toLowerCase());
  const homeHit = mentions(home);
  const awayHit = mentions(away);
  if (homeHit !== awayHit) return homeHit ? 'home' : 'away';
  if (lower.includes('home')) return 'home';
  if (lower.includes('away')) return 'away';
  return null;
}

export function editorTarget(input: {
  sport: string;
  gameId: string;
  selectedBetType: string;
}): { market: string; selection: BetslipSelection } | null {
  const first = input.selectedBetType.split(',')[0]?.trim().toLowerCase() || '';
  if (first === 'spread_away' || first === 'spread') return { market: 'spreads', selection: 'away' };
  if (first === 'spread_home') return { market: 'spreads', selection: 'home' };
  if (first === 'ml_away' || first === 'moneyline') return { market: 'h2h', selection: 'away' };
  if (first === 'ml_home') return { market: 'h2h', selection: 'home' };
  if (first === 'over' || first === 'over_under') return { market: 'totals', selection: 'over' };
  if (first === 'under') return { market: 'totals', selection: 'under' };
  return null;
}

function samePlayer(rowPlayer: string, wanted?: string): boolean {
  const left = rowPlayer.trim().toLowerCase();
  const right = (wanted || '').trim().toLowerCase();
  if (!right) return left === '';
  return left === right;
}

export function rowsForTarget(rows: BetslipLinkRow[], target: BetslipTarget): BetslipLinkRow[] {
  if (hidesBetslipButton({ selection: target.label, label: target.label })) return [];
  const player = target.player?.trim() || '';
  return rows.filter((row) => {
    if (!isLaunchBook(row.bookmaker_key)) return false;
    if (!row.link || row.link.includes('{')) return false;
    if (row.market !== target.market) return false;
    if (row.selection !== target.selection) return false;
    return samePlayer(row.player || '', player);
  });
}

export function orderedBooks(rows: BetslipLinkRow[], preferred: Set<string> = new Set()): BetslipLinkRow[] {
  const rank = (key: string) => {
    const launch = BOOK_ORDER.indexOf(key as (typeof BOOK_ORDER)[number]);
    const pref = preferred.size === 0 || preferred.has(key) ? 0 : 1;
    return pref * 10 + (launch === -1 ? 9 : launch);
  };
  return [...rows].sort((a, b) => rank(a.bookmaker_key) - rank(b.bookmaker_key));
}

export function formatPoint(market: string, selection: string, point: number | null): string | null {
  if (point == null || market === 'h2h') return null;
  if (market === 'spreads') {
    const signed = point > 0 ? `+${point}` : `${point}`;
    return signed;
  }
  const side = selection === 'under' ? 'U' : 'O';
  return `${side} ${point}`;
}

export function formatPrice(price: number | null): string | null {
  if (price == null) return null;
  return price > 0 ? `+${price}` : `${price}`;
}

export function buttonLabel(row: BetslipLinkRow): string {
  const point = formatPoint(row.market, row.selection, row.point);
  const price = formatPrice(row.price);
  return [bookTitleSafe(row), point, price ? `(${price})` : null].filter(Boolean).join(' ');
}

function bookTitleSafe(row: BetslipLinkRow): string {
  return row.bookmaker_key === 'williamhill_us' ? 'Caesars' : row.bookmaker_title || row.bookmaker_key;
}
