-- =============================================================================
-- Agent medals: 44 lasting awards per agent.
--
-- 39 come from settled tickets: 38 from agent_history_medals(), installed by an
-- earlier migration, plus Patience, which also needs run logs. Two come from
-- followers and three from daily ranking snapshots.
--
-- Triggers only add a queue row, so grading never waits for or fails because of
-- medals. A cron job works through the queue one agent at a time. Awards are
-- never removed. Applying this file calculates nothing: it queues every existing
-- agent once, and medals found by that first check are saved as already seen.
--
-- Rules, operations and limits: .claude/docs/agents/27_AGENT_MEDALS_BACKEND.md
-- =============================================================================

-- Give up instead of making picks wait behind a blocked trigger change.
SET lock_timeout = '5s';

DO $$
BEGIN
  IF to_regprocedure('public.agent_history_medals(uuid,date)') IS NULL THEN
    RAISE EXCEPTION 'Install public.agent_history_medals(uuid, date) before this migration';
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------

-- The approved medals. Anything else a rule returns is ignored, which is how
-- Quick Start stays out.
CREATE TABLE IF NOT EXISTS public.agent_medal_catalog (
  achievement_id text PRIMARY KEY,
  max_grade integer NOT NULL DEFAULT 1 CHECK (max_grade IN (1, 3))
);
INSERT INTO public.agent_medal_catalog (achievement_id, max_grade)
SELECT 'agent.' || m.id, 1 FROM unnest(ARRAY[
  'foundation.cornerstone','foundation.pillar','foundation.archway','foundation.institution','foundation.monument',
  'edge.flint','edge.chisel','edge.razor','edge.scalpel','edge.lightcutter',
  'treasury.seedling','treasury.stack','treasury.bullion','treasury.strongbox','treasury.vault',
  'composure.plumb-line','composure.rebound','composure.even-keel','composure.true-pitch','composure.patience',
  'orbit.shooting-star','orbit.crescent','orbit.full-moon','orbit.constellation','orbit.solar-year',
  'range.interlock','range.domino-run','range.long-haul','range.passport','range.all-rounder',
  'standing.word-of-mouth','standing.beacon','standing.contender','standing.headliner','standing.titleholder'
]) AS m(id)
UNION ALL
SELECT 'agent.' || m.id, 3 FROM unnest(ARRAY[
  'specialist.gridiron','specialist.saturday','specialist.hardwood','specialist.bracket','specialist.nine-innings',
  'craft.caliper','craft.slingshot','craft.barometer','craft.spotlight'
]) AS m(id)
ON CONFLICT (achievement_id) DO NOTHING;

-- One row per medal and grade, for good.
CREATE TABLE IF NOT EXISTS public.agent_medal_awards (
  avatar_id uuid NOT NULL REFERENCES public.avatar_profiles(id) ON DELETE CASCADE,
  achievement_id text NOT NULL REFERENCES public.agent_medal_catalog(achievement_id),
  grade integer NOT NULL DEFAULT 1 CHECK (grade BETWEEN 1 AND 3),
  earned_on date NOT NULL,                     -- the game day or ranking day it was earned
  recognized_at timestamptz NOT NULL DEFAULT now(),
  seen_at timestamptz,                         -- NULL until the owner has seen the celebration
  PRIMARY KEY (avatar_id, achievement_id, grade)
);
CREATE INDEX IF NOT EXISTS idx_agent_medal_awards_unseen
  ON public.agent_medal_awards (avatar_id) WHERE seen_at IS NULL;

CREATE TABLE IF NOT EXISTS public.agent_medal_state (
  avatar_id uuid PRIMARY KEY REFERENCES public.avatar_profiles(id) ON DELETE CASCADE,
  -- True only for agents that existed before medals did, until their first check.
  needs_import boolean NOT NULL DEFAULT false,
  went_private_at timestamptz,                 -- ranking runs start again after this
  evaluated_at timestamptz,
  last_error text
);

