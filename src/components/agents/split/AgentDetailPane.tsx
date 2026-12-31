import { useEffect, useMemo, useRef, useState } from 'react';
import { ChevronLeft, Lock, Settings, Share } from 'lucide-react';
import { useNavigate } from 'react-router-dom';
import { toast } from 'sonner';
import { AgentGenerationTerminal } from '@/components/agents';
import { AgentPickFeedbackCard } from '@/components/agents/AgentPickFeedbackCard';
import { useAuth } from '@/contexts/AuthContext';
import { etDate } from '@/features/watchlist/bet';
import { AgentSwarmCard, swarmHeading } from '@/features/agentSwarm/AgentSwarmCard';
import { useAgentSwarm } from '@/features/agentSwarm/useAgentSwarm';
import { useAgentEntitlements } from '@/hooks/useAgentEntitlements';
import { useAgentFollow } from '@/hooks/useAgentFollow';
import { useAgentRecords } from '@/hooks/useAgentRecords';
import { useAgent, useAgentParlays, useAgentPicks } from '@/hooks/useAgents';
import { DEFAULT_AGENT_COLOR, getAgentColorPair } from '@/utils/agentColors';
import { AgentDetailHero } from './AgentDetailHero';
import type { FeedPick } from '@/features/picks/buildPicks';
import { recordTicket, type AgentHistoryItem } from './AgentPicksSection';
import { AgentTickets } from './AgentRecordPanels';
import { AgentResults } from './AgentResults';
import { AgentTimeline } from './AgentTimeline';
import type { AgentGenerationState } from './generationState';
import { agentMessage } from './agentStatus';
import { historyId, TicketDetailPane } from './TicketDetailPane';

interface AgentDetailPaneProps {
  agentId: string | null;
  generation?: AgentGenerationState;
  onGenerate: (agentId: string) => void;
  /** Phones go back to the list; desktop shows the list beside the profile. */
  onBack: () => void;
  /** A pick id, parlay id or parlay-leg id from the URL. */
  ticketId: string | null;
  onOpenTicket: (id: string) => void;
  onCloseTicket: () => void;
  onToggleActive: (agentId: string, on: boolean) => void;
  togglePending: boolean;
  /** Finds the Picks row carrying one of these tickets. */
  pickFor: (ticketIds: string[]) => FeedPick | null;
}

type Tab = 'picks' | 'performance' | 'activity';
const TABS: Array<{ value: Tab; label: string }> = [
  { value: 'picks', label: 'Picks' }, { value: 'performance', label: 'Performance' }, { value: 'activity', label: 'Activity' },
];

const parlayDate = (parlay: { target_date?: string | null; created_at: string }) => parlay.target_date ?? parlay.created_at.slice(0, 10);

function Upsell({ children }: { children: string }) {
  const navigate = useNavigate();
  return (
    <div className="wps-empty">
      <Lock size={24} aria-hidden />
      <strong>{children}</strong>
      <button type="button" className="wps-btn is-prominent" onClick={() => navigate('/account')}>Upgrade to Pro</button>
    </div>
  );
}

