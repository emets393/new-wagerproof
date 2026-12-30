import { readFileSync } from 'node:fs';
import { PGlite } from '@electric-sql/pglite';
import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { runWinAlerts, summarize, winAlertContent, type Finish } from '../functions/send-agent-win-alerts/worker';

const migration = readFileSync(new URL('../migrations/20261224160000_agent_win_alerts.sql', import.meta.url), 'utf8');
const db = new PGlite();
const id = (n: number) => `00000000-0000-0000-0000-${String(n).padStart(12, '0')}`;
const [owner, other] = [id(1), id(2)];
const token = (c: string) => c.repeat(64);

/** A fixed-offset zone where it is about `hour` o'clock right now. */
function zoneAt(hour: number) {
  let offset = hour - new Date().getUTCHours();
  if (offset > 14) offset -= 24;
  if (offset < -12) offset += 24;
  return offset === 0 ? 'Etc/GMT' : `Etc/GMT${offset > 0 ? '-' : '+'}${Math.abs(offset)}`; // POSIX signs are reversed
}
const one = async (sql: string, args: unknown[] = []) => (await db.query<any>(sql, args)).rows[0];
async function as(user: string | null, sql: string, args: unknown[] = []) {
  await db.query("select set_config('request.jwt.claim.sub', $1, false)", [user ?? '']);
  await db.exec(`set role ${user ? 'authenticated' : 'anon'}`);
  try { return (await db.query<any>(sql, args)).rows[0]; } finally { await db.exec('reset role'); }
}
const claim = async (worker = 'w1', after = '0 minutes') =>
  (await db.query<any>('select batch_id from claim_agent_win_alerts($1, 100, now() + $2::interval)', [worker, after])).rows
    .map((r) => r.batch_id as string);
const prepare = async (batch: string, worker = 'w1') =>
  (await one('select prepare_agent_win_alert($1, $2) as r', [batch, worker])).r;
const finish = async (batch: string, status: string, dead: string[] = [], worker = 'w1') =>
  (await one('select finish_agent_win_alert($1, $2, $3, null, 1, 0, $4::uuid[]) as r', [batch, worker, status, dead])).r;
async function win(n: number, options: { minutesAgo?: number; day?: number; result?: string; agent?: string; table?: string } = {}) {
  const { minutesAgo = 30, day = 0, result = 'won', agent = id(11), table = 'avatar_picks' } = options;
  await db.query(`insert into ${table} (id, avatar_id, result, graded_at, ${table === 'avatar_picks' ? 'game_date' : 'target_date'})
    values ($1, $2, $3, now() - make_interval(mins => $4), (now() at time zone 'America/New_York')::date - $5::int)`,
    [id(n), agent, result, minutesAgo, day]);
}

beforeAll(async () => {
  await db.exec(`
    create role anon; create role authenticated; create role service_role;
    create schema auth; grant usage on schema auth to public;
    create table auth.users (id uuid primary key);
    create function auth.uid() returns uuid language sql stable as
      $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
    create table avatar_profiles (id uuid primary key, user_id uuid, auto_generate_timezone text, updated_at timestamptz);
    create table user_notification_preferences (user_id uuid primary key references auth.users, auto_pick_ready boolean default true, broadcast boolean default true);
    create table avatar_picks (id uuid primary key, avatar_id uuid, result text, graded_at timestamptz, game_date date);
    create table avatar_parlays (id uuid primary key, avatar_id uuid, result text, graded_at timestamptz, target_date date);
    create table user_push_tokens (id uuid primary key, user_id uuid, expo_push_token text, platform text, apns_env text,
      is_active boolean default true, last_used_at timestamptz default now());
    create table restricted (user_id uuid);
    create function tiered_agent_access_restricted(p uuid) returns boolean language sql stable as
      $$ select exists (select 1 from restricted where user_id = p) $$;
  `);
  await db.exec(migration);
  await db.exec(readFileSync(new URL('../migrations/20261224190000_agent_win_alerts_android.sql', import.meta.url), 'utf8'));
  await db.exec(readFileSync(new URL('../migrations/20261230180000_unified_win_alerts.sql', import.meta.url), 'utf8'));
  await db.exec(readFileSync(new URL('../migrations/20261230180500_default_win_alerts.sql', import.meta.url), 'utf8'));
}, 30_000);
afterAll(() => db.close());