-- Rows are only added, never updated in place, so graders and workers can't block
-- each other. There's no foreign key: deleting an agent deletes its picks, and
-- that must not fail here.
CREATE TABLE IF NOT EXISTS public.agent_medal_queue (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  avatar_id uuid NOT NULL,
  run_after timestamptz NOT NULL DEFAULT now(),
  attempts integer NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS idx_agent_medal_queue_due ON public.agent_medal_queue (run_after, id);
CREATE INDEX IF NOT EXISTS idx_agent_medal_queue_avatar ON public.agent_medal_queue (avatar_id);

-- A day with no row here is a day the snapshot didn't run. It neither counts
-- toward a ranking run nor breaks one.
CREATE TABLE IF NOT EXISTS public.agent_rank_days (
  snapshot_date date PRIMARY KEY,
  captured_at timestamptz NOT NULL
);
-- Top 100 only. An agent missing from a captured day was outside it.
CREATE TABLE IF NOT EXISTS public.agent_rank_snapshots (
  snapshot_date date NOT NULL REFERENCES public.agent_rank_days(snapshot_date) ON DELETE CASCADE,
  avatar_id uuid NOT NULL REFERENCES public.avatar_profiles(id) ON DELETE CASCADE,
  rank integer NOT NULL CHECK (rank BETWEEN 1 AND 100),
  settled integer NOT NULL,
  net_units numeric NOT NULL,
  PRIMARY KEY (snapshot_date, avatar_id)
);
CREATE INDEX IF NOT EXISTS idx_agent_rank_snapshots_avatar
  ON public.agent_rank_snapshots (avatar_id, snapshot_date);

-- Clients use the three functions at the end. There are no table policies on purpose.
ALTER TABLE public.agent_medal_catalog ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.agent_medal_awards ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.agent_medal_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.agent_medal_queue ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.agent_rank_days ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.agent_rank_snapshots ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.agent_medal_catalog, public.agent_medal_awards, public.agent_medal_state,
  public.agent_medal_queue, public.agent_rank_days, public.agent_rank_snapshots FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.agent_medal_catalog, public.agent_medal_awards, public.agent_medal_state,
  public.agent_medal_queue, public.agent_rank_days, public.agent_rank_snapshots TO service_role;

-- ---------------------------------------------------------------------------
-- Rules that settled tickets alone can't prove
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public._agent_medal_other_rules(p_avatar_id uuid, p_now timestamptz)
RETURNS TABLE (achievement_id text, grade integer, earned_on date)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
  WITH agent AS (
    SELECT a.id, a.user_id, a.is_public, s.went_private_at,
           (p_now AT TIME ZONE 'America/New_York')::date AS today
    FROM public.avatar_profiles a
    LEFT JOIN public.agent_medal_state s ON s.avatar_id = a.id
    WHERE a.id = p_avatar_id
  ),
  -- Patience: 10 finished days where the agent studied real games and passed.
  -- 'succeeded' with no picks also covers owners without Pro, skipped small
  -- slates, and runs cut off or rejected before a clean answer. None is a pass.
  passes AS (
    SELECT r.target_date AS day, row_number() OVER (ORDER BY r.target_date) AS n
    FROM agent a
    JOIN public.agent_generation_runs r ON r.avatar_id = a.id
    WHERE r.run_scope = 'daily' AND NOT r.dry_run AND r.status = 'succeeded'
      AND r.picks_generated = 0 AND r.no_games IS FALSE AND r.weak_slate IS NOT TRUE
      AND r.output_tokens > 0
      AND r.v3_fallback_reason IS NULL
      AND (r.engine_version = 'v2' OR r.v3_engine_used IS NOT NULL)
      AND r.target_date < a.today
      -- Any pick on the date rules it out, even one the owner later deleted.
      AND NOT EXISTS (
        SELECT 1 FROM public.agent_generation_runs o
        WHERE o.avatar_id = a.id AND o.target_date = r.target_date AND NOT o.dry_run
          AND (o.picks_generated > 0 OR o.v3_tool_trace @> '[{"name":"submit_parlay","ok":true}]'::jsonb)
      )
      AND NOT EXISTS (
        SELECT 1 FROM public.avatar_picks p WHERE p.avatar_id = a.id AND p.game_date = r.target_date
      )
      AND NOT EXISTS (
        SELECT 1 FROM public.avatar_parlays t WHERE t.avatar_id = a.id AND t.target_date = r.target_date
      )
    GROUP BY r.target_date
  ),
  settled AS (
    SELECT t.day, row_number() OVER (ORDER BY t.day) AS n
    FROM (
      SELECT p.game_date AS day FROM public.avatar_picks p
      WHERE p.avatar_id = p_avatar_id AND p.result IN ('won', 'lost', 'push')
      UNION ALL
      -- The same ticket day agent_history_medals() uses.
      SELECT coalesce(t.target_date, (SELECT min(l.game_date) FROM public.avatar_parlay_legs l WHERE l.parlay_id = t.id))
      FROM public.avatar_parlays t
      WHERE t.avatar_id = p_avatar_id AND t.result IN ('won', 'lost', 'push')
    ) t
  ),
  -- Current followers past 7 days, oldest first. The owner never counts.
  followers AS (
    SELECT ((f.followed_at + interval '7 days') AT TIME ZONE 'America/New_York')::date AS day,
           row_number() OVER (ORDER BY f.followed_at, f.user_id) AS n
    FROM agent a
    JOIN public.user_avatar_follows f ON f.avatar_id = a.id AND f.user_id <> a.user_id
    WHERE a.is_public AND f.followed_at <= p_now - interval '7 days'
  ),
  -- Number only the days that were captured, so a missing day leaves no gap.
  rank_days AS (
    SELECT d.snapshot_date, row_number() OVER (ORDER BY d.snapshot_date) AS n
    FROM public.agent_rank_days d, agent a
    WHERE a.is_public AND d.captured_at > coalesce(a.went_private_at, '-infinity'::timestamptz)
  ),
  held AS (
    SELECT m.id, d.snapshot_date, r.settled,
           d.n - row_number() OVER (PARTITION BY m.id ORDER BY d.n) AS run
    FROM rank_days d
    JOIN public.agent_rank_snapshots r ON r.snapshot_date = d.snapshot_date AND r.avatar_id = p_avatar_id
    JOIN (VALUES ('agent.standing.contender', 100), ('agent.standing.headliner', 10),
                 ('agent.standing.titleholder', 1)) AS m(id, worst) ON r.rank <= m.worst
  ),
  runs AS (
    SELECT h.id, h.snapshot_date, h.settled,
           row_number() OVER (PARTITION BY h.id, h.run ORDER BY h.snapshot_date) AS days
    FROM held h
  )
  SELECT 'agent.composure.patience'::text, 1, greatest(p.day, s.day)
  FROM passes p CROSS JOIN settled s WHERE p.n = 10 AND s.n = 50
  UNION ALL
  SELECT CASE f.n WHEN 10 THEN 'agent.standing.word-of-mouth' ELSE 'agent.standing.beacon' END, 1, f.day
  FROM followers f WHERE f.n IN (10, 100)
  UNION ALL
  SELECT r.id, 1, min(r.snapshot_date) FROM runs r WHERE r.days >= 7 AND r.settled >= 100 GROUP BY r.id;
$$;

-- ---------------------------------------------------------------------------
-- Check one agent. Safe to repeat: it only adds awards that aren't there yet.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.refresh_agent_medals(p_avatar_id uuid, p_now timestamptz DEFAULT now())
RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  v_today date := (p_now AT TIME ZONE 'America/New_York')::date;
  v_import boolean;
  v_added integer;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('agent-medals:' || p_avatar_id::text, 0));
  IF NOT EXISTS (SELECT 1 FROM public.avatar_profiles a WHERE a.id = p_avatar_id) THEN RETURN 0; END IF;
  v_import := coalesce((SELECT s.needs_import FROM public.agent_medal_state s WHERE s.avatar_id = p_avatar_id), false);

  INSERT INTO public.agent_medal_awards AS w (avatar_id, achievement_id, grade, earned_on, seen_at)
  SELECT p_avatar_id, e.id, e.grade, e.day,
    CASE WHEN v_import
           -- A bulk regrade can prove an old medal. Save it without a celebration.
           -- 45 days covers a month-long medal dated early plus a slow last grade.
           OR e.day < v_today - 45
           -- A lower grade is no news once a higher one is held.
           OR EXISTS (SELECT 1 FROM public.agent_medal_awards h
                      WHERE h.avatar_id = p_avatar_id AND h.achievement_id = e.id AND h.grade > e.grade)
         THEN now() END
  FROM (
    SELECT m.achievement_id AS id, coalesce(m.grade, 1) AS grade, min(m.earned_on) AS day
    FROM (
      SELECT h.achievement_id, h.grade, h.earned_on FROM public.agent_history_medals(p_avatar_id, v_today) h
      UNION ALL
      SELECT o.achievement_id, o.grade, o.earned_on FROM public._agent_medal_other_rules(p_avatar_id, p_now) o
    ) m
    WHERE m.earned_on IS NOT NULL
    GROUP BY 1, 2
  ) e
  JOIN public.agent_medal_catalog c ON c.achievement_id = e.id AND e.grade BETWEEN 1 AND c.max_grade
  ON CONFLICT (avatar_id, achievement_id, grade) DO NOTHING;
  GET DIAGNOSTICS v_added = ROW_COUNT;

  INSERT INTO public.agent_medal_state AS s (avatar_id, evaluated_at) VALUES (p_avatar_id, now())
  ON CONFLICT (avatar_id) DO UPDATE SET needs_import = false, evaluated_at = now(), last_error = NULL;
  RETURN v_added;
