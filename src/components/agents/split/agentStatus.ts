import type { FeedPick, AgentTicket } from '@/features/picks/buildPicks';
import type { AgentPick, AgentWithPerformance } from '@/types/agent';
import type { AgentGenerationState } from './generationState';

export interface AgentOpenWork { open: number; moved: number }

/** Open tickets per agent, and how many sit at a number the market has since left. */
export function openWorkByAgent(tickets: AgentTicket[], picks: FeedPick[]): Map<string, AgentOpenWork> {
  const work = new Map<string, AgentOpenWork>();
  const entry = (id: string) => {
    const existing = work.get(id) ?? { open: 0, moved: 0 };
    work.set(id, existing);
    return existing;
  };
  tickets.forEach((ticket) => { entry(ticket.agent.id).open += 1; });
  picks.forEach((pick) => pick.moved.forEach((row) => { entry(row.agent.id).moved += 1; }));
  return work;
}

/** The Picks row that carries a given ticket at its own number, so a profile can link to it and save it. */
export function pickForTicket(picks: FeedPick[], ticketIds: string[]): FeedPick | null {
  return picks.find((pick) => pick.agents.some((row) => ticketIds.includes(row.ticketId))) ?? null;
}

export interface AgentStatus { text: string; tone: 'live' | 'ready' | 'idle' | 'error' }

export function agentStatus(input: {
  isActive: boolean;
  autopilot: boolean;
  generation?: AgentGenerationState;
  work?: AgentOpenWork;
}): AgentStatus {
  const { generation, work } = input;
  if (generation?.status === 'generating') return { text: 'Analyzing slate…', tone: 'live' };
  if (work?.open) {
    const count = `${work.open} pick${work.open === 1 ? '' : 's'}${work.moved ? '' : ' ready'}`;
    return { text: work.moved ? `${count} · ${work.moved} moved` : count, tone: 'ready' };
  }
  if (generation?.status === 'error') return { text: 'Last run failed', tone: 'error' };
  if (!input.isActive) return { text: 'Paused', tone: 'idle' };
  return { text: input.autopilot ? 'Autopilot on · no open picks' : 'No open picks', tone: 'idle' };
}

export interface AgentMessage { update: string; followUps: string[] }

/**
 * The native profile's speech bubble: a true line about the agent's own work, then
 * where to look next and one fact about its setup. Nothing here is generated text.
 */
export function agentMessage({ agent, picks, generation, today, ran }: {
  agent: Pick<AgentWithPerformance, 'is_active' | 'performance' | 'preferred_sports' | 'personality_params'>;
  picks: AgentPick[];
  generation?: AgentGenerationState;
  today: string;
  /** The board was already checked today. */
  ran: boolean;
}): AgentMessage {
  const params = agent.personality_params;
  const setup = params?.parlays_only ? 'My strategy allows parlays only.'
    : agent.preferred_sports.length === 1 ? `I review ${agent.preferred_sports[0].toUpperCase()} only.`
      : params?.skip_weak_slates ? 'I can pass on weak slates.' : 'Edit my sports in Settings.';
  const say = (update: string, tip: string): AgentMessage => ({ update, followUps: [tip, setup] });
  const log = 'See my recent reviews in Activity.';

  if (generation?.status === 'generating') return say('I’m checking the board.', 'Follow my progress below.');
  if (!agent.is_active) return say('I’m paused.', 'Turn on Autopilot to resume.');
  if (generation?.status === 'error') return say('I couldn’t finish that review.', 'See what happened below.');
  const open = picks.filter((pick) => pick.result === 'pending' && pick.game_date >= today);
  if (!open.length && generation?.status === 'success') return say('No new picks this time.', log);
  if (!open.length && !ran) return say('Ready to check the board.', 'Press Review today’s picks to start.');

  const streak = agent.performance?.current_streak ?? 0;
  if (streak >= 3) return say(`I’ve won ${streak} straight.`, log);
  const lastTen = picks.filter((pick) => pick.result === 'won' || pick.result === 'lost')
    .sort((a, b) => b.game_date.localeCompare(a.game_date) || b.created_at.localeCompare(a.created_at)).slice(0, 10);
  const wins = lastTen.filter((pick) => pick.result === 'won').length;
  if (lastTen.length === 10 && wins >= 7) return say(`I won ${wins} of my last 10 singles.`, log);
  const strongest = [...open].sort((a, b) => b.confidence - a.confidence)[0];
  // A long prop name would wrap over the face, so it falls back to the count.
  if (strongest && strongest.confidence >= 4 && strongest.pick_selection.length <= 24) {
    return say(`I rated ${strongest.pick_selection.replace(/ -(?=\d)/g, ' −')} ${strongest.confidence}/5.`, 'Tap the pick for my reasons.');
  }
  if (open.length) {
    const league = open.every((pick) => pick.sport === open[0].sport) ? ` ${open[0].sport.toUpperCase()}` : '';
    return say(`I have ${open.length} open${league} ${open.length === 1 ? 'ticket' : 'tickets'}.`, 'Tap for my reasoning.');
  }
  return picks.length ? say('My tickets have settled.', 'See results in Performance.') : say('I checked today’s board.', log);
}
