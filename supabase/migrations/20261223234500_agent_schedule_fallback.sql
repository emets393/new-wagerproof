-- App open and the scheduled fallback share the same Eastern slate. A pass,
-- manual check or failed attempt counts too. Recent live work spans midnight.
-- Use the caller's clock so a delayed scheduler tick can be tested consistently.
CREATE OR REPLACE FUNCTION public.agent_daily_check_recorded(p_agent uuid, p_now timestamptz)
RETURNS boolean LANGUAGE sql STABLE SET search_path = public AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.agent_generation_runs r
    WHERE r.avatar_id = p_agent AND r.run_scope = 'daily' AND NOT r.dry_run
      AND (r.target_date = (p_now AT TIME ZONE 'America/New_York')::date
        OR (r.status IN ('queued','processing','leased','failed_retryable')
            AND r.created_at > p_now - interval '12 minutes'))
  );
$$;
REVOKE ALL ON FUNCTION public.agent_daily_check_recorded(uuid, timestamptz) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.agent_daily_check_recorded(uuid, timestamptz) TO service_role;

CREATE OR REPLACE FUNCTION public.claim_agent_home_checks(p_user_id uuid)
RETURNS TABLE(ledger_id uuid, agent_id uuid, slate_date date)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  today_et date := (now() AT TIME ZONE 'America/New_York')::date;
  candidate uuid;
BEGIN
  IF p_user_id IS NULL OR NOT coalesce(public.can_use_agent_autopilot(p_user_id), false) THEN
    RETURN;
  END IF;

  -- Only the authenticated open path calls this function. A status poll or
  -- scheduler tick must never extend the five-day activity window. Commit
  -- activity and claims together so a returning owner can't race the fallback.
  UPDATE public.profiles SET last_seen_at = now()
  WHERE user_id = p_user_id AND (last_seen_at IS NULL OR last_seen_at < now() - interval '12 hours');

  -- Activation limits belong to roster management. A saved backup time does
  -- not exclude an active agent from a foreground review.
  FOR candidate IN
    SELECT a.id FROM public.avatar_profiles a
    WHERE a.user_id = p_user_id AND a.is_active
    ORDER BY a.id FOR UPDATE
  LOOP
    IF public.agent_daily_check_recorded(candidate, now()) THEN CONTINUE; END IF;
    -- The existing unique auto index arbitrates concurrent app/scheduler claims.
    RETURN QUERY
      INSERT INTO public.agent_generation_runs AS r
        (avatar_id,user_id,generation_type,target_date,engine_version,run_scope,
         request_idempotency_key,status,priority)
      VALUES (candidate,p_user_id,'auto',today_et,'v3_trigger','daily',
              'home-open:' || today_et::text,'queued',50)
      ON CONFLICT DO NOTHING
      RETURNING r.id, r.avatar_id, r.target_date;
  END LOOP;
END;
$$;
REVOKE ALL ON FUNCTION public.claim_agent_home_checks(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_agent_home_checks(uuid) TO service_role;

-- Keep the scheduler's local time, activity, entitlement and football-week
-- conditions. Skip prior manual checks as well as prior automatic ones.
CREATE OR REPLACE FUNCTION public.select_due_auto_avatars_v3_trigger(
  p_now timestamptz DEFAULT now(), p_limit integer DEFAULT 50
)
RETURNS TABLE(avatar_id uuid, user_id uuid)
LANGUAGE sql SECURITY DEFINER SET search_path = public AS $$
  WITH target AS (
    SELECT (p_now AT TIME ZONE 'America/New_York')::date AS target_date
  )
  SELECT ap.id, ap.user_id
  FROM public.avatar_profiles ap
  JOIN public.profiles p ON p.user_id = ap.user_id
  CROSS JOIN target t
  WHERE ap.auto_generate AND ap.is_active
    AND public.can_use_agent_autopilot(ap.user_id)
    AND p.last_seen_at > p_now - interval '5 days'
    AND (ap.last_auto_generated_at IS NULL
         OR (ap.last_auto_generated_at AT TIME ZONE coalesce(ap.auto_generate_timezone, 'America/New_York'))::date < t.target_date)
    AND ap.auto_generate_time <= (p_now AT TIME ZONE coalesce(ap.auto_generate_timezone, 'America/New_York'))::time
    AND NOT public.agent_daily_check_recorded(ap.id, p_now)
    AND NOT (
      coalesce(array_length(ap.preferred_sports, 1), 0) > 0
      AND ap.preferred_sports <@ ARRAY['nfl','cfb']::text[]
      AND EXISTS (
        SELECT 1 FROM public.agent_generation_runs r
        WHERE r.avatar_id = ap.id AND r.generation_type = 'auto' AND r.run_scope = 'daily'
          AND NOT r.dry_run AND r.status NOT IN ('canceled', 'failed_terminal')
          AND public.football_week_key(r.target_date) = public.football_week_key(t.target_date)
      )
    )
  ORDER BY ap.last_auto_generated_at ASC NULLS FIRST, ap.id ASC
  LIMIT p_limit;
$$;
REVOKE ALL ON FUNCTION public.select_due_auto_avatars_v3_trigger(timestamptz, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.select_due_auto_avatars_v3_trigger(timestamptz, integer) TO service_role;