END;
$$;

-- ---------------------------------------------------------------------------
-- Queue
-- ---------------------------------------------------------------------------

-- Takes the next agent and folds all of its waiting rows into one 10-minute
-- lease. If the worker dies, the lease comes due and the agent is tried again.
CREATE OR REPLACE FUNCTION public._claim_agent_medal_job(OUT job_avatar uuid, OUT job_lease bigint)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  v_attempts integer;
BEGIN
  LOOP
    job_avatar := NULL;
    SELECT q.avatar_id INTO job_avatar FROM public.agent_medal_queue q
    WHERE q.run_after <= clock_timestamp()
    ORDER BY q.run_after, q.id LIMIT 1 FOR UPDATE SKIP LOCKED;
    IF job_avatar IS NULL THEN RETURN; END IF;

    WITH taken AS (
      DELETE FROM public.agent_medal_queue q
      WHERE q.id IN (SELECT w.id FROM public.agent_medal_queue w WHERE w.avatar_id = job_avatar FOR UPDATE SKIP LOCKED)
      RETURNING q.attempts
    )
    SELECT max(t.attempts) + 1 INTO v_attempts FROM taken t;

    IF v_attempts <= 5 THEN
      INSERT INTO public.agent_medal_queue (avatar_id, run_after, attempts)
      VALUES (job_avatar, clock_timestamp() + interval '10 minutes', v_attempts) RETURNING id INTO job_lease;
      RETURN;
    END IF;
    -- Stop after five tries. The daily check picks up agents with an error.
    PERFORM public._note_agent_medal_error(job_avatar, 'gave up after 5 attempts');
  END LOOP;
