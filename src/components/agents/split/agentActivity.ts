import type { AgentHistoryItem } from './AgentPicksSection';
import { signedUnits, ticketView } from './ticketFormat';

/** The `agent_generation_runs` columns that are safe to show an owner. */
export interface AgentRunRow {
  id: string;
  created_at: string;
  started_at: string | null;
  completed_at: string | null;
  status: string;
  generation_type: string;
  run_scope: string | null;
  picks_generated: number | null;
  weak_slate: boolean | null;
  no_games: boolean | null;
  request_idempotency_key: string | null;
}

export interface ActivityEvent {
  id: string;
  at: number;
  title: string;
  detail?: string;
  icon: 'check' | 'auto' | 'manual' | 'none' | 'canceled' | 'failed' | 'created';
}

const MINUTE = 60_000;
const WAITING = ['queued', 'leased', 'processing', 'failed_retryable'];
const plural = (count: number, one: string, many = `${one}s`) => (count > 0 ? `${count} ${count === 1 ? one : many}` : null);
const joined = (parts: Array<string | null>) => parts.filter(Boolean).join(', ');
const idOf = (item: AgentHistoryItem) => (item.kind === 'pick' ? item.pick.id : item.parlay.id);
const isWeekly = (item: AgentHistoryItem) => item.kind === 'parlay' && (item.parlay as { scope?: string }).scope === 'weekly';