beforeEach(async () => {
  await db.exec(`
    truncate auth.users cascade;
    truncate avatar_profiles, avatar_picks, avatar_parlays, user_push_tokens, restricted;
    update agent_win_alert_config set enabled = true;
  `);
  await db.query('insert into auth.users values ($1), ($2)', [owner, other]);
  await db.query('insert into avatar_profiles values ($1, $2), ($3, $2), ($4, $5)', [id(11), owner, id(12), id(21), other]);
  await db.query("insert into user_push_tokens values ($1, $2, $3, 'ios', 'production')", [id(31), owner, token('a')]);
  await as(owner, 'select set_agent_win_alerts(true, $1)', [zoneAt(12)]);
  await db.exec("update agent_win_alert_preferences set enabled_at = now() - interval '2 days'");
});

describe('win alert opt-in', () => {
  it('enrolls active devices once, respecting previous opt-outs and excluding historical wins', async () => {
    await db.query('update avatar_profiles set auto_generate_timezone=$1 where user_id=$2', [zoneAt(12), other]);
    await win(105, { agent: id(21) });
    await db.query("insert into user_push_tokens values ($1,$2,$3,'ios',null,false)", [id(45),other,token('c')]);
    const enabled = async () => (await as(other,'select get_agent_win_alerts() as r')).r.enabled;
    expect(await enabled()).toBe(false);
    await db.query('update user_push_tokens set is_active=true where user_id=$1',[other]);
    expect(await enabled()).toBe(true);
    expect((await one('select timezone from agent_win_alert_preferences where user_id=$1',[other])).timezone).toBe(zoneAt(12));
    expect(await claim()).toEqual([]);
    await as(other,'select set_agent_win_alerts(false)');
    await db.query('update user_push_tokens set last_used_at=now() where user_id=$1',[other]);
    expect(await enabled()).toBe(false);
    await expect(as(owner,'select default_agent_win_alerts($1)',[other])).rejects.toThrow(/permission denied/);
  });
  it('preserves a prior push preference when a new device is registered', async () => {
    await db.query('insert into user_notification_preferences values ($1,false,true)',[other]);
    await db.query("insert into user_push_tokens values ($1,$2,$3,'ios')", [id(45),other,token('c')]);
    expect((await as(other,'select get_agent_win_alerts() as r')).r.enabled).toBe(false);
  });
  it('starts off without a device and tells the app whether it is live', async () => {
    expect(migration).not.toMatch(/cron\.schedule|http_post/);
    expect((await as(other, 'select get_agent_win_alerts() as r')).r).toEqual({ available: true, enabled: false, platforms: ['ios', 'android'] });
    await db.exec('update agent_win_alert_config set enabled = false');
    expect((await as(owner, 'select get_agent_win_alerts() as r')).r).toEqual({ available: false, enabled: true, platforms: ['ios', 'android'] });
    await win(101);
    expect(await claim()).toEqual([]);
  });
  it('keeps the start time when saved twice and restarts it after an opt-out', async () => {
    const start = async () => (await one('select enabled_at::text as t from agent_win_alert_preferences where user_id = $1', [owner])).t;
    const first = await start();
    await as(owner, "select set_agent_win_alerts(true, 'Not/AZone')");
    expect(await start()).toBe(first);
    expect((await one('select timezone from agent_win_alert_preferences')).timezone).toBe(zoneAt(12));
    await as(owner, 'select set_agent_win_alerts(false)');
    await win(101);
    expect(await claim()).toEqual([]);
    await as(owner, 'select set_agent_win_alerts(true)');
    expect(await claim()).toEqual([]);
  });
  it('blocks tables and sender functions from clients', async () => {
    await expect(as(owner, 'select * from agent_win_alert_preferences')).rejects.toThrow(/permission denied/);
    await expect(as(owner, 'select agent_win_alert_tokens($1)', [other])).rejects.toThrow(/permission denied/);
    await expect(as(owner, "select claim_agent_win_alerts('x')")).rejects.toThrow(/permission denied/);
    await expect(as(owner, "select prepare_agent_win_alert($1, 'x')", [id(1)])).rejects.toThrow(/permission denied/);
    await expect(as(owner, "select finish_agent_win_alert($1, 'x', 'sent')", [id(1)])).rejects.toThrow(/permission denied/);
    await expect(as(null, 'select set_agent_win_alerts(true)')).rejects.toThrow(/permission denied/);
  });
});

