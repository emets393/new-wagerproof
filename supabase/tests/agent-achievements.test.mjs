// Agent medal storage, rules, queue and access, on the real table definitions.
// agent_history_medals() is a stub that returns rows from the test table `proven`.
//
//   npm install --prefix /private/tmp/wagerproof-medals-test @electric-sql/pglite
//   PGLITE=/private/tmp/wagerproof-medals-test/node_modules/@electric-sql/pglite/dist/index.js \
//     node --test supabase/tests/agent-achievements.test.mjs
import { readFile } from 'node:fs/promises';
import { after, before, test } from 'node:test';
import assert from 'node:assert/strict';

const { PGlite } = await import(process.env.PGLITE ?? '@electric-sql/pglite');
const migration = (name) => readFile(new URL(`../migrations/${name}.sql`, import.meta.url), 'utf8');
const cut = (sql, from, to) => sql.slice(sql.indexOf(from), sql.indexOf(to, sql.indexOf(from)) + to.length);
const id = (n) => `00000000-0000-0000-0000-${String(n).padStart(12, '0')}`;
const OWNER = id(1), OTHER = id(2), TIERED = id(3), OLD_AGENT = id(101);

let db, medals, nextAgent = 200;
const rows = async (sql, args) => (await db.query(sql, args)).rows;
const as = async (user, sql, args) => {
  await db.exec(`SET request.jwt.claim.sub = '${user ?? ''}'; SET ROLE ${user ? 'authenticated' : 'anon'};`);
  try { return await rows(sql, args); } finally { await db.exec("RESET ROLE; SET request.jwt.claim.sub = '';"); }
};
const agent = async (owner = OWNER, isPublic = true) => {
  const a = id(nextAgent++);
  await db.query('INSERT INTO avatar_profiles(id,user_id,name,is_public) VALUES($1,$2,$3,$4)', [a, owner, a, isPublic]);
  return a;
};
const prove = (a, medal, grade = 1, day = 'CURRENT_DATE') =>
  db.exec(`INSERT INTO proven VALUES('${a}','${medal}',${grade},${day})`);
const refresh = async (a, now = 'now()') => (await rows(`SELECT refresh_agent_medals('${a}',${now}) n`))[0].n;
const held = async (a) => (await rows(
  'SELECT achievement_id, grade FROM agent_medal_awards WHERE avatar_id=$1 ORDER BY 1,2', [a],
)).map((r) => `${r.achievement_id.split('.')[2]}#${r.grade}`);
const settle = (a, count, offset = 0) => db.exec(`
  INSERT INTO avatar_picks(avatar_id,game_id,sport,matchup,game_date,bet_type,pick_selection,odds,confidence,
    reasoning_text,archived_game_data,archived_personality,result)
  SELECT '${a}','g'||i||'-${offset}','nba','m',date '2026-01-01','spread','s','-110',3,'','{}','{}','won'
  FROM generate_series(1,${count}) i`);
const drain = () => db.exec('CALL drain_agent_medal_queue()');
const makeDue = () => db.exec('UPDATE agent_medal_queue SET run_after = now()');

