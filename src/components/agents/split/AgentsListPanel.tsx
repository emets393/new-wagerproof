import * as React from 'react';
import { Bell, BellOff, ChevronDown, Ellipsis, Info, Lock, PauseCircle, Pin, PinOff, PlayCircle, Plus, SlidersHorizontal, Star, Trash2 } from 'lucide-react';
import { DropdownMenu, DropdownMenuContent, DropdownMenuItem, DropdownMenuTrigger } from '@/components/ui/dropdown-menu';
import { GradeStamp } from '@/components/surface/AgentBits';
import { FeedControls, MenuPill, Pill } from '@/components/surface/FeedControls';
import { Sheet, SheetChoices } from '@/components/surface/Sheet';
import { useIsDesktopSplit } from '@/components/layout/SplitViewLayout';
import { SurfaceHeader } from '@/components/surface/SurfaceHeader';
import type { AgentTicket } from '@/features/picks/buildPicks';
import { useToggleFollowFavorite, useToggleFollowNotify, type FollowedAgentDetailed } from '@/hooks/useFollowedAgents';
import { useAgentRecords } from '@/hooks/useAgentRecords';
import { cn } from '@/lib/utils';
import type { LeaderboardEntry, LeaderboardSortMode, LeaderboardTimeframe } from '@/services/agentPerformanceService';
import type { TopAgentPicksFilter } from '@/services/agentPicksService';
import { SPORTS, type AgentPerformance, type AgentWithPerformance, type Sport } from '@/types/agent';
import { hasFreshAgentPicks } from '@/utils/agentPicksSeen';
import { AgentAvatarTile } from './AgentAvatarTile';
import { AgentRosterRow, RosterTickets, type RosterAgent } from './AgentRosterRow';
import { agentStatus, type AgentOpenWork, type AgentStatus } from './agentStatus';
import type { GenerationByAgent } from './generationState';
import { signedUnits } from './ticketFormat';
import { TopAgentPicksPanel } from './TopAgentPicksPanel';

export type AgentsSegment = 'mine' | 'leaderboard' | 'following' | 'topPicks';
type MyAgentsSort = 'winRate' | 'units' | 'streak' | 'name' | 'newest';
type Activity = 'all' | 'active' | 'paused';

const MODES = [
  { value: 'mine', label: 'My agents' }, { value: 'leaderboard', label: 'Top agents' },
  { value: 'following', label: 'Following' }, { value: 'topPicks', label: 'Top picks' },
];
const MY_SORTS = [
  { value: 'winRate', label: 'Win rate' }, { value: 'units', label: 'Net units' }, { value: 'streak', label: 'Streak' },
  { value: 'name', label: 'Name' }, { value: 'newest', label: 'Newest' },
];
const RANK_SORTS = [
  { value: 'overall', label: 'Top 100' }, { value: 'recent_run', label: 'Recent run' },
  { value: 'longest_streak', label: 'Longest streak' }, { value: 'bottom_100', label: 'Bottom 100' },
];
const TIMEFRAMES: Array<{ value: LeaderboardTimeframe; label: string }> = [
  { value: 'all_time', label: 'All time' }, { value: 'last_7_days', label: '7 days' }, { value: 'last_30_days', label: '30 days' },
];
const TOP_FILTERS: Array<{ value: TopAgentPicksFilter; label: string }> = [
  { value: 'top10', label: 'Top 10' }, { value: 'following', label: 'Following' }, { value: 'favorites', label: 'Favorites' },
];

interface Totals { wins: number; losses: number; pushes: number }
const recordOf = (totals: Totals | null) =>
  !totals || totals.wins + totals.losses + totals.pushes === 0 ? 'No record yet' : `${totals.wins}–${totals.losses}${totals.pushes ? `–${totals.pushes}` : ''}`;
const rateOf = (performance: AgentPerformance | null) => {
  const decided = (performance?.wins ?? 0) + (performance?.losses ?? 0);
  return decided ? performance!.wins / decided : -1;
};

/** On a phone open tickets already sit under an owned row, so only say what they don't show. */
const notable = (status: AgentStatus, work?: AgentOpenWork) =>
  status.tone === 'live' || status.tone === 'error' || work?.moved ? status : undefined;