END;
$$;

CREATE OR REPLACE FUNCTION public._note_agent_medal_error(p_avatar_id uuid, p_error text)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
  INSERT INTO public.agent_medal_state AS s (avatar_id, last_error)
  SELECT a.id, left(p_error, 500) FROM public.avatar_profiles a WHERE a.id = p_avatar_id
  ON CONFLICT (avatar_id) DO UPDATE
    SET last_error = left(concat_ws(' | ', excluded.last_error, s.last_error), 500);
$$;

-- One agent's failure is recorded and retried without stopping the others.
CREATE OR REPLACE FUNCTION public._run_agent_medal_job(p_avatar_id uuid, p_lease bigint)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
BEGIN
  PERFORM public.refresh_agent_medals(p_avatar_id);
  DELETE FROM public.agent_medal_queue q WHERE q.id = p_lease;
EXCEPTION WHEN OTHERS THEN
  PERFORM public._note_agent_medal_error(p_avatar_id, SQLERRM);
END;
$$;

-- Commits after every agent, so locks are short and finished work survives a
-- timeout. It must be called on its own, not inside a transaction.
CREATE OR REPLACE PROCEDURE public.drain_agent_medal_queue(p_max_agents integer DEFAULT 500, p_max_seconds integer DEFAULT 20)
LANGUAGE plpgsql AS $$
DECLARE
  v_deadline timestamptz := clock_timestamp() + make_interval(secs => p_max_seconds);
  v_avatar uuid;
  v_lease bigint;
