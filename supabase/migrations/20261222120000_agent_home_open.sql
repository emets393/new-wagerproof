-- A first visit can start one automatic daily check for each active, unscheduled
-- agent. Only the authenticated Edge handler, after verifying Pro, may claim jobs.
-- Use the same profile locks as manual generation and the existing auto unique
-- index so two devices opening together cannot both dispatch the same agent.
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

  -- Lock in a stable order, bounded by the eight active slots in Agent HQ.
  FOR candidate IN
    SELECT a.id FROM public.avatar_profiles a
    WHERE a.user_id = p_user_id AND a.is_active AND NOT coalesce(a.auto_generate, false)
    ORDER BY a.id LIMIT 8 FOR UPDATE
  LOOP
    -- Check after acquiring the lock. A manual request from another device
    -- may have finished (including a valid pass with zero picks) while waiting.
    IF EXISTS (
      SELECT 1 FROM public.agent_generation_runs r
      WHERE r.avatar_id = candidate AND r.run_scope = 'daily' AND NOT r.dry_run
        AND (r.target_date = today_et OR
          (r.status IN ('queued','processing','leased','failed_retryable')
           AND r.created_at > now() - interval '12 minutes'))
    ) THEN CONTINUE; END IF;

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
