import { trackEvent } from '@/lib/mixpanel';
import * as React from 'react';
import { useNavigate, useSearchParams } from 'react-router-dom';
import { useIsDesktopSplit } from '@/components/layout/SplitViewLayout';
import { AnnouncementsBanner } from '@/components/AnnouncementsBanner';
import {
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from '@/components/ui/alert-dialog';
import { AgentsListPanel, type AgentsSegment } from '@/components/agents/split/AgentsListPanel';
import { TicketRelationship } from '@/components/agents/split/AgentPicksSection';
import { AgentDetailPane } from '@/components/agents/split/AgentDetailPane';
import {
  clearActiveGeneration,
  loadActiveGenerations,
  persistActiveGeneration,
  subscribeToActiveGenerations,
  type GenerationByAgent,
} from '@/components/agents/split/generationState';
import { useAgentEntitlements } from '@/hooks/useAgentEntitlements';
import {
  useAgentLeaderboard,
  useDeleteAgent,
  useGenerateAgentPicks,
  useUpdateAgent,
  useUserAgents,
} from '@/hooks/useAgents';
import { useFollowedAgentsDetailed, type FollowedAgentDetailed } from '@/hooks/useFollowedAgents';
import { usePicksFeed } from '@/features/picks/usePicksFeed';
import { openWorkByAgent, pickForTicket } from '@/components/agents/split/agentStatus';
import type {
  LeaderboardSortMode,
  LeaderboardTimeframe,
} from '@/services/agentPerformanceService';
import { Sport } from '@/types/agent';
import { markAgentPicksSeen } from '@/utils/agentPicksSeen';

const NO_FOLLOWS: FollowedAgentDetailed[] = [];

/**
 * /agents — split view. Left: My agents / Top agents / Following / Top picks
 * with filter pills. Right: unified AgentDetailPane (owner + public). Selection
 * segment and open ticket live in the URL (?selected, ?tab, ?ticket) so legacy
 * /agents/:id links redirect in cleanly and mobile back works.
 */
export default function Agents() {
  const navigate = useNavigate();
  const [searchParams, setSearchParams] = useSearchParams();
  const isDesktop = useIsDesktopSplit();

  const selectedId = searchParams.get('selected');
  const tabParam = searchParams.get('tab');
  const ticketId = searchParams.get('ticket');
  const detailRef = React.useRef<HTMLDivElement>(null);

  const [sportFilter, setSportFilter] = React.useState<Sport | 'all'>('all');
  const [sortMode, setSortMode] = React.useState<LeaderboardSortMode>('overall');
  const [excludeUnder10Picks, setExcludeUnder10Picks] = React.useState(false);
  const [timeframe, setTimeframe] = React.useState<LeaderboardTimeframe>('all_time');
  const [togglePendingId, setTogglePendingId] = React.useState<string | null>(null);
  const [pendingDeleteId, setPendingDeleteId] = React.useState<string | null>(null);
  // Lifted per-agent generation state: the polling promise runs up to 5 min,
  // so it must survive switching selection (see generationState.ts).
  const [generationByAgent, setGenerationByAgent] = React.useState<GenerationByAgent>(loadActiveGenerations);

  const { data: agents, isLoading: agentsLoading, error: agentsError, refetch: refetchAgents } = useUserAgents();
  const followedQuery = useFollowedAgentsDetailed();
  const followedAgents = followedQuery.data ?? NO_FOLLOWS;
  const {
    data: leaderboard,
    isLoading: leaderboardLoading,
    error: leaderboardError,
    refetch: refetchLeaderboard,
  } = useAgentLeaderboard(
    sportFilter === 'all' ? undefined : sportFilter,
    sortMode,
    excludeUnder10Picks,
    timeframe
  );
  const updateAgentMutation = useUpdateAgent();
  const deleteAgentMutation = useDeleteAgent();
  const generateMutation = useGenerateAgentPicks();
  const { canCreateAnotherAgent, isAdmin, maxActiveAgents } = useAgentEntitlements();

  React.useEffect(() => subscribeToActiveGenerations((active) => {
    setGenerationByAgent((previous) => {
      const next = { ...previous };
      for (const [agentId, state] of Object.entries(next)) {
        if (state.status === 'generating' && !active[agentId]) delete next[agentId];
      }
      for (const [agentId, state] of Object.entries(active)) next[agentId] = state;
      return next;
    });
  }), []);

  const totalCount = agents?.length || 0;
  const activeCount = agents?.filter((a) => a.is_active).length || 0;
  const canCreateMore = canCreateAnotherAgent(activeCount, totalCount);
  const followedIdSet = React.useMemo(
    () => new Set(followedAgents.map((f) => f.avatar_id)),
    [followedAgents]
  );

  const { tickets, picks: feedPicks } = usePicksFeed();
  const openWork = React.useMemo(() => openWorkByAgent(tickets, feedPicks), [tickets, feedPicks]);

  // Segment: explicit ?tab wins; else infer from whether the selection is mine,
  // followed, or a leaderboard public agent.
  const isSelectedMine = !!selectedId && !!agents?.some((a) => a.id === selectedId);
  const isSelectedFollowed = !!selectedId && followedIdSet.has(selectedId);
  const segment: AgentsSegment =
    tabParam === 'leaderboard' || tabParam === 'mine' || tabParam === 'following' || tabParam === 'topPicks'
      ? tabParam
      : selectedId && agents && !isSelectedMine
        ? isSelectedFollowed ? 'following' : 'leaderboard'
        : 'mine';

  React.useEffect(() => {
    trackEvent('Agents Section Viewed', { section: segment === 'mine' ? 'myagents' : segment.toLowerCase() });
  }, [segment]);

  const setSegment = (next: AgentsSegment) => {
    setSearchParams(
      (prev) => {
        const params = new URLSearchParams(prev);
        params.set('tab', next);
        return params;
      },
      { replace: true }
    );
  };

  const selectAgent = React.useCallback(
    (id: string | null, options?: { replace?: boolean; tab?: AgentsSegment; ticketId?: string }) => {
      if (id) {
        if (!options?.replace) trackEvent('Agent Profile Opened', { agent_id: id });
        const seen = followedAgents.find((agent) => agent.avatar_id === id) ?? agents?.find((agent) => agent.id === id);
        if (seen) markAgentPicksSeen(id, seen.last_generated_at);
      }
      setSearchParams(
        (prev) => {
          const params = new URLSearchParams(prev);
          if (id) params.set('selected', id);
          else params.delete('selected');
          if (options?.tab) params.set('tab', options.tab);
          if (options?.ticketId) params.set('ticket', options.ticketId);
          else params.delete('ticket');
          return params;
        },
        { replace: options?.replace ?? false }
      );
    },
    [agents, followedAgents, setSearchParams]
  );

  // Desktop auto-select: first of my agents, else leaderboard #1. Never on
  // mobile — deep-linking /agents on a phone must land on the list.
  React.useEffect(() => {
    if (!isDesktop || selectedId) return;
    if (agentsLoading) return;
    const candidate = agents?.[0]?.id ?? leaderboard?.[0]?.avatar_id;
    if (candidate) selectAgent(candidate, { replace: true });
  }, [isDesktop, selectedId, agentsLoading, agents, leaderboard, selectAgent]);

  const handleToggleActive = async (agentId: string, checked: boolean) => {
    if (togglePendingId === agentId || updateAgentMutation.isPending) return;
    setTogglePendingId(agentId);
    try {
      await updateAgentMutation.mutateAsync({
        agentId,
        data: { is_active: checked, auto_generate: checked },
      });
    } finally {
      setTogglePendingId(null);
    }
  };

  const handleGenerate = async (agentId: string) => {
    const initialState = { status: 'generating' as const, error: null, result: null, progress: null };
    setGenerationByAgent((prev) => ({ ...prev, [agentId]: initialState }));
    persistActiveGeneration(agentId, initialState);
    try {
      trackEvent('Manual Generation Tapped', { source: 'agents' });
      const result = await generateMutation.mutateAsync({
        agentId,
        isAdmin,
        onProgress: (progress) => {
          const runningState = { status: 'generating' as const, error: null, result: null, progress };
          setGenerationByAgent((prev) => ({ ...prev, [agentId]: runningState }));
          persistActiveGeneration(agentId, runningState);
        },
      });
      clearActiveGeneration(agentId);
      setGenerationByAgent((prev) => ({
        ...prev,
        [agentId]: { status: 'success', error: null, result, progress: prev[agentId]?.progress ?? null },
      }));
    } catch (err: any) {
      clearActiveGeneration(agentId);
      setGenerationByAgent((prev) => ({
        ...prev,
        [agentId]: { status: 'error', error: err?.message || 'Failed to generate picks.', result: null, progress: prev[agentId]?.progress ?? null },
      }));
    }
  };

  const handleTogglePinned = async (agentId: string, pinned: boolean) => {
    await updateAgentMutation.mutateAsync({
      agentId,
      data: { is_widget_favorite: pinned },
    });
  };

  const confirmDelete = async () => {
    if (!pendingDeleteId || deleteAgentMutation.isPending) return;
    const deletingId = pendingDeleteId;
    await deleteAgentMutation.mutateAsync(deletingId);
    setPendingDeleteId(null);
    if (selectedId === deletingId) selectAgent(null, { replace: true });
  };

  const pendingDeleteAgent = agents?.find((agent) => agent.id === pendingDeleteId) ?? null;
  // Paging between tickets replaces the entry, so Back still leaves the drawer.
  const setTicket = (id: string | null, replace = false) => setSearchParams((prev) => {
    const params = new URLSearchParams(prev);
    if (id) params.set('ticket', id);
    else params.delete('ticket');
    return params;
  }, { replace });
  // Each profile and ticket opens at its top, not where the last one was scrolled.
  React.useEffect(() => {
    if (detailRef.current) detailRef.current.scrollTop = 0;
  }, [selectedId, ticketId]);

  return (
    <div className="flex h-full min-h-0 flex-col">
      <AnnouncementsBanner />
      <div className="wps" style={{ flex: 1, minHeight: 0 }}>
        <div className="wps-split" data-pane={!isDesktop && selectedId ? 'detail' : 'list'}>
          <div className="wps-scroll wps-list">
            <AgentsListPanel
              segment={segment}
              onSegmentChange={setSegment}
              agents={agents ?? []}
              agentsLoading={agentsLoading}
              agentsError={!!agentsError}
              onRetryAgents={() => void refetchAgents()}
              leaderboard={leaderboard ?? []}
              leaderboardLoading={leaderboardLoading}
              leaderboardError={!!leaderboardError}
              onRetryLeaderboard={() => void refetchLeaderboard()}
              followed={{ agents: followedAgents, loading: followedQuery.isLoading, error: !!followedQuery.error, retry: () => void followedQuery.refetch() }}
              selectedId={selectedId}
              onSelect={(id, openTicketId) => selectAgent(id, { ticketId: openTicketId })}
              sportFilter={sportFilter}
              onSportFilterChange={setSportFilter}
              sortMode={sortMode}
              onSortModeChange={setSortMode}
              timeframe={timeframe}
              onTimeframeChange={setTimeframe}
              excludeUnder10Picks={excludeUnder10Picks}
              onExcludeUnder10PicksChange={setExcludeUnder10Picks}
              onToggleActive={handleToggleActive}
              onTogglePinned={handleTogglePinned}
              onEditAgent={(id) => navigate(`/agents/${id}/settings`)}
              onDeleteAgent={setPendingDeleteId}
              togglePendingId={togglePendingId}
              canCreateMore={canCreateMore}
              activeCount={activeCount}
              maxActiveAgents={maxActiveAgents}
              isAdmin={isAdmin}
              onCreate={() => navigate('/agents/create')}
              generationByAgent={generationByAgent}
              openWork={openWork}
              tickets={tickets}
            />
          </div>
          <div className="wps-scroll wps-detail" ref={detailRef}>
            <TicketRelationship.Provider value={isSelectedMine ? 'own' : isSelectedFollowed ? 'followed' : 'public'}>
            <AgentDetailPane
              agentId={selectedId}
              generation={selectedId ? generationByAgent[selectedId] : undefined}
              onGenerate={handleGenerate}
              onBack={() => selectAgent(null)}
              ticketId={ticketId}
              onOpenTicket={(id) => setTicket(id, Boolean(ticketId))}
              onCloseTicket={() => setTicket(null)}
              onToggleActive={(id, on) => void handleToggleActive(id, on)}
              togglePending={togglePendingId === selectedId}
              pickFor={(ticketIds) => pickForTicket(feedPicks, ticketIds)}
            />
            </TicketRelationship.Provider>
          </div>
        </div>
      </div>

      <AlertDialog
        open={pendingDeleteId !== null}
        onOpenChange={(open) => {
          if (!open && !deleteAgentMutation.isPending) setPendingDeleteId(null);
        }}
      >
        <AlertDialogContent>
          <AlertDialogHeader>
            <AlertDialogTitle>Delete agent?</AlertDialogTitle>
            <AlertDialogDescription>
              {pendingDeleteAgent?.name ?? 'This agent'} and its saved configuration will be permanently removed.
            </AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter>
            <AlertDialogCancel disabled={deleteAgentMutation.isPending}>Cancel</AlertDialogCancel>
            <AlertDialogAction
              onClick={(event) => {
                event.preventDefault();
                void confirmDelete();
              }}
              disabled={deleteAgentMutation.isPending}
              className="bg-destructive text-destructive-foreground hover:bg-destructive/90"
            >
              {deleteAgentMutation.isPending ? 'Deleting…' : 'Delete'}
            </AlertDialogAction>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </div>
  );
}