describe('win alert grouping', () => {
  it('groups wins across agents, counts a parlay once and ignores other results and owners', async () => {
    await win(101); await win(102, { agent: id(12) }); await win(103, { table: 'avatar_parlays', day: 6 });
    await win(104, { result: 'lost' }); await win(105, { result: 'push' }); await win(106, { agent: id(21) });
    const batches = await claim();
    expect(batches).toHaveLength(1);
    expect(await prepare(batches[0])).toMatchObject({ wins: 3, tokens: [{ id: id(31), apns_env: 'production' }] });
  });
  it('alerts for each ticket once, even after corrections', async () => {
    await win(101);
    const [batch] = await claim();
    expect(await finish(batch, 'sent')).toBe('sent');
    await db.exec("update avatar_picks set result = 'lost'");
    await db.exec("update avatar_picks set result = 'won', graded_at = now() - interval '20 minutes'");
    expect(await claim('w1', '5 hours')).toEqual([]);
  });
  it('holds later wins for four hours, then groups them', async () => {
    await win(101);
    await finish((await claim())[0], 'sent');
    await win(102, { minutesAgo: 20 }); await win(103, { minutesAgo: 15 });
    expect(await claim('w1', '3 hours')).toEqual([]);
    expect(await claim('w1', '241 minutes')).toHaveLength(1);
    expect((await one("select count(*)::int as n from agent_win_alert_items i join agent_win_alert_batches b on b.id = i.batch_id where b.status = 'sending'")).n).toBe(2);
  });
  it('waits for the grading pass, the morning and a recent game', async () => {
    await win(101, { minutesAgo: 5 }); await win(102, { minutesAgo: 40 * 60 }); await win(103, { day: 5 });
    expect(await claim()).toEqual([]);
    await win(104);
    for (const hour of [3, 23]) {
      await db.query('update agent_win_alert_preferences set timezone = $1', [zoneAt(hour)]);
      expect(await claim()).toEqual([]);
    }
    await db.query('update agent_win_alert_preferences set timezone = $1', [zoneAt(12)]);
    expect((await prepare((await claim())[0])).wins).toBe(1);
  });
  it('skips wins the owner already saw in the app', async () => {
    await win(101, { minutesAgo: 60 }); await win(102, { minutesAgo: 20 });
    await as(owner, "select mark_agent_results_seen(now() - interval '30 minutes')");
    await as(owner, "select mark_agent_results_seen(now() - interval '3 hours')");
    const [batch] = await claim();
    expect((await prepare(batch)).wins).toBe(1);
    await as(owner, "select mark_agent_results_seen(now() + interval '1 year')");
    expect(await prepare(batch)).toEqual({ skip: 'no_wins_left' });
    expect((await one('select seen_through <= now() as ok from agent_win_alert_preferences')).ok).toBe(true);
  });
});

