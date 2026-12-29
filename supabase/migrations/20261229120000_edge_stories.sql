-- =============================================================================
-- Edge Stories — candidate queue, stories, agent detectors, ingest.
--
-- Detectors (here for agent data, scripts/sql/story_detectors_cfb.sql for
-- sports data) emit one row per matching subject. story_ingest_detections()
-- folds them into ONE candidate per (situation, group_key, slate day) so the
-- owner reviews — and users are alerted about — a situation once, with every
-- matching game/player inside it.
--
-- Nothing here sends a push. A candidate only reaches users when the owner
-- turns it into a story and publishes it. See .claude/docs/36_edge_stories.md.
-- =============================================================================

-- ---------------------------------------------------------------------------
-- Candidates: one per situation per slate day
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.story_candidates (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  situation text NOT NULL,
  -- Splits a situation into separate stories where one story would be
  -- incoherent: each signal is its own story, as is each streak kind.
  group_key text NOT NULL DEFAULT '',
  slate_date date NOT NULL,
  status text NOT NULL DEFAULT 'new'
    CHECK (status IN ('new', 'dismissed', 'drafted', 'sent', 'expired')),
  subject_count integer NOT NULL DEFAULT 0,
  top_score numeric,
  -- 0-100, the best subject's priority. What the review screen sorts by.
  priority numeric NOT NULL DEFAULT 0,
  tier text NOT NULL DEFAULT 'standard' CHECK (tier IN ('major', 'strong', 'standard')),
  sports text[] NOT NULL DEFAULT '{}',
  first_starts_at timestamptz,
  last_starts_at timestamptz,
  first_detected_at timestamptz NOT NULL DEFAULT now(),
  last_detected_at timestamptz NOT NULL DEFAULT now(),
  -- Set when the owner has been pinged about this candidate, so a re-run of
  -- the detectors never pings twice for the same situation.
  owner_notified_at timestamptz,
  story_id uuid,
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (situation, group_key, slate_date)
);

CREATE INDEX IF NOT EXISTS idx_story_candidates_review
  ON public.story_candidates (slate_date DESC, status);

CREATE TABLE IF NOT EXISTS public.story_candidate_subjects (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  candidate_id uuid NOT NULL REFERENCES public.story_candidates(id) ON DELETE CASCADE,
  subject_key text NOT NULL,
  sport text NOT NULL DEFAULT '',
  subject_label text,
  game_label text,
  starts_at timestamptz,
  score numeric,
  -- 0-100: the trigger's own strength plus/minus what else agrees or disagrees.
  -- Computed by the worker (agents-v3/src/stories/scoring.ts), never by the LLM.
  priority numeric NOT NULL DEFAULT 0,
  -- Why the priority is what it is, in plain words: [{kind, agrees, points, text}].
  -- Shown to the owner and handed to the story writer.
  confluence jsonb NOT NULL DEFAULT '[]'::jsonb,
  -- The locked fact sheet. The story page renders its numbers from this.
  facts jsonb NOT NULL DEFAULT '{}'::jsonb,
  -- Owner removed this subject from the story; detectors must not re-add it.
  removed boolean NOT NULL DEFAULT false,
  -- False once a later detector run no longer finds it (line moved, player
  -- ruled out...). Kept rather than deleted so the owner can see what changed.
  still_firing boolean NOT NULL DEFAULT true,
  -- Found after the story was already sent: joins the story, no second push.
  added_after_send boolean NOT NULL DEFAULT false,
  first_detected_at timestamptz NOT NULL DEFAULT now(),
  last_detected_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (candidate_id, subject_key)
);

