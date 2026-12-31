import { useEffect, useMemo, useState } from 'react';
import { useQueries, useQuery } from '@tanstack/react-query';
import { useAdminMode } from '@/contexts/AdminModeContext';
import { useAuth } from '@/contexts/AuthContext';
import { useRevenueCat } from '@/contexts/RevenueCatContext';
import { gamesFeedQuery } from '@/features/games/hooks/useGamesFeed';
import { isSportInSeason } from '@/features/games/sportSeasons';
import { GAMES_SPORTS, type GamesSport } from '@/features/games/types';
import { tierRestricted } from '@/features/tieredPaywall/access';
import { useAccessControl } from '@/hooks/useAccessControl';
import { useAgentEntitlements } from '@/hooks/useAgentEntitlements';
import { useAgentLeaderboard, useUserAgents } from '@/hooks/useAgents';
import { useFollowedAgentsDetailed } from '@/hooks/useFollowedAgents';
import type { AgentPerformance } from '@/types/agent';
import { etDate } from '@/features/watchlist/bet';
import { buildPicks, withPrices, type AgentTicket, type PickAgent } from './buildPicks';
import { fetchAgentTickets, fetchBookRows, fetchNflProps, nbaCandidate, nbaSlateQuery } from './picksData';

const FIVE_MINUTES = 5 * 60_000;
const NO_TICKETS: AgentTicket[] = [];

const history = (performance: AgentPerformance | null | undefined) => (performance ? {
  wins: performance.wins, losses: performance.losses, pushes: performance.pushes,
  netUnits: performance.net_units, streak: performance.current_streak,
} : {});

/**
 * Everything behind the Picks list. Each source loads on its own, so one failed
 * league or a slow props board never blanks the rest.
 */
