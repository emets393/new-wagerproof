import { useCallback, useEffect, useMemo, useState, useSyncExternalStore } from 'react';
import { toast } from 'sonner';
import { useAuth } from '@/contexts/AuthContext';
import { conflictBetween, hasStarted, type Bet, type SavedPick } from './bet';
import { EMPTY_WATCHLIST, toSavedPick, WatchlistStore } from './watchlistStore';

// One store per account for the life of the page, so every bookmark and the
// sidebar count read the same list.
const stores = new Map<string, WatchlistStore>();

// Read through on each call: just touching `localStorage` throws when the browser
// blocks storage, and the store already handles a failed read or write.
const browserStorage = {
  getItem: (key: string) => window.localStorage.getItem(key),
  setItem: (key: string, value: string) => window.localStorage.setItem(key, value),
};

function storeFor(userId: string): WatchlistStore {
  let store = stores.get(userId);
  if (!store) {
    store = new WatchlistStore(userId, browserStorage);
    stores.set(userId, store);
  }
  return store;
}

if (typeof window !== 'undefined') {
  window.addEventListener('storage', (event) => {
    stores.forEach((store) => {
      if (store.ownsKey(event.key)) store.reload();
    });
  });
}

const noSubscription = () => () => undefined;
const emptySnapshot = () => EMPTY_WATCHLIST;

export type SavableBet = Bet & { price: number | null; book: string | null };

export function useWatchlist() {
  const { user, signingOut } = useAuth();
  // Dropping the store during sign-out clears saved picks from the screen
  // before the session finishes closing. The account's saved copy stays put.
  const store = user && !signingOut ? storeFor(user.id) : null;
  const snapshot = useSyncExternalStore(
    store?.subscribe ?? noSubscription,
    store?.getSnapshot ?? emptySnapshot,
    emptySnapshot,
  );
  const [now, setNow] = useState(() => new Date());

  // Games start while the page is open; move their picks to Results on time.
  useEffect(() => {
    const timer = window.setInterval(() => setNow(new Date()), 60_000);
    return () => window.clearInterval(timer);
  }, []);

  const { upcoming, started } = useMemo(() => {
    const byStart = (a: SavedPick, b: SavedPick) =>
      a.gameDate.localeCompare(b.gameDate)
      || (a.startsAt ?? '').localeCompare(b.startsAt ?? '')
      || a.savedAt.localeCompare(b.savedAt);
    const open = snapshot.picks.filter((pick) => !hasStarted(pick, now)).sort(byStart);
    const closed = snapshot.picks.filter((pick) => hasStarted(pick, now)).sort((a, b) => byStart(b, a));
    return { upcoming: open, started: closed };
  }, [snapshot.picks, now]);

  const undo = useCallback(() => store?.undo(), [store]);

  /** Takes a whole saved item: a pick, or a same-game ticket from `sameGameTicket`. */
  const savePick = useCallback((pick: SavedPick) => {
    if (!store) return;
    if (hasStarted(pick)) {
      toast.error('This game has already started.');
      return;
    }
    const { replaced } = store.save(pick);
    if (!store.getSnapshot().persisted) {
      toast.warning('Saved for this visit only. Your browser blocked storage.');
      return;
    }
    toast.success(replaced.length ? `Replaced ${replaced.map((item) => item.title).join(', ')}` : 'Saved to Watchlist', {
      description: pick.title,
      action: { label: 'Undo', onClick: () => store.undo() },
    });
  }, [store]);
  const save = useCallback((bet: SavableBet) => savePick(toSavedPick(bet)), [savePick]);

  const remove = useCallback((pick: Pick<SavedPick, 'id' | 'title'>) => {
    if (!store) return;
    store.remove(pick.id);
    toast('Removed from Watchlist', {
      description: pick.title,
      action: { label: 'Undo', onClick: () => store.undo() },
    });
  }, [store]);

  const removeMany = useCallback((picks: Pick<SavedPick, 'id'>[]) => store?.removeMany(picks.map((pick) => pick.id)), [store]);
  const setExcluded = useCallback((id: string, excluded: boolean) => store?.setExcluded(id, excluded), [store]);

  const conflictFor = useCallback((bet: Bet) => {
    for (const saved of upcoming) {
      const kind = conflictBetween(saved, bet);
      if (kind) return { kind, saved };
    }
    return null;
  }, [upcoming]);

  const ids = useMemo(() => new Set(snapshot.picks.map((pick) => pick.id)), [snapshot.picks]);

  return { upcoming, started, ids, undoState: snapshot.undo, undo, save, savePick, remove, removeMany, setExcluded, conflictFor };
}

export type Watchlist = ReturnType<typeof useWatchlist>;
