-- Keep native registrations preferred. Use Expo only on platforms where the
-- owner has no eligible native device, to avoid double alerts after an upgrade.
alter function public.agent_win_alert_tokens(uuid) rename to native_agent_win_alert_tokens;
create function public.agent_win_alert_tokens(p_user_id uuid)
returns table (id uuid, expo_push_token text, platform text, apns_env text)
language sql stable security definer set search_path = '' as $$
  with native as (select * from public.native_agent_win_alert_tokens(p_user_id))
  select * from native
  union all
  select t.id, t.expo_push_token, t.platform, t.apns_env
  from public.user_push_tokens t
  where t.user_id = p_user_id and t.is_active and t.platform in ('ios','android')
    and t.expo_push_token ~ '^Expo(nent)?PushToken\[[A-Za-z0-9_-]{10,}\]$'
    and not exists (select 1 from native n where n.platform=t.platform)
    and not exists (
      select 1 from public.user_push_tokens other
      where other.expo_push_token=t.expo_push_token and other.user_id<>t.user_id
        and other.last_used_at>=t.last_used_at
    );
$$;
revoke all on function public.agent_win_alert_tokens(uuid) from public, anon, authenticated;
grant execute on function public.agent_win_alert_tokens(uuid) to service_role;