before(async () => {
  db = new PGlite();
  const parlays = await migration('20260622000001_avatar_parlays');
  const weekly = await migration('20260706000000_weekly_parlays_and_deletes');
  const engine = await migration('20260609000000_agent_generation_v3_engine');
  const tiers = await migration('20260914180000_subscription_tier_access');
  await db.exec(`
    CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role;
    CREATE SCHEMA auth; CREATE TABLE auth.users(id uuid PRIMARY KEY);
    CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS
      $$ SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
    GRANT USAGE ON SCHEMA public, auth TO anon, authenticated, service_role;
    ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;
    ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO anon, authenticated, service_role;
    CREATE FUNCTION has_role(uuid, text) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
    CREATE SCHEMA cron; CREATE TABLE cron.job(jobname text PRIMARY KEY, schedule text, command text);
    CREATE FUNCTION cron.schedule(text,text,text) RETURNS bigint LANGUAGE sql AS
      $$ INSERT INTO cron.job VALUES($1,$2,$3) RETURNING 1::bigint $$;
    CREATE FUNCTION cron.unschedule(text) RETURNS boolean LANGUAGE plpgsql AS
      $$ BEGIN DELETE FROM cron.job WHERE jobname=$1; IF NOT FOUND THEN RAISE EXCEPTION 'no job'; END IF; RETURN true; END $$;
  `);
  await db.exec(await migration('20260205000001_create_avatar_tables'));
  await db.exec(await migration('20260205000002_create_avatar_rls_policies'));
  await db.exec(parlays);
  await db.exec(cut(await migration('20260303000002_agent_generation_v2_queue'),
    'CREATE TABLE IF NOT EXISTS public.agent_generation_runs', '\n);'));
  await db.exec(cut(engine, 'ALTER TABLE public.agent_generation_runs', 'governor trip reason or NULL'));
  await db.exec(cut(weekly, 'ALTER TABLE public.avatar_parlays', 'week_key date;'));
  await db.exec(cut(weekly, 'ALTER TABLE public.agent_generation_runs', 'week_key date;'));
  await db.exec(cut(tiers, 'create table public.subscription_tier_access', ');\n'));
  await db.exec(cut(tiers, 'create function public.tiered_agent_access_restricted', '$$;'));
  await db.exec(await migration('20260305000006_rebuild_get_leaderboard_v2_stable'));
  await db.exec(`
    INSERT INTO auth.users SELECT ('00000000-0000-0000-0000-'||lpad(n::text,12,'0'))::uuid
      FROM (SELECT generate_series(1,3) UNION SELECT generate_series(1000,1120)) u(n);
    INSERT INTO subscription_tier_access(user_id,tier,is_tiered_customer) VALUES('${TIERED}','standard',true);
    INSERT INTO avatar_profiles(id,user_id,name,is_public) VALUES('${OLD_AGENT}','${OWNER}','old',true);
  `);
  medals = await migration('20261224180000_agent_achievements');
  await assert.rejects(db.exec(medals), /agent_history_medals/, 'refuses to install before the helper');
  await db.exec(`
    CREATE TABLE proven(avatar_id uuid, achievement_id text, grade integer, earned_on date);
    CREATE FUNCTION agent_history_medals(p_avatar_id uuid, p_today date)
      RETURNS TABLE(achievement_id text, grade integer, earned_on date) LANGUAGE plpgsql STABLE AS $$
      BEGIN
        IF EXISTS(SELECT 1 FROM proven p WHERE p.avatar_id=p_avatar_id AND p.achievement_id='boom') THEN
          RAISE EXCEPTION 'helper failed';
        END IF;
        RETURN QUERY SELECT p.achievement_id,p.grade,p.earned_on FROM proven p WHERE p.avatar_id=p_avatar_id;
      END $$;
  `);
  await db.exec(medals);
});
after(() => db.close());

test('the catalogue matches the app without Quick Start', async () => {
  const app = JSON.parse(await readFile(
    new URL('../../wagerproof-ios-native/Wagerproof/Resources/AgentMedals.json', import.meta.url), 'utf8'));
  const expected = app.medals.filter((m) => m.id !== 'agent.craft.quick-start').map((m) => `${m.id}:${m.grades}`).sort();
  const actual = (await rows('SELECT achievement_id, max_grade FROM agent_medal_catalog'))
    .map((r) => `${r.achievement_id}:${r.max_grade}`).sort();
  assert.equal(actual.length, 44);
  assert.deepEqual(actual, expected);
});

