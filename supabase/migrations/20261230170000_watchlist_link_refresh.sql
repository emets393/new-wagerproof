-- CFB project only (jpxnjuwglavsjbgbasnl), alongside betslip_links.
begin;
alter table public.betslip_links drop constraint betslip_links_market_chk;
alter table public.betslip_links add constraint betslip_links_market_chk
  check (market in ('h2h','spreads','totals','h2h_h1','spreads_h1','totals_h1')
         or market like 'player\_%' or market like 'batter\_%' or market like 'pitcher\_%');

-- Retain the event identity even if every selection is temporarily pulled.
create table public.betslip_event_map (
  sport text not null, game_id text not null, oddsapi_event_id text not null,
  commence_time timestamptz not null, primary key(sport,game_id)
);
alter table public.betslip_event_map enable row level security;
revoke all on public.betslip_event_map from public, anon, authenticated;
grant all on public.betslip_event_map to service_role;
insert into public.betslip_event_map
  select sport,game_id,min(oddsapi_event_id),max(commence_time)
  from public.betslip_links where commence_time>now() group by sport,game_id
  having count(distinct oddsapi_event_id)=1;

create table public.betslip_refreshes (
  sport text not null, game_id text not null, attempted_at timestamptz not null,
  actor uuid not null, primary key (sport, game_id)
);
alter table public.betslip_refreshes enable row level security;
revoke all on public.betslip_refreshes from public, anon, authenticated;
grant all on public.betslip_refreshes to service_role;
create index betslip_refresh_actor on public.betslip_refreshes (actor, attempted_at);

-- Only trusted event mappings are spendable. A failed lookup also consumes the cooldown.
create function public.claim_betslip_refresh(p_sport text, p_game text, p_actor uuid)
returns jsonb language plpgsql set search_path = public, pg_temp as $$
declare
  gid text;
  eid text;
  claimed timestamptz;
begin
  select min(game_id),min(oddsapi_event_id) into gid,eid from betslip_links
    where sport=p_sport and lower(game_id)=lower(p_game) and commence_time>now()
    having count(distinct oddsapi_event_id)=1 and count(distinct game_id)=1;
  if eid is null then
    select game_id, oddsapi_event_id into gid,eid from betslip_event_map
      where sport=p_sport and lower(game_id)=lower(p_game) and commence_time>now();
  end if;
  if eid is null then return jsonb_build_object('status','unmapped'); end if;
  perform pg_advisory_xact_lock(hashtextextended(p_actor::text, 0));
  if (select count(*) from betslip_refreshes where actor=p_actor
      and attempted_at>now()-interval '5 minutes') >= 15 then
    return jsonb_build_object('status','limited');
  end if;
  insert into betslip_refreshes as r values(p_sport,gid,clock_timestamp(),p_actor)
    on conflict(sport,game_id) do update set attempted_at=excluded.attempted_at,actor=excluded.actor
    where r.attempted_at <= now()-interval '5 minutes'
    returning attempted_at into claimed;
  if claimed is null then return jsonb_build_object('status','cached'); end if;
  return jsonb_build_object('status','claimed','game',gid,'event',eid,'stamp',claimed);
end $$;

-- Both the scheduled football feeds and on-demand collector supply an Odds API event.
-- Resolve it against our slate, never the caller's team/side/URL. Keep distinct period keys.
create or replace function public.save_betslip_event(p_sport text, p_event jsonb, p_markets text[], p_stamp timestamptz)
returns integer language plpgsql set search_path = public, pg_temp as $$
declare
  gid text;
  eid text := p_event->>'id';
  kickoff timestamptz := (p_event->>'commence_time')::timestamptz;
  h text;
  a text;
  written integer;
