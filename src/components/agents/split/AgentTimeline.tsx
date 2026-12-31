import { useMemo, useState } from 'react';
import { useInfiniteQuery } from '@tanstack/react-query';
import { Check, History, Minus, Plus, RotateCw, TriangleAlert, X, Zap } from 'lucide-react';
import { useAuth } from '@/contexts/AuthContext';
import { supabase } from '@/integrations/supabase/client';
import type { AgentWithPerformance } from '@/types/agent';
import { buildActivity, localDay, type ActivityEvent, type AgentRunRow } from './agentActivity';
import type { AgentHistoryItem } from './AgentPicksSection';

const DAY = 86_400_000;
const PAGE = 40;
const COLUMNS = 'id, created_at, started_at, completed_at, status, generation_type, run_scope, picks_generated, weak_slate, no_games, request_idempotency_key';

/** RLS returns only the viewer's own runs. Admins can read every row, so the owner filter is explicit. */
function useAgentRuns(agentId: string, ownerId: string | undefined, enabled: boolean, refreshKey: string) {
  return useInfiniteQuery({
    queryKey: ['agents', 'runs', agentId, refreshKey],
    enabled: enabled && Boolean(ownerId),
    initialPageParam: 0,
    queryFn: async ({ pageParam }): Promise<AgentRunRow[]> => {
      const { data, error } = await (supabase as any).from('agent_generation_runs').select(COLUMNS)
        .eq('avatar_id', agentId).eq('user_id', ownerId).eq('dry_run', false)
        .order('created_at', { ascending: false }).order('id', { ascending: false })
        .range(pageParam, pageParam + PAGE - 1);
      if (error) throw error;
      return data ?? [];
    },
    getNextPageParam: (last, pages) => (last.length === PAGE ? pages.length * PAGE : undefined),
  });
}

const ICONS = { check: Check, auto: Zap, manual: RotateCw, none: Minus, canceled: X, failed: TriangleAlert, created: Plus };
const TONES: Record<ActivityEvent['icon'], string> = {
  check: 'var(--wps-green)', auto: 'var(--wps-blue)', manual: 'var(--wps-blue)', none: 'var(--wps-dim)', canceled: 'var(--wps-dim)', failed: 'var(--wps-red)', created: 'var(--wps-dim)',
};

function dayTitle(day: string, now: number): { title: string; short?: string } {
  const date = new Date(`${day}T12:00:00`);
  const short = date.toLocaleDateString('en-US', { month: 'short', day: 'numeric' });
  if (day === localDay(now)) return { title: 'Today', short };
  if (day === localDay(now - DAY)) return { title: 'Yesterday', short };
  return { title: date.toLocaleDateString('en-US', { weekday: 'short', month: 'short', day: 'numeric' }) };
}

/** What the agent did, day by day. Only its owner sees when checks started. */
export function AgentTimeline({ agent, items, isOwner, running }: {
  agent: AgentWithPerformance; items: AgentHistoryItem[]; isOwner: boolean; running: boolean;
}) {
  const { user } = useAuth();
  const [dayCount, setDayCount] = useState(7);
  // A run starting or ending refreshes its own row.
  const query = useAgentRuns(agent.id, user?.id, isOwner, running ? 'running' : 'idle');
  const runs = useMemo(() => query.data?.pages.flat() ?? [], [query.data]);
  const now = Date.now();
  const byDay = useMemo(() => {
    const days = new Map<string, ActivityEvent[]>();
    buildActivity({ items, runs, agent, now: Date.now() }).forEach((event) => {
      const day = localDay(event.at);
      days.set(day, [...(days.get(day) ?? []), event]);
    });
    return days;
  }, [items, runs, agent]);

  if (isOwner && query.isPending) return <div className="wps-skeleton" style={{ margin: '22px 0' }} aria-hidden />;
  const first = [...byDay.keys()].sort()[0] ?? localDay(now);
  // Days before the oldest loaded run would wrongly look quiet, so they stay hidden until it loads.
  const oldestRun = query.hasNextPage && runs.length ? localDay(Date.parse(runs[runs.length - 1].created_at)) : '';
  const window = Array.from({ length: dayCount }, (_, index) => localDay(now - index * DAY));
  const days = window.filter((day) => day >= first && day > oldestRun);
  const runsKnown = isOwner && !query.isError;
  const older = () => {
    setDayCount(dayCount + 7);
    if (query.hasNextPage) void query.fetchNextPage();
  };
  return (
    <section style={{ padding: '6px 0 20px' }} aria-label="Activity">
      {isOwner && query.isError && (
        <div className="wps-line wps-dim"><span>Couldn&apos;t load checks</span><button type="button" className="wps-link" onClick={() => void query.refetch()}>Try again</button></div>
      )}
      {days.map((day) => {
        const events = byDay.get(day) ?? [];
        const { title, short } = dayTitle(day, now);
        return (
          <div key={day} className="wps-timeline-day">
            <h3 className="wps-line"><span>{title}</span>{short && <small className="wps-dim">{short}</small>}</h3>
            {events.length === 0 && <p className="wps-dim wps-small">{runsKnown ? 'No activity' : 'No picks or results'}</p>}
            {events.map((event) => {
              const Icon = ICONS[event.icon];
              return (
                <div key={event.id} className="wps-event" style={{ '--tone': TONES[event.icon] } as React.CSSProperties}>
                  <i aria-hidden><Icon size={15} strokeWidth={2.6} /></i>
                  <div>
                    <p className="wps-line"><strong>{event.title}</strong><time className="wps-num wps-dim">{new Date(event.at).toLocaleTimeString('en-US', { hour: 'numeric', minute: '2-digit' })}</time></p>
                    {event.detail && <p className="wps-dim">{event.detail}</p>}
                  </div>
                </div>
              );
            })}
          </div>
        );
      })}
      {(oldestRun || window[window.length - 1] > first) && (
        <button type="button" className="wps-more" style={{ marginTop: 14 }} disabled={query.isFetchingNextPage} onClick={older}>
          <History size={18} className="wps-dim" />{query.isFetchingNextPage ? 'Loading activity…' : 'Load earlier activity'}
        </button>
      )}
    </section>
  );
}
