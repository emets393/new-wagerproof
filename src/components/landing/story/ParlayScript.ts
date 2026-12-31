import { FEED, FEED_STOPS } from './FeedData';
import { parseOdds, formatAmerican, formatMoney } from '@/lib/parlay-math.js';

// All prices are examples. Each column quotes the same market and line.
// The Watchlist handoff passes the picks, not a wager or guaranteed price.
export interface ParlayView {
  saved: boolean[];
  stop: number;
  book: number;
  open: boolean;
  target?: number;
  adjust?: boolean;
  slide?: boolean;
  press?: boolean;
  exit?: boolean;
}
const legs = FEED_STOPS.map((i) => FEED[i]);
const bookList = [
  {
    id: 'fanduel',
    name: 'FanDuel',
    prices: legs.map((p) => Number(p.odds.replace('−', '-'))),
    tint: '#12376c',
    base: '#0c1c34',
    ink: '#75bdff',
    accent: '#118fff',
  },
  {
    id: 'draftkings',
    name: 'DraftKings',
    prices: [-105, -120, 105],
    tint: '#153a2a',
    base: '#0d1e18',
    ink: '#6de79e',
    accent: '#ff872e',
  },
  {
    id: 'williamhill_us',
    name: 'Caesars',
    prices: [-115, -120, 120],
    tint: '#22403c',
    base: '#102321',
    ink: '#efcf83',
    accent: '#e6b454',
  },
  {
    id: 'fanatics',
    name: 'Fanatics',
    prices: [-108, -118, 110],
    tint: '#522027',
    base: '#270f18',
    ink: '#ff9398',
    accent: '#ff3f50',
  },
];
const money = (n: number) => formatMoney(n).replace(/\.00$/, '');
const price = (v: number) => formatAmerican(v).replace('-', '−');
const decimals = bookList.map((b) => b.prices.map((n) => parseOdds(n, 'american').decimal));
const top = legs.map((_, i) => Math.max(...decimals.map((d) => d[i])));
const stops = [1, 2, 5, 10, 15, 20, 25, 30, 40, 50, 75, 100, 150, 200, 250, 300, 400, 500, 750, 1000];
const start: ParlayView = { saved: [false, false, false], stop: 3, book: 0, open: false };
const ready = { ...start, saved: [true, true, true] };
const full = { ...ready, stop: 11 };
const timeline: (ParlayView & { ms: number })[] = [
  { ms: 450, ...start },
  ...legs.flatMap((_, i) => {
    const before = legs.map((_, j) => j < i),
      after = legs.map((_, j) => j <= i);
    return [
      { ms: 135, ...start, saved: before, target: i },
      { ms: 455, ...start, saved: before, target: i, slide: true },
      { ms: 340, ...start, saved: after },
    ];
  }),
  { ms: 390, ...ready },
  ...[4, 5, 6, 7, 8, 9, 10, 11].map((stop) => ({ ms: 115, ...ready, stop, adjust: true })),
  { ms: 1320, ...full },
  { ms: 380, ...full, press: true },
  { ms: 2790, ...full, open: true },
  { ms: 380, ...full, open: true, exit: true },
];

export type Book = (typeof bookList)[number];
export const sportsbookLogo = (book: Book) => '/sportsbooks/' + book.id + '.png';
export function parlayQuotes(saved: boolean[]) {
  return decimals.map((ds) => ds.reduce((r, d, j) => (saved[j] ? r * d : r), 1));
}
export { legs, bookList, money, price, decimals, top, stops, full, timeline };
