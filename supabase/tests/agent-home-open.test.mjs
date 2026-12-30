// Run from the project root with node --test supabase/tests/agent-home-open.test.mjs
import { readFile } from 'node:fs/promises';
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { PGlite } from '@electric-sql/pglite';

const migration = (name) => readFile('supabase/migrations/' + name + '.sql', 'utf8');
test('Home only claims eligible agents once per Eastern day and preserves manual allowance', async () => {
  const db = new PGlite();
  try {
    const queue = await migration('20260303000002_agent_generation_v2_queue');
    await db.exec(`
      CREATE ROLE authenticated;
      CREATE ROLE anon;
      CREATE ROLE service_role;
      CREATE TABLE avatar_profiles(id uuid PRIMARY KEY, user_id uuid, is_active bool, auto_generate bool);
      CREATE FUNCTION can_use_agent_autopilot(uuid) RETURNS boolean LANGUAGE sql AS
        $$ SELECT $1 = '00000000-0000-0000-0000-000000000001'::uuid $$;
      CREATE FUNCTION update_updated_at() RETURNS trigger LANGUAGE plpgsql AS
        $$ BEGIN RETURN NEW; END $$;
    `);
    await db.exec(
      queue.slice(
        queue.indexOf('CREATE TABLE IF NOT EXISTS public.agent_generation_runs'),
        queue.indexOf('request_idempotency_key IS NOT NULL;') +
          'request_idempotency_key IS NOT NULL;'.length,
      ),
    );
    await db.exec(`
      ALTER TABLE agent_generation_runs ADD COLUMN run_scope text DEFAULT 'daily',
        ADD COLUMN engine_version text DEFAULT 'v2', ADD COLUMN dry_run boolean DEFAULT false;
      INSERT INTO avatar_profiles
        SELECT n::text::uuid, '00000000-0000-0000-0000-000000000001', true, false
        FROM (SELECT lpad(i::text,32,'0') n FROM generate_series(1,8) i) agents;
      UPDATE avatar_profiles SET is_active=false WHERE id::text LIKE '%2';
      UPDATE avatar_profiles SET auto_generate=true WHERE id::text LIKE '%3';
      UPDATE avatar_profiles SET user_id='00000000-0000-0000-0000-000000000002' WHERE id::text LIKE '%4';
      INSERT INTO agent_generation_runs(avatar_id,user_id,generation_type,target_date,run_scope,status)
        SELECT id,user_id,'manual',(now() AT TIME ZONE 'America/New_York')::date,
          CASE WHEN id::text LIKE '%6' THEN 'weekly' ELSE 'daily' END,'succeeded'
        FROM avatar_profiles WHERE right(id::text,1) IN ('5','6','7');
      UPDATE agent_generation_runs SET dry_run=true WHERE avatar_id::text LIKE '%7';
      INSERT INTO agent_generation_runs(avatar_id,user_id,generation_type,target_date,status)
        SELECT id,user_id,'auto',(now() AT TIME ZONE 'America/New_York')::date-1,'processing'
        FROM avatar_profiles WHERE id::text LIKE '%8';
    `);
    await db.exec(await migration('20261222120000_agent_home_open'));
    const football = await migration('20260706000000_weekly_parlays_and_deletes');
    const key = football.indexOf('CREATE OR REPLACE FUNCTION public.football_week_key');
    await db.exec(football.slice(key, football.indexOf('$$;', key) + 3));
    await db.exec(`
      CREATE TABLE profiles(user_id uuid PRIMARY KEY, last_seen_at timestamptz);
      INSERT INTO profiles SELECT DISTINCT user_id, now() - interval '6 days' FROM avatar_profiles;
      ALTER TABLE avatar_profiles ADD COLUMN auto_generate_time time DEFAULT '00:00',
        ADD COLUMN auto_generate_timezone text DEFAULT 'America/New_York',
        ADD COLUMN last_auto_generated_at timestamptz, ADD COLUMN preferred_sports text[];
      UPDATE avatar_profiles SET auto_generate = true WHERE right(id::text,1) in ('2','4','5');
    `);
    await db.exec(await migration('20261223234500_agent_schedule_fallback'));
    const due = async (clock = 'now()') =>
      (await db.query(`SELECT * FROM select_due_auto_avatars_v3_trigger(${clock})`)).rows
        .map((r) => r.avatar_id.slice(-1));
    const claim = async (user = 1) =>
      (await db.query(
        'SELECT * FROM claim_agent_home_checks($1) ORDER BY agent_id',
        [String(user).padStart(32, '0')],
      )).rows;
    assert.deepEqual(await claim(2), []);
    assert.deepEqual(await due(), [], 'inactive owners get no scheduled jobs');
    await db.exec("UPDATE profiles SET last_seen_at=now()-interval '5 days'");
    assert.deepEqual(await due(), [], 'exactly five days is inactive');
    await db.exec("UPDATE profiles SET last_seen_at=now()-interval '4 days'");
    assert.deepEqual(await due(), ['3'], 'paused, manual and ineligible owners stay out');
    await db.exec("UPDATE avatar_profiles SET auto_generate_time='09:00' WHERE right(id::text,1)='3'");
    const at = (time) => `((now() AT TIME ZONE 'America/New_York')::date + time '${time}') AT TIME ZONE 'America/New_York'`;
    assert.deepEqual(await due(at('08:59')), []);
    assert.deepEqual(await due(at('09:00')), ['3']);
    await db.exec("UPDATE profiles SET last_seen_at=now()-interval '10 days'");
    const first = await claim();
    assert.deepEqual(first.map((r) => r.agent_id.slice(-1)), ['1', '3', '6', '7']);
    assert.deepEqual(await claim(), []);
    await db.exec("UPDATE agent_generation_runs SET status='succeeded' WHERE generation_type='auto'");
    assert.deepEqual((await claim()).map((r) => r.agent_id.slice(-1)), ['8']);
    assert.deepEqual(await claim(), []);
    const result = await db.query(`SELECT COUNT(*)::int AS n FROM agent_generation_runs
      WHERE generation_type='auto' AND engine_version='v3_trigger' AND run_scope='daily'
        AND request_idempotency_key LIKE 'home-open:%'
        AND target_date=(now() AT TIME ZONE 'America/New_York')::date`);
    assert.equal(result.rows[0].n, 5);
    assert.deepEqual(await due(at('14:00')), [], 'first open consumed the fallback, including passes');
    const owners = await db.query(`SELECT last_seen_at > now()-interval '1 minute' AS seen
      FROM profiles ORDER BY user_id`);
    assert.deepEqual(owners.rows.map(r => r.seen), [true, false]);
    assert.deepEqual((await due(at("12:00") + " + interval '1 day'")).sort(), ["3", "5"], "a manual check should not count tomorrow");
    assert.deepEqual(await due("now() + interval '6 days'"), []);
    // A scheduler win has no home marker and must survive a later app open.
    await db.exec(`
      DELETE FROM agent_generation_runs WHERE right(avatar_id::text,1)='3';
      INSERT INTO agent_generation_runs(avatar_id,user_id,generation_type,target_date,status)
        SELECT id,user_id,'auto',(now() AT TIME ZONE 'America/New_York')::date,'succeeded'
        FROM avatar_profiles WHERE right(id::text,1)='3';
    `);
    assert.deepEqual(await claim(), []);
    assert.deepEqual(await due(at('14:00')), []);
    const [schedule] = (await db.query("SELECT request_idempotency_key FROM agent_generation_runs WHERE right(avatar_id::text,1)='3'")).rows;
    assert.equal(schedule.request_idempotency_key, null);
    // Exercise the full standard roster rather than the old eight-seat cap.
    await db.exec(`
      TRUNCATE agent_generation_runs;
      DELETE FROM avatar_profiles;
      INSERT INTO avatar_profiles(id, user_id, is_active, auto_generate)
        SELECT lpad(i::text, 32, '0')::uuid, '00000000-0000-0000-0000-000000000001', true, i % 2 = 0
        FROM generate_series(1, 10) i;
    `);
    assert.equal((await claim()).length, 10);
    assert.deepEqual(await claim(), []);
    assert.deepEqual(await due(), []);
    // A grandfathered roster has 39 active agents. All 29 additional
    // agents should run even when scheduled. The five paused ones never do.
    await db.exec(`
      INSERT INTO avatar_profiles(id, user_id, is_active, auto_generate)
        SELECT lpad(i::text, 32, '0')::uuid, '00000000-0000-0000-0000-000000000001', i <= 39, true
        FROM generate_series(11, 44) i;
    `);
    assert.equal((await claim()).length, 29);
    assert.deepEqual(await claim(), []);
    assert.deepEqual(await due(), []);
    const counts = await db.query(`
      SELECT count(*)::int AS total, count(distinct avatar_id)::int AS agents
      FROM agent_generation_runs r JOIN avatar_profiles a ON a.id = r.avatar_id WHERE a.is_active
    `);
    assert.deepEqual(counts.rows, [{ total: 39, agents: 39 }]);
    await db.exec('SET ROLE authenticated');
    await assert.rejects(claim(), /permission denied/);
    await assert.rejects(due(), /permission denied/);
  } finally {
    await db.close();
  }
});
