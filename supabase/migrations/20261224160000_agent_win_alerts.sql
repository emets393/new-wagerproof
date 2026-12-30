-- =============================================================================
-- Opt-in grouped win alerts for an owner's own agents.
--
-- Applying this file sends nothing: the switch below starts off, no one is opted
-- in, and no cron job is created. Activation steps are in
-- .claude/docs/agents/26_RESULTS_RECAP_AND_WIN_ALERTS.md.
--
-- It reads settled results only. It doesn't touch the graders, the existing
-- notification tables or the existing senders.
-- =============================================================================

CREATE TABLE IF NOT EXISTS public.agent_win_alert_config (
  id boolean PRIMARY KEY DEFAULT true CHECK (id),
  enabled boolean NOT NULL DEFAULT false,
  updated_at timestamptz NOT NULL DEFAULT now()
);
INSERT INTO public.agent_win_alert_config (id, enabled) VALUES (true, false) ON CONFLICT DO NOTHING;

-- No row means off.
CREATE TABLE IF NOT EXISTS public.agent_win_alert_preferences (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  enabled boolean NOT NULL DEFAULT false,
  -- Wins graded before the user opted in never alert.
  enabled_at timestamptz,
  -- Wins graded up to here were already shown in the app.
  seen_through timestamptz,
  timezone text NOT NULL DEFAULT 'America/New_York',
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- One alert. It may cover many wins.
CREATE TABLE IF NOT EXISTS public.agent_win_alert_batches (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  status text NOT NULL DEFAULT 'sending'
    CHECK (status IN ('sending', 'retry', 'sent', 'partially_sent', 'failed', 'skipped')),
  reason text,
  attempt_count integer NOT NULL DEFAULT 1,
  next_attempt_at timestamptz,
  worker_id text,
  lease_expires_at timestamptz,
  tokens_attempted integer NOT NULL DEFAULT 0,
  tokens_succeeded integer NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_agent_win_alert_batches_user
  ON public.agent_win_alert_batches (user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_agent_win_alert_batches_open
  ON public.agent_win_alert_batches (status) WHERE status IN ('sending', 'retry');

-- The dedupe guard. A ticket belongs to one alert, ever, even if it's regraded
-- to a loss and back to a win. A parlay is one ticket; its legs never appear.
CREATE TABLE IF NOT EXISTS public.agent_win_alert_items (
  ticket_kind text NOT NULL CHECK (ticket_kind IN ('pick', 'parlay')),
  ticket_id uuid NOT NULL,
  batch_id uuid NOT NULL REFERENCES public.agent_win_alert_batches(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (ticket_kind, ticket_id)
);
CREATE INDEX IF NOT EXISTS idx_agent_win_alert_items_batch ON public.agent_win_alert_items (batch_id);

-- Clients use the functions below. There are no table policies on purpose.
ALTER TABLE public.agent_win_alert_config ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.agent_win_alert_preferences ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.agent_win_alert_batches ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.agent_win_alert_items ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.agent_win_alert_config, public.agent_win_alert_preferences,
  public.agent_win_alert_batches, public.agent_win_alert_items FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.agent_win_alert_config, public.agent_win_alert_preferences,
  public.agent_win_alert_batches, public.agent_win_alert_items TO service_role;

-- ---------------------------------------------------------------------------
-- Owner functions
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_agent_win_alerts()
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT jsonb_build_object(
    'available', auth.uid() IS NOT NULL AND coalesce((SELECT c.enabled FROM public.agent_win_alert_config c), false),
    'enabled', coalesce((SELECT p.enabled FROM public.agent_win_alert_preferences p WHERE p.user_id = auth.uid()), false)
  );
$$;

CREATE OR REPLACE FUNCTION public.set_agent_win_alerts(p_enabled boolean, p_timezone text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_zone text := (SELECT z.name FROM pg_timezone_names z WHERE z.name = p_timezone LIMIT 1);
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'sign in required' USING ERRCODE = '42501'; END IF;
  IF p_enabled IS NULL THEN RAISE EXCEPTION 'p_enabled is required' USING ERRCODE = '22004'; END IF;
  INSERT INTO public.agent_win_alert_preferences AS p (user_id, enabled, enabled_at, timezone)
  VALUES (auth.uid(), p_enabled, CASE WHEN p_enabled THEN now() END, coalesce(v_zone, 'America/New_York'))
  ON CONFLICT (user_id) DO UPDATE SET
    -- Saving "on" twice must not move the start and drop waiting wins.
    enabled_at = CASE WHEN p_enabled AND NOT p.enabled THEN now() ELSE p.enabled_at END,
    enabled = p_enabled,
    timezone = coalesce(v_zone, p.timezone),
    updated_at = now();
  RETURN public.get_agent_win_alerts();
END;
$$;

-- Called when the in-app recap is shown. Only opted-in owners have a row.
CREATE OR REPLACE FUNCTION public.mark_agent_results_seen(p_through timestamptz, p_timezone text DEFAULT NULL)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = public AS $$
  UPDATE public.agent_win_alert_preferences p SET
    seen_through = greatest(p.seen_through, least(p_through, now())),
    timezone = coalesce((SELECT z.name FROM pg_timezone_names z WHERE z.name = p_timezone LIMIT 1), p.timezone),
    updated_at = now()
  WHERE p.user_id = auth.uid();
$$;

-- ---------------------------------------------------------------------------
-- Sender functions (service role only)
-- ---------------------------------------------------------------------------

-- One owner's wins that still deserve an alert.
CREATE OR REPLACE FUNCTION public.agent_win_alert_candidates(p_user_id uuid, p_now timestamptz DEFAULT now())
RETURNS TABLE (ticket_kind text, ticket_id uuid, graded_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  WITH bounds AS (
    SELECT greatest(p.enabled_at, coalesce(p.seen_through, p.enabled_at), p_now - interval '36 hours') AS after_time,
           -- Let a grading pass finish, so its wins share one alert.
           p_now - interval '10 minutes' AS until_time,
           (p_now AT TIME ZONE 'America/New_York')::date AS today_et
    FROM public.agent_win_alert_preferences p
    WHERE p.user_id = p_user_id AND p.enabled AND p.enabled_at IS NOT NULL
  ), wins AS (
    SELECT 'pick'::text AS kind, k.id, k.graded_at
    FROM bounds b
    JOIN public.avatar_profiles a ON a.user_id = p_user_id
    JOIN public.avatar_picks k ON k.avatar_id = a.id
    -- The date floor keeps a bulk regrade of old games quiet.
    WHERE k.result = 'won' AND k.graded_at > b.after_time AND k.graded_at <= b.until_time
      AND k.game_date >= b.today_et - 4
    UNION ALL
    SELECT 'parlay', t.id, t.graded_at
    FROM bounds b
    JOIN public.avatar_profiles a ON a.user_id = p_user_id
    JOIN public.avatar_parlays t ON t.avatar_id = a.id
    -- A weekly parlay is dated by the day it was made, before its last game.
    WHERE t.result = 'won' AND t.graded_at > b.after_time AND t.graded_at <= b.until_time
      AND t.target_date >= b.today_et - 8
  )
  SELECT w.kind, w.id, w.graded_at FROM wins w
  WHERE NOT EXISTS (
    SELECT 1 FROM public.agent_win_alert_items i WHERE i.ticket_kind = w.kind AND i.ticket_id = w.id
  );
$$;

-- This owner's native iOS devices. Sign-out deactivates a token on a best-effort
-- basis, so a shared phone can have active rows for two accounts. Only the most
-- recent account on a device may receive its alerts.
CREATE OR REPLACE FUNCTION public.agent_win_alert_tokens(p_user_id uuid)
RETURNS TABLE (id uuid, expo_push_token text, platform text, apns_env text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT t.id, t.expo_push_token, t.platform, t.apns_env
  FROM public.user_push_tokens t
  WHERE t.user_id = p_user_id AND t.is_active AND t.platform = 'ios'
    AND t.expo_push_token ~* '^[0-9a-f]{64}$'
    AND NOT EXISTS (
      SELECT 1 FROM public.user_push_tokens other
      WHERE other.expo_push_token = t.expo_push_token AND other.user_id <> t.user_id
        AND other.last_used_at >= t.last_used_at
    );
$$;

-- Turns waiting wins into alerts and leases them to one worker.
CREATE OR REPLACE FUNCTION public.claim_agent_win_alerts(
  p_worker_id text, p_limit integer DEFAULT 100, p_now timestamptz DEFAULT now()
)
RETURNS TABLE (batch_id uuid)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_owner record;
  v_batch uuid;
  v_items integer;
  v_left integer := greatest(1, least(coalesce(p_limit, 100), 200));
BEGIN
  -- One claim at a time, so two workers can't group the same wins.
  IF NOT coalesce((SELECT c.enabled FROM public.agent_win_alert_config c), false)
     OR NOT pg_try_advisory_xact_lock(hashtext('agent_win_alerts')) THEN
    RETURN;
  END IF;

  -- A lost worker may already have sent its alert. A missed alert is better than
  -- a repeated one, and the in-app recap still shows the wins.
  UPDATE public.agent_win_alert_batches b
  SET status = 'failed', reason = 'lease_expired', lease_expires_at = NULL, updated_at = p_now
  WHERE b.status = 'sending' AND b.lease_expires_at < p_now;

  -- Alerts the provider refused before delivery.
  FOR v_batch IN
    UPDATE public.agent_win_alert_batches b
    SET status = 'sending', worker_id = p_worker_id, attempt_count = b.attempt_count + 1,
        lease_expires_at = p_now + interval '5 minutes', updated_at = p_now
    WHERE b.id IN (
      SELECT r.id FROM public.agent_win_alert_batches r
      WHERE r.status = 'retry' AND r.next_attempt_at <= p_now ORDER BY r.next_attempt_at LIMIT v_left
    )
    RETURNING b.id
  LOOP
    batch_id := v_batch; v_left := v_left - 1; RETURN NEXT;
  END LOOP;

  FOR v_owner IN
    SELECT p.user_id FROM public.agent_win_alert_preferences p
    WHERE p.enabled
      -- Grading mostly runs overnight. Hold those wins until 9 AM local time.
      AND (p_now AT TIME ZONE p.timezone)::time >= time '09:00'
      AND (p_now AT TIME ZONE p.timezone)::time < time '22:00'
      -- Owners who can't open their picks don't get alerts about them.
      AND NOT public.tiered_agent_access_restricted(p.user_id)
      AND NOT EXISTS (
        SELECT 1 FROM public.agent_win_alert_batches b
        WHERE b.user_id = p.user_id AND b.status IN ('sending', 'retry', 'sent', 'partially_sent')
          AND b.created_at > p_now - interval '4 hours'
      )
      AND EXISTS (SELECT 1 FROM public.agent_win_alert_tokens(p.user_id))
      AND EXISTS (SELECT 1 FROM public.agent_win_alert_candidates(p.user_id, p_now))
    ORDER BY p.user_id
    LIMIT greatest(v_left, 0)
  LOOP
    INSERT INTO public.agent_win_alert_batches (user_id, worker_id, lease_expires_at, created_at, updated_at)
    VALUES (v_owner.user_id, p_worker_id, p_now + interval '5 minutes', p_now, p_now)
    RETURNING id INTO v_batch;
    INSERT INTO public.agent_win_alert_items (ticket_kind, ticket_id, batch_id)
    SELECT c.ticket_kind, c.ticket_id, v_batch FROM public.agent_win_alert_candidates(v_owner.user_id, p_now) c
    ON CONFLICT DO NOTHING;
    GET DIAGNOSTICS v_items = ROW_COUNT;
    IF v_items = 0 THEN
      DELETE FROM public.agent_win_alert_batches b WHERE b.id = v_batch;
    ELSE
      batch_id := v_batch; RETURN NEXT;
    END IF;
  END LOOP;
END;
$$;

-- The last check before sending. It rereads the switch, the opt-in, the results
-- and the devices, so an opt-out or a corrected result still stops the alert.
CREATE OR REPLACE FUNCTION public.prepare_agent_win_alert(p_batch_id uuid, p_worker_id text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_batch public.agent_win_alert_batches%ROWTYPE;
  v_seen timestamptz;
  v_wins integer;
  v_tokens jsonb;
BEGIN
  SELECT * INTO v_batch FROM public.agent_win_alert_batches
  WHERE id = p_batch_id AND status = 'sending' AND worker_id = p_worker_id AND lease_expires_at > now();
  IF NOT FOUND THEN RETURN jsonb_build_object('skip', 'not_leased'); END IF;

  IF NOT coalesce((SELECT c.enabled FROM public.agent_win_alert_config c), false) THEN
    RETURN jsonb_build_object('skip', 'switched_off');
  END IF;
  SELECT p.seen_through INTO v_seen FROM public.agent_win_alert_preferences p
  WHERE p.user_id = v_batch.user_id AND p.enabled;
  IF NOT FOUND THEN RETURN jsonb_build_object('skip', 'opted_out'); END IF;
  IF public.tiered_agent_access_restricted(v_batch.user_id) THEN
    RETURN jsonb_build_object('skip', 'no_access');
  END IF;

  SELECT count(*) INTO v_wins
  FROM public.agent_win_alert_items i
  LEFT JOIN public.avatar_picks k ON i.ticket_kind = 'pick' AND k.id = i.ticket_id
  LEFT JOIN public.avatar_parlays t ON i.ticket_kind = 'parlay' AND t.id = i.ticket_id
  JOIN public.avatar_profiles a ON a.id = coalesce(k.avatar_id, t.avatar_id) AND a.user_id = v_batch.user_id
  WHERE i.batch_id = p_batch_id AND coalesce(k.result, t.result) = 'won'
    AND (v_seen IS NULL OR coalesce(k.graded_at, t.graded_at) > v_seen);
  IF v_wins = 0 THEN RETURN jsonb_build_object('skip', 'no_wins_left'); END IF;

  SELECT jsonb_agg(to_jsonb(d)) INTO v_tokens FROM public.agent_win_alert_tokens(v_batch.user_id) d;
  IF v_tokens IS NULL THEN RETURN jsonb_build_object('skip', 'no_devices'); END IF;
  RETURN jsonb_build_object('wins', v_wins, 'tokens', v_tokens);
END;
$$;

CREATE OR REPLACE FUNCTION public.finish_agent_win_alert(
  p_batch_id uuid, p_worker_id text, p_status text, p_reason text DEFAULT NULL,
  p_attempted integer DEFAULT 0, p_succeeded integer DEFAULT 0, p_dead_tokens uuid[] DEFAULT '{}'
)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_batch public.agent_win_alert_batches%ROWTYPE;
  v_status text := p_status;
BEGIN
  SELECT * INTO v_batch FROM public.agent_win_alert_batches
  WHERE id = p_batch_id AND status = 'sending' AND worker_id = p_worker_id FOR UPDATE;
  IF NOT FOUND THEN RETURN NULL; END IF;
  IF v_status = 'retry' AND v_batch.attempt_count >= 3 THEN v_status := 'failed'; END IF;
  UPDATE public.agent_win_alert_batches SET
    status = v_status, reason = left(p_reason, 300), lease_expires_at = NULL,
    next_attempt_at = CASE WHEN v_status = 'retry' THEN now() + interval '10 minutes' * v_batch.attempt_count END,
    tokens_attempted = p_attempted, tokens_succeeded = p_succeeded, updated_at = now()
  WHERE id = p_batch_id;
  UPDATE public.user_push_tokens SET is_active = false
  WHERE user_id = v_batch.user_id AND id = ANY (coalesce(p_dead_tokens, '{}'));
  RETURN v_status;
END;
$$;

-- Postgres lets everyone run a new function. Undo that for each one.
REVOKE ALL ON FUNCTION public.get_agent_win_alerts() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.set_agent_win_alerts(boolean, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.mark_agent_results_seen(timestamptz, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_agent_win_alerts() TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_agent_win_alerts(boolean, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mark_agent_results_seen(timestamptz, text) TO authenticated;

REVOKE ALL ON FUNCTION public.agent_win_alert_candidates(uuid, timestamptz) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.agent_win_alert_tokens(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.claim_agent_win_alerts(text, integer, timestamptz) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.prepare_agent_win_alert(uuid, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.finish_agent_win_alert(uuid, text, text, text, integer, integer, uuid[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.agent_win_alert_candidates(uuid, timestamptz) TO service_role;
GRANT EXECUTE ON FUNCTION public.agent_win_alert_tokens(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.claim_agent_win_alerts(text, integer, timestamptz) TO service_role;
GRANT EXECUTE ON FUNCTION public.prepare_agent_win_alert(uuid, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.finish_agent_win_alert(uuid, text, text, text, integer, integer, uuid[]) TO service_role;