test('the first import is silent, later medals celebrate, and re-running the file is safe', async () => {
  await prove(OLD_AGENT, 'agent.orbit.crescent');
  await prove(OLD_AGENT, 'agent.craft.quick-start');
  await drain();
  assert.deepEqual(await held(OLD_AGENT), ['crescent#1'], 'Quick Start is never stored');
  assert.deepEqual(await as(OWNER, 'SELECT * FROM get_unseen_agent_medals()'), []);
  assert.equal((await rows('SELECT count(*)::int n FROM agent_medal_queue'))[0].n, 0);

  await prove(OLD_AGENT, 'agent.range.interlock');
  assert.equal(await refresh(OLD_AGENT), 1);
  assert.equal(await refresh(OLD_AGENT), 0, 'no duplicates');
  assert.deepEqual((await as(OWNER, 'SELECT achievement_id FROM get_unseen_agent_medals()')).map((r) => r.achievement_id),
    ['agent.range.interlock']);

  await db.exec(medals);
  assert.equal((await rows('SELECT count(*)::int n FROM cron.job'))[0].n, 3);
  assert.equal((await rows('SELECT count(*)::int n FROM agent_medal_state WHERE needs_import'))[0].n, 0);
  await as(OWNER, 'SELECT ack_agent_medals($1::jsonb)',
    [JSON.stringify([{ avatar_id: OLD_AGENT, achievement_id: 'agent.range.interlock', grade: 1 }])]);
});

test('a new agent celebrates its first medal; awards outlive the record that earned them', async () => {
  const a = await agent();
  await prove(a, 'agent.edge.flint');
  await prove(a, 'agent.foundation.cornerstone', 1, 'CURRENT_DATE - 60');
  await refresh(a);
  const unseen = await as(OWNER, 'SELECT * FROM get_unseen_agent_medals() WHERE avatar_id=$1', [a]);
  assert.deepEqual(unseen.map((r) => r.achievement_id), ['agent.edge.flint'], 'an old medal is saved quietly');
  await db.exec(`DELETE FROM proven WHERE avatar_id='${a}'`);
  await refresh(a);
  assert.deepEqual(await held(a), ['flint#1', 'cornerstone#1'].sort((x, y) => (x < y ? 1 : -1)));
  await db.exec(`DELETE FROM avatar_profiles WHERE id='${a}'`);
  assert.deepEqual(await held(a), []);
});

test('grades upgrade, and acknowledging one covers the lower ones', async () => {
  const a = await agent();
  await prove(a, 'agent.specialist.gridiron', 1);
  await prove(a, 'agent.specialist.gridiron', 2);
  await refresh(a);
  const unseen = () => as(OWNER, 'SELECT grade FROM get_unseen_agent_medals() WHERE avatar_id=$1', [a]);
  const ack = (user, grade) => as(user, 'SELECT ack_agent_medals($1::jsonb)',
    [JSON.stringify([{ avatar_id: a, achievement_id: 'agent.specialist.gridiron', grade }])]);
  assert.deepEqual(await unseen(), [{ grade: 2 }]);
  await ack(OTHER, 2);
  assert.deepEqual(await unseen(), [{ grade: 2 }], "another user can't acknowledge it");
  await ack(OWNER, 2);
  assert.deepEqual(await unseen(), []);
  await prove(a, 'agent.specialist.gridiron', 3);
  await refresh(a);
  assert.deepEqual(await unseen(), [{ grade: 3 }]);
  assert.deepEqual(await as(OWNER, 'SELECT grade FROM get_agent_medals($1)', [a]), [{ grade: 3 }]);
});

