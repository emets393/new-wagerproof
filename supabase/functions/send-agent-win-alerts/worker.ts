// The sending rules, kept apart from Deno and the network so they can be tested.
import type { PushContent, PushTokenRow, SendOutcome } from '../shared/pushTransport.ts';

export type Prepared = { skip: string } | { wins: number; tokens: PushTokenRow[] };
export type Finish = {
  status: 'sent' | 'partially_sent' | 'failed' | 'skipped' | 'retry';
  reason?: string;
  attempted?: number;
  succeeded?: number;
  deadTokens?: string[];
};
export interface WinAlertDeps {
  claim(limit: number): Promise<string[]>;
  prepare(batchId: string): Promise<Prepared>;
  send(tokens: PushTokenRow[], content: PushContent): Promise<SendOutcome[]>;
  finish(batchId: string, result: Finish): Promise<void>;
}

/** Lock screens are public: a count only, with no teams, bets, units or agent names. */
export function winAlertContent(batchId: string, wins: number): PushContent {
  return {
    title: wins === 1 ? 'Your agent won a pick' : `Your agents won ${wins} picks`,
    body: 'Tap to see all your new results.',
    // The native apps open the Agents tab for this route, then show the recap.
    data: { type: 'agent_wins', batch_id: batchId, route: 'agents' },
    collapseId: batchId,
    threadId: 'agent-wins',
  };
}

export function summarize(outcomes: SendOutcome[]): Finish {
  const succeeded = outcomes.filter((o) => o.ok).length;
  const errors = [...new Set(outcomes.filter((o) => !o.ok).map((o) => o.error ?? 'unknown'))];
  // Retry only when every device got an explicit refusal. After a timeout or a
  // dropped connection the alert may have arrived, so don't risk a repeat.
  const refused = outcomes.length > 0 &&
    outcomes.every((o) => !o.ok && !o.deactivate && /^(429|500|503)\b/.test(o.error ?? ''));
  return {
    status: succeeded > 0 ? (succeeded === outcomes.length ? 'sent' : 'partially_sent') : refused ? 'retry' : 'failed',
    reason: errors.length ? errors.join(' | ') : undefined,
    attempted: outcomes.length,
    succeeded,
    deadTokens: outcomes.filter((o) => o.deactivate).map((o) => o.tokenId),
  };
}

export async function runWinAlerts(deps: WinAlertDeps, limit = 100): Promise<Record<string, number>> {
  const totals: Record<string, number> = {};
  const alerts = await deps.claim(limit);
  let next = 0;
  const lane = async () => {
    while (next < alerts.length) {
      const batchId = alerts[next++];
      let result: Finish;
      try {
        const prepared = await deps.prepare(batchId);
        result = 'skip' in prepared
          ? { status: 'skipped', reason: prepared.skip }
          : summarize(await deps.send(prepared.tokens, winAlertContent(batchId, prepared.wins)));
      } catch (error) {
        result = { status: 'failed', reason: (error as Error).message };
      }
      totals[result.status] = (totals[result.status] ?? 0) + 1;
      try {
        await deps.finish(batchId, result);
      } catch (error) {
        // The lease expires and the alert is closed, never sent again.
        console.error(`[agent-wins] could not record ${batchId}:`, (error as Error).message);
      }
    }
  };
  await Promise.all(Array.from({ length: Math.min(10, alerts.length) }, lane));
  return totals;
}