describe('win alert safety', () => {
  it('rechecks corrections, opt-outs, access and the switch just before sending', async () => {
    await win(101); await win(102);
    const [batch] = await claim();
    await db.query("update avatar_picks set result = 'lost' where id = $1", [id(101)]);
    expect((await prepare(batch)).wins).toBe(1);
    expect(await prepare(batch, 'someone-else')).toEqual({ skip: 'not_leased' });
    await db.query('insert into restricted values ($1)', [owner]);
    expect(await prepare(batch)).toEqual({ skip: 'no_access' });
    await as(owner, 'select set_agent_win_alerts(false)');
    expect(await prepare(batch)).toEqual({ skip: 'opted_out' });
    await db.exec('update agent_win_alert_config set enabled = false');
    expect(await prepare(batch)).toEqual({ skip: 'switched_off' });
  });
  it('never sends one account’s wins to a phone another account used later', async () => {
    await win(101);
    await db.query("insert into user_push_tokens values ($1, $2, $3, 'ios', null, false, now() + interval '1 minute')", [id(32), other, token('a')]);
    expect(await claim()).toEqual([]);
    await db.query("insert into user_push_tokens values ($1, $3, $2, 'ios'), ($4, $3, 'ExponentPushToken[x]', 'ios'), ($5, $3, 'fcm', 'android')",
      [id(33), token('b'), owner, id(34), id(35)]);
    expect((await prepare((await claim())[0])).tokens.map((t: any) => t.id)).toEqual([id(33)]);
  });
  it('prefers native Android and falls back to Expo after a device changes accounts', async () => {
    const fcm = 'native:' + token('x');
    await db.exec('truncate user_push_tokens');
    await db.query(`insert into user_push_tokens values
      ($1, $2, $3, 'android'), ($4, $2, $5, 'android'), ($6, $2, $7, 'android')`,
      [id(40), owner, fcm, id(41), 'ExpoPushToken[' + token('a') + ']', id(42), 'ExponentPushToken[' + token('b') + ']']);
    await win(101);
    const [batch] = await claim();
    expect((await prepare(batch)).tokens).toEqual([
      expect.objectContaining({ id: id(40), platform: 'android', expo_push_token: fcm }),
    ]);
    await db.query("insert into user_push_tokens values ($1, $2, $3, 'android', null, false, now() + interval '1 minute')",
      [id(43), other, fcm]);
    const devices = async () => (await db.query('select id from agent_win_alert_tokens($1) order by id', [owner])).rows;
    expect(await devices()).toEqual([{ id: id(41) }, { id: id(42) }]);
    await db.query("insert into user_push_tokens values ($1,$2,$3,'android',null,false,now()+interval '1 minute')",
      [id(44), other, 'ExpoPushToken[' + token('a') + ']']);
    expect(await devices()).toEqual([{ id: id(42) }]);
  });
  it('closes a lost worker’s alert instead of sending it again', async () => {
    await win(101);
    const [batch] = await claim();
    expect(await claim('w2', '6 minutes')).toEqual([]);
    expect(await one('select status, reason from agent_win_alert_batches')).toEqual({ status: 'failed', reason: 'lease_expired' });
    expect(await finish(batch, 'sent')).toBeNull();
  });
  it('retries a refused alert up to three attempts and retires dead devices', async () => {
    await win(101);
    const [batch] = await claim();
    expect(await finish(batch, 'retry', [id(31)])).toBe('retry');
    expect((await one('select is_active from user_push_tokens')).is_active).toBe(false);
    expect(await claim('w1', '5 minutes')).toEqual([]);
    expect(await claim('w1', '11 minutes')).toEqual([batch]);
    expect(await finish(batch, 'retry')).toBe('retry');
    expect(await claim('w1', '21 minutes')).toEqual([batch]);
    expect(await finish(batch, 'retry')).toBe('failed');
  });
  it('removes everything with the account', async () => {
    await win(101); await claim();
    await db.query('delete from auth.users where id = $1', [owner]);
    for (const table of ['preferences', 'batches', 'items'])
      expect((await one(`select count(*)::int as n from agent_win_alert_${table}`)).n).toBe(0);
  });
});

describe('win alert sender', () => {
  const sent = { tokenId: 'a', transport: 'apns' as const, ok: true, deactivate: false };
  const failed = (error: string, deactivate = false) => ({ ...sent, tokenId: 'b', ok: false, deactivate, error });

  it('shows only a count on the lock screen', () => {
    expect(winAlertContent('b', 1).title).toBe('Your agent won a pick');
    expect(winAlertContent('b', 3)).toMatchObject({ title: 'Your agents won 3 picks', collapseId: 'b', data: { route: 'agents' } });
  });
  it('retries explicit refusals only', () => {
    expect(summarize([sent, failed('410 Unregistered', true)])).toMatchObject({ status: 'partially_sent', deadTokens: ['b'] });
    expect(summarize([failed('503 ServiceUnavailable')]).status).toBe('retry');
    expect(summarize([failed('network connection lost')]).status).toBe('failed');
    expect(summarize([failed('503 x'), failed('timeout')]).status).toBe('failed');
    expect(summarize([]).status).toBe('failed');
  });
  it('sends only prepared alerts and keeps going after an error', async () => {
    const finished: Record<string, Finish> = {};
    const sends: string[] = [];
    const totals = await runWinAlerts({
      claim: async () => ['skip', 'broken', 'good'],
      prepare: async (batch) => {
        if (batch === 'broken') throw new Error('db');
        return batch === 'skip' ? { skip: 'opted_out' } : { wins: 2, tokens: [] };
      },
      send: async (_, content) => { sends.push(content.title); return [sent]; },
      finish: async (batch, result) => { finished[batch] = result; },
    });
    expect(sends).toEqual(['Your agents won 2 picks']);
    expect(totals).toEqual({ skipped: 1, failed: 1, sent: 1 });
    expect(finished.skip).toEqual({ status: 'skipped', reason: 'opted_out' });
  });
});
