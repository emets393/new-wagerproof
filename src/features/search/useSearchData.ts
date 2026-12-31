import { useMemo } from 'react';
import { useQueries, useQuery } from '@tanstack/react-query';
import { useAdminMode } from '@/contexts/AdminModeContext';
import { useRevenueCat } from '@/contexts/RevenueCatContext';
import { gamesFeedQuery } from '@/features/games/hooks/useGamesFeed';
import { isSportInSeason } from '@/features/games/sportSeasons';
import { GAMES_SPORTS } from '@/features/games/types';
import { useNflPropMatchupsPages } from '@/features/nflTools/propMatchups/hooks';
import { useOutliersTrendsMulti } from '@/features/outliers/hooks/useOutliersTrends';
import { OUTLIERS_TRENDS_SPORTS } from '@/features/outliers/types';
import { nbaCandidate, nbaSlateQuery } from '@/features/picks/picksData';
import { mlbCandidate } from '@/features/props/mlbCandidate';
import { nflCandidate } from '@/features/props/NflPlayerPane';
import { tierRestricted } from '@/features/tieredPaywall/access';
import { useAccessControl } from '@/hooks/useAccessControl';
import { useAgentEntitlements } from '@/hooks/useAgentEntitlements';
import { useAgentLeaderboard, useUserAgents } from '@/hooks/useAgents';
import { useAllPlayerProps } from '@/hooks/useAllPlayerProps';
import { useFollowedAgentsDetailed } from '@/hooks/useFollowedAgents';
import { useTodaysMatchupGames } from '@/hooks/useTodaysMatchupGames';
import type { Sport } from '@/types/agent';
import { indexLines } from './searchIndex';

export interface SearchAgent {
  id: string; name: string; color: string; spriteIndex: number | null; sports: Sport[]; rank?: number; owned: boolean; followed: boolean;
  wins: number; losses: number; pushes: number;
}

const NONE: never[] = [];
const record = (stats: { wins: number; losses: number; pushes: number } | null | undefined) => ({ wins: stats?.wins ?? 0, losses: stats?.losses ?? 0, pushes: stats?.pushes ?? 0 });

/** Everything Search looks through. Each board downloads only once a search or browse needs it. */
export function useSearchData({ games: wantGames, props: wantProps, agents: wantAgents, outliers: wantOutliers }: Record<'games' | 'props' | 'agents' | 'outliers', boolean>) {
  const { adminModeEnabled } = useAdminMode();
  const { subscriptionTier, isTieredCustomer } = useRevenueCat();
  const { hasAccess } = useAccessControl();
  const { canViewAgentPicks: canSeeAgents } = useAgentEntitlements();
  const canSeeProps = hasAccess && !tierRestricted(subscriptionTier, isTieredCustomer, 'premium');

  const needGames = wantGames || wantProps;
  const feeds = useQueries({ queries: GAMES_SPORTS.map((sport) => ({ ...gamesFeedQuery(sport, adminModeEnabled), enabled: needGames && isSportInSeason(sport) })) });
  const feedStamp = feeds.map((feed) => feed.dataUpdatedAt).join(',');
  // eslint-disable-next-line react-hooks/exhaustive-deps -- useQueries returns a new array each render
  const games = useMemo(() => feeds.flatMap((feed) => feed.data?.games ?? []), [feedStamp]);

  const props = wantProps && canSeeProps;
  const nba = useQuery({ ...nbaSlateQuery, enabled: props && isSportInSeason('nba') });
  const nfl = useNflPropMatchupsPages(undefined, props && isSportInSeason('nfl'));
  const mlbOn = props && isSportInSeason('mlb');
  const mlbGames = useTodaysMatchupGames(mlbOn).data ?? NONE;
  const mlb = useAllPlayerProps(mlbGames, mlbOn);
  const mlbStamp = [...mlb.propsByGamePk].map(([pk, rows]) => `${pk}:${rows.length}`).join('|');
  const lines = useMemo(() => indexLines([
    ...(nba.data?.rows ?? []).flatMap((row) => nbaCandidate(row, nba.data!.defs) ?? []),
    ...(nfl.data ?? []).flatMap((page) => page.markets.flatMap((market) => nflCandidate(page, market.key) ?? [])),
    ...mlbGames.flatMap((game) => (mlb.propsByGamePk.get(game.game_pk) ?? []).flatMap((row) => mlbCandidate(row, game) ?? [])),
    // eslint-disable-next-line react-hooks/exhaustive-deps -- the stamp replaces an unstable Map
  ], games), [nba.data, nfl.data, mlbGames, mlbStamp, games]);

  const agentsOn = wantAgents && canSeeAgents;
  const owned = useUserAgents();
  const followed = useFollowedAgentsDetailed({ enabled: agentsOn });
  const leaders = useAgentLeaderboard(undefined, 'overall', false, 'all_time');
  const agents = useMemo<SearchAgent[]>(() => {
    if (!canSeeAgents) return [];
    const ranks = new Map((leaders.data ?? []).map((entry, index) => [entry.avatar_id, index + 1]));
    const follows = new Set((followed.data ?? []).map((agent) => agent.avatar_id));
    const all: SearchAgent[] = [
      ...(owned.data ?? []).map((agent) => ({ id: agent.id, name: agent.name, color: agent.avatar_color, spriteIndex: agent.sprite_index ?? null, sports: agent.preferred_sports ?? [], owned: true, followed: false, ...record(agent.performance) })),
      ...(followed.data ?? []).map((agent) => ({ id: agent.avatar_id, name: agent.name, color: agent.avatar_color, spriteIndex: agent.sprite_index, sports: agent.preferred_sports ?? [], owned: false, followed: true, ...record(agent.performance) })),
      ...(leaders.data ?? []).map((entry) => ({ id: entry.avatar_id, name: entry.name, color: entry.avatar_color, spriteIndex: entry.sprite_index, sports: entry.preferred_sports ?? [], owned: false, followed: follows.has(entry.avatar_id), ...record(entry) })),
    ];
    return [...new Map([...all].reverse().map((agent) => [agent.id, { ...agent, rank: ranks.get(agent.id) }])).values()].reverse();
  }, [canSeeAgents, owned.data, followed.data, leaders.data]);

  const trends = useOutliersTrendsMulti(wantOutliers && canSeeProps ? OUTLIERS_TRENDS_SPORTS : NONE);

  return {
    games, lines, agents, trends, canSeeProps, canSeeAgents,
    loading: {
      games: feeds.some((feed) => feed.isLoading),
      props: nba.isLoading || nfl.isLoading || mlb.isLoading,
      agents: leaders.isLoading || owned.isLoading,
      outliers: trends.isLoading,
    },
    failed: [
      ...(feeds.some((feed) => feed.isError && !feed.data) ? ['some games'] : []),
      ...(nba.isError || nfl.isError ? ['player lines'] : []),
      ...(leaders.isError ? ['agents'] : []),
      ...(trends.isError ? ['outliers'] : []),
    ],
    refetch: () => {
      feeds.forEach((feed) => { if (feed.isError) void feed.refetch(); });
      if (nba.isError) void nba.refetch();
      if (nfl.isError) void nfl.refetch();
      if (leaders.isError) void leaders.refetch();
      if (trends.isError) trends.refetch();
    },
  };
}