begin
  if kickoff is null or kickoff<=now() or p_stamp is null or p_stamp>now()+interval '1 minute'
      or p_stamp<now()-interval '15 minutes' then return 0; end if;
  select min(game_id) into gid from betslip_links
    where sport=p_sport and oddsapi_event_id=eid and commence_time>now()
    having count(distinct game_id)=1;
  if gid is null then
    select min(game_id) into gid from betslip_event_map
      where sport=p_sport and oddsapi_event_id=eid and commence_time>now()
      having count(*)=1;
  end if;
  if gid is null then return 0; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_sport||':'||gid, 1));
  case p_sport
    when 'cfb' then select home_team,away_team into h,a from cfb_slate_feed where game_id::text=gid limit 1;
    when 'nfl' then select home_team,away_team into h,a from nfl_slate_feed where game_id::text=gid limit 1;
    when 'nba' then select home_team,away_team into h,a from nba_input_values_view where game_id::text=gid limit 1;
    when 'ncaab' then select home_team,away_team into h,a from ncaab_predictions where game_id::text=gid limit 1;
    when 'mlb' then select home_team_name,away_team_name into h,a from mlb_games_today where game_pk::text=gid limit 1;
    else return 0;
  end case;

  -- Withdraw missing selections only for the exact markets requested in a successful
  -- response. Don't let a delayed request clobber a newer scheduled snapshot.
  if jsonb_typeof(p_event->'bookmakers') is distinct from 'array' then
    raise exception 'Missing bookmaker data';
  end if;
  with raw as (
    select b,m,o, b->>'key' book, m->>'key' mk, o->>'name' nm,
      case when b->>'key'='williamhill_us' then
        replace(o->>'link','sportsbook.caesars.com/?','sportsbook.caesars.com/betslip?')
        else o->>'link' end url
    from jsonb_array_elements(p_event->'bookmakers') b
    cross join lateral jsonb_array_elements(b->'markets') m
    cross join lateral jsonb_array_elements(m->'outcomes') o
    where m->>'key'=any(p_markets)
  ), mapped as (
    select *, case
      when mk in ('totals','totals_h1') or mk ~ '^(player|batter|pitcher)_' then
        case lower(nm) when 'over' then 'over' when 'under' then 'under'
          when 'yes' then 'over' when 'no' then 'under' end
      when mk in ('spreads','h2h','spreads_h1','h2h_h1') then
        case when lower(team)=lower(h) then 'home' when lower(team)=lower(a) then 'away'
             when p_sport='cfb' and starts_with(lower(team),lower(h)||' ')
               and not starts_with(lower(team),lower(a)||' ') then 'home'
             when p_sport='cfb' and starts_with(lower(team),lower(a)||' ')
               and not starts_with(lower(team),lower(h)||' ') then 'away' end
      end side,
      case when mk ~ '^(player|batter|pitcher)_' then nullif(trim(o->>'description'),'') else '' end who
    from raw cross join lateral (select case
      when p_sport='ncaab' then coalesce((select min(api_team_name) from ncaab_team_mapping
         where regexp_replace(lower(odds_api_format),'[^a-z0-9]', '', 'g')
            = regexp_replace(lower(nm),'[^a-z0-9]', '', 'g')
         having count(distinct api_team_name)=1), nm)
      when p_sport='mlb' then coalesce((select min(team) from mlb_team_mapping
         where team_name=nm having count(distinct team)=1),nm)
      when p_sport='nba' and nm='Los Angeles Clippers' then 'LA Clippers'
      else nm end team) t
  ), inserted as (
    insert into betslip_links as l
      (sport,game_id,bookmaker_key,bookmaker_title,market,selection,player,point,price,
       link,sid,event_sid,market_sid,event_link,oddsapi_event_id,commence_time,book_last_update,updated_at)
    select p_sport,gid,book,b->>'title',mk,side,who,(o->>'point')::numeric,(o->>'price')::int,
      url,o->>'sid',b->>'sid',m->>'sid',b->>'link',eid,kickoff,
      coalesce(m->>'last_update',b->>'last_update')::timestamptz,p_stamp
    from mapped
    where side is not null and who is not null and nullif(o->>'sid','') is not null
      and url not like '%{%' and starts_with(url,case book
        when 'draftkings' then 'https://sportsbook.draftkings.com/'
        when 'fanduel' then 'https://sportsbook.fanduel.com/'
        when 'williamhill_us' then 'https://sportsbook.caesars.com/'
        when 'fanatics' then 'https://fanatics.onelink.me/' end)
    on conflict (sport,game_id,bookmaker_key,market,selection,player) do update set
      point=excluded.point, price=excluded.price, link=excluded.link, sid=excluded.sid,
      event_sid=excluded.event_sid, market_sid=excluded.market_sid,event_link=excluded.event_link,
      oddsapi_event_id=excluded.oddsapi_event_id,commence_time=excluded.commence_time,
      book_last_update=excluded.book_last_update,updated_at=excluded.updated_at
    where l.updated_at < excluded.updated_at returning 1
  ) select count(*) into written from inserted;

  delete from betslip_links l where l.sport=p_sport and l.game_id=gid and l.oddsapi_event_id=eid
    and l.updated_at<p_stamp and l.market=any(p_markets)
    and l.bookmaker_key in ('draftkings','fanduel','williamhill_us','fanatics')
    and (l.market not in ('spreads','h2h','spreads_h1','h2h_h1') or
      exists(select 1 from betslip_links fresh where fresh.sport=p_sport and fresh.game_id=gid
          and fresh.market=l.market and fresh.updated_at=p_stamp));
  return written;
end $$;

revoke execute on function public.claim_betslip_refresh(text,text,uuid),
  public.save_betslip_event(text,jsonb,text[],timestamptz) from public, anon, authenticated;
grant execute on function public.claim_betslip_refresh(text,text,uuid),
  public.save_betslip_event(text,jsonb,text[],timestamptz) to service_role;
notify pgrst, 'reload schema';
commit;