test('reads respect ownership, privacy and tier; clients cannot write', async () => {
  const open = await agent(), closed = await agent(OWNER, false), tiered = await agent(TIERED);
  for (const a of [open, closed, tiered]) { await prove(a, 'agent.edge.flint'); await refresh(a); }
  const read = (user, a) => as(user, 'SELECT * FROM get_agent_medals($1)', [a]);
  assert.equal((await read(OWNER, closed)).length, 1);
  assert.equal((await read(OTHER, open)).length, 1);
  assert.equal((await read(OTHER, closed)).length, 0);
  assert.deepEqual(await as(OTHER, 'SELECT * FROM get_unseen_agent_medals()'), []);
  await assert.rejects(read(TIERED, tiered), /requires WagerProof Pro/);
  assert.deepEqual(await as(TIERED, 'SELECT * FROM get_unseen_agent_medals()'), []);
  for (const sql of ['SELECT * FROM get_agent_medals(gen_random_uuid())', 'SELECT * FROM get_unseen_agent_medals()',
    "SELECT ack_agent_medals('[]')"]) await assert.rejects(as(null, sql), /permission denied/);
  for (const sql of ['SELECT * FROM agent_medal_awards', 'SELECT * FROM agent_rank_snapshots',
    'UPDATE agent_medal_awards SET grade=3', 'DELETE FROM agent_medal_queue', `SELECT refresh_agent_medals('${open}')`,
    'SELECT capture_agent_rank_snapshot()', 'SELECT queue_due_agent_medals()', 'SELECT * FROM _claim_agent_medal_job()',
    'CALL drain_agent_medal_queue()']) await assert.rejects(as(OWNER, sql), /permission denied/, sql);
  await assert.rejects(as(OWNER, "SELECT ack_agent_medals('{}')"), /must be an array/);
});

test('Patience counts only finished days with a real pass', async () => {
  const a = await agent();
  await settle(a, 49);
  const run = (day, extra = {}) => {
    const r = { avatar_id: a, user_id: OWNER, generation_type: 'manual', target_date: day, status: 'succeeded',
      picks_generated: 0, no_games: false, weak_slate: false, output_tokens: 500, v3_engine_used: 'v3',
      engine_version: 'v3', ...extra };
    const keys = Object.keys(r);
    return db.query(`INSERT INTO agent_generation_runs(${keys}) VALUES(${keys.map((_, i) => `$${i + 1}`)})`, Object.values(r));
  };
  for (let d = 1; d <= 9; d++) await run(`2026-03-0${d}`);
  await run('2026-03-01'); // the same day twice
  await run('2026-03-11', { no_games: true });
  await run('2026-03-12', { weak_slate: true });
  await run('2026-03-13', { output_tokens: 0 }); // owner without Pro
  await run('2026-03-14', { v3_fallback_reason: 'no_clean_submit' });
  await run('2026-03-15', { dry_run: true });
  await run('2026-03-16', { run_scope: 'weekly' });
  await run('2026-03-17', { status: 'failed_terminal' });
  await run('2026-03-18'); await run('2026-03-18', { picks_generated: 2 });
  await run('2026-03-19', { v3_tool_trace: '[{"name":"submit_parlay","ok":true}]' }); // parlay later deleted
  await run('2026-01-01'); // the settled picks are on this day
  await run('2026-04-01');
  const at = (time) => refresh(a, `timestamptz '${time}'`);
  await settle(a, 1, 1);
  await at('2026-04-01 23:00-04');
  assert.deepEqual(await held(a), [], 'today is not over');
  await db.exec(`UPDATE avatar_picks SET result='pending' WHERE avatar_id='${a}' AND game_id='g1-1'`);
  await at('2026-04-02 12:00-04');
  assert.deepEqual(await held(a), [], '49 settled is not enough');
  await db.exec(`UPDATE avatar_picks SET result='push' WHERE avatar_id='${a}' AND game_id='g1-1'`);
  await at('2026-04-02 12:00-04');
  assert.deepEqual(await rows(`SELECT achievement_id, earned_on::text FROM agent_medal_awards WHERE avatar_id='${a}'`),
    [{ achievement_id: 'agent.composure.patience', earned_on: '2026-04-01' }]);
});