BEGIN
  FOR i IN 1..p_max_agents LOOP
    SELECT j.job_avatar, j.job_lease INTO v_avatar, v_lease FROM public._claim_agent_medal_job() j;
    COMMIT;
    EXIT WHEN v_avatar IS NULL;
    PERFORM public._run_agent_medal_job(v_avatar, v_lease);
    COMMIT;
    EXIT WHEN clock_timestamp() >= v_deadline;
  END LOOP;
END;
$$;

-- Some medals need time to pass, not a new grade: days and months close, passes
-- and follows age. 45 days reaches back past the end of the previous month.
CREATE OR REPLACE FUNCTION public.queue_due_agent_medals(p_now timestamptz DEFAULT now())
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  v_today date := (p_now AT TIME ZONE 'America/New_York')::date;
  v_queued integer;
BEGIN
  INSERT INTO public.agent_medal_queue (avatar_id)
  SELECT p.avatar_id FROM public.avatar_picks p WHERE p.game_date BETWEEN v_today - 45 AND v_today
  UNION
  SELECT t.avatar_id FROM public.avatar_parlays t WHERE t.target_date BETWEEN v_today - 45 AND v_today
  UNION
  SELECT r.avatar_id FROM public.agent_generation_runs r
  WHERE r.target_date BETWEEN v_today - 3 AND v_today AND r.status = 'succeeded' AND r.picks_generated = 0
  UNION
  (SELECT f.avatar_id FROM public.user_avatar_follows f
   WHERE f.followed_at <= p_now - interval '7 days' GROUP BY f.avatar_id HAVING count(*) >= 10)
  UNION
  SELECT s.avatar_id FROM public.agent_medal_state s WHERE s.needs_import OR s.last_error IS NOT NULL;
  GET DIAGNOSTICS v_queued = ROW_COUNT;
  RETURN v_queued;
END;
$$;

-- Saves today's all-time top 100 from the same function the leaderboard uses, so
-- the order always matches. The first capture of an Eastern day stands. A missed
-- day is never filled in later.
CREATE OR REPLACE FUNCTION public.capture_agent_rank_snapshot(p_now timestamptz DEFAULT now())
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  v_date date := (p_now AT TIME ZONE 'America/New_York')::date;
  v_ranked integer;
BEGIN
  INSERT INTO public.agent_rank_days (snapshot_date, captured_at) VALUES (v_date, p_now)
  ON CONFLICT (snapshot_date) DO NOTHING;
  IF NOT FOUND THEN RETURN 0; END IF;

  INSERT INTO public.agent_rank_snapshots (snapshot_date, avatar_id, rank, settled, net_units)
  SELECT v_date, l.avatar_id, l.ordinality::integer, l.total_picks, l.net_units
  FROM public.get_leaderboard_v2(
    p_limit => 100, p_sport => NULL, p_sort_mode => 'overall', p_timeframe => 'all_time',
    p_exclude_under_10_picks => false, p_viewer_user_id => NULL
  ) WITH ORDINALITY AS l;
  GET DIAGNOSTICS v_ranked = ROW_COUNT;

  IF v_ranked = 0 THEN
    -- An empty leaderboard means a problem upstream, not that everyone dropped out.
    DELETE FROM public.agent_rank_days d WHERE d.snapshot_date = v_date;
    RETURN 0;
  END IF;
  INSERT INTO public.agent_medal_queue (avatar_id)
  SELECT r.avatar_id FROM public.agent_rank_snapshots r WHERE r.snapshot_date = v_date;
  RETURN v_ranked;