-- ---------------------------------------------------------------------------
-- Stories: what users open. Auto stories come from a candidate; manual ones
-- start from the owner's own brief.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.stories (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  candidate_id uuid REFERENCES public.story_candidates(id) ON DELETE SET NULL,
  situation text NOT NULL,
  source text NOT NULL DEFAULT 'auto' CHECK (source IN ('auto', 'manual')),
  status text NOT NULL DEFAULT 'draft'
    CHECK (status IN ('draft', 'generating', 'ready', 'published', 'archived', 'failed')),
  title text,
  push_title text CHECK (push_title IS NULL OR char_length(push_title) <= 65),
  push_body text CHECK (push_body IS NULL OR char_length(push_body) <= 240),
  -- Server-driven page: an ordered list of typed blocks the apps render
  -- natively, so a new story type needs no app release.
  blocks jsonb NOT NULL DEFAULT '[]'::jsonb,
  -- Snapshot of the subjects' facts at write time. Blocks quote these.
  facts jsonb NOT NULL DEFAULT '[]'::jsonb,
  owner_brief text,
  model text,
  error text,
  broadcast_id uuid REFERENCES public.push_broadcasts(id) ON DELETE SET NULL,
  published_at timestamptz,
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_stories_published
  ON public.stories (published_at DESC) WHERE status = 'published';