function sortAgents(agents: AgentWithPerformance[], sort: MyAgentsSort): AgentWithPerformance[] {
  return [...agents].sort((a, b) => {
    if (sort === 'name') return a.name.localeCompare(b.name, undefined, { sensitivity: 'base' });
    if (sort === 'newest') return b.created_at.localeCompare(a.created_at);
    if (sort === 'units') return (b.performance?.net_units ?? 0) - (a.performance?.net_units ?? 0);
    if (sort === 'streak') return (b.performance?.current_streak ?? 0) - (a.performance?.current_streak ?? 0);
    return rateOf(b.performance) - rateOf(a.performance);
  });
}

function Fold({ title, count, side, children }: { title: string; count: number; side?: React.ReactNode; children: React.ReactNode }) {
  const [open, setOpen] = React.useState(true);
  return (
    <section>
      <div className="wps-fold-row">
        <h2 style={{ flex: 1 }}>
          <button type="button" className="wps-fold" aria-expanded={open} onClick={() => setOpen(!open)}>{title} <span className="wps-num">{count}</span><ChevronDown size={16} aria-hidden /></button>
        </h2>
        {side && <span>{side}</span>}
      </div>
      {open && children}
    </section>
  );
}

function Preview({ title, detail, onOpen, children }: { title: string; detail: string; onOpen: () => void; children: React.ReactNode }) {
  return (
    <section style={{ marginTop: 14 }}>
      <div className="wps-section">
        <h2 className="wps-h3">{title}<small>{detail}</small></h2>
        <button type="button" onClick={onOpen} aria-label={`View all ${title.toLowerCase()}`}>View all ›</button>
      </div>
      {children}
    </section>
  );
}

const Skeletons = () => <div aria-hidden>{[0, 1, 2, 3].map((row) => <div key={row} className="wps-skeleton" />)}</div>;

interface AgentsListPanelProps {
  segment: AgentsSegment;
  onSegmentChange: (segment: AgentsSegment) => void;
  agents: AgentWithPerformance[];
  agentsLoading: boolean;
  agentsError: boolean;
  onRetryAgents: () => void;
  followed: { agents: FollowedAgentDetailed[]; loading: boolean; error: boolean; retry: () => void };
  leaderboard: LeaderboardEntry[];
  leaderboardLoading: boolean;
  leaderboardError: boolean;
  onRetryLeaderboard: () => void;
  selectedId: string | null;
  onSelect: (id: string, ticketId?: string) => void;
  sportFilter: Sport | 'all';
  onSportFilterChange: (sport: Sport | 'all') => void;
  sortMode: LeaderboardSortMode;
  onSortModeChange: (mode: LeaderboardSortMode) => void;
  timeframe: LeaderboardTimeframe;
  onTimeframeChange: (timeframe: LeaderboardTimeframe) => void;
  excludeUnder10Picks: boolean;
  onExcludeUnder10PicksChange: (value: boolean) => void;
  onToggleActive: (agentId: string, active: boolean) => void;
  onTogglePinned: (agentId: string, pinned: boolean) => void;
  onEditAgent: (agentId: string) => void;
  onDeleteAgent: (agentId: string) => void;
  togglePendingId: string | null;
  canCreateMore: boolean;
  activeCount: number;
  maxActiveAgents: number | null;
  isAdmin: boolean;
  onCreate: () => void;
  generationByAgent: GenerationByAgent;
  openWork: Map<string, AgentOpenWork>;
  tickets: AgentTicket[];
}

