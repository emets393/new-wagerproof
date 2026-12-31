import { useMemo } from 'react';
import { useQueries } from '@tanstack/react-query';
import { preferredBookKeys } from '@/features/betslip/preferredBooks';
import { BOOK_ORDER } from '@/features/betslip/types';
import type { GamesSport } from '@/features/games/types';
import { fetchBookRows } from '@/features/picks/picksData';
import type { SavedPick } from './bet';
import { reviewBook, type RowsByGame } from './bookReview';
import { useBoundedRefresh } from './useBoundedRefresh';

/** Current prices for the ticked picks at each launch book. Watchlist and Books share one cached read. */
export function useBookReviews(picks: SavedPick[]) {
  const wanted = useMemo(() => {
    const bySport = new Map<GamesSport, { ids: Set<string>; markets: Set<string> }>();
    picks.forEach((pick) => {
      const entry = bySport.get(pick.sport) ?? { ids: new Set<string>(), markets: new Set<string>() };
      entry.ids.add(pick.gameId);
      entry.markets.add(pick.market);
      bySport.set(pick.sport, entry);
    });
    return [...bySport].map(([sport, entry]) => ({ sport, ids: [...entry.ids].sort(), markets: [...entry.markets].sort() }));
  }, [picks]);

  const queries = useQueries({
    queries: wanted.map(({ sport, ids, markets }) => ({
      queryKey: ['watchlist', 'books', sport, ids.join(','), markets.join(',')],
      queryFn: () => fetchBookRows(sport, ids, markets),
      staleTime: 60_000,
    })),
  });
  const stamp = queries.map((query) => query.dataUpdatedAt).join(',');
  const rowsByGame = useMemo(() => {
    const map: RowsByGame = new Map();
    queries.flatMap((query) => query.data ?? []).forEach((row) => map.set(row.game, [...(map.get(row.game) ?? []), row]));
    return map;
    // useQueries returns a new array each render; the stamp is what actually changes.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [stamp]);
  const reviews = useMemo(() => BOOK_ORDER.map((book) => reviewBook(book, picks, rowsByGame)), [picks, rowsByGame]);

  const refetch = () => queries.forEach((query) => void query.refetch());
  const anyStale = reviews.some((item) => item.legs.some((leg) => leg.stale && leg.row));
  useBoundedRefresh(refetch, anyStale, picks.map((pick) => pick.id).join(','));

  const preferred = preferredBookKeys();
  const best = [...reviews].sort((a, b) =>
    b.available - a.available || a.changes - b.changes || Number(preferred.has(b.book)) - Number(preferred.has(a.book)))[0];
  return {
    reviews,
    best,
    loading: queries.some((query) => query.isPending),
    fetching: queries.some((query) => query.isFetching),
    // A failed league must never read as "market unavailable".
    failedSports: wanted.filter((_, index) => queries[index]?.isError && !queries[index]?.data).map((item) => item.sport),
    refetch,
  };
}
