import { formatOdds, gameKey, type SavedPick } from './bet';

/** The native wager slider's stops. */
export const WAGER_STOPS = [1, 2, 5, 10, 15, 20, 25, 30, 40, 50, 75, 100, 150, 200, 250, 300, 400, 500, 750, 1000];
export const DEFAULT_WAGER = 25;

export interface Estimate {
  count: number;
  sameGame: boolean;
  /** Null when a price is missing or two picks share a game, where multiplying prices would be wrong. */
  decimal: number | null;
}

const toDecimal = (american: number) => (american > 0 ? 1 + american / 100 : 1 + 100 / -american);

export function estimate(picks: SavedPick[]): Estimate {
  const counted = picks.filter((pick) => !pick.excluded && !pick.ticket);
  const sameGame = new Set(counted.map(gameKey)).size < counted.length;
  const prices = counted.flatMap((pick) => (pick.price ? [pick.price] : []));
  return {
    count: counted.length,
    sameGame,
    decimal: !sameGame && counted.length > 0 && prices.length === counted.length
      ? prices.reduce((total, price) => total * toDecimal(price), 1)
      : null,
  };
}

export const americanOdds = (decimal: number) =>
  formatOdds(Math.round(decimal >= 2 ? (decimal - 1) * 100 : -100 / (decimal - 1)));

export function chanceText(decimal: number): string {
  const chance = 1 / decimal;
  if (chance < 0.001) return 'under 0.1%';
  if (chance > 0.99) return 'over 99%';
  return `${(chance * 100).toFixed(chance < 0.1 ? 1 : 0)}%`;
}

export const money = (value: number) => value.toLocaleString('en-US', {
  style: 'currency', currency: 'USD',
  minimumFractionDigits: Number.isInteger(value) || value >= 1000 ? 0 : 2,
  maximumFractionDigits: Number.isInteger(value) || value >= 1000 ? 0 : 2,
});