END;
$$;

-- ---------------------------------------------------------------------------
-- Triggers
-- ---------------------------------------------------------------------------

-- The minute's wait lets one grading pass share one check.
CREATE OR REPLACE FUNCTION public._queue_agent_medals()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  v_avatar uuid;
BEGIN
  IF TG_TABLE_NAME = 'avatar_parlay_legs' THEN
    SELECT t.avatar_id INTO v_avatar FROM public.avatar_parlays t WHERE t.id = NEW.parlay_id;
  ELSIF TG_OP = 'DELETE' THEN
    -- Nothing to check when the whole agent is being deleted.
    SELECT a.id INTO v_avatar FROM public.avatar_profiles a WHERE a.id = OLD.avatar_id;
  ELSE
    v_avatar := NEW.avatar_id;
  END IF;
  IF v_avatar IS NOT NULL THEN
    INSERT INTO public.agent_medal_queue (avatar_id, run_after) VALUES (v_avatar, now() + interval '1 minute');
  END IF;
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS agent_medals_pick_added ON public.avatar_picks;
CREATE TRIGGER agent_medals_pick_added AFTER INSERT ON public.avatar_picks
  FOR EACH ROW WHEN (NEW.result <> 'pending') EXECUTE FUNCTION public._queue_agent_medals();
DROP TRIGGER IF EXISTS agent_medals_pick_changed ON public.avatar_picks;
CREATE TRIGGER agent_medals_pick_changed AFTER UPDATE OF result, odds, units, game_date, confidence ON public.avatar_picks
  FOR EACH ROW WHEN ((OLD.result, OLD.odds, OLD.units, OLD.game_date, OLD.confidence)
    IS DISTINCT FROM (NEW.result, NEW.odds, NEW.units, NEW.game_date, NEW.confidence))
  EXECUTE FUNCTION public._queue_agent_medals();
-- Deleting the last pending pick can finish a day.
DROP TRIGGER IF EXISTS agent_medals_pick_deleted ON public.avatar_picks;
CREATE TRIGGER agent_medals_pick_deleted AFTER DELETE ON public.avatar_picks
  FOR EACH ROW EXECUTE FUNCTION public._queue_agent_medals();

DROP TRIGGER IF EXISTS agent_medals_parlay_added ON public.avatar_parlays;
CREATE TRIGGER agent_medals_parlay_added AFTER INSERT ON public.avatar_parlays
  FOR EACH ROW WHEN (NEW.result <> 'pending') EXECUTE FUNCTION public._queue_agent_medals();
DROP TRIGGER IF EXISTS agent_medals_parlay_changed ON public.avatar_parlays;
CREATE TRIGGER agent_medals_parlay_changed
  AFTER UPDATE OF result, units, combined_odds, ai_audit_payload ON public.avatar_parlays
  FOR EACH ROW WHEN ((OLD.result, OLD.units, OLD.combined_odds, OLD.ai_audit_payload->>'settled_decimal')
    IS DISTINCT FROM (NEW.result, NEW.units, NEW.combined_odds, NEW.ai_audit_payload->>'settled_decimal'))
  EXECUTE FUNCTION public._queue_agent_medals();
DROP TRIGGER IF EXISTS agent_medals_parlay_deleted ON public.avatar_parlays;
CREATE TRIGGER agent_medals_parlay_deleted AFTER DELETE ON public.avatar_parlays
  FOR EACH ROW EXECUTE FUNCTION public._queue_agent_medals();
