// =============================================================================
// Send Agent Win Alerts
// Groups an owner's newly graded wins into one push. The database decides who
// is due (claim), rechecks each alert (prepare) and records it (finish).
//
// Auth: x-internal-secret, or Bearer <SUPABASE_SERVICE_ROLE_KEY>.
// Needs no new secrets. APNs and FCM delivery use ../shared/pushTransport.ts.
// For scheduling and rollout, see
// .claude/docs/agents/26_RESULTS_RECAP_AND_WIN_ALERTS.md.
// =============================================================================

import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.39.3';
import { sendPush } from '../shared/pushTransport.ts';
import { runWinAlerts, type Prepared } from './worker.ts';

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });

serve(async (req) => {
  if (req.method !== 'POST') return json({ error: 'Method not allowed' }, 405);
  const url = Deno.env.get('SUPABASE_URL') ?? '';
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
  const secret = Deno.env.get('INTERNAL_FUNCTION_SECRET') ?? '';
  if (!url || !serviceKey) return json({ error: 'Missing Supabase configuration' }, 500);
  const allowed = (!!secret && req.headers.get('x-internal-secret') === secret) ||
    req.headers.get('Authorization') === `Bearer ${serviceKey}`;
  if (!allowed) return json({ error: 'Unauthorized' }, 401);

  const db = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const worker = `wins-${crypto.randomUUID()}`;
  const call = async (name: string, args: Record<string, unknown>) => {
    const { data, error } = await db.rpc(name, args);
    if (error) throw new Error(`${name}: ${error.message}`);
    return data;
  };
  try {
    const totals = await runWinAlerts({
      claim: async (limit) =>
        ((await call('claim_agent_win_alerts', { p_worker_id: worker, p_limit: limit })) as { batch_id: string }[] ?? [])
          .map((row) => row.batch_id),
      prepare: async (id) =>
        await call('prepare_agent_win_alert', { p_batch_id: id, p_worker_id: worker }) as Prepared,
      send: (tokens, content) => sendPush(tokens, content, { analyticsDb: db }),
      finish: async (id, result) => {
        await call('finish_agent_win_alert', {
          p_batch_id: id, p_worker_id: worker, p_status: result.status, p_reason: result.reason ?? null,
          p_attempted: result.attempted ?? 0, p_succeeded: result.succeeded ?? 0,
          p_dead_tokens: result.deadTokens ?? [],
        });
      },
    });
    console.log('[agent-wins]', JSON.stringify(totals));
    return json({ ok: true, totals });
  } catch (error) {
    console.error('[agent-wins]', (error as Error).message);
    return json({ error: 'Win alerts failed' }, 500);
  }
});
