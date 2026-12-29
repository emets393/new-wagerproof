export const BETSLIP_SPORTS = ['nfl', 'cfb', 'nba', 'ncaab', 'mlb'] as const;
export type BetslipSport = (typeof BETSLIP_SPORTS)[number];

export const LAUNCH_BOOKS = ['draftkings', 'fanduel', 'williamhill_us', 'fanatics'] as const;
export type LaunchBook = (typeof LAUNCH_BOOKS)[number];

export const BOOK_ORDER: LaunchBook[] = ['draftkings', 'fanduel', 'williamhill_us', 'fanatics'];

export const BOOK_TITLES: Record<LaunchBook, string> = {
  draftkings: 'DraftKings',
  fanduel: 'FanDuel',
  williamhill_us: 'Caesars',
  fanatics: 'Fanatics',
};

export type BetslipMarket = 'h2h' | 'spreads' | 'totals' | string;
export type BetslipSelection = 'home' | 'away' | 'over' | 'under';

export interface BetslipLinkRow {
  bookmaker_key: string;
  bookmaker_title: string;
  market: string;
  selection: string;
  player: string;
  point: number | null;
  price: number | null;
  link: string;
  sid: string;
  event_link: string | null;
  updated_at: string | null;
}

export interface BetslipTarget {
  sport: BetslipSport;
  gameId: string;
  market: string;
  selection: BetslipSelection;
  player?: string;
  /** Free text used only to suppress 1H / team-total buttons. */
  label?: string;
}

export function isBetslipSport(value: string): value is BetslipSport {
  return (BETSLIP_SPORTS as readonly string[]).includes(value);
}

export function isLaunchBook(value: string): value is LaunchBook {
  return (LAUNCH_BOOKS as readonly string[]).includes(value);
}

export function bookTitle(key: string, fallback?: string | null): string {
  if (isLaunchBook(key)) return BOOK_TITLES[key];
  return fallback || key;
}
