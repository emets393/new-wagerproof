-- Discovery exposes aggregate rankings. Picks require active Pro access even
-- for an owner. Keep the existing public/private profile visibility checks.
create or replace function public.can_access_agent_picks(p_user_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select p_user_id is not null and (
    coalesce(public.has_role(p_user_id, 'admin'), false) or coalesce(
      (select coalesce(tier = 'pro', false) and (expires_at is null or expires_at > now())
         from public.subscription_tier_access where user_id = p_user_id),
      -- Existing active customers may not have a tier row yet.
      (select subscription_active and (subscription_expires_at is null or subscription_expires_at > now())
         from public.profiles where user_id = p_user_id), false
    )
  );
$$;

alter policy "Tiered customers need Pro for agent picks" on public.avatar_picks
  using ((select public.can_access_agent_picks(auth.uid())));
alter policy "Tiered customers need Pro for agent parlays" on public.avatar_parlays
  using ((select public.can_access_agent_picks(auth.uid())));
alter policy "Tiered customers need Pro for agent parlay legs" on public.avatar_parlay_legs
  using ((select public.can_access_agent_picks(auth.uid())));

-- Keep the performance table restricted. Only the leaderboard RPC needs
-- aggregate access. Update the existing functions without changing grants,
-- overload signatures, or the rest of their query bodies.
do $migration$
declare
  target record;
  revised text;
  affected integer := 0;
begin
  for target in
    select p.oid, p.proname, p.prosrc from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname in (
      'get_leaderboard_v2', 'get_agent_detail_snapshot_v3', 'get_agent_picks_page_v3',
      'get_top_agent_picks_feed_v2', 'get_game_agent_consensus', 'get_agent_pick_overlap_batch'
    )
  loop
    if target.proname = 'get_leaderboard_v2' then
      revised := replace(target.prosrc,
        'IF public.tiered_agent_access_restricted(auth.uid()) THEN RAISE EXCEPTION ''Agent leaderboard requires WagerProof Pro'' USING ERRCODE = ''42501''; END IF;',
        'IF auth.uid() IS NULL AND auth.role() IS DISTINCT FROM ''service_role'' THEN RAISE insufficient_privilege; END IF;');
    elsif target.proname in ('get_agent_detail_snapshot_v3','get_agent_picks_page_v3') then
      revised := replace(target.prosrc, 'OR v_is_owner' || chr(10), '');
    else
      revised := replace(target.prosrc, 'public.tiered_agent_access_restricted(auth.uid())',
        '(auth.role() IS DISTINCT FROM ''service_role'' AND NOT public.can_access_agent_picks(auth.uid()))');
    end if;
    if revised = target.prosrc then
      raise exception 'Unexpected agent access definition for %', target.oid::regprocedure;
    end if;
    execute replace(pg_get_functiondef(target.oid), target.prosrc, revised);
    affected := affected + 1;
  end loop;
  if affected < 6 then raise exception 'Missing agent access functions'; end if;
end;
$migration$;
