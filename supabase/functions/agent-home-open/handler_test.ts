import assert from 'node:assert/strict';
import { handle } from './handler.ts';

Deno.test('Home starts only server-selected agents and polls without dispatching or billing', async () => {
  const env: Record<string, string> = {
    SUPABASE_URL: 'https://example.invalid',
    SUPABASE_SERVICE_ROLE_KEY: 'fake',
    AGENT_HOME_CHECKS_ENABLED: 'true',
    TRIGGER_SECRET_KEY_PROD: 'fake',
  };
  const before = Object.keys(env).map((key) => [key, Deno.env.get(key)] as const);
  const originalFetch = globalThis.fetch;
  const requests: string[] = [];
  const jobs: Record<string, unknown>[] = [];
  let failDispatch = false;
  const invoke = (body: unknown, token = 'test') =>
    handle(
      new Request('https://example.invalid', {
        method: 'POST',
        headers: token ? { Authorization: 'Bearer ' + token } : {},
        body: JSON.stringify(body),
      }),
    );
  try {
    for (const [key, value] of Object.entries(env)) Deno.env.set(key, value);
    globalThis.fetch = async (input, init) => {
      const r = new Request(input, init);
      const url = new URL(r.url);
      const name = url.pathname.split('/').pop()!;
      requests.push(name);
      switch (name) {
        case 'user':
          return Response.json({
            id: 'owner',
            is_anonymous: r.headers.get('Authorization') === 'Bearer guest',
          });
        case 'has_role':
          return Response.json(true);
        case 'claim_agent_home_checks':
          assert.deepEqual(await r.json(), { p_user_id: 'owner' });
          return Response.json([{ agent_id: 'agent', slate_date: '2026-12-22', ledger_id: 'ledger' }]);
        case 'trigger':
          jobs.push(await r.json());
          return failDispatch
            ? new Response(null, { status: 503 })
            : Response.json({ id: 'trigger-id' });
        case 'agent_generation_runs':
          if (r.method === 'PATCH') {
            const patch = await r.json();
            if (failDispatch) {
              assert.equal(url.searchParams.get('status'), 'eq.queued');
              assert.equal(patch.status, 'failed_terminal');
            } else assert.equal(patch.trigger_run_id, 'trigger-id');
            return new Response(null, { status: 204 });
          }
          assert.equal(url.searchParams.get('user_id'), 'eq.owner');
          assert.equal(url.searchParams.get('run_scope'), 'eq.daily');
          return Response.json(failDispatch ? [] : [{ avatar_id: 'agent' }, { avatar_id: 'agent' }]);
        default:
          throw new Error('Unexpected request: ' + name);
      }
    };
    assert.equal((await invoke({}, '')).status, 401);
    assert.equal((await invoke({ avatar_id: 'other' })).status, 400);
    assert.equal((await invoke({ status_only: 'false' })).status, 400);
    assert.equal((await invoke({}, 'guest')).status, 401);
    requests.length = 0;
    assert.deepEqual(await (await invoke({ status_only: true })).json(), {
      active_avatar_ids: ['agent'],
    });
    assert.deepEqual(requests, ['user', 'agent_generation_runs']);
    Deno.env.set('AGENT_HOME_CHECKS_ENABLED', 'false');
    await invoke({});
    assert.equal(jobs.length, 0);
    Deno.env.set('AGENT_HOME_CHECKS_ENABLED', 'true');
    assert.deepEqual(await (await invoke({})).json(), { active_avatar_ids: ['agent'] });
    assert.equal(jobs.length, 1);
    assert.deepEqual(jobs[0].payload, {
      ledgerRunId: 'ledger',
      avatarId: 'agent',
      targetDate: '2026-12-22',
      generationType: 'auto',
      window: 'day',
    });
    assert.equal((jobs[0].options as Record<string, string>).idempotencyKey, 'auto:agent:2026-12-22');
    failDispatch = true;
    assert.deepEqual(await (await invoke({})).json(), { active_avatar_ids: [] });
  } finally {
    globalThis.fetch = originalFetch;
    for (const [k, v] of before) v === undefined ? Deno.env.delete(k) : Deno.env.set(k, v);
  }
});