test('follower medals need 7 days, skip the owner, and need a public agent', async () => {
  const a = await agent(OWNER, false);
  const follow = (from, to, age) => db.exec(`INSERT INTO user_avatar_follows(user_id,avatar_id,followed_at)
    SELECT ('00000000-0000-0000-0000-'||lpad(n::text,12,'0'))::uuid,'${a}',now()-interval '${age}' FROM generate_series(${from},${to}) n`);
  await follow(1000, 1008, '10 days');
  await follow(1, 1, '10 days'); // the owner
  await follow(1009, 1009, '6 days 23 hours');
  await db.exec(`UPDATE avatar_profiles SET is_public=true WHERE id='${a}'`);
  await refresh(a);
  assert.deepEqual(await held(a), []);
  await db.exec(`UPDATE avatar_profiles SET is_public=false WHERE id='${a}'`);
  await refresh(a, "now()+interval '2 hours'");
  assert.deepEqual(await held(a), [], 'private');
  await db.exec(`UPDATE avatar_profiles SET is_public=true WHERE id='${a}'`);
  await refresh(a, "now()+interval '2 hours'");
  assert.deepEqual(await held(a), ['word-of-mouth#1']);
  await follow(1010, 1099, '8 days');
  await refresh(a, "now()+interval '2 hours'");
  assert.deepEqual(await held(a), ['beacon#1', 'word-of-mouth#1']);

  const b = await agent();
  await as(id(1100), 'INSERT INTO user_avatar_follows(user_id,avatar_id,followed_at) VALUES($1,$2,$3)', [id(1100), b, '2020-01-01']);
  assert.ok((await rows(`SELECT followed_at > now()-interval '1 minute' ok FROM user_avatar_follows WHERE avatar_id='${b}'`))[0].ok,
    'a client cannot backdate a follow');
});

test('ranking medals need 7 captured days in a row', async () => {
  const cache = (a, units, total, wins = 60) => db.exec(`INSERT INTO avatar_performance_cache(avatar_id,total_picks,wins,losses,win_rate,net_units)
    VALUES('${a}',${total},${wins},40,0.6,${units}) ON CONFLICT(avatar_id) DO UPDATE SET total_picks=excluded.total_picks, net_units=excluded.net_units`);
  assert.equal((await rows('SELECT capture_agent_rank_snapshot() n'))[0].n, 0);
  assert.equal((await rows('SELECT count(*)::int n FROM agent_rank_days'))[0].n, 0, 'an empty board is not a captured day');

  const first = await agent(), second = await agent(), tie = await agent(), few = await agent();
  await cache(first, 50, 100); await cache(second, 40, 100); await cache(tie, 40, 100); await cache(few, 30, 99);
  // Day 0 is tomorrow, so every snapshot is later than any visibility change so far.
  const day = (n) => `((now() AT TIME ZONE 'America/New_York')::date + ${n + 1} + time '07:30') AT TIME ZONE 'America/New_York'`;
  const snap = async (n) => (await rows(`SELECT capture_agent_rank_snapshot(${day(n)}) n`))[0].n;
  const check = async (n) => { for (const a of [first, second, tie, few]) await refresh(a, day(n)); };

  assert.equal(await snap(0), 4);
  assert.equal(await snap(0), 0, 'once a day');
  assert.deepEqual(
    (await rows('SELECT avatar_id FROM agent_rank_snapshots ORDER BY rank')).map((r) => r.avatar_id),
    (await rows('SELECT avatar_id FROM get_leaderboard_v2()')).map((r) => r.avatar_id), 'same order as the leaderboard');
  for (const n of [1, 2, 4, 5]) await snap(n); // day 3 is missed
  await check(5);
  assert.deepEqual(await held(first), []);
  // `second` leaves and comes back between two snapshots.
  await db.exec(`UPDATE avatar_profiles SET is_public=false WHERE id='${second}'; UPDATE avatar_profiles SET is_public=true WHERE id='${second}';
    UPDATE agent_medal_state SET went_private_at=${day(5)} + interval '1 hour' WHERE avatar_id='${second}'`);
  await snap(6); await check(6);
  assert.deepEqual(await held(first), [], 'six captured days');
  await snap(7); await check(7);
  assert.deepEqual(await held(first), ['contender#1', 'headliner#1', 'titleholder#1']);
  assert.deepEqual(await held(tie), ['contender#1', 'headliner#1']);
  assert.deepEqual(await held(second), [], 'going private started a new run');
  assert.deepEqual(await held(few), [], '99 settled');

  // Reaching 100 settled finishes a run that is already long enough.
  await cache(few, 30, 100);
  await snap(8); await check(8);
  assert.deepEqual(await held(few), ['contender#1', 'headliner#1']);
  for (let n = 9; n <= 12; n++) await snap(n);
  await check(12);
  assert.deepEqual(await held(second), ['contender#1', 'headliner#1']);

  // A captured day without the agent breaks its run.
  const late = await agent();
  await cache(late, 20, 200);
  for (let n = 13; n <= 18; n++) await snap(n);
  await cache(late, 20, 0); await db.exec(`UPDATE avatar_performance_cache SET wins=0,losses=0 WHERE avatar_id='${late}'`);
  await snap(19);
  await db.exec(`UPDATE avatar_performance_cache SET wins=60,losses=40,total_picks=200 WHERE avatar_id='${late}'`);
  await snap(20);
  await refresh(late, day(20));
  assert.deepEqual(await held(late), []);
});

