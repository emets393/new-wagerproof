-- Main project only. Use an outbox so product writes never wait for HTTP.
-- No production traffic until the Mixpanel project token is configured in Vault.
begin;
create table public.product_analytics_outbox (
  event_key text primary key default gen_random_uuid()::text,
  user_id uuid not null,
  event_name text not null,
  fields jsonb not null default '{}',
  happened_at timestamptz not null default clock_timestamp(),
  request_id bigint,
  retry_at timestamptz not null default now(),
  attempts smallint not null default 0
);
alter table public.product_analytics_outbox enable row level security;
revoke all on public.product_analytics_outbox from public, anon, authenticated;
grant insert, select(event_key) on public.product_analytics_outbox to service_role;
create index product_analytics_due on public.product_analytics_outbox(retry_at);
create index product_analytics_request on public.product_analytics_outbox(request_id) where request_id is not null;

create function public.capture_product_event() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  ev text;
  props jsonb;
  actor uuid;
  event_id text := gen_random_uuid()::text;
begin
  if tg_table_name = 'agent_generation_runs' then
    if new.dry_run then return null; end if;
    actor := new.user_id;
    props := jsonb_build_object('run_id', new.id, 'agent_id', new.avatar_id,
      'trigger', case when new.request_idempotency_key like 'home-open:%' then 'home'
        when new.generation_type = 'auto' then 'scheduled' else new.generation_type end,
      'scope', new.run_scope);
    if tg_op = 'INSERT' then
      insert into public.product_analytics_outbox(event_key,user_id,event_name,fields)
        values ('requested:'||new.id,actor,'Pick Generation Requested',props) on conflict do nothing;
    end if;
    if new.status not in ('succeeded','failed_terminal','canceled') then return null; end if;
    if tg_op = 'UPDATE' and old.status = new.status then return null; end if;
    ev := 'Pick Generation Finished';
    event_id := 'finished:'||new.id;
    props := props || jsonb_build_object('outcome', case
      when new.status <> 'succeeded' then new.status
      when new.picks_generated > 0 then 'published'
      when new.no_games then 'no_games' when new.weak_slate then 'weak_slate' else 'empty' end,
      'pick_count', case when new.status = 'succeeded' then coalesce(new.picks_generated,0) else 0 end,
      'attempts', new.attempt_count, 'latency_ms', round(extract(epoch from
        (coalesce(new.completed_at,clock_timestamp())-new.created_at))*1000));
  elsif tg_table_name = 'avatar_profiles' then
    if tg_op = 'DELETE' then
      actor := old.user_id;
      ev := 'Agent Deleted';
      props := jsonb_build_object('agent_id',old.id);
    else
      actor := new.user_id;
      props := jsonb_build_object('agent_id',new.id,'auto_generate',new.auto_generate,
        'sport_count',cardinality(new.preferred_sports),'preset',new.archetype is not null);
      if tg_op = 'INSERT' then
        ev := 'Agent Created';
        event_id := 'created:'||new.id;
      elsif new.auto_generate is distinct from old.auto_generate then
        ev := 'Agent Auto Generate Changed';
      elsif (new.name,new.preferred_sports,new.archetype,new.personality_params,new.custom_insights)
        is distinct from (old.name,old.preferred_sports,old.archetype,old.personality_params,old.custom_insights) then
        ev := 'Agent Edited';
      else return null;
      end if;
    end if;
  elsif tg_table_name = 'user_avatar_follows' then
    if tg_op = 'DELETE' then
      if pg_trigger_depth() > 1 then return null; end if;
      actor := old.user_id;
      ev := 'Agent Unfollowed';
      props := jsonb_build_object('agent_id',old.avatar_id);
    else
      actor := new.user_id;
      ev := 'Agent Followed';
      props := jsonb_build_object('agent_id',new.avatar_id);
    end if;
  elsif tg_table_name = 'user_push_tokens' then
    if not new.is_active or (tg_op = 'UPDATE' and old.is_active) then return null; end if;
    actor := new.user_id;
    ev := 'Push Device Registered';
    props := jsonb_build_object('platform',new.platform);
  end if;
  insert into public.product_analytics_outbox(event_key,user_id,event_name,fields)
    values (event_id,actor,ev,props) on conflict do nothing;
  return null;
exception when others then
  raise warning 'Analytics enqueue failed for % (%)', tg_table_name, sqlstate;
  return null;
end $$;
revoke all on function public.capture_product_event() from public, anon, authenticated;
create trigger analytics_agents after insert or delete or update of name, preferred_sports, archetype,
  personality_params, custom_insights, auto_generate on public.avatar_profiles
  for each row execute function public.capture_product_event();
create trigger analytics_generation after insert or update of status on public.agent_generation_runs
  for each row execute function public.capture_product_event();
create trigger analytics_follows after insert or delete on public.user_avatar_follows
  for each row execute function public.capture_product_event();
create trigger analytics_devices after insert or update of is_active on public.user_push_tokens
  for each row execute function public.capture_product_event();

-- One sender per project. Retrying a batch reuses each event's original time and insert ID.
create function public.flush_product_analytics() returns void
language plpgsql set search_path = '' as $$
declare
  project_token text;
  payload jsonb;
  keys text[];
  job bigint;
begin
  if not pg_try_advisory_xact_lock(921034871) then return; end if;
  delete from public.product_analytics_outbox where happened_at < now() - interval '4 days';
  delete from public.product_analytics_outbox q using net._http_response r
    where q.request_id = r.id and r.status_code = 200 and trim(r.content) = '1';
  select decrypted_secret into project_token from vault.decrypted_secrets where name = 'wagerproof_mixpanel_token';
  if coalesce(project_token,'') = '' then return; end if;
  for batch in 1..10 loop
    select array_agg(event_key),jsonb_agg(jsonb_build_object(
      'event',event_name,'properties',fields || jsonb_build_object(
        'token',project_token,'event_source','server','environment','production',
        'distinct_id',user_id,'$user_id',user_id,'$insert_id',event_key,
        'time',floor(extract(epoch from happened_at)))))
      into keys,payload from (
        select * from public.product_analytics_outbox where retry_at <= now() and attempts < 20
        order by retry_at limit 100 for update skip locked
      ) pending;
    exit when keys is null;
    job := net.http_post(url := 'https://api.mixpanel.com/track?ip=0',
      headers := '{"Content-Type":"application/json"}'::jsonb, body := payload, timeout_milliseconds := 8000);
    update public.product_analytics_outbox set request_id = job, attempts = attempts+1,
      retry_at = now() + interval '2 minutes' * least(30, power(2, attempts))
      where event_key = any(keys);
  end loop;
end $$;
revoke all on function public.flush_product_analytics() from public, anon, authenticated;
select cron.schedule('wagerproof-product-analytics','* * * * *','select public.flush_product_analytics()');
commit;
