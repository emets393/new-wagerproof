import { gameKey, normalizeName } from '@/features/watchlist/bet';
import type { FeedPick } from './buildPicks';

export interface Remark { agentId: string; text: string }

/** One true line an agent could say about a row, or null. Nothing here is generated copy about the game. */
export function remarkFor(pick: FeedPick, picks: FeedPick[]): Remark | null {
  const [first, second] = pick.agents;
  if (!first) return null;
  if (second) return { agentId: second.agent.id, text: `${first.agent.name} also picked this side.` };
  const other = picks.find((row) => row.agents.length > 0 && row.side !== pick.side && row.market === pick.market
    && gameKey(row) === gameKey(pick) && normalizeName(row.player ?? '') === normalizeName(pick.player ?? '')
    // "agent" rows hold unreadable tickets, whose side is only a placeholder.
    && pick.market !== 'agent');
  if (other) return { agentId: first.agent.id, text: `${other.agents[0].agent.name} took the other side.` };
  if ((first.agent.streak ?? 0) >= 3) return { agentId: first.agent.id, text: `I’ve won ${first.agent.streak} straight.` };
  if (first.confidence && first.confidence >= 4) return { agentId: first.agent.id, text: `I rated this ${first.confidence}/5.` };
  return null;
}
