-- Edge Stories: recaps ("how did yesterday's picks do").
--
-- stories.pick_results holds the grade of each pick a published story gave
-- out, aligned by index with stories.picks: {result, away_score, home_score,
-- actual, graded_at}, or null while the game has no final. A separate column,
-- not extra keys on picks: the apps decode picks strictly.
-- Written by the agents-v3 story worker (agents-v3/src/stories/recap.ts),
-- which also raises a 'recap' trigger in the owner inbox the morning after.
-- See .claude/docs/36_edge_stories.md.

ALTER TABLE public.stories ADD COLUMN IF NOT EXISTS pick_results jsonb NOT NULL DEFAULT '[]'::jsonb;

-- Same function as 20261229120000 with one change: a recap never counts as an
-- angle toward a "stacked" story.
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
  -- A recap is about yesterday's games: it is never an angle on today's.
  WHERE coalesce(game_label, '') <> '' AND situation NOT IN ('hot_agent', 'recap')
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
