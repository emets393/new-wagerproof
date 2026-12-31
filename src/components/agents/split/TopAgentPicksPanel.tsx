import * as React from 'react';
import { SportCircles } from '@/components/surface/AgentBits';
import { useTopAgentPicks } from '@/hooks/useAgents';
import type { TopAgentPickFeedRow, TopAgentPicksFilter } from '@/services/agentPicksService';
import { useIsDesktopSplit } from '@/components/layout/SplitViewLayout';
import { cn } from '@/lib/utils';
import type { Sport } from '@/types/agent';
import { AgentAvatarTile } from './AgentAvatarTile';
import { RankLabel } from './AgentRosterRow';
import { AgentTicketRow } from './AgentTicketRow';
import { signedUnits } from './ticketFormat';

interface TopAgentPicksPanelProps {
  filter: TopAgentPicksFilter;
  searchText: string;
  selectedId: string | null;
  onSelectAgent: (id: string, ticketId?: string) => void;
  /** Show only the first few agents, as the preview under My agents does. */
  limit?: number;
}

const EMPTY: Record<TopAgentPicksFilter, string> = {
  top10: 'Picks appear here when the leading agents publish today’s slate.',
  following: 'Follow an agent to see its latest picks here.',
  favorites: 'Favorite an agent to build a focused picks feed.',
};

export function TopAgentPicksPanel({ filter, searchText, selectedId, onSelectAgent, limit }: TopAgentPicksPanelProps) {
  const isDesktop = useIsDesktopSplit();
  const search = React.useDeferredValue(searchText.trim());
  const { data: rows = [], isLoading, error, refetch } = useTopAgentPicks(filter, search);
  const sections = React.useMemo(() => {
    const grouped = new Map<string, TopAgentPickFeedRow[]>();
    rows.forEach((row) => grouped.set(row.avatar_id, [...(grouped.get(row.avatar_id) ?? []), row]));
    return [...grouped.values()].slice(0, limit);
  }, [rows, limit]);

  if (isLoading) return <div aria-hidden>{[0, 1, 2].map((row) => <div key={row} className="wps-skeleton" />)}</div>;
  if (error) {
    return (
      <div className="wps-note" role="status">
        <span>Couldn&apos;t load top picks.</span>
        <button type="button" className="wps-link" onClick={() => void refetch()}>Try again</button>
      </div>
    );
  }
  if (!sections.length) {
    return <div className="wps-empty"><strong>No top picks yet</strong><p>{search ? `Nothing matched “${search}”.` : EMPTY[filter]}</p></div>;
  }
  return (
    <>
      {sections.map((picks) => {
        const [agent] = picks;
        const sports = [...new Set(picks.map((pick) => pick.sport))] as Sport[];
        const streak = agent.agent_current_streak ?? 0;
        return (
          <section key={agent.avatar_id} aria-label={agent.agent_name}>
            <div className={cn('wps-agent-row', selectedId === agent.avatar_id && 'is-active')}>
              <button type="button" className="wps-agent-main" onClick={() => onSelectAgent(agent.avatar_id)}>
                <span className="wps-face"><AgentAvatarTile agentId={agent.avatar_id} color={agent.agent_avatar_color} crown={agent.agent_rank} /></span>
                <span style={{ minWidth: 0 }}>
                  <span className="wps-agent-name">{agent.agent_rank ? <RankLabel rank={agent.agent_rank} /> : null}<span>{agent.agent_name}</span></span>
                  <span className="wps-agent-meta"><SportCircles sports={sports} />{picks.length} pick{picks.length === 1 ? '' : 's'}</span>
                </span>
                <span className="wps-agent-side wps-num">
                  <b style={{ fontSize: 15, fontWeight: 500, color: 'var(--wps-ink)' }}>
                    {agent.agent_wins}–{agent.agent_losses}{agent.agent_pushes ? `–${agent.agent_pushes}` : ''}
                    {streak !== 0 && <span className={streak > 0 ? 'wps-green' : 'wps-red'}> {streak > 0 ? `W${streak}` : `L${-streak}`}</span>}
                  </b>
                  <span style={{ fontSize: 15 }} className={agent.agent_net_units >= 0 ? 'wps-green' : 'wps-red'}>{signedUnits(agent.agent_net_units)}</span>
                </span>
              </button>
            </div>
            <div style={{ padding: '0 19px 8px' }}>
              {picks.slice(0, 4).map((pick) => (
                <AgentTicketRow
                  key={pick.id}
                  item={{ kind: 'pick', date: pick.game_date, createdAt: pick.created_at, pick }}
                  brief={isDesktop}
                  accent={agent.agent_avatar_color}
                  onOpen={() => onSelectAgent(agent.avatar_id, pick.id)}
                />
              ))}
            </div>
          </section>
        );
      })}
    </>
  );
}
