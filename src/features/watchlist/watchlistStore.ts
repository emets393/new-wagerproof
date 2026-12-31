import { betId, conflictBetween, type Bet, type SavedPick } from './bet';
import { TICKET_MARKET, validLegs } from './ticket';

/**
 * Saved picks for one account, kept in this browser only. Matches the native
 * apps, which also keep the Watchlist on the device under the signed-in user.
 */
export const storageKey = (userId: string) => `wagerproof:watchlist:v1:${userId}`;

export interface UndoState {
  label: string;
  before: SavedPick[];
}

export interface WatchlistSnapshot {
  picks: SavedPick[];
  undo: UndoState | null;
  /** False when the browser refused the write, so the UI can say so. */
  persisted: boolean;
}

export const EMPTY_WATCHLIST: WatchlistSnapshot = { picks: [], undo: null, persisted: true };

const MARKET_SIDES = new Set(['home', 'away', 'over', 'under']);
const SPORTS = new Set(['nfl', 'cfb', 'nba', 'ncaab', 'mlb']);

function isSavedPick(value: unknown): value is SavedPick {
  if (!value || typeof value !== 'object') return false;
  const row = value as Record<string, unknown>;
  return typeof row.id === 'string'
    && SPORTS.has(row.sport as string)
    && typeof row.gameId === 'string'
    && typeof row.market === 'string'
    && MARKET_SIDES.has(row.side as string)
    && (row.line === null || typeof row.line === 'number')
    && (row.price === null || typeof row.price === 'number')
    && typeof row.title === 'string'
    && typeof row.gameDate === 'string'
    && typeof row.awayTeam === 'string'
    && typeof row.homeTeam === 'string'
    && (row.market === TICKET_MARKET) === (row.ticket !== undefined)
    && (row.ticket === undefined || validLegs((row.ticket as SavedPick['ticket'] | null)?.legs));
}

/** One damaged entry must not cost the user the rest of the list. */
export function parsePicks(raw: string | null): SavedPick[] {
  if (!raw) return [];
  try {
    const parsed: unknown = JSON.parse(raw);
    return Array.isArray(parsed) ? parsed.filter(isSavedPick) : [];
  } catch {
    return [];
  }
}

export function toSavedPick(bet: Bet & { price: number | null; book: string | null }, now = new Date()): SavedPick {
  return {
    id: betId(bet),
    sport: bet.sport,
    gameId: bet.gameId,
    market: bet.market,
    side: bet.side,
    line: bet.line,
    player: bet.player,
    playerId: bet.playerId,
    awayTeam: bet.awayTeam,
    homeTeam: bet.homeTeam,
    awayAbbr: bet.awayAbbr,
    homeAbbr: bet.homeAbbr,
    gameDate: bet.gameDate,
    startsAt: bet.startsAt,
    timeLabel: bet.timeLabel,
    title: bet.title,
    marketLabel: bet.marketLabel,
    awayLogo: bet.awayLogo,
    homeLogo: bet.homeLogo,
    headshot: bet.headshot,
    playerSide: bet.playerSide,
    price: bet.price,
    book: bet.book,
    savedAt: now.toISOString(),
  };
}

export function withPick(picks: SavedPick[], pick: SavedPick): { picks: SavedPick[]; replaced: SavedPick[] } {
  if (picks.some((saved) => saved.id === pick.id)) return { picks, replaced: [] };
  const replaced = picks.filter((saved) => conflictBetween(saved, pick) !== null);
  return { picks: [...picks.filter((saved) => !replaced.includes(saved)), pick], replaced };
}

type Listener = () => void;
type Storage = Pick<globalThis.Storage, 'getItem' | 'setItem'>;

export class WatchlistStore {
  private snapshot: WatchlistSnapshot;
  private listeners = new Set<Listener>();
  private readonly key: string;

  constructor(userId: string, private readonly storage: Storage) {
    this.key = storageKey(userId);
    this.snapshot = { ...EMPTY_WATCHLIST, picks: this.read() };
  }

  getSnapshot = (): WatchlistSnapshot => this.snapshot;

  subscribe = (listener: Listener): (() => void) => {
    this.listeners.add(listener);
    return () => this.listeners.delete(listener);
  };

  save(pick: SavedPick): { replaced: SavedPick[] } {
    const current = this.latest();
    const next = withPick(current, pick);
    if (next.picks !== current) {
      const label = next.replaced.length ? `Replaced ${next.replaced[0].title}` : `Saved ${pick.title}`;
      this.commit(current, next.picks, label);
    }
    return { replaced: next.replaced };
  }

  remove(id: string): void {
    const current = this.latest();
    const removed = current.find((pick) => pick.id === id);
    if (removed) this.commit(current, current.filter((pick) => pick.id !== id), `Removed ${removed.title}`);
  }

  removeMany(ids: string[]): void {
    const current = this.latest();
    const next = current.filter((pick) => !ids.includes(pick.id));
    const count = current.length - next.length;
    if (count) this.commit(current, next, `Removed ${count} pick${count === 1 ? '' : 's'}`);
  }

  /** A tick is cheap to reverse, so it doesn't spend the undo slot. */
  setExcluded(id: string, excluded: boolean): void {
    this.write(this.latest().map((pick) => (pick.id === id ? { ...pick, excluded } : pick)), this.snapshot.undo);
  }

  undo(): void {
    if (this.snapshot.undo) this.write(this.snapshot.undo.before, null);
  }

  /** Another tab wrote this account's list. Its change ends our undo window. */
  reload = (): void => {
    this.snapshot = { picks: this.read(), undo: null, persisted: true };
    this.emit();
  };

  ownsKey(key: string | null): boolean {
    return key === null || key === this.key;
  }

  /** Re-read before every write so a second tab's save is never lost. */
  private latest(): SavedPick[] {
    return this.snapshot.persisted ? this.read() : this.snapshot.picks;
  }

  private read(): SavedPick[] {
    try {
      return parsePicks(this.storage.getItem(this.key));
    } catch {
      return [];
    }
  }

  private commit(before: SavedPick[], after: SavedPick[], label: string): void {
    this.write(after, { label, before });
  }

  private write(picks: SavedPick[], undo: UndoState | null): void {
    let persisted = true;
    try {
      this.storage.setItem(this.key, JSON.stringify(picks));
    } catch {
      persisted = false;
    }
    this.snapshot = { picks, undo, persisted };
    this.emit();
  }

  private emit(): void {
    this.listeners.forEach((listener) => listener());
  }
}