/** The viewer's own calendar day, the way the native timeline groups. */
export function localDay(at: number): string {
  const date = new Date(at);
  return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-${String(date.getDate()).padStart(2, '0')}`;
}

function countText(items: AgentHistoryItem[]): string {
  const parlays = items.filter((item) => item.kind === 'parlay').length;
  return joined([plural(items.length - parlays, 'pick'), plural(parlays, 'parlay')]);
}

const MARKETS: Array<[string, string]> = [['spread', 'spread'], ['moneyline', 'moneyline'], ['total', 'total'], ['prop', 'player prop']];

function marketText(items: AgentHistoryItem[]): string | undefined {
  const types = items.flatMap((item) => (item.kind === 'pick' ? [item.pick.bet_type as string] : []));
  return joined(MARKETS.map(([type, label]) => plural(types.filter((value) => value === type).length, label))) || undefined;
}

/** Consecutive entries on one day, split wherever the gap is longer than `gap`. */
function clusters(entries: Array<{ item: AgentHistoryItem; at: number }>, gap: number) {
  const groups: Array<typeof entries> = [];
  [...entries].sort((a, b) => a.at - b.at || idOf(a.item).localeCompare(idOf(b.item))).forEach((entry) => {
    const last = groups[groups.length - 1]?.at(-1);
    if (last && entry.at - last.at <= gap && localDay(last.at) === localDay(entry.at)) groups[groups.length - 1].push(entry);
    else groups.push([entry]);
  });
  return groups;
}

/** Every recorded check, published ticket and grade, newest first. Port of iOS `AgentActivityEvent.build`. */
export function buildActivity({ items, runs, agent, now }: {
  items: AgentHistoryItem[];
  /** Empty for a viewer who doesn't own the agent. */
  runs: AgentRunRow[];
  agent: { created_at: string; preferred_sports: string[] };
  now: number;
}): ActivityEvent[] {
  const events: ActivityEvent[] = [];
  const claimed = new Set<string>();
  const created = items.map((item) => ({ item, at: Date.parse(item.createdAt) })).filter((entry) => Number.isFinite(entry.at));

  const checks = runs.map((run) => {
    const start = Date.parse(run.started_at ?? run.created_at);
    return { run, start, end: run.completed_at ? Date.parse(run.completed_at) : start };
  }).filter((check) => Number.isFinite(check.start)).sort((a, b) => a.start - b.start);

  checks.forEach(({ run, start, end }) => {
    const status = run.status.toLowerCase();
    const weekly = run.run_scope === 'weekly';
    const manual = run.generation_type === 'manual';
    // Tickets are written during the run, so their timestamps name the run.
    const published = status !== 'succeeded' ? [] : created.filter(({ item, at }) =>
      isWeekly(item) === weekly && !claimed.has(idOf(item)) && at >= start - 5_000 && at <= end + 2 * MINUTE).map(({ item }) => item);
    published.forEach((item) => claimed.add(idOf(item)));

    const waiting = WAITING.includes(status);
    // The server drops a live run after 12 minutes. Older ones are not still going.
    const live = waiting && now - start < 12 * MINUTE;
    const kind = run.request_idempotency_key?.startsWith('home-open:') && !manual ? 'App-open check'
      : weekly ? 'Weekly parlay check' : manual ? 'Manual check' : 'Automatic check';
    events.push({
      id: `${run.id}-start`, at: start, title: `${kind} started`, icon: manual ? 'manual' : 'auto',
      detail: live ? (status === 'queued' ? 'Waiting to start' : status === 'failed_retryable' ? 'Trying again' : 'In progress')
        : waiting && status !== 'failed_retryable' ? 'No result was recorded.' : undefined,
    });

    const id = `${run.id}-end`;
    if (status === 'succeeded') {
      const parlays = published.filter((item) => item.kind === 'parlay').length;
      const straight = published.length - parlays;
      // The ledger's count survives a later delete, and may already include the parlays.
      const recorded = run.picks_generated ?? straight;
      const picks = recorded === straight + parlays ? straight : recorded;
      if (weekly && Math.max(recorded, parlays) > 0) events.push({ id, at: end, title: 'Weekly parlay published', icon: 'check' });
      else if (picks > 0 || parlays > 0) {
        events.push({ id, at: end, title: `${joined([plural(picks, 'pick'), plural(parlays, 'parlay')])} published`, detail: picks === straight ? marketText(published) : undefined, icon: 'check' });
      } else {
        events.push({
          id, at: end, title: weekly ? 'No weekly parlay' : 'No new picks', icon: 'none',
          detail: run.no_games ? 'No games to analyze.' : run.weak_slate ? 'The slate was too weak to pick from.' : 'The agent passed on these games.',
        });
      }
    } else if (status === 'canceled') events.push({ id, at: end, title: 'Check canceled', icon: 'canceled' });
    else if (status.startsWith('failed') && !live) events.push({ id, at: end, title: 'Check didn’t finish', detail: 'The run stopped before it completed.', icon: 'failed' });
  });

  // Tickets with no loaded run still happened. Show when they were posted.
  clusters(created.filter(({ item }) => !claimed.has(idOf(item))), 10 * MINUTE).forEach((group) => {
    const batch = group.map(({ item }) => item);
    events.push({ id: `posted-${idOf(batch[0])}`, at: group[group.length - 1].at, title: `${countText(batch)} published`, detail: marketText(batch), icon: 'check' });
  });

  const graded = items.flatMap((item) => {
    const row = item.kind === 'pick' ? item.pick : item.parlay;
    const at = row.graded_at ? Date.parse(row.graded_at) : NaN;
    return row.result !== 'pending' && Number.isFinite(at) ? [{ item, at }] : [];
  });
  clusters(graded, 60 * MINUTE).forEach((group) => {
    const batch = group.map(({ item }) => item);
    const views = batch.map(ticketView);
    const tally = (result: string) => views.filter((view) => view.result === result).length;
    const net = views.reduce((sum, view) => sum + (view.net ?? 0), 0);
    events.push({
      id: `graded-${idOf(batch[0])}`, at: group[group.length - 1].at, title: `${countText(batch)} graded`, icon: 'check',
      detail: `${joined([plural(tally('won'), 'win'), plural(tally('lost'), 'loss', 'losses'), plural(tally('push'), 'push', 'pushes')])} · ${signedUnits(net)}`,
    });
  });

  const born = Date.parse(agent.created_at);
  if (Number.isFinite(born)) events.push({ id: 'created', at: born, title: 'Agent created', detail: agent.preferred_sports.map((sport) => sport.toUpperCase()).join(', '), icon: 'created' });
  // Building order breaks ties: a run's result sits above its start.
  return events.map((event, order) => ({ event, order })).sort((a, b) => b.event.at - a.event.at || b.order - a.order).map(({ event }) => event);
}
