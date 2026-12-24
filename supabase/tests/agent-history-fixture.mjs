// Shared by the agent-history tests: a local Postgres with the real avatar
// tables, built from their own migrations so a wrong column name fails here.
import { readFile } from 'node:fs/promises';
import { PGlite } from '@electric-sql/pglite';

const migration = (name) => readFile(`supabase/migrations/${name}.sql`, 'utf8');

export const agentId = (n) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

export async function openDatabase() {
  const db = new PGlite();
  await db.exec(`
    CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role BYPASSRLS;
    -- Supabase grants new functions to every API role, so the migration must undo it.
    ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO anon, authenticated, service_role;
    ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;
    CREATE SCHEMA auth;
    CREATE TABLE auth.users (id uuid PRIMARY KEY);
    CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql AS 'SELECT NULL::uuid';
    INSERT INTO auth.users VALUES ('${agentId(0)}');
  `);
  for (const name of [
    '20260205000001_create_avatar_tables',
    '20260325000000_add_mlb_sport_to_avatar_picks',
    '20260501140000_add_period_to_avatar_picks',
    '20260622000001_avatar_parlays',
    '20260622000003_avatar_picks_props',
    '20260622000004_avatar_parlay_legs_props',
    '20260622000005_avatar_1h_team_total_markets',
    '20260706133000_avatar_picks_prop_identity',
  ]) await db.exec(await migration(name));
  await db.exec('ALTER TABLE public.avatar_picks ADD COLUMN ai_audit_payload jsonb');
  // Only the scope columns: the rest of this migration needs the run queue.
  const weekly = await migration('20260706000000_weekly_parlays_and_deletes');
  const from = weekly.indexOf('ALTER TABLE public.avatar_parlays');
  await db.exec(weekly.slice(from, weekly.indexOf(';', from) + 1));
  await db.exec(await migration('20261224170000_agent_history_medals'));
  return db;
}

/** Stores one agent's history. Parlays carry their legs under `legs`. */
export async function insertAgent(db, id, picks, parlays = []) {
  await db.query(`INSERT INTO public.avatar_profiles (id, user_id, name) VALUES ($1, $2, $1::uuid::text)`, [id, agentId(0)]);
  await db.query(
    `INSERT INTO public.avatar_picks (avatar_id, game_id, sport, matchup, game_date, bet_type, pick_selection, odds, units,
       confidence, reasoning_text, archived_game_data, archived_personality, result, created_at, period, prop_player, prop_market, prop_line, prop_direction)
     SELECT $1, r.game_id, r.sport, '', r.game_date, r.bet_type, r.pick_selection, r.odds, r.units,
       r.confidence, '', '{}', '{}', r.result, coalesce(r.created_at, now()), r.period, r.prop_player, r.prop_market, r.prop_line, r.prop_direction
     FROM jsonb_to_recordset($2::jsonb) AS r(game_id text, sport text, game_date date, bet_type text, pick_selection text, odds text,
       units numeric, confidence integer, result text, created_at timestamptz, period text, prop_player text, prop_market text,
       prop_line numeric, prop_direction text)
     ON CONFLICT DO NOTHING`, [id, JSON.stringify(picks)]);
  await db.query(
    `WITH rows AS (SELECT gen_random_uuid() AS id, value AS r FROM jsonb_array_elements($2::jsonb)),
     tickets AS (
       INSERT INTO public.avatar_parlays (id, avatar_id, sport, legs_count, combined_odds, units, confidence, reasoning_text,
         archived_personality, ai_audit_payload, result, target_date, scope)
       SELECT id, $1, 'multi', (r->>'legs_count')::int, r->>'combined_odds', (r->>'units')::numeric, 3, '', '{}',
         r->'ai_audit_payload', r->>'result', (r->>'target_date')::date, r->>'scope' FROM rows)
     INSERT INTO public.avatar_parlay_legs (parlay_id, game_id, sport, matchup, game_date, bet_type, pick_selection, odds, archived_game_data, leg_result)
     SELECT rows.id, 'g' || n, leg->>'sport', '', (leg->>'game_date')::date, 'spread', '', '-110', '{}', leg->>'leg_result'
     FROM rows CROSS JOIN LATERAL jsonb_array_elements(r->'legs') WITH ORDINALITY AS l(leg, n)`, [id, JSON.stringify(parlays)]);
}

/** Medals as { 'agent.edge.flint#1': '2025-01-30' }. */
export async function medals(db, id, today) {
  const { rows } = await db.query(
    'SELECT achievement_id, grade, earned_on::text AS earned_on FROM public.agent_history_medals($1, $2::date)', [id, today]);
  const result = Object.fromEntries(rows.map((row) => [`${row.achievement_id}#${row.grade}`, row.earned_on]));
  if (Object.keys(result).length !== rows.length) throw new Error('a medal grade was returned twice');
  return result;
}
