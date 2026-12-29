import { useQuery } from '@tanstack/react-query';
import { fetchBetslipLinks, resolveGameIdByPlayer } from './fetchBetslipLinks';

export function useBetslipLinks(sport: string | null | undefined, gameId: string | null | undefined) {
  return useQuery({
    queryKey: ['betslip', sport, gameId],
    queryFn: () => fetchBetslipLinks(String(sport), String(gameId)),
    enabled: Boolean(sport && gameId),
    staleTime: 5 * 60 * 1000,
    refetchOnWindowFocus: true,
  });
}

export function useResolvedBetslipGameId(
  sport: string | null | undefined,
  gameId: string | null | undefined,
  player?: string | null,
) {
  return useQuery({
    queryKey: ['betslip-game', sport, gameId, player],
    queryFn: async () => gameId || (player ? resolveGameIdByPlayer(String(sport), player) : null),
    enabled: Boolean(sport && (gameId || player)),
    staleTime: 5 * 60 * 1000,
  });
}
