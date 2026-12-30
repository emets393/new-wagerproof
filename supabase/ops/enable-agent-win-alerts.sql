-- Production only. Run after deploying send-agent-win-alerts and its migrations.
begin;
update public.agent_win_alert_config set enabled = true, updated_at = now() where id;
SELECT cron.schedule('agent-win-alerts', '*/15 * * * *', $$
  SELECT net.http_post(
    url := 'https://gnjrklxotmbvnxbnnqgq.supabase.co/functions/v1/send-agent-win-alerts',
    headers := jsonb_build_object(
      'Authorization', 'Bearer ' || (SELECT value FROM public._internal_config WHERE key = 'service_role_key'),
      'x-internal-secret', (SELECT value FROM public._internal_config WHERE key = 'internal_function_secret'),
      'Content-Type', 'application/json'),
    body := '{}'::jsonb,
    timeout_milliseconds := 60000)
  WHERE (SELECT enabled FROM public.agent_win_alert_config)
    AND EXISTS (SELECT 1 FROM public.agent_win_alert_preferences WHERE enabled);
$$);
commit;