-- The editor thread: the owner's notes to the writer and each draft that came
-- back, in order. A story is only ever written when the owner asks for it, and
-- every "rewrite it with more on X" is another pair of rows here.
CREATE TABLE IF NOT EXISTS public.story_messages (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  story_id uuid NOT NULL REFERENCES public.stories(id) ON DELETE CASCADE,
  role text NOT NULL CHECK (role IN ('owner', 'writer')),
  -- Owner: the note. Writer: a one-line summary of what it changed.
  body text,
  -- Writer only: the full draft it returned (title, push copy, blocks), so any
  -- earlier draft can be restored.
  draft jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_story_messages_thread
  ON public.story_messages (story_id, created_at);

ALTER TABLE public.story_candidates
  DROP CONSTRAINT IF EXISTS story_candidates_story_id_fkey;
ALTER TABLE public.story_candidates
  ADD CONSTRAINT story_candidates_story_id_fkey
  FOREIGN KEY (story_id) REFERENCES public.stories(id) ON DELETE SET NULL;

DROP TRIGGER IF EXISTS story_candidates_updated_at ON public.story_candidates;
CREATE TRIGGER story_candidates_updated_at BEFORE UPDATE ON public.story_candidates
  FOR EACH ROW EXECUTE FUNCTION public.update_updated_at();
DROP TRIGGER IF EXISTS stories_updated_at ON public.stories;
CREATE TRIGGER stories_updated_at BEFORE UPDATE ON public.stories
  FOR EACH ROW EXECUTE FUNCTION public.update_updated_at();

-- ---------------------------------------------------------------------------
-- RLS: the queue is the owner's alone; published stories are for signed-in users
-- ---------------------------------------------------------------------------
ALTER TABLE public.story_candidates ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.story_candidate_subjects ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.stories ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.story_messages ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Admins manage story messages" ON public.story_messages;
CREATE POLICY "Admins manage story messages" ON public.story_messages FOR ALL
  USING (public.has_role(auth.uid(), 'admin')) WITH CHECK (public.has_role(auth.uid(), 'admin'));


DROP POLICY IF EXISTS "Admins manage story candidates" ON public.story_candidates;
CREATE POLICY "Admins manage story candidates" ON public.story_candidates FOR ALL
  USING (public.has_role(auth.uid(), 'admin')) WITH CHECK (public.has_role(auth.uid(), 'admin'));

DROP POLICY IF EXISTS "Admins manage story candidate subjects" ON public.story_candidate_subjects;
CREATE POLICY "Admins manage story candidate subjects" ON public.story_candidate_subjects FOR ALL
  USING (public.has_role(auth.uid(), 'admin')) WITH CHECK (public.has_role(auth.uid(), 'admin'));

DROP POLICY IF EXISTS "Admins manage stories" ON public.stories;
CREATE POLICY "Admins manage stories" ON public.stories FOR ALL
  USING (public.has_role(auth.uid(), 'admin')) WITH CHECK (public.has_role(auth.uid(), 'admin'));

DROP POLICY IF EXISTS "Signed-in users read published stories" ON public.stories;
CREATE POLICY "Signed-in users read published stories" ON public.stories FOR SELECT
  TO authenticated USING (status = 'published');

-- ---------------------------------------------------------------------------
-- Agent detectors (same row shape as the sports-database detectors)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.story_detect_agents(p_date date DEFAULT NULL, p_days int DEFAULT 1)
RETURNS TABLE(situation text, group_key text, sport text, subject_key text, subject_label text,
              game_label text, starts_at timestamptz, score numeric, facts jsonb)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  WITH d AS (SELECT coalesce(p_date, (now() AT TIME ZONE 'America/New_York')::date) AS d),
  scoped AS (
    -- Never select(*) here: avatar_picks carries multi-MB jsonb per row.
    SELECT ap.sport, ap.game_id, ap.game_date, ap.matchup, ap.avatar_id, pr.name AS agent_name, ap.bet_type,
           coalesce(nullif(trim(ap.period), ''), 'full') AS period,
           trim(ap.pick_selection) AS selection, ap.result
    FROM public.avatar_picks ap
    JOIN public.avatar_profiles pr ON pr.id = ap.avatar_id AND pr.is_public AND pr.is_active
    CROSS JOIN d
    -- 37 days, not 30: a hot-agent read on day d-30 needs that agent's prior 7 days.
    WHERE ap.game_date BETWEEN d.d - 37 AND d.d + p_days
      AND trim(ap.pick_selection) <> ''
  ),
  per_game AS (
    SELECT s.sport, s.game_id, s.game_date, count(DISTINCT s.avatar_id)::int AS agents
    FROM scoped s GROUP BY 1, 2, 3
  ),
  -- Same calibrated rule as get_game_agent_consensus: agreement, not
  -- participation. See .claude/docs/18_agent_consensus.md.
  day_scale AS (
    SELECT pg.sport, pg.game_date, greatest(8, ceil(0.08 * sum(pg.agents))::int) AS threshold
    FROM per_game pg GROUP BY 1, 2
  ),
  per_market AS (
    SELECT s.sport, s.game_id, s.game_date, s.bet_type, s.period,
           count(DISTINCT s.avatar_id)::int AS market_agents
    FROM scoped s GROUP BY 1, 2, 3, 4, 5
  ),
  per_side AS (
    SELECT s.sport, s.game_id, s.game_date, s.bet_type, s.period, lower(s.selection) AS norm,
           min(s.selection) AS label, min(s.matchup) AS matchup,
           count(DISTINCT s.avatar_id)::int AS side_agents,
           count(*) FILTER (WHERE s.result = 'won') AS won,
           count(*) FILTER (WHERE s.result = 'lost') AS lost
    FROM scoped s GROUP BY 1, 2, 3, 4, 5, 6
  ),
  flagged AS (
    SELECT ps.*, pm.market_agents, pg.agents AS game_agents,
           round(ps.side_agents::numeric / pm.market_agents, 3) AS agreement
    FROM per_side ps
    JOIN per_market pm USING (sport, game_id, game_date, bet_type, period)
    JOIN per_game pg USING (sport, game_id, game_date)
    JOIN day_scale ds USING (sport, game_date)
    WHERE ps.side_agents >= ds.threshold
      AND ps.side_agents::numeric / pm.market_agents >= 0.55
  ),
  -- Record of past consensus sides, all sports, over four look-back windows.
  -- Owner rule (2026-12-29): users only ever see a WINNING record. Take the
  -- 30-day record if it is positive; if it is flat or negative fall back to
  -- 15, then 10, then 5 days. No winning window = no record block at all.
  hist AS (
    SELECT w.days,
           count(*) FILTER (WHERE f.won > f.lost AND f.game_date >= d.d - w.days) AS w,
           count(*) FILTER (WHERE f.lost > f.won AND f.game_date >= d.d - w.days) AS l
    FROM (VALUES (30, 1), (15, 2), (10, 3), (5, 4)) AS w(days, pref)
    CROSS JOIN d
    LEFT JOIN flagged f ON f.game_date < d.d
    GROUP BY w.days
  ),
  best AS (
    SELECT h.days, h.w, h.l FROM hist h WHERE h.w > h.l
    ORDER BY CASE h.days WHEN 30 THEN 1 WHEN 15 THEN 2 WHEN 10 THEN 3 ELSE 4 END LIMIT 1
  ),
  -- Hot agents on the same pick. "Hot" is measured BEFORE each game: 65%+ on at
  -- least 6 graded picks over the prior 7 days. Checked 2026-12-29 against a
  -- 14-day definition and 2+/4+/5+ thresholds; 3+ one-week-hot was the only
  -- version with a winning recent record.
  agent_day AS (
    SELECT s.avatar_id, s.game_date,
           count(*) FILTER (WHERE s.result = 'won') AS w, count(*) FILTER (WHERE s.result = 'lost') AS l
    FROM scoped s GROUP BY 1, 2
  ),
  form AS (
    SELECT a.avatar_id, a.game_date,
           coalesce(sum(a.w) OVER wk, 0) AS w7, coalesce(sum(a.l) OVER wk, 0) AS l7
    FROM agent_day a
    WINDOW wk AS (PARTITION BY a.avatar_id ORDER BY a.game_date
                  RANGE BETWEEN interval '7 days' PRECEDING AND interval '1 day' PRECEDING)
  ),
  hot_pick AS (
    SELECT s.*, fm.w7, fm.l7
    FROM scoped s JOIN form fm USING (avatar_id, game_date)
    WHERE fm.w7 + fm.l7 >= 6 AND fm.w7::numeric / (fm.w7 + fm.l7) >= 0.65
  ),
  hot_side AS (
    SELECT hp.sport, hp.game_id, hp.game_date, hp.bet_type, hp.period, lower(hp.selection) AS norm,
           min(hp.selection) AS label, min(hp.matchup) AS matchup,
           count(DISTINCT hp.avatar_id)::int AS hot_agents,
           count(*) FILTER (WHERE hp.result = 'won') AS won,
           count(*) FILTER (WHERE hp.result = 'lost') AS lost,
           jsonb_agg(DISTINCT jsonb_build_object('agent_id', hp.avatar_id, 'agent_name', hp.agent_name,
                     'last7', hp.w7 || '-' || hp.l7)) AS agents
    FROM hot_pick hp GROUP BY 1, 2, 3, 4, 5, 6
    HAVING count(DISTINCT hp.avatar_id) >= 3
  ),
  -- Same winning-record rule as consensus (30, then 15, 10, 5 days). Owner rule
  -- 2026-12-29: with no winning window this trigger does not fire AT ALL.
  hot_best AS (
    SELECT w.days,
           count(*) FILTER (WHERE hs.won > hs.lost) AS w, count(*) FILTER (WHERE hs.lost > hs.won) AS l
    FROM (VALUES (30), (15), (10), (5)) AS w(days)
    CROSS JOIN d
    JOIN hot_side hs ON hs.game_date < d.d AND hs.game_date >= d.d - w.days
    GROUP BY w.days
    HAVING count(*) FILTER (WHERE hs.won > hs.lost) > count(*) FILTER (WHERE hs.lost > hs.won)
    ORDER BY CASE w.days WHEN 30 THEN 1 WHEN 15 THEN 2 WHEN 10 THEN 3 ELSE 4 END LIMIT 1
  ),
  top AS (
    SELECT DISTINCT ON (f.sport, f.game_id, f.game_date) f.*
    FROM flagged f CROSS JOIN d
    WHERE f.game_date >= d.d AND f.won = 0 AND f.lost = 0
    ORDER BY f.sport, f.game_id, f.game_date, f.side_agents DESC, f.label
  )
  SELECT 'agent_consensus', '', t.sport, t.sport || ':' || t.game_id || ':' || t.game_date,
         t.label, t.matchup, (t.game_date + time '19:00') AT TIME ZONE 'America/New_York',
         t.side_agents::numeric,
         jsonb_build_object(
           'pick', t.label, 'bet_type', t.bet_type, 'period', t.period, 'matchup', t.matchup,
           'agents_on_side', t.side_agents, 'agents_in_market', t.market_agents,
           'agents_on_game', t.game_agents, 'agreement_pct', round(t.agreement * 100),
           -- All three are NULL when no window is winning; the story page then omits the block.
           'record_wins', b.w, 'record_losses', b.l, 'record_days', b.days,
           'start_time_known', false)
  FROM top t
  LEFT JOIN best b ON true

  UNION ALL

  -- Inner join on hot_best: no winning record, no rows.
  SELECT 'hot_agent_combo', '', hs.sport,
         hs.sport || ':' || hs.game_id || ':' || hs.game_date || ':' || hs.bet_type || ':' || hs.period || ':hot',
         hs.label, hs.matchup, (hs.game_date + time '19:00') AT TIME ZONE 'America/New_York',
         hs.hot_agents::numeric,
         jsonb_build_object(
           'pick', hs.label, 'bet_type', hs.bet_type, 'period', hs.period, 'matchup', hs.matchup,
           'hot_agents', hs.hot_agents, 'agents', hs.agents,
           'record_wins', hb.w, 'record_losses', hb.l, 'record_days', hb.days,
           'start_time_known', false)
  FROM hot_side hs
  JOIN hot_best hb ON true
  CROSS JOIN d
  WHERE hs.game_date >= d.d AND hs.won = 0 AND hs.lost = 0

  UNION ALL

  -- Hot agent: a public agent on a 5+ win streak with a pick still to play.
  SELECT 'hot_agent', '', x.sport, 'agent:' || x.avatar_id, x.name || ' — ' || x.current_streak || ' straight wins',
         x.matchups, (x.game_date + time '19:00') AT TIME ZONE 'America/New_York',
         x.current_streak::numeric,
         jsonb_build_object(
           'agent_id', x.avatar_id, 'agent_name', x.name, 'sprite_index', x.sprite_index,
           'avatar_color', x.avatar_color, 'streak', x.current_streak, 'wins', x.wins,
           'losses', x.losses, 'pushes', x.pushes, 'net_units', x.net_units, 'picks', x.picks,
           'start_time_known', false)
  FROM (
    SELECT pr.id AS avatar_id, pr.name, pr.sprite_index, pr.avatar_color, c.current_streak, c.wins,
           c.losses, c.pushes, c.net_units, min(ap.sport) AS sport, min(ap.game_date) AS game_date,
           string_agg(DISTINCT ap.matchup, ', ') AS matchups,
           jsonb_agg(jsonb_build_object('sport', ap.sport, 'matchup', ap.matchup, 'pick', ap.pick_selection,
                     'odds', ap.odds, 'units', ap.units, 'bet_type', ap.bet_type) ORDER BY ap.units DESC) AS picks
    FROM public.avatar_performance_cache c
    JOIN public.avatar_profiles pr ON pr.id = c.avatar_id AND pr.is_public AND pr.is_active
    JOIN public.avatar_picks ap ON ap.avatar_id = pr.id AND ap.result = 'pending'
    CROSS JOIN d
    WHERE c.current_streak >= 5 AND c.wins + c.losses >= 10
      AND ap.game_date BETWEEN d.d AND d.d + p_days
    GROUP BY pr.id, pr.name, pr.sprite_index, pr.avatar_color, c.current_streak, c.wins, c.losses,
             c.pushes, c.net_units
  ) x;
$$;

REVOKE ALL ON FUNCTION public.story_detect_agents(date, int) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.story_detect_agents(date, int) TO service_role;

-- ---------------------------------------------------------------------------
-- Agent majorities, past and pending: every side that 5+ public agents and
-- more than half of that market's agents took, flagged when it also passes the
-- stricter consensus rule. Feeds the agent COMBINATION triggers (agents + model,
-- agents + model + signal, and the fade), which are built in the worker because
-- models and signals live in the other project.
-- See agents-v3/src/stories/agentCombos.ts.
--
-- Returns ONE jsonb array, not a table: PostgREST caps a table result at 1000
-- rows and a season of majorities must arrive whole or the records are wrong.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.story_agent_majorities(p_date date DEFAULT NULL, p_days int DEFAULT 1, p_back int DEFAULT 150)
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  WITH d AS (SELECT coalesce(p_date, (now() AT TIME ZONE 'America/New_York')::date) AS d),
  scoped AS (
    -- Never select(*) here: avatar_picks carries multi-MB jsonb per row.
    SELECT ap.sport, ap.game_id::text AS game_id, ap.game_date, ap.matchup, ap.avatar_id, ap.bet_type,
           coalesce(nullif(trim(ap.period), ''), 'full') AS period,
           trim(ap.pick_selection) AS selection, ap.result
    FROM public.avatar_picks ap
    JOIN public.avatar_profiles pr ON pr.id = ap.avatar_id AND pr.is_public AND pr.is_active
    CROSS JOIN d
    WHERE ap.game_date BETWEEN d.d - p_back AND d.d + p_days
      AND ap.sport IN ('nba', 'ncaab')   -- the only sports with model + signal sides to match
      AND trim(ap.pick_selection) <> ''
  ),
  -- Consensus threshold counts every bet type, same as story_detect_agents.
  per_game AS (SELECT s.sport, s.game_id, s.game_date, count(DISTINCT s.avatar_id)::int AS agents FROM scoped s GROUP BY 1, 2, 3),
  day_scale AS (SELECT pg.sport, pg.game_date, greatest(8, ceil(0.08 * sum(pg.agents))::int) AS threshold FROM per_game pg GROUP BY 1, 2),
  per_market AS (
    SELECT s.sport, s.game_id, s.game_date, s.bet_type, s.period, count(DISTINCT s.avatar_id)::int AS market_agents
    FROM scoped s GROUP BY 1, 2, 3, 4, 5
  ),
  per_side AS (
    SELECT s.sport, s.game_id, s.game_date, s.bet_type, s.period, lower(s.selection) AS norm,
           min(s.selection) AS label, min(s.matchup) AS matchup,
           count(DISTINCT s.avatar_id)::int AS side_agents,
           (count(*) FILTER (WHERE s.result = 'won'))::int AS won,
           (count(*) FILTER (WHERE s.result = 'lost'))::int AS lost
    FROM scoped s WHERE s.bet_type IN ('spread', 'moneyline', 'total') GROUP BY 1, 2, 3, 4, 5, 6
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object(
           'sport', ps.sport, 'game_id', ps.game_id, 'game_date', ps.game_date, 'bet_type', ps.bet_type,
           'period', ps.period, 'label', ps.label, 'matchup', ps.matchup, 'side_agents', ps.side_agents,
           'market_agents', pm.market_agents, 'won', ps.won, 'lost', ps.lost,
           'consensus', ps.side_agents >= ds.threshold AND ps.side_agents::numeric / pm.market_agents >= 0.55)), '[]'::jsonb)
  FROM per_side ps
  JOIN per_market pm USING (sport, game_id, game_date, bet_type, period)
  JOIN day_scale ds USING (sport, game_date)
  WHERE ps.side_agents >= 5 AND ps.side_agents * 2 > pm.market_agents