/** Left column of /agents: the roster, the leaderboard, followed agents and top picks. */
export function AgentsListPanel(props: AgentsListPanelProps) {
  const { segment, onSegmentChange, agents, followed, leaderboard, selectedId, onSelect, sportFilter, openWork, isAdmin } = props;
  const [query, setQuery] = React.useState('');
  const [sort, setSort] = React.useState<MyAgentsSort>('winRate');
  const [activity, setActivity] = React.useState<Activity>('all');
  const [sheet, setSheet] = React.useState<'sort' | 'pin' | null>(null);
  const [topFilter, setTopFilter] = React.useState<TopAgentPicksFilter>('top10');
  const favorite = useToggleFollowFavorite();
  const notify = useToggleFollowNotify();
  // With the profile beside the list, open tickets and community previews live there and in the tabs, not stacked under rows.
  const wide = useIsDesktopSplit();
  const { data: records } = useAgentRecords([...agents.map((agent) => agent.id), ...followed.agents.map((agent) => agent.avatar_id)]);

  const needle = query.trim().toLowerCase();
  const matches = (name: string, sports: Sport[]) =>
    (sportFilter === 'all' || sports.includes(sportFilter)) && (!needle || name.toLowerCase().includes(needle) || sports.some((sport) => sport.includes(needle)));
  const mine = sortAgents(agents, sort).filter((agent) =>
    matches(agent.name, agent.preferred_sports) && (activity === 'all' || agent.is_active === (activity === 'active')));
  const pinned = mine.filter((agent) => agent.is_widget_favorite);
  const following = followed.agents.filter((agent) => matches(agent.name, agent.preferred_sports));
  const ranked = leaderboard.filter((entry) => matches(entry.name, entry.preferred_sports ?? []));
  const reset = () => {
    setQuery(''); setSort('winRate'); setActivity('all'); setTopFilter('top10');
    props.onSportFilterChange('all'); props.onSortModeChange('overall'); props.onTimeframeChange('all_time'); props.onExcludeUnder10PicksChange(false);
  };

  const view = (agent: AgentWithPerformance): RosterAgent =>
    ({ id: agent.id, name: agent.name, color: agent.avatar_color, spriteIndex: agent.sprite_index, sports: agent.preferred_sports });

  const ticketsOf = (agent: AgentWithPerformance) => props.tickets.filter((ticket) => ticket.agent.id === agent.id);
  const loose = wide ? [...pinned, ...mine.filter((agent) => !agent.is_widget_favorite)] : mine.filter((agent) => !agent.is_widget_favorite);
  const inList = (agent: AgentWithPerformance) => wide || Boolean(needle) || !agent.is_widget_favorite;
  const pinnable = sortAgents(agents.filter((agent) => !agent.is_widget_favorite), 'winRate');

  const ownedRow = (agent: AgentWithPerformance) => {
    const work = openWork.get(agent.id);
    const status = agentStatus({ isActive: agent.is_active, autopilot: agent.auto_generate, generation: props.generationByAgent[agent.id], work });
    return (
      <div key={agent.id}>
        {inList(agent) && (
          <AgentRosterRow
            agent={view(agent)}
            selected={agent.id === selectedId}
            onSelect={() => onSelect(agent.id)}
            record={agent.is_active ? recordOf(agent.performance) : 'Paused'}
            records={records?.[agent.id]}
            streak={agent.performance?.current_streak}
            status={wide ? (status.tone === 'idle' ? undefined : status) : notable(status, work)}
            pinned={agent.is_widget_favorite}
            asleep={!agent.is_active}
            unread={Boolean(work?.open) && hasFreshAgentPicks(agent.id, agent.last_generated_at)}
            menu={ownerMenu(agent)}
          />
        )}
        {!wide && inList(agent) && <RosterTickets agent={view(agent)} tickets={ticketsOf(agent)} onOpen={(ticketId) => onSelect(agent.id, ticketId)} />}
      </div>
    );
  };

  const ownerMenu = (agent: AgentWithPerformance) => (
    <DropdownMenu>
      <DropdownMenuTrigger asChild>
        <button type="button" className="wps-plain" style={{ marginRight: -8 }} aria-label={`More actions for ${agent.name}`}><Ellipsis size={18} /></button>
      </DropdownMenuTrigger>
      <DropdownMenuContent align="end" className="wps-menu">
        <DropdownMenuItem className="gap-3" disabled={props.togglePendingId === agent.id} onSelect={() => props.onToggleActive(agent.id, !agent.is_active)}>
          {agent.is_active ? <PauseCircle size={17} /> : <PlayCircle size={17} />}{agent.is_active ? 'Pause' : 'Activate'}
        </DropdownMenuItem>
        <DropdownMenuItem className="gap-3" onSelect={() => props.onTogglePinned(agent.id, !agent.is_widget_favorite)}>
          {agent.is_widget_favorite ? <PinOff size={17} /> : <Pin size={17} />}{agent.is_widget_favorite ? 'Unpin' : 'Pin'}
        </DropdownMenuItem>
        <DropdownMenuItem className="gap-3" onSelect={() => props.onEditAgent(agent.id)}><SlidersHorizontal size={17} />Edit</DropdownMenuItem>
        <DropdownMenuItem className="gap-3" onSelect={() => onSelect(agent.id)}><Info size={17} />Details</DropdownMenuItem>
        <DropdownMenuItem className="gap-3 wps-red" onSelect={() => props.onDeleteAgent(agent.id)}><Trash2 size={17} />Delete</DropdownMenuItem>
      </DropdownMenuContent>
    </DropdownMenu>
  );

  const followedRow = (agent: FollowedAgentDetailed) => {
    const work = openWork.get(agent.avatar_id);
    // The owner's on/off switch isn't ours to report, so only open picks show.
    const status = agentStatus({ isActive: true, autopilot: false, work });
    return (
      <AgentRosterRow
        key={agent.avatar_id}
        agent={{ id: agent.avatar_id, name: agent.name, color: agent.avatar_color, spriteIndex: agent.sprite_index, sports: agent.preferred_sports }}
        selected={agent.avatar_id === selectedId}
        onSelect={() => onSelect(agent.avatar_id)}
        record={recordOf(agent.performance)}
        records={records?.[agent.avatar_id]}
        streak={agent.performance?.current_streak}
        status={work?.open ? status : undefined}
        pinned={agent.is_favorite}
        unread={hasFreshAgentPicks(agent.avatar_id, agent.last_generated_at)}
        menu={(
          <DropdownMenu>
            <DropdownMenuTrigger asChild>
              <button type="button" className="wps-plain" style={{ marginRight: -8 }} aria-label={`More actions for ${agent.name}`}><Ellipsis size={18} /></button>
            </DropdownMenuTrigger>
            <DropdownMenuContent align="end" className="wps-menu">
              <DropdownMenuItem className="gap-3" onSelect={() => favorite.mutate({ avatarId: agent.avatar_id, isFavorite: !agent.is_favorite })}>
                <Star size={17} fill={agent.is_favorite ? 'currentColor' : 'none'} />{agent.is_favorite ? 'Unfavorite' : 'Favorite'}
              </DropdownMenuItem>
              <DropdownMenuItem className="gap-3" onSelect={() => notify.mutate({ avatarId: agent.avatar_id, notify: !agent.notify_on_pick })}>
                {agent.notify_on_pick ? <BellOff size={17} /> : <Bell size={17} />}{agent.notify_on_pick ? 'Mute pick alerts' : 'Notify on picks'}
              </DropdownMenuItem>
            </DropdownMenuContent>
          </DropdownMenu>
        )}
      />
    );
  };

  const rankedRow = (entry: LeaderboardEntry, index: number) => (
    <AgentRosterRow
      key={entry.avatar_id}
      agent={{ id: entry.avatar_id, name: entry.name, color: entry.avatar_color, spriteIndex: entry.sprite_index, sports: entry.preferred_sports ?? [] }}
      selected={entry.avatar_id === selectedId}
      onSelect={() => onSelect(entry.avatar_id)}
      record={recordOf(entry)}
      rank={index + 1}
      side={(
        <>
          <b style={{ fontSize: 17, fontWeight: 500, color: 'var(--wps-ink)' }}>{entry.win_rate !== null ? `${(entry.win_rate * 100).toFixed(1)}%` : '—'}</b>
          <span style={{ fontSize: 15 }} className={entry.net_units >= 0 ? 'wps-green' : 'wps-red'}>{signedUnits(entry.net_units)}</span>
        </>
      )}
    />
  );

  const loadError = (what: string, retry: () => void) => (
    <div className="wps-note" role="status"><span>Couldn&apos;t load {what}.</span><button type="button" className="wps-link" onClick={retry}>Try again</button></div>
  );
  const followingList = followed.loading ? <Skeletons /> : followed.error ? loadError('followed agents', followed.retry) : following.length ? following.map(followedRow) : (
    <div className="wps-empty">
      <strong>{followed.agents.length ? 'No matching agents' : 'Not following anyone yet'}</strong>
      <p>{followed.agents.length ? 'Try a different search or filter.' : 'Follow a top agent and its picks show up in your feed.'}</p>
      {!followed.agents.length && <button type="button" className="wps-link" onClick={() => onSegmentChange('leaderboard')}>See top agents</button>}
    </div>
  );

  const sortable = segment === 'mine' || segment === 'leaderboard';
  const sorted = segment === 'mine' ? sort !== 'winRate' : props.sortMode !== 'overall';

  return (
    <>
      <SurfaceHeader title="Agents">
        <button type="button" aria-label={props.canCreateMore ? 'Create agent' : 'Create agent. Agent limit reached'} disabled={!props.canCreateMore} title={props.canCreateMore ? undefined : 'Agent limit reached'} onClick={props.onCreate}>
          {props.canCreateMore ? <Plus size={22} /> : <Lock size={18} className="wps-dim" />}
        </button>
      </SurfaceHeader>
      {wide && (
        <div className="wps-tabs is-list" role="tablist" aria-label="Agent lists">
          {MODES.map((mode) => <button key={mode.value} type="button" role="tab" aria-selected={segment === mode.value} onClick={() => onSegmentChange(mode.value as AgentsSegment)}><span>{mode.label}</span></button>)}
        </div>
      )}
      <FeedControls query={query} onQuery={setQuery} placeholder="Search agents, sports…" onSort={sortable ? () => setSheet('sort') : undefined} sorted={sorted}>
        {!wide && <MenuPill label={MODES.find((mode) => mode.value === segment)!.label} value={segment} options={MODES} onChange={(value) => onSegmentChange(value as AgentsSegment)} />}
        {segment === 'mine' && (
          <>
            <Pill all on={activity === 'all'} onClick={() => setActivity('all')}>All</Pill>
            <Pill on={activity === 'active'} onClick={() => setActivity('active')}>Active</Pill>
            <Pill on={activity === 'paused'} onClick={() => setActivity('paused')}>Paused</Pill>
            {!wide && <Pill on={false} onClick={() => onSegmentChange('following')}>Following</Pill>}
          </>
        )}
        {segment === 'leaderboard' && (
          <>
            {TIMEFRAMES.map((item) => <Pill key={item.value} all={item.value === 'all_time'} on={props.timeframe === item.value} onClick={() => props.onTimeframeChange(item.value)}>{item.label}</Pill>)}
            <Pill on={props.excludeUnder10Picks} onClick={() => props.onExcludeUnder10PicksChange(!props.excludeUnder10Picks)}>10+ picks</Pill>
          </>
        )}
        {segment === 'topPicks' && TOP_FILTERS.map((item) => <Pill key={item.value} all={item.value === 'top10'} on={topFilter === item.value} onClick={() => setTopFilter(item.value)}>{item.label}</Pill>)}
        {segment !== 'topPicks' && (
          <MenuPill
            label={sportFilter === 'all' ? 'Sport' : sportFilter.toUpperCase()}
            active={sportFilter !== 'all'}
            value={sportFilter}
            options={[{ value: 'all', label: 'All sports' }, ...SPORTS.map((sport) => ({ value: sport, label: sport.toUpperCase() }))]}
            onChange={(value) => props.onSportFilterChange(value as Sport | 'all')}
          />
        )}
      </FeedControls>

      {segment === 'mine' && (
        <>
          {props.agentsLoading ? <Skeletons /> : props.agentsError ? loadError('your agents', props.onRetryAgents) : agents.length === 0 ? (
            <div className="wps-empty">
              <strong>No agents yet</strong>
              <p>Create one to start getting picks and a track record.</p>
              <button type="button" className="wps-btn is-prominent" disabled={!props.canCreateMore} onClick={props.onCreate}>Create your first agent</button>
            </div>
          ) : (
            <>
              {!wide && (pinned.length > 0 || pinnable.length > 0) && !needle && (
                <div className="wps-pinned">
                  {pinned.map((agent) => (
                    <div key={agent.id} className={cn(agent.id === selectedId && 'is-active')}>
                      <button type="button" onClick={() => onSelect(agent.id)}>
                        <span className="wps-face"><AgentAvatarTile agentId={agent.id} spriteIndexOverride={agent.sprite_index} color={agent.avatar_color} size={84} asleep={!agent.is_active} /><GradeStamp grade={records?.[agent.id]?.grade} /></span>
                        <strong>{agent.name}</strong>
                        <small className="wps-num">{agent.is_active ? recordOf(agent.performance) : 'Paused'}</small>
                      </button>
                      {ownerMenu(agent)}
                    </div>
                  ))}
                  {pinnable.length > 0 && (
                    <div>
                      <button type="button" onClick={() => setSheet('pin')}>
                        <span className="wps-pin-slot"><Plus size={26} aria-hidden /></span>
                        <strong className="wps-dim">Pin agent</strong>
                      </button>
                    </div>
                  )}
                </div>
              )}
              {!wide && !needle && pinned.map((agent) => (
                <RosterTickets key={agent.id} tinted agent={view(agent)} tickets={ticketsOf(agent)} onOpen={(ticketId) => onSelect(agent.id, ticketId)} />
              ))}
              <Fold title="My Agents" count={needle ? mine.length : loose.length} side={isAdmin || props.maxActiveAgents === null ? null : `${props.activeCount} of ${props.maxActiveAgents} active`}>
                {mine.length ? (needle ? mine : loose).map(ownedRow) : <div className="wps-empty"><strong>No matching agents</strong><p>Try a different search or filter.</p></div>}
              </Fold>
            </>
          )}
          {following.length > 0 && <Fold title="Following" count={following.length}>{following.map(followedRow)}</Fold>}
          {!wide && !needle && (
            <>
              <Preview title="Top agents" detail="Best records from the community" onOpen={() => onSegmentChange('leaderboard')}>
                {props.leaderboardLoading ? <Skeletons /> : props.leaderboardError ? loadError('top agents', props.onRetryLeaderboard) : ranked.slice(0, 3).map(rankedRow)}
              </Preview>
              <Preview title="Top picks" detail="What the leading agents are on now" onOpen={() => onSegmentChange('topPicks')}>
                <TopAgentPicksPanel filter="top10" searchText="" selectedId={selectedId} onSelectAgent={onSelect} limit={3} />
              </Preview>
            </>
          )}
        </>
      )}
      {segment === 'following' && followingList}
      {segment === 'topPicks' && <TopAgentPicksPanel filter={topFilter} searchText={query} selectedId={selectedId} onSelectAgent={onSelect} />}
      {segment === 'leaderboard' && (
        props.leaderboardLoading ? <Skeletons /> : props.leaderboardError ? loadError('the leaderboard', props.onRetryLeaderboard) : ranked.length ? ranked.map(rankedRow)
          : <div className="wps-empty"><strong>No agents to show</strong><p>No public agent matches these filters yet.</p></div>
      )}

      <Sheet menu open={sheet === 'sort'} onOpenChange={(next) => setSheet(next ? 'sort' : null)} title="Sort and filter">
        {segment === 'mine'
          ? <SheetChoices label="Sort" options={MY_SORTS} value={sort} onChange={(value) => setSort(value as MyAgentsSort)} />
          : <SheetChoices label="Rank by" options={RANK_SORTS} value={props.sortMode} onChange={(value) => props.onSortModeChange(value as LeaderboardSortMode)} />}
        <SheetChoices label="League" options={[{ value: 'all', label: 'All leagues' }, ...SPORTS.map((sport) => ({ value: sport, label: sport.toUpperCase() }))]} value={sportFilter} onChange={(value) => props.onSportFilterChange(value as Sport | 'all')} />
        <button type="button" className="wps-btn is-wide" style={{ marginTop: 20 }} onClick={reset}>Reset filters</button>
      </Sheet>
      <Sheet open={sheet === 'pin'} onOpenChange={(next) => setSheet(next ? 'pin' : null)} title="Pin agent" done="Cancel">
        <div className="wps-inset" style={{ marginTop: 12 }}>
          {pinnable.map((agent) => (
            <button key={agent.id} type="button" className="wps-option" onClick={() => { props.onTogglePinned(agent.id, true); setSheet(null); }}>
              <span className="wps-cluster"><AgentAvatarTile agentId={agent.id} spriteIndexOverride={agent.sprite_index} color={agent.avatar_color} size={36} asleep={!agent.is_active} />{agent.name}</span>
              <span className="wps-dim wps-num wps-small">{recordOf(agent.performance)}</span>
            </button>
          ))}
        </div>
      </Sheet>
    </>
  );
}