/** Owner and public profile in one: RLS already lets anyone read a public agent by id. */
export function AgentDetailPane(props: AgentDetailPaneProps) {
  const { agentId, generation, ticketId, onGenerate, onOpenTicket } = props;
  const navigate = useNavigate();
  const { user } = useAuth();
  const [tab, setTab] = useState<Tab>('picks');
  const { data: agent, isLoading } = useAgent(agentId ?? undefined);
  const { canViewAgentPicks } = useAgentEntitlements();

  const isOwner = !!agent && agent.user_id === user?.id;
  const canSeePicks = canViewAgentPicks || isOwner;
  const readableId = canSeePicks ? agentId ?? undefined : undefined;
  const follow = useAgentFollow(agentId ?? undefined, { enabled: !!agent && !isOwner });
  const { data: picks = [], isFetching: picksFetching, isLoading: picksLoading } = useAgentPicks(readableId);
  const { data: parlays = [], isFetching: parlaysFetching, isLoading: parlaysLoading } = useAgentParlays(readableId);
  const { data: records } = useAgentRecords(readableId ? [readableId] : []);
  const swarm = useAgentSwarm(agent?.preferred_sports ?? [], isOwner && tab === 'picks' && !ticketId);
  const toastedGenerationRef = useRef(false);

  useEffect(() => setTab('picks'), [agentId]);
  useEffect(() => {
    if (generation?.status === 'generating') {
      toastedGenerationRef.current = false;
      return;
    }
    if (generation?.status !== 'success' || toastedGenerationRef.current) return;
    if (picksFetching || parlaysFetching) return;
    toastedGenerationRef.current = true;
    const today = etDate();
    const hasOpenPick = picks.some((pick) => pick.game_date >= today)
      || parlays.some((parlay) => parlayDate(parlay) >= today || (parlay as { scope?: string }).scope === 'weekly');
    if (!hasOpenPick) toast.message('No picks to display for today or this week.');
  }, [generation?.status, picks, parlays, picksFetching, parlaysFetching]);

  const items = useMemo<AgentHistoryItem[]>(() => [
    ...picks.map((pick) => ({ kind: 'pick' as const, date: pick.game_date, createdAt: pick.created_at, pick })),
    ...parlays.map((parlay) => ({ kind: 'parlay' as const, date: parlayDate(parlay), createdAt: parlay.created_at, parlay })),
  ].sort((a, b) => b.date.localeCompare(a.date) || b.createdAt.localeCompare(a.createdAt)), [picks, parlays]);

  const ticket = ticketId
    ? items.find((item) => (item.kind === 'pick' ? item.pick.id === ticketId : item.parlay.id === ticketId || item.parlay.legs.some((leg) => leg.id === ticketId)))
    : undefined;
  const viewed = useRef<string | null>(null);
  useEffect(() => {
    if (!ticketId) viewed.current = null;
    if (!ticket || !agent || !canSeePicks || viewed.current === ticketId) return;
    viewed.current = ticketId;
    recordTicket(ticket, isOwner ? 'own' : follow.isFollowing ? 'followed' : 'public');
  }, [ticketId, ticket, agent, canSeePicks, isOwner, follow.isFollowing]);


  const bar = (
    <div className="wps-toolbar">
      <button
        type="button"
        className="wps-round wps-back"
        aria-label="Back to agents"
        onClick={props.onBack}
      ><ChevronLeft size={22} /></button>
      {agent && (
        <span style={{ marginLeft: 'auto', display: 'flex', gap: 8 }}>
          {agent.is_public && (
            <button
              type="button"
              className="wps-round"
              aria-label="Copy link to this agent"
              onClick={async () => {
                try {
                  await navigator.clipboard.writeText(`${window.location.origin}/agents?selected=${agent.id}`);
                  toast.success('Link copied');
                } catch { toast.error('Couldn’t copy the link'); }
              }}
            ><Share size={18} /></button>
          )}
          {isOwner && <button type="button" className="wps-round" aria-label="Agent settings" onClick={() => navigate(`/agents/${agent.id}/settings`)}><Settings size={19} /></button>}
        </span>
      )}
    </div>
  );

  if (!agentId) return <div className="wps-empty"><strong>Select an agent</strong><p>Its profile and picks open here.</p></div>;
  if (isLoading) return <>{bar}<div className="wps-column" aria-hidden><div className="wps-skeleton" style={{ height: 220 }} /><div className="wps-skeleton" /></div></>;
  if (!agent) {
    return <>{bar}<div className="wps-empty"><Lock size={24} aria-hidden /><strong>Agent not found or private</strong><button type="button" className="wps-btn" onClick={props.onBack}>Back to agents</button></div></>;
  }

  const [primary] = getAgentColorPair(agent.avatar_color || DEFAULT_AGENT_COLOR);
  const loading = picksLoading || parlaysLoading;
  const today = etDate();
  const ranToday = Boolean(agent.last_generated_at && etDate(new Date(agent.last_generated_at)) === today);
  const running = generation?.status === 'generating';
  const hasOpenTickets = items.some((item) => (item.kind === 'pick' ? item.pick.result : item.parlay.result) === 'pending' && item.date >= today);
  // One line once there are tickets to read or a review is under way. Otherwise the full card carries the review button.
  const swarmCompact = running || hasOpenTickets;
  const tint = { '--tint': primary } as React.CSSProperties;

  if (ticketId && (ticket || loading)) {
    const ids = !ticket ? [] : ticket.kind === 'pick' ? [ticket.pick.id] : [ticket.parlay.id, ...ticket.parlay.legs.map((leg) => leg.id)];
    if (!ticket) return <div style={tint}>{bar}<div className="wps-skeleton" /></div>;
    // Open tickets page among themselves. A settled one pages through the results.
    const settled = (item: AgentHistoryItem) => (item.kind === 'pick' ? item.pick.result : item.parlay.result) !== 'pending';
    const isOpen = (item: AgentHistoryItem) => !settled(item) && item.date >= etDate();
    const deck = isOpen(ticket) ? items.filter(isOpen) : settled(ticket) ? items.filter(settled) : [ticket];
    return (
      <div style={tint}>
        <TicketDetailPane item={ticket} deck={deck} accent={primary} agent={agent} pick={props.pickFor([historyId(ticket), ...ids])} onOpen={onOpenTicket} onClose={props.onCloseTicket} />
      </div>
    );
  }

  return (
    <div style={tint}>
      {bar}
      <div className="wps-column">
        {ticketId && <p className="wps-dim" role="status" style={{ textAlign: 'center' }}>That ticket is no longer available.</p>}
        <AgentDetailHero
          agent={agent}
          isOwner={isOwner}
          canSeePicks={canSeePicks}
          grade={records?.[agent.id]?.grade}
          message={isOwner && !loading ? agentMessage({ agent, picks, generation, today, ran: ranToday }) : null}
          isFollowing={follow.isFollowing}
          followPending={follow.togglePending}
          onToggleFollow={follow.toggleFollow}
          onToggleAutopilot={(on) => props.onToggleActive(agent.id, on)}
          togglePending={props.togglePending}
          onCopyBuild={() => navigate(`/agents/create?copy=${agent.id}`)}
        />
        {isOwner && generation && generation.status !== 'idle' && (
          <AgentGenerationTerminal status={generation.status} errorMessage={generation.error} result={generation.result} progress={generation.progress} accent={primary} />
        )}
        <div className="wps-tabs" role="tablist" aria-label="Agent profile">
          {TABS.map((option) => (
            <button key={option.value} type="button" role="tab" aria-selected={tab === option.value} onClick={() => setTab(option.value)}><span>{option.label}</span></button>
          ))}
        </div>
        {tab === 'picks' && (canSeePicks ? (
          <>
            {isOwner && !loading && (
              <AgentSwarmCard
                key={`swarm-${agent.id}`}
                agent={agent}
                report={swarm.report}
                loading={swarm.loading}
                compact={swarmCompact}
                repeat={ranToday}
                onReview={() => onGenerate(agent.id)}
                onReload={swarm.reload}
              />
            )}
            <AgentTickets
              key={agent.id}
              items={items}
              title={isOwner ? swarmHeading(swarm.report) : undefined}
              today={today}
              accent={primary}
              loading={loading}
              onOpen={onOpenTicket}
              onRun={isOwner && swarmCompact ? () => onGenerate(agent.id) : undefined}
              running={running}
            />
            {items.length > 0 && <AgentPickFeedbackCard agent={agent} picks={picks} parlays={parlays} />}
          </>
        ) : <Upsell>Agent picks are part of Pro</Upsell>)}
        {tab === 'performance' && (canSeePicks ? (
          loading ? <div className="wps-skeleton" style={{ margin: '22px 0', height: 200 }} aria-hidden />
            : <AgentResults key={agent.id} agentId={agent.id} items={items} preferredSports={agent.preferred_sports} />
        ) : <Upsell>Performance charts are part of Pro</Upsell>)}
        {tab === 'activity' && (!canSeePicks ? <Upsell>Agent activity is part of Pro</Upsell> : loading ? <div className="wps-skeleton" style={{ margin: '22px 0' }} aria-hidden />
          : <AgentTimeline key={agent.id} agent={agent} items={items} isOwner={isOwner} running={running} />)}
      </div>
    </div>
  );
}