DROP TRIGGER IF EXISTS agent_medals_leg_changed ON public.avatar_parlay_legs;
CREATE TRIGGER agent_medals_leg_changed AFTER UPDATE OF leg_result ON public.avatar_parlay_legs
  FOR EACH ROW WHEN (OLD.leg_result IS DISTINCT FROM NEW.leg_result) EXECUTE FUNCTION public._queue_agent_medals();

-- Going private ends a ranking run, even if the agent is public again before the
-- next snapshot.
CREATE OR REPLACE FUNCTION public._agent_medals_visibility_changed()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
BEGIN
  IF NEW.is_public THEN
    INSERT INTO public.agent_medal_queue (avatar_id) VALUES (NEW.id);
  ELSE
    INSERT INTO public.agent_medal_state AS s (avatar_id, went_private_at) VALUES (NEW.id, clock_timestamp())
    ON CONFLICT (avatar_id) DO UPDATE SET went_private_at = excluded.went_private_at;
  END IF;
  RETURN NULL;
END;
$$;
DROP TRIGGER IF EXISTS agent_medals_visibility_changed ON public.avatar_profiles;
CREATE TRIGGER agent_medals_visibility_changed AFTER UPDATE OF is_public ON public.avatar_profiles
  FOR EACH ROW WHEN (OLD.is_public IS DISTINCT FROM NEW.is_public)
  EXECUTE FUNCTION public._agent_medals_visibility_changed();

-- Clients can already not change followed_at, but they could insert an old one
-- and skip the 7-day wait. Signed-in users always get the real time.
CREATE OR REPLACE FUNCTION public._stamp_agent_follow_time()
RETURNS trigger LANGUAGE plpgsql SET search_path = pg_catalog, public, pg_temp AS $$
BEGIN
  IF auth.uid() IS NOT NULL THEN NEW.followed_at := now(); END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS agent_medals_follow_time ON public.user_avatar_follows;
CREATE TRIGGER agent_medals_follow_time BEFORE INSERT ON public.user_avatar_follows
  FOR EACH ROW EXECUTE FUNCTION public._stamp_agent_follow_time();

-- ---------------------------------------------------------------------------
-- App functions. Each medal comes back once, at its highest grade.
-- ---------------------------------------------------------------------------

-- The owner always, and other signed-in people while the agent is public.
CREATE OR REPLACE FUNCTION public.get_agent_medals(p_avatar_id uuid)
RETURNS TABLE (achievement_id text, grade integer, earned_on date)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
#variable_conflict use_column
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501'; END IF;
  IF public.tiered_agent_access_restricted(auth.uid()) THEN
    RAISE EXCEPTION 'Agent access requires WagerProof Pro' USING ERRCODE = '42501';
  END IF;
  RETURN QUERY
    SELECT DISTINCT ON (w.achievement_id) w.achievement_id, w.grade, w.earned_on
    FROM public.agent_medal_awards w
    JOIN public.avatar_profiles a ON a.id = w.avatar_id
    WHERE w.avatar_id = p_avatar_id AND (a.user_id = auth.uid() OR a.is_public)
    ORDER BY w.achievement_id, w.grade DESC;
END;
$$;

-- Owners who can't open their agents get nothing now. The awards stay unseen.
CREATE OR REPLACE FUNCTION public.get_unseen_agent_medals()
RETURNS TABLE (avatar_id uuid, achievement_id text, grade integer, earned_on date)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
#variable_conflict use_column
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501'; END IF;
  IF public.tiered_agent_access_restricted(auth.uid()) THEN RETURN; END IF;
  RETURN QUERY
    SELECT DISTINCT ON (w.avatar_id, w.achievement_id) w.avatar_id, w.achievement_id, w.grade, w.earned_on
    FROM public.agent_medal_awards w
    JOIN public.avatar_profiles a ON a.id = w.avatar_id
    WHERE a.user_id = auth.uid() AND w.seen_at IS NULL
    ORDER BY w.avatar_id, w.achievement_id, w.grade DESC;
END;
$$;

