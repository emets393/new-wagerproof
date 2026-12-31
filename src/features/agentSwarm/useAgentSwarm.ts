import { useMemo } from 'react';
import { useQueries, useQueryClient } from '@tanstack/react-query';
import type { Sport } from '@/types/agent';
import { fetchSportReport } from './fetchSwarm';
import { SWARM_SPORTS, swarmReport, type SportReport } from './swarm';

const failed = (report: SportReport) => !report.games || report.gameBoard.status === 'unavailable' || report.propBoard.status === 'unavailable';

/** Research for the sports an agent covers. Every profile shares one copy per sport. */
export function useAgentSwarm(sports: Sport[], enabled: boolean) {
  const client = useQueryClient();
  const wanted = SWARM_SPORTS.filter((sport) => sports.includes(sport));
  const queries = useQueries({
    queries: wanted.map((sport) => ({
      queryKey: ['agent-swarm', sport],
      queryFn: async () => {
        const next = await fetchSportReport(sport);
        const shown = client.getQueryData<SportReport>(['agent-swarm', sport]);
        // A failed refresh keeps the research already on screen, which still carries its own time.
        return !next.games && shown?.games ? shown : next;
      },
      // A report with a hole in it is tried again on the next visit.
      staleTime: (query: { state: { data?: SportReport } }) => (query.state.data && failed(query.state.data) ? 0 : 5 * 60_000),
      enabled,
    })),
  });
  const reports = queries.flatMap((query) => (query.data ? [query.data] : []));
  const key = queries.map((query) => query.dataUpdatedAt).join();
  // Partial sets would show counts that jump as each league arrives.
  // eslint-disable-next-line react-hooks/exhaustive-deps
  const report = useMemo(() => (wanted.length && reports.length === wanted.length ? swarmReport(reports) : null), [key, wanted.join()]);
  return {
    report,
    loading: queries.some((query) => query.isFetching),
    reload: () => { queries.forEach((query) => { void query.refetch(); }); },
  };
}