export function usePicksFeed() {
  const { user } = useAuth();
  const { adminModeEnabled } = useAdminMode();
  const { subscriptionTier, isTieredCustomer } = useRevenueCat();
  const { hasAccess } = useAccessControl();
  const { canViewAgentPicks } = useAgentEntitlements();
  // Same boundaries as /props (premium) and agent picks (pro).
  const canSeeProps = hasAccess && !tierRestricted(subscriptionTier, isTieredCustomer, 'premium');

  const [now, setNow] = useState(() => new Date());
  useEffect(() => {
    const timer = window.setInterval(() => setNow(new Date()), 60_000);
    return () => window.clearInterval(timer);
  }, []);

  const sports = useMemo(() => GAMES_SPORTS.filter((sport) => isSportInSeason(sport)), []);
  const feeds = useQueries({ queries: sports.map((sport) => gamesFeedQuery(sport, adminModeEnabled)) });

  const nbaProps = useQuery({
    ...nbaSlateQuery,
    enabled: canSeeProps && sports.includes('nba'),
  });
  const nflProps = useQuery({
    queryKey: ['picks', 'props', 'nfl'], queryFn: fetchNflProps, staleTime: FIVE_MINUTES,
    enabled: canSeeProps && sports.includes('nfl'),
  });

  const { data: owned } = useUserAgents();
  const { data: followed } = useFollowedAgentsDetailed({ enabled: canViewAgentPicks });
  const { data: leaders } = useAgentLeaderboard(undefined, 'overall', false, 'all_time');
  const agents = useMemo<PickAgent[]>(() => {
    const ranks = new Map((leaders ?? []).map((entry, index) => [entry.avatar_id, index + 1]));
    const mine = (owned ?? []).map((agent) => ({
      id: agent.id, name: agent.name, color: agent.avatar_color, spriteIndex: agent.sprite_index ?? null, owned: true, rank: ranks.get(agent.id), ...history(agent.performance),
    }));
    const mineIds = new Set(mine.map((agent) => agent.id));
    return [
      ...mine,
      ...(followed ?? []).filter((agent) => !mineIds.has(agent.avatar_id)).map((agent) => ({
        id: agent.avatar_id, name: agent.name, color: agent.avatar_color, spriteIndex: agent.sprite_index, owned: false, rank: ranks.get(agent.avatar_id), ...history(agent.performance),
      })),
    ];
  }, [owned, followed, leaders]);
  const agentKey = agents.map((agent) => agent.id).sort().join(',');
  const tickets = useQuery({
    // Under 'agents' so a finished run refreshes the faces with the rest of the agent data.
    queryKey: ['agents', 'open-tickets', user?.id, agentKey],
    queryFn: () => fetchAgentTickets(agents),
    enabled: canViewAgentPicks && agents.length > 0,
    staleTime: 2 * 60_000,
  });

  const feedStamp = feeds.map((feed) => feed.dataUpdatedAt).join(',');
  const games = useMemo(
    () => feeds.flatMap((feed) => feed.data?.games ?? []),
    // useQueries returns a new array each render; the stamp is what actually changes.
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [feedStamp],
  );
  const unpriced = useMemo(() => {
    // Rebuild agent identity from the live list so a recolor shows without a refetch.
    const byId = new Map(agents.map((agent) => [agent.id, agent]));
    const current = canViewAgentPicks
      ? (tickets.data ?? []).flatMap((ticket) => {
        const agent = byId.get(ticket.agent.id);
        return agent ? [{ ...ticket, agent }] : [];
      })
      : [];
    const nba = (nbaProps.data?.rows ?? []).flatMap((row) => nbaCandidate(row, nbaProps.data!.defs) ?? []);
    const props = canSeeProps ? [...nba, ...(nflProps.data ?? [])] : [];
    return buildPicks({ games, props, tickets: current, now });
  }, [games, nbaProps.data, nflProps.data, tickets.data, agents, canViewAgentPicks, canSeeProps, now]);

  const wanted = useMemo(() => {
    const bySport = new Map<GamesSport, { ids: Set<string>; markets: Set<string> }>();
    unpriced.filter((pick) => pick.savable).forEach((pick) => {
      const entry = bySport.get(pick.sport) ?? { ids: new Set<string>(), markets: new Set<string>() };
      entry.ids.add(pick.gameId);
      entry.markets.add(pick.market);
      bySport.set(pick.sport, entry);
    });
    return [...bySport].map(([sport, entry]) => ({ sport, ids: [...entry.ids].sort(), markets: [...entry.markets].sort() }));
  }, [unpriced]);
  const prices = useQueries({
    queries: wanted.map(({ sport, ids, markets }) => ({
      queryKey: ['picks', 'prices', sport, ids.join(','), markets.join(',')],
      queryFn: () => fetchBookRows(sport, ids, markets),
      staleTime: FIVE_MINUTES,
    })),
  });
  const priceStamp = prices.map((query) => query.dataUpdatedAt).join(',');
  const picks = useMemo(
    () => withPrices(unpriced, prices.flatMap((query) => query.data ?? [])),
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [unpriced, priceStamp],
  );

  const failed = [
    ...sports.filter((_, index) => feeds[index].isError && !feeds[index].data).map((sport) => sport.toUpperCase()),
    ...(nbaProps.isError || nflProps.isError ? ['Player props'] : []),
    ...(tickets.isError ? ['Agent picks'] : []),
  ];
  const refetch = () => {
    feeds.forEach((feed) => { if (feed.isError) void feed.refetch(); });
    if (nbaProps.isError) void nbaProps.refetch();
    if (nflProps.isError) void nflProps.refetch();
    if (tickets.isError) void tickets.refetch();
  };

  const ownActive = (owned ?? []).filter((agent) => agent.is_active);
  const today = etDate(now);
  const ranToday = (stamp: string | null) => Boolean(stamp) && etDate(new Date(stamp!)) === today;
  return {
    picks,
    games,
    agents,
    /** How many of the viewer's active agents have reviewed today's board. */
    checked: {
      done: ownActive.filter((agent) => ranToday(agent.last_generated_at) || ranToday(agent.last_auto_generated_at)).length,
      total: ownActive.length,
    },
    tickets: tickets.data ?? NO_TICKETS,
    /** True only until the first league answers. */
    loading: feeds.length > 0 && feeds.every((feed) => feed.isPending),
    pending: feeds.some((feed) => feed.isPending),
    pricesPending: prices.some((query) => query.isPending),
    failed,
    allFailed: feeds.length > 0 && feeds.every((feed) => feed.isError && !feed.data),
    refetch,
    canSeeProps,
    canSeeAgents: canViewAgentPicks,
    now,
  };
}
