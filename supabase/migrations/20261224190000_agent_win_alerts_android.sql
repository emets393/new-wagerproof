-- Android saves its native FCM registration in the legacy token column.
-- Exclude Expo clients and retain the shared-phone ownership check.
CREATE OR REPLACE FUNCTION public.agent_win_alert_tokens(p_user_id uuid)
RETURNS TABLE (id uuid, expo_push_token text, platform text, apns_env text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT t.id, t.expo_push_token, t.platform, t.apns_env
  FROM public.user_push_tokens t
  WHERE t.user_id = p_user_id AND t.is_active
    AND (
      (t.platform = 'ios' AND t.expo_push_token ~* '^[0-9a-f]{64}$')
      OR (t.platform = 'android' AND length(t.expo_push_token) >= 32
          AND t.expo_push_token !~ '[[:space:]]'
          AND t.expo_push_token !~* '^Expo(nent)?PushToken\[')
    )
    AND NOT EXISTS (
      SELECT 1 FROM public.user_push_tokens other
      WHERE other.expo_push_token = t.expo_push_token AND other.user_id <> t.user_id
        AND other.last_used_at >= t.last_used_at
    );
$$;

REVOKE ALL ON FUNCTION public.agent_win_alert_tokens(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.agent_win_alert_tokens(uuid) TO service_role;

-- Existing clients ignore platforms. Android requires explicit support before
-- offering the switch, so it can ship independently of this migration.
CREATE OR REPLACE FUNCTION public.get_agent_win_alerts()
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT jsonb_build_object(
    'available', auth.uid() IS NOT NULL AND coalesce((SELECT c.enabled FROM public.agent_win_alert_config c), false),
    'enabled', coalesce((SELECT p.enabled FROM public.agent_win_alert_preferences p WHERE p.user_id = auth.uid()), false),
    'platforms', jsonb_build_array('ios', 'android')
  );
$$;
REVOKE ALL ON FUNCTION public.get_agent_win_alerts() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_agent_win_alerts() TO authenticated;
