// deno-lint-ignore no-import-prefix -- use the same pinned SDK as the other Edge functions.
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.39.3';
import { resolvePremiumAccess } from '../shared/entitlements.ts';
import { type Claim, dispatchHomeCheck } from './dispatch.ts';

const reply = (ids: string[], status = 200) =>
  Response.json({ active_avatar_ids: ids }, { status, headers: { 'Cache-Control': 'no-store' } });

export async function handle(req: Request): Promise<Response> {
  if (req.method !== 'POST') return reply([], 405);
  const token = req.headers.get('Authorization')?.match(/^Bearer (\S+)$/i)?.[1];
  if (!token) return reply([], 401);
  const body = await req.json().catch(() => null);
  // Only an explicit empty object can start work. Malformed polls fail closed.
  if (
    !body || typeof body !== 'object' || Array.isArray(body) ||
    (Object.keys(body).length &&
      (Object.keys(body).length !== 1 || body.status_only !== true))
  ) {
    return reply([], 400);
  }
  try {
    const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: { user }, error } = await db.auth.getUser(token);
    if (error || !user || user.is_anonymous) return reply([], 401);

    // Status polling never calls billing or claims work. Keep the launch switch
    // off until the migration and the push suppression are both in place.
    if (!body.status_only && Deno.env.get('AGENT_HOME_CHECKS_ENABLED') === 'true') {
      const secret = Deno.env.get('TRIGGER_SECRET_KEY_PROD');
      if (!secret) return reply([], 503);
      const access = await resolvePremiumAccess(db, user.id);
      if (!access.hasPremiumAccess) return reply([], 403);
      const { data, error: claimError } = await db.rpc('claim_agent_home_checks', {
        p_user_id: user.id,
      });
      if (claimError) throw claimError;
      await Promise.all(((data ?? []) as Claim[]).map(async (job) => {
        let id: string;
        try {
          id = await dispatchHomeCheck(job, user.id, secret);
        } catch {
          // A worker may already have started after a transport timeout.
          // Never replace a processing or completed result with a dispatch error.
          const { error: markError } = await db.from('agent_generation_runs')
            .update({
              status: 'failed_terminal',
              error_code: 'HOME_START_FAILED',
              completed_at: new Date().toISOString(),
            })
            .eq('id', job.ledger_id).eq('status', 'queued');
          if (markError) console.error('Home failure could not be saved', job.ledger_id);
          return;
        }
        // The task was accepted. A failure to persist its handle must never
        // convert it to a dispatch failure or cause another submission.
        const { error: updateError } = await db.from('agent_generation_runs')
          .update({ trigger_run_id: id }).eq('id', job.ledger_id);
        if (updateError) console.error('Home run handle could not be saved', job.ledger_id);
      }));
    }

    const { data: live, error: readError } = await db.from('agent_generation_runs')
      .select('avatar_id').eq('user_id', user.id).eq('engine_version', 'v3_trigger')
      .eq('run_scope', 'daily').eq('dry_run', false)
      .in('status', ['queued', 'processing', 'leased', 'failed_retryable'])
      .gte('created_at', new Date(Date.now() - 12 * 60_000).toISOString());
    if (readError) throw readError;
    return reply([...new Set((live ?? []).map((row) => String(row.avatar_id)))]);
  } catch {
    console.error('Home agent check unavailable');
    return reply([], 503);
  }
}