$$;

REVOKE ALL ON FUNCTION public.story_agent_majorities(date, int, int) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.story_agent_majorities(date, int, int) TO service_role;

-- ---------------------------------------------------------------------------
-- Evidence: what the best agents are betting. Not a story by itself — the
-- scorer uses it to say "6 of the top 10 agents are on this side too".
-- "Top" = top 15 on the latest leaderboard snapshot, or on a 4+ win streak.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.story_evidence_agents(p_date date DEFAULT NULL, p_days int DEFAULT 1)
RETURNS TABLE(situation text, group_key text, sport text, subject_key text, subject_label text,
              game_label text, starts_at timestamptz, score numeric, facts jsonb)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  WITH d AS (SELECT coalesce(p_date, (now() AT TIME ZONE 'America/New_York')::date) AS d),
  top AS (
    SELECT pr.id, pr.name, r.rank, c.current_streak, c.wins, c.losses, c.net_units
    FROM public.avatar_profiles pr
    JOIN public.avatar_performance_cache c ON c.avatar_id = pr.id
    LEFT JOIN public.agent_rank_snapshots r
      ON r.avatar_id = pr.id AND r.snapshot_date = (SELECT max(snapshot_date) FROM public.agent_rank_snapshots)
    WHERE pr.is_public AND pr.is_active AND c.wins + c.losses >= 10
      AND (r.rank <= 15 OR c.current_streak >= 4)
  )
  SELECT 'ev:top_agent', '', ap.sport, 'pick:' || ap.id, trim(ap.pick_selection), ap.matchup,
         NULL::timestamptz, coalesce(100 - t.rank, 0)::numeric,
         jsonb_build_object('agent_id', t.id, 'agent_name', t.name, 'rank', t.rank,
           'streak', t.current_streak, 'record', t.wins || '-' || t.losses, 'net_units', t.net_units,
           'pick', trim(ap.pick_selection), 'bet_type', ap.bet_type,
           'period', coalesce(nullif(trim(ap.period), ''), 'full'), 'matchup', ap.matchup,
           'prop_player', ap.prop_player, 'prop_market', ap.prop_market,
           'prop_direction', ap.prop_direction, 'units', ap.units)
  FROM top t
  JOIN public.avatar_picks ap ON ap.avatar_id = t.id AND ap.result = 'pending'
  CROSS JOIN d
  WHERE ap.game_date BETWEEN d.d AND d.d + p_days AND trim(ap.pick_selection) <> '';
