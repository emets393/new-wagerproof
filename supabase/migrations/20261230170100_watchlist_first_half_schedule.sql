-- CFB project. Seed missing football halves during the 12 hours before kickoff.
-- Already collected games cost nothing. The primary price jobs publish the same
-- markets, and the Watchlist handles later changes on demand.
-- Vault names: watchlist_main_anon (main project gateway) and watchlist_refresh_internal.
begin;
create function public.seed_missing_football_links()
returns integer language plpgsql set search_path=public,pg_temp as $$
declare
  gateway text;
  internal_token text;
  job record;
  sent integer := 0;
begin
  select decrypted_secret into gateway from vault.decrypted_secrets where name='watchlist_main_anon';
  select decrypted_secret into internal_token from vault.decrypted_secrets where name='watchlist_refresh_internal';
  if gateway is null or internal_token is null then raise exception 'Missing Watchlist credentials'; end if;
  delete from betslip_event_map where commence_time < now()-interval '1 day';
  delete from betslip_refreshes where attempted_at < now()-interval '1 day';
  for job in
    select sport, game_id, min(commence_time) as kickoff from betslip_links l
    where sport in ('cfb','nfl') and commence_time>now() and commence_time<now()+interval '12 hours'
    and not exists (
      select from betslip_refreshes r where r.sport=l.sport and r.game_id=l.game_id
        and r.attempted_at>now()-interval '55 minutes')
    group by sport,game_id
    having not bool_or(market in ('h2h_h1','spreads_h1','totals_h1'))
    order by kickoff limit 15
  loop
    perform net.http_post(
      url:='https://gnjrklxotmbvnxbnnqgq.supabase.co/functions/v1/watchlist-refresh',
      headers:=jsonb_build_object('Content-Type','application/json','Authorization','Bearer '||gateway,
                                  'apikey',gateway,'x-refresh-token',internal_token),
      body:=jsonb_build_object('sport',job.sport,'game',job.game_id,'markets',array['totals_h1']),
      timeout_milliseconds:=20000);
    sent:=sent+1;
  end loop;
  return sent;
end $$;
revoke execute on function public.seed_missing_football_links() from public, anon, authenticated;
select cron.schedule('watchlist-missing-football-halves','9 * * * *','select public.seed_missing_football_links();');
commit;