test('grading queues work without calculating, and failures stay contained', async () => {
  await db.exec('DELETE FROM agent_medal_queue');
  const good = await agent(), bad = await agent();
  for (const a of [good, bad]) await settle(a, 2);
  const queued = async (a) => (await rows('SELECT count(*)::int n FROM agent_medal_queue WHERE avatar_id=$1', [a]))[0].n;
  assert.equal(await queued(good), 2);
  await db.exec(`UPDATE avatar_picks SET actual_result='x' WHERE avatar_id='${good}'`);
  assert.equal(await queued(good), 2, 'an unrelated change queues nothing');
  await db.exec(`UPDATE avatar_picks SET result='lost' WHERE avatar_id='${good}' AND game_id='g1-0'`);
  assert.equal(await queued(good), 3);
  const [ticket] = await rows(`INSERT INTO avatar_parlays(avatar_id,sport,legs_count,confidence,reasoning_text,archived_personality)
    VALUES('${good}','nba',2,3,'','{}') RETURNING id`);
  assert.equal(await queued(good), 3, 'a pending ticket queues nothing');
  await db.exec(`INSERT INTO avatar_parlay_legs(parlay_id,game_id,sport,matchup,game_date,bet_type,pick_selection,archived_game_data)
    VALUES('${ticket.id}','g','nba','m',CURRENT_DATE,'spread','s','{}');
    UPDATE avatar_parlay_legs SET leg_result='won'; UPDATE avatar_parlays SET result='won'`);
  assert.equal(await queued(good), 5);

  await prove(good, 'agent.range.interlock'); await prove(bad, 'boom');
  await drain();
  assert.deepEqual(await held(good), [], 'waits for the grading pass to finish');
  await makeDue(); await drain();
  assert.deepEqual(await held(good), ['interlock#1']);
  assert.equal(await queued(good), 0);
  const [failed] = await rows('SELECT attempts, run_after > now() later FROM agent_medal_queue WHERE avatar_id=$1', [bad]);
  assert.deepEqual(failed, { attempts: 1, later: true });
  assert.match((await rows('SELECT last_error FROM agent_medal_state WHERE avatar_id=$1', [bad]))[0].last_error, /helper failed/);
  for (let i = 0; i < 5; i++) { await makeDue(); await drain(); }
  assert.equal(await queued(bad), 0, 'stops after five tries');
  await db.exec("DELETE FROM proven WHERE achievement_id='boom'");
  await prove(bad, 'agent.edge.flint');
  await rows('SELECT queue_due_agent_medals()');
  assert.equal(await queued(bad), 1, 'the daily check brings it back');
  await drain();
  assert.deepEqual(await held(bad), ['flint#1']);
  assert.equal((await as(OWNER, 'SELECT 1 FROM get_unseen_agent_medals() WHERE avatar_id=$1', [bad])).length, 1,
    'an earlier failure does not turn a new agent into an import');

  await db.exec('DELETE FROM agent_medal_queue');
  await db.exec(`DELETE FROM avatar_profiles WHERE id='${good}'`);
  assert.equal(await queued(good), 0, 'deleting an agent works and queues nothing');
});