$$;

REVOKE ALL ON FUNCTION public.story_evidence_agents(date, int) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.story_evidence_agents(date, int) TO service_role;

-- ---------------------------------------------------------------------------
-- Ingest: fold detector rows into candidates. Idempotent — the worker calls it
-- every run with the full current detection set and the list of situations
-- whose detector succeeded.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.story_ingest_detections(p_rows jsonb, p_situations text[])
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_today date := (now() AT TIME ZONE 'America/New_York')::date;
  v_new int := 0;
  v_subjects int := 0;
BEGIN
  CREATE TEMP TABLE _det ON COMMIT DROP AS
  SELECT r.situation, coalesce(r.group_key, '') AS group_key, coalesce(r.sport, '') AS sport,
         r.subject_key, r.subject_label, r.game_label, r.starts_at, r.score,
         coalesce(r.facts, '{}'::jsonb) AS facts,
         coalesce(r.priority, 0) AS priority, coalesce(r.confluence, '[]'::jsonb) AS confluence,
         coalesce((r.starts_at AT TIME ZONE 'America/New_York')::date, v_today) AS slate_date
  FROM jsonb_to_recordset(coalesce(p_rows, '[]'::jsonb)) AS r(
    situation text, group_key text, sport text, subject_key text, subject_label text,
    game_label text, starts_at timestamptz, score numeric, facts jsonb,
    priority numeric, confluence jsonb)
  WHERE r.situation IS NOT NULL AND r.situation <> '_error' AND r.situation NOT LIKE 'ev:%'
    AND r.subject_key IS NOT NULL;

  -- A game that shows up under 3+ different situations becomes its own
  -- "stacked" story instead of three separate alerts about the same game.
  INSERT INTO _det
  SELECT 'stacked', '', min(sport), 'game:' || min(sport) || ':' || game_label,
         game_label || ' — ' || count(DISTINCT situation) || ' angles', game_label,
         min(starts_at), count(DISTINCT situation)::numeric,
         jsonb_build_object('game', game_label, 'angles',
           jsonb_agg(jsonb_build_object('situation', situation, 'label', subject_label,
                     'priority', priority, 'facts', facts) ORDER BY priority DESC)),
         -- Several independent angles on one game outrank any one of them alone.
         least(100, max(priority) + 10 * (count(DISTINCT situation) - 2)),
         jsonb_build_array(jsonb_build_object('kind', 'stacked', 'agrees', true, 'points', 0,
           'text', count(DISTINCT situation) || ' different triggers fired on this game')),
         slate_date
  FROM _det
  WHERE coalesce(game_label, '') <> '' AND situation NOT IN ('hot_agent')
  GROUP BY game_label, slate_date
  HAVING count(DISTINCT situation) >= 3;

  WITH ins AS (
    INSERT INTO story_candidates (situation, group_key, slate_date)
    SELECT DISTINCT situation, group_key, slate_date FROM _det
    ON CONFLICT (situation, group_key, slate_date) DO NOTHING
    RETURNING 1
  ) SELECT count(*) INTO v_new FROM ins;

  WITH up AS (
    INSERT INTO story_candidate_subjects
      (candidate_id, subject_key, sport, subject_label, game_label, starts_at, score, facts,
       priority, confluence, added_after_send)
    SELECT c.id, x.subject_key, x.sport, x.subject_label, x.game_label, x.starts_at, x.score, x.facts,
           x.priority, x.confluence, c.status = 'sent'
    FROM (SELECT DISTINCT ON (situation, group_key, slate_date, subject_key) * FROM _det
          ORDER BY situation, group_key, slate_date, subject_key, score DESC NULLS LAST) x
    JOIN story_candidates c USING (situation, group_key, slate_date)
    ON CONFLICT (candidate_id, subject_key) DO UPDATE
      SET subject_label = EXCLUDED.subject_label, game_label = EXCLUDED.game_label,
          starts_at = EXCLUDED.starts_at, score = EXCLUDED.score, facts = EXCLUDED.facts,
          priority = EXCLUDED.priority, confluence = EXCLUDED.confluence,
          still_firing = true, last_detected_at = now()
    RETURNING 1
  ) SELECT count(*) INTO v_subjects FROM up;

  -- Anything on a live slate the detectors no longer find has stopped firing.
  -- Scoped to the situations whose detector actually RAN this time: a detector
  -- that errored returns no rows, and that must not read as "nothing fires".
  UPDATE story_candidate_subjects s
  SET still_firing = false
  FROM story_candidates c
  WHERE c.id = s.candidate_id AND c.slate_date >= v_today AND s.still_firing
    AND (c.situation = ANY(p_situations) OR c.situation = 'stacked')
    AND NOT EXISTS (
      SELECT 1 FROM _det x
      WHERE x.situation = c.situation AND x.group_key = c.group_key
        AND x.slate_date = c.slate_date AND x.subject_key = s.subject_key);

  UPDATE story_candidates c
  SET subject_count = a.n, top_score = a.top_score, sports = a.sports,
      priority = a.priority,
      tier = CASE WHEN a.priority >= 70 THEN 'major' WHEN a.priority >= 45 THEN 'strong' ELSE 'standard' END,
      first_starts_at = a.first_starts_at, last_starts_at = a.last_starts_at,
      last_detected_at = now()
  FROM (
    SELECT s.candidate_id, count(*) FILTER (WHERE s.still_firing AND NOT s.removed) AS n,
           max(s.score) FILTER (WHERE s.still_firing AND NOT s.removed) AS top_score,
           coalesce(max(s.priority) FILTER (WHERE s.still_firing AND NOT s.removed), 0) AS priority,
           coalesce(array_agg(DISTINCT s.sport) FILTER (WHERE s.still_firing AND NOT s.removed AND s.sport <> ''), '{}') AS sports,
           min(s.starts_at) FILTER (WHERE s.still_firing AND NOT s.removed) AS first_starts_at,
           max(s.starts_at) FILTER (WHERE s.still_firing AND NOT s.removed) AS last_starts_at
    FROM story_candidate_subjects s GROUP BY s.candidate_id
  ) a
  WHERE a.candidate_id = c.id AND c.slate_date >= v_today;

  -- Unreviewed candidates for a day that has passed are no longer actionable.
  UPDATE story_candidates SET status = 'expired'
  WHERE status = 'new' AND slate_date < v_today;

  RETURN jsonb_build_object('new_candidates', v_new, 'subjects_upserted', v_subjects);
END;
$$;

REVOKE ALL ON FUNCTION public.story_ingest_detections(jsonb, text[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.story_ingest_detections(jsonb, text[]) TO service_role;
