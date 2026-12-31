import { useCallback, useMemo } from 'react';
import { useLocation, useNavigate, useSearchParams } from 'react-router-dom';
import { DEFAULT_FILTERS, filtersFromParams, type PicksFilters } from './filterPicks';

const PARAM: Record<keyof PicksFilters, string> = { tab: 'tab', sport: 'sport', game: 'game', market: 'market', agree: 'agree', signals: 'signals', query: 'q', sort: 'sort' };

/** Filters and the open pick live in the URL, so refresh, Back and shared links all agree. */
export function usePicksUrl() {
  const [params, setParams] = useSearchParams();
  const navigate = useNavigate();
  const location = useLocation();
  const filters = useMemo(() => filtersFromParams(params), [params]);
  const selectedId = params.get('pick');
  const matchups = params.get('view') === 'matchups';

  const setFilters = useCallback((change: Partial<PicksFilters>) => {
    setParams((previous) => {
      const next = new URLSearchParams(previous);
      (Object.keys(change) as (keyof PicksFilters)[]).forEach((key) => {
        const value = change[key] ?? '';
        if (value === DEFAULT_FILTERS[key]) next.delete(PARAM[key]);
        else next.set(PARAM[key], value);
      });
      next.delete('pick');
      return next;
    }, { replace: true });
  }, [setParams]);

  const setMatchups = useCallback((on: boolean) => {
    setParams((previous) => {
      const next = new URLSearchParams(previous);
      if (on) next.set('view', 'matchups');
      else next.delete('view');
      next.delete('pick');
      // The two views sort by different things, and a market has no meaning in Matchups.
      ['sort', 'market', 'tab', 'agree', 'signals', 'game'].forEach((key) => next.delete(key));
      return next;
    }, { replace: true });
  }, [setParams]);

  const open = useCallback((id: string, replace: boolean) => {
    setParams((previous) => {
      const next = new URLSearchParams(previous);
      next.set('pick', id);
      return next;
    }, { replace, state: replace ? location.state : { fromList: true } });
  }, [location.state, setParams]);

  const close = useCallback(() => {
    // Pop the entry the list pushed. A deep link has no list behind it, so drop the param instead.
    if ((location.state as { fromList?: boolean } | null)?.fromList) {
      navigate(-1);
      return;
    }
    setParams((previous) => {
      const next = new URLSearchParams(previous);
      next.delete('pick');
      return next;
    }, { replace: true });
  }, [location.state, navigate, setParams]);

  return { filters, selectedId, matchups, matchupSort: params.get('msort') ?? 'time', setMatchups, setMatchupSort: (sort: string) => setParams((previous) => {
    const next = new URLSearchParams(previous);
    if (sort === 'time') next.delete('msort');
    else next.set('msort', sort);
    return next;
  }, { replace: true }), setFilters, open, close, search: params.toString() };
}
