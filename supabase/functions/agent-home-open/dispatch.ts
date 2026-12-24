export type Claim = { ledger_id: string; agent_id: string; slate_date: string };

// The existing V3 worker owns retries, spend limits and the generation result.
// Its idempotency key matches the scheduled daily job if a schedule changes.
export async function dispatchHomeCheck(
  job: Claim,
  userId: string,
  secret: string,
  send: typeof fetch = fetch,
): Promise<string> {
  const response = await send('https://api.trigger.dev/api/v1/tasks/generate-v3-picks/trigger', {
    method: 'POST',
    signal: AbortSignal.timeout(10000),
    headers: { Authorization: 'Bearer ' + secret, 'Content-Type': 'application/json' },
    body: JSON.stringify({
      payload: {
        ledgerRunId: job.ledger_id,
        avatarId: job.agent_id,
        targetDate: job.slate_date,
        generationType: 'auto',
        window: 'day',
      },
      options: {
        idempotencyKey: ['auto', job.agent_id, job.slate_date].join(':'),
        tags: ['avatar:' + job.agent_id, 'user:' + userId, 'type:auto', 'source:home'],
        metadata: {
          phase: 'queued',
          avatarId: job.agent_id,
          ledgerRunId: job.ledger_id,
          targetDate: job.slate_date,
        },
        ttl: '10m',
      },
    }),
  });
  if (!response.ok) throw new Error('Trigger returned ' + response.status);
  const { id } = await response.json();
  if (!id || typeof id !== 'string') throw new Error('Missing Trigger run id');
  return id;
}