-- Marks the caller's own awards as seen, including lower grades of the same
-- medal. Entries for anyone else's agent are ignored.
CREATE OR REPLACE FUNCTION public.ack_agent_medals(p_awards jsonb)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501'; END IF;
  IF p_awards IS NULL OR jsonb_typeof(p_awards) <> 'array' OR jsonb_array_length(p_awards) > 5000 THEN
    RAISE EXCEPTION 'p_awards must be an array of at most 5000 awards' USING ERRCODE = '22023';
  END IF;
  UPDATE public.agent_medal_awards w SET seen_at = now()
  FROM jsonb_to_recordset(p_awards) AS x(avatar_id uuid, achievement_id text, grade integer),
       public.avatar_profiles a
  WHERE w.avatar_id = x.avatar_id AND w.achievement_id = x.achievement_id AND w.grade <= x.grade
    AND w.seen_at IS NULL AND a.id = w.avatar_id AND a.user_id = auth.uid();
END;
$$;

-- Postgres and Supabase let clients run new functions. Undo that for each one.
REVOKE ALL ON FUNCTION public.get_agent_medals(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_unseen_agent_medals() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.ack_agent_medals(jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_agent_medals(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_unseen_agent_medals() TO authenticated;
GRANT EXECUTE ON FUNCTION public.ack_agent_medals(jsonb) TO authenticated;

REVOKE ALL ON FUNCTION public._agent_medal_other_rules(uuid, timestamptz) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.refresh_agent_medals(uuid, timestamptz) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public._claim_agent_medal_job() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public._note_agent_medal_error(uuid, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public._run_agent_medal_job(uuid, bigint) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON PROCEDURE public.drain_agent_medal_queue(integer, integer) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.queue_due_agent_medals(timestamptz) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.capture_agent_rank_snapshot(timestamptz) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public._queue_agent_medals() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public._agent_medals_visibility_changed() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public._stamp_agent_follow_time() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.refresh_agent_medals(uuid, timestamptz) TO service_role;
GRANT EXECUTE ON FUNCTION public.queue_due_agent_medals(timestamptz) TO service_role;
GRANT EXECUTE ON FUNCTION public.capture_agent_rank_snapshot(timestamptz) TO service_role;

-- ---------------------------------------------------------------------------
-- First import: every existing agent, once, quietly. Agents created from now on
-- have no state row, so their first medal does get a celebration.
-- ---------------------------------------------------------------------------
WITH existing AS (
  INSERT INTO public.agent_medal_state (avatar_id, needs_import)
  SELECT a.id, true FROM public.avatar_profiles a
  WHERE NOT EXISTS (SELECT 1 FROM public.agent_medal_state)
  ON CONFLICT DO NOTHING
  RETURNING avatar_id
)
INSERT INTO public.agent_medal_queue (avatar_id) SELECT e.avatar_id FROM existing e;

-- ---------------------------------------------------------------------------
-- Schedule (UTC). Snapshots follow the overnight grading runs; the two later
-- times do nothing unless the first failed.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_job record;
BEGIN
  IF to_regprocedure('cron.schedule(text,text,text)') IS NULL THEN
    RAISE WARNING 'pg_cron is not installed: agent medals will not update on their own';
    RETURN;
  END IF;
  FOR v_job IN SELECT * FROM (VALUES
    ('agent-medals-drain', '* * * * *', 'CALL public.drain_agent_medal_queue();'),
    ('agent-medals-rank-snapshot', '30 11,12,13 * * *', 'SELECT public.capture_agent_rank_snapshot();'),
    ('agent-medals-daily', '40 11 * * *', 'SELECT public.queue_due_agent_medals();')
  ) AS j(name, schedule, command) LOOP
    BEGIN
      PERFORM cron.unschedule(v_job.name);
    EXCEPTION WHEN OTHERS THEN NULL; -- not scheduled yet
    END;
    PERFORM cron.schedule(v_job.name, v_job.schedule, v_job.command);
  END LOOP;
END;
$$;

RESET lock_timeout;
