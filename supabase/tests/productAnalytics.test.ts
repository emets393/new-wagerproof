import { readFileSync } from 'node:fs';
import { PGlite } from '@electric-sql/pglite';
import { afterAll, beforeAll, expect, it, vi } from 'vitest';
import { sendPush } from '../functions/shared/pushTransport';
import { enqueuePushOutcomes } from '../functions/shared/productAnalytics';

const db = new PGlite();
const owner = '10000000-0000-4000-a000-000000000001';
const agent = '20000000-0000-4000-a000-000000000002';
const events = async () => (await db.query('select event_name,fields from product_analytics_outbox order by happened_at')).rows;
beforeAll(async () => {
  await db.exec(`
    create role anon; create role authenticated; create role service_role bypassrls;
    create schema cron; create schema net; create schema vault;
    create table vault.decrypted_secrets(name text, decrypted_secret text);
    create table net._http_response(id bigint, status_code int, content text);
    create table sent(id bigserial, payload jsonb);
    create function net.http_post(url text,headers jsonb,body jsonb,timeout_milliseconds int)
      returns bigint language sql as 'insert into public.sent(payload) values(body) returning id';
    create function cron.schedule(text,text,text) returns int language sql as 'select 1';
    create table avatar_profiles(id uuid, user_id uuid, name text, preferred_sports text[], archetype text,
      personality_params jsonb, custom_insights jsonb, auto_generate boolean, is_public boolean);
    create table user_avatar_follows(user_id uuid,avatar_id uuid);
    create table user_push_tokens(user_id uuid,is_active bool, platform text);
    create table agent_generation_runs(id uuid default gen_random_uuid(), user_id uuid, avatar_id uuid,
      generation_type text, request_idempotency_key text, dry_run bool default false, status text,
      picks_generated int, run_scope text, no_games bool, weak_slate bool, attempt_count int,
      completed_at timestamptz, created_at timestamptz default now());
  `);
  await db.exec(readFileSync('supabase/migrations/20261231120000_product_analytics.sql','utf8'));
}, 30000);
afterAll(() => db.close());

it('counts saved changes once, ignores rollbacks, dry runs, polling and retries, and never exports a draft', async () => {
  await db.exec(`
    begin; insert into avatar_profiles values ('${agent}','${owner}', 'secret'); rollback;
    insert into avatar_profiles values ('${agent}','${owner}', 'secret');
    update avatar_profiles set name = name;
    update avatar_profiles set is_public = true;
    update avatar_profiles set auto_generate=true;
    insert into user_avatar_follows values ('${owner}','${agent}');
    delete from user_avatar_follows;
    insert into agent_generation_runs(user_id,avatar_id,status,dry_run,generation_type)
      values ('${owner}','${agent}','queued',false,'auto'),('${owner}','${agent}','queued',true,'manual');
    update agent_generation_runs set status='failed_retryable';
    update agent_generation_runs set status='succeeded',picks_generated=3;
    update agent_generation_runs set status='succeeded';
  `);
  const rows = await events();
  expect(JSON.stringify(rows)).not.toContain('secret');
  expect(rows.map(row => row.event_name)).toEqual(['Agent Created','Agent Auto Generate Changed',
    'Agent Followed','Agent Unfollowed','Pick Generation Requested','Pick Generation Finished']);
  expect(rows.at(-1)?.fields).toMatchObject({outcome:'published',pick_count:3,trigger:'scheduled'});
  await db.exec("set role authenticated");
  await expect(db.query('select * from product_analytics_outbox')).rejects.toThrow();
  await db.exec('reset role');
});

it('waits for configuration, retries failed batches with stable identities and deletes acknowledged rows', async () => {
  await db.exec(`
    truncate product_analytics_outbox;
    set role service_role;
    insert into product_analytics_outbox(event_key, user_id, event_name)
      values ('test-key','${owner}','Agent Created'), ('test-key','${owner}','Agent Created')
      on conflict (event_key) do nothing;
    reset role;
    select flush_product_analytics();
  `);
  expect((await db.query('select * from sent')).rows).toHaveLength(0);
  await db.exec(`
    insert into vault.decrypted_secrets values ('wagerproof_mixpanel_token','stub');
    select flush_product_analytics();
    insert into net._http_response values (1,500,'0');
    update product_analytics_outbox set retry_at = now();
    select flush_product_analytics();
  `);
  const sent = (await db.query<{payload: {properties:Record<string,string>}[]}>('select * from sent order by id')).rows;
  expect(sent).toHaveLength(2);
  expect(sent[0].payload).toHaveLength(1);
  const ids = (batch: typeof sent[number]) => batch.payload.map(e=>e.properties.$insert_id).sort();
  expect(ids(sent[1])).toEqual(ids(sent[0]));
  expect(sent[0].payload[0].properties.distinct_id).toEqual(owner);
  await db.exec("insert into net._http_response values (2,200,'1'); select flush_product_analytics()");
  expect(await events()).toEqual([]);
});

it('distinguishes device sends without including push text, credentials or untrusted extras', async () => {
  let captured: unknown;
  const client = { from: () => ({upsert(rows: unknown) { captured = rows; return {}; }}) };
  await enqueuePushOutcomes(client,[true,false].map((ok,i)=>({
    ok, message_id:String(i),user_id:owner,transport:'apns',platform:'ios',
  })),{type:'auto_pick_ready', route:'agents', agent_id:'sensitive', run_id:'sensitive', body:'sensitive', token:'sensitive'});
  expect(captured).toMatchObject([
    {event_name:'Notification Accepted', fields:{message_id:'0'}},
    {event_name:'Notification Rejected', fields:{message_id:'1'}},
  ]);
  expect(JSON.stringify(captured)).not.toContain('sensitive');
});

it('links distinct provider payloads to their outcomes and excludes untracked preview sends', async () => {
  const messages: {data: Record<string,string>}[][] = [];
  const network = vi.spyOn(globalThis, 'fetch').mockImplementation(async (_url, init) => {
    messages.push(JSON.parse(String(init?.body)));
    return Response.json({ data: [{ status: 'ok' }, { status: 'error' }] });
  });
  try {
    const tokens = ['one', 'two'].map(id => ({
      id, user_id: owner, expo_push_token: 'ExpoPushToken[' + id + ']', platform: 'ios',
    }));
    const content = { title: 'private', body: 'private', data: { type: 'admin_broadcast', route: 'feed' } };
    const upsert = vi.fn().mockResolvedValue({ error: null });
    const analyticsDb = { from: () => ({ upsert }) };
    await sendPush(tokens, content, { analyticsDb });
    const ids = messages[0].map(msg => msg.data.wp_message_id);
    expect(ids[0]).toBeTruthy();
    expect(new Set(ids).size).toBe(2);
    expect(upsert.mock.calls[0][0]).toMatchObject([
      { event_name: 'Notification Accepted', fields: { message_id: ids[0] } },
      { event_name: 'Notification Rejected', fields: { message_id: ids[1] } },
    ]);
    expect(JSON.stringify(upsert.mock.calls)).not.toContain('private');
    await sendPush(tokens, content);
    expect(messages[1][0].data.wp_message_id).toBeUndefined();
    expect(upsert).toHaveBeenCalledTimes(1);
  } finally {
    network.mockRestore();
  }
});
