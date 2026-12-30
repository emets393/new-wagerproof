-- Seed only a missing preference. Never overwrite an explicit user choice or
-- move the eligibility window when the app refreshes its device token.
create function public.default_agent_win_alerts(p_owner uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from public.agent_win_alert_preferences where user_id=p_owner)
    or exists (select 1 from public.user_notification_preferences
               where user_id=p_owner and (not auto_pick_ready or not broadcast))
    or not exists (select 1 from public.agent_win_alert_tokens(p_owner))
  then return; end if;

  insert into public.agent_win_alert_preferences(user_id,enabled,enabled_at,timezone)
  values (p_owner,true,now(),coalesce((
    select a.auto_generate_timezone from public.avatar_profiles a
    where a.user_id=p_owner and a.auto_generate_timezone is not null
      and exists (select 1 from pg_catalog.pg_timezone_names z where z.name=a.auto_generate_timezone)
    order by a.updated_at desc nulls last,a.id limit 1
  ),'America/New_York'))
  on conflict (user_id) do nothing;
end $$;
revoke all on function public.default_agent_win_alerts(uuid) from public,anon,authenticated;

create function public.register_agent_win_alerts() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform public.default_agent_win_alerts(new.user_id);
  return new;
end $$;
revoke all on function public.register_agent_win_alerts() from public,anon,authenticated;
create trigger register_agent_win_alerts after insert or update of is_active,expo_push_token,last_used_at
  on public.user_push_tokens for each row when (new.is_active)
  execute function public.register_agent_win_alerts();

select public.default_agent_win_alerts(t.user_id)
from (select distinct user_id from public.user_push_tokens where is_active) t;
