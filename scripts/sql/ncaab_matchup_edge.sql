-- Edge Stories — college basketball matchup edge (sports DB, jpxnjuwglavsjbgbasnl).
--
-- Nine league-wide combos of a SITUATION (losing streak, failing to cover, big
-- underdog, neutral site, tight spread) with a KENPOM profile (rank, defense,
-- bench, experience, offensive rebounding, three-point rate). Each one won on
-- the seasons it was found on (2020-21 to 2023-24), on two seasons it had never
-- seen, and on 2026-27 to date. Bigger stacks (3-4 conditions) and team- or
-- coach-specific records were tested the same way and fell back to 50%, so
-- they are not triggers. See .claude/docs/36_edge_stories.md.
--
-- Three pieces:
--   ncaab_matchup_edge_defs   what each combo is, its good months, its record
--   ncaab_matchup_edge_fires  which combos fire on which games (raw)
--   ncaab_matchup_edge_log    every firing, saved and graded daily. The DB keeps
--                             only TODAY's KenPom snapshot, so a season record
--                             cannot be recomputed later — it has to be logged.

create table if not exists public.ncaab_matchup_edge_defs (
  trigger_key text primary key,
  market      text not null check (market in ('spread', 'h1_spread', 'h1_total')),
  direction   text not null check (direction in ('team', 'under', 'over')),
  months      int[] not null,          -- calendar months it is allowed to fire in
  hist_wins   int not null,
  hist_losses int not null,
  hist_since  text not null,           -- first season of hist_wins/losses
  card_text   text not null,           -- what the record is a record OF, plain words
  sort_order  int not null
);

insert into public.ncaab_matchup_edge_defs values
  ('cold_vs_top25',        'spread',    'team',  '{11,12,1,2,3,4}', 371, 270, '2020-21',
   'against the spread for teams that have been missing the number, when they face a KenPom top-25 opponent', 1),
  ('skid_short_bench',     'spread',    'team',  '{12,1,2}',        743, 554, '2020-21',
   'against the spread from December to February for teams on a 3+ game losing streak that play a short bench', 2),
  ('skid_experienced',     'spread',    'team',  '{12,1,2}',        523, 402, '2020-21',
   'against the spread from December to February for experienced teams on a 3+ game losing streak', 3),
  ('h1_dog_soft_boards',   'h1_spread', 'team',  '{11,12,1,2,3,4}', 486, 368, '2023-24',
   'in the first half for underdogs of 10 or more against a favorite that rarely rebounds its own misses', 4),
  ('h1_under_cold_low3',   'h1_total',  'under', '{11,12,1,2}',     569, 442, '2023-24',
   'to the first-half under when a team missing the number meets an opponent that rarely shoots threes', 5),
  ('h1_under_low3_tight',  'h1_total',  'under', '{11,12,1,2,3,4}', 1026, 835, '2023-24',
   'to the first-half under when a team that rarely shoots threes plays a game lined within 3 points', 6),
  ('h1_under_cold_young',  'h1_total',  'under', '{11,12,1}',       480, 345, '2023-24',
   'to the first-half under through January when a young team has been missing the number', 7),
  ('h1_under_neutral_bad_d','h1_total', 'under', '{11,12,1,2,3,4}', 355, 257, '2023-24',
   'to the first-half under at a neutral site with a bottom-tier KenPom defense on the floor', 8),
  ('h1_over_top25_cold',   'h1_total',  'over',  '{11,12,1,2,3,4}', 131, 100, '2023-24',
   'to the first-half over when a KenPom top-25 team has been missing the number', 9)
on conflict (trigger_key) do update set market = excluded.market, direction = excluded.direction,
  months = excluded.months, hist_wins = excluded.hist_wins, hist_losses = excluded.hist_losses,
  hist_since = excluded.hist_since, card_text = excluded.card_text, sort_order = excluded.sort_order;

create table if not exists public.ncaab_matchup_edge_log (
  game_id     bigint not null,
  trigger_key text not null references public.ncaab_matchup_edge_defs(trigger_key),
  team_id     int not null,            -- the team whose situation fired it
  game_date   date not null,
  market      text not null,
  side        text not null,           -- 'team' | 'under' | 'over'
  line        numeric,                 -- the team's spread, or the first-half total, when last seen before tip
  result      text check (result in ('win', 'loss', 'push')),
  source      text not null default 'live',  -- 'backfill' = replayed from the 2026-27 test at closing lines
  logged_at   timestamptz not null default now(),
  graded_at   timestamptz,
  primary key (game_id, trigger_key, team_id)
);
create index if not exists ncaab_matchup_edge_log_date on public.ncaab_matchup_edge_log (game_date);

-- ---------------------------------------------------------------------------
-- Raw firings. One row per (game, combo, team whose situation fired it).
-- ---------------------------------------------------------------------------
create or replace function public.ncaab_matchup_edge_fires(p_date date, p_days int default 1)
returns table(game_id bigint, game_date date, starts_at timestamptz, away_team text, home_team text,
              trigger_key text, team_id int, team text, opp text, market text, side text, line numeric, detail jsonb)
language sql stable security definer set search_path = public set statement_timeout = '25s' as $$
  with cur as (select max(season) season from ncaab_games_hist),
  slate as (
    select c.game_id::bigint game_id, c.game_date_et::date game_date,
           case when c.tipoff_time_et ~ '^[0-9]{1,2}:[0-9]{2}' and not coalesce(c.time_tbd, false)
                then (c.game_date_et::date + c.tipoff_time_et::time) at time zone 'America/New_York' end starts_at,
           c.away_team, c.home_team, c.home_team_id, c.away_team_id, coalesce(c.neutral_site, false) neutral,
           c.spread::numeric home_spread, c.h1_spread::numeric h1_home_spread, c.h1_total::numeric h1_total
    from v_cbb_input_values c
    where c.game_date_et::date between p_date and p_date + p_days and c.spread is not null
  ),
  -- one row per team in each game, lines from that team's side
  sides as (
    select s.*, s.home_team_id team_id, s.home_team team, s.away_team_id opp_id, s.away_team opp,
           s.home_spread spread, s.h1_home_spread h1_spread from slate s
    union all
    select s.*, s.away_team_id, s.away_team, s.home_team_id, s.home_team, -s.home_spread, -s.h1_home_spread from slate s
  ),
  -- this season's results per team, from the team's side
  tg as (
    select h.home_team_id team_id, h.date_et, h.home_score - h.away_score margin,
           (h.home_score - h.away_score) + h.close_spread ats
    from ncaab_games_hist h, cur where h.season = cur.season and h.home_score is not null
    union all
    select h.away_team_id, h.date_et, h.away_score - h.home_score, (h.away_score - h.home_score) - h.close_spread
    from ncaab_games_hist h, cur where h.season = cur.season and h.home_score is not null
  ),
  form as (
    select sd.game_id, sd.team_id, f.*
    from sides sd cross join lateral (
      select avg(x.ats) filter (where x.rn <= 5) ats_l5, count(x.ats) filter (where x.rn <= 5) ats_n,
             coalesce(min(x.rn) filter (where x.margin > 0) - 1, count(*)) lose_streak
      from (select tg.*, row_number() over (order by tg.date_et desc) rn
            from tg where tg.team_id = sd.team_id and tg.date_et < sd.game_date) x
    ) f
  ),
  -- today's KenPom profile, as league percentiles (0 = lowest value, 1 = highest)
  kp as (
    select r.team_id, r.rating_rank,
           percent_rank() over (order by r.adj_defense) def_pct,        -- high = allows more = worse
           percent_rank() over (order by r.bench_pct) bench_pct,
           percent_rank() over (order by r.experience) exp_pct,
           percent_rank() over (order by r.or_pct) oreb_pct,
           percent_rank() over (order by r.three_rate) three_pct
    from ncaab_team_ratings r
  ),
  j as (
    select sd.*, f.ats_l5, f.ats_n, f.lose_streak,
           (f.ats_n >= 3 and f.ats_l5 <= -5) cold,
           k.rating_rank kp_rank, k.def_pct, k.bench_pct, k.exp_pct, k.oreb_pct, k.three_pct,
           o.rating_rank opp_kp_rank, o.oreb_pct opp_oreb_pct, o.three_pct opp_three_pct
    from sides sd
    join form f on f.game_id = sd.game_id and f.team_id = sd.team_id
    join kp k on k.team_id = sd.team_id
    join kp o on o.team_id = sd.opp_id
  ),
  fired as (
    select j.*, 'cold_vs_top25' k, j.spread ln from j where cold and opp_kp_rank <= 25
    union all select j.*, 'skid_short_bench', j.spread from j where lose_streak >= 3 and bench_pct <= 0.25
    union all select j.*, 'skid_experienced', j.spread from j where lose_streak >= 3 and exp_pct >= 0.75
    union all select j.*, 'h1_dog_soft_boards', j.h1_spread from j where spread >= 10 and opp_oreb_pct <= 0.25 and h1_spread is not null
    union all select j.*, 'h1_under_cold_low3', j.h1_total from j where cold and opp_three_pct <= 0.25 and h1_total is not null
    union all select j.*, 'h1_under_low3_tight', j.h1_total from j where three_pct <= 0.25 and abs(spread) <= 3 and h1_total is not null
    union all select j.*, 'h1_under_cold_young', j.h1_total from j where cold and exp_pct <= 0.25 and h1_total is not null
    union all select j.*, 'h1_under_neutral_bad_d', j.h1_total from j where neutral and def_pct >= 0.8 and h1_total is not null
    union all select j.*, 'h1_over_top25_cold', j.h1_total from j where cold and kp_rank <= 25 and h1_total is not null
  )
  select f.game_id, f.game_date, f.starts_at, f.away_team, f.home_team, f.k, f.team_id, f.team, f.opp,
         d.market, d.direction, f.ln,
         jsonb_build_object('ats_l5', round(f.ats_l5, 1), 'lose_streak', f.lose_streak, 'kp_rank', f.kp_rank,
                            'opp_kp_rank', f.opp_kp_rank, 'spread', f.spread)
  from fired f join ncaab_matchup_edge_defs d on d.trigger_key = f.k
  where extract(month from f.game_date)::int = any(d.months);
$$;

-- ---------------------------------------------------------------------------
-- Save today's firings and grade the finished ones. Runs every 30 minutes
-- (pg_cron below): a line is refreshed until tip, then frozen; a result is
-- filled the morning after, when ncaab_games_hist has the score.
-- ---------------------------------------------------------------------------
create or replace function public.ncaab_matchup_edge_log_run()
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_logged int; v_graded int;
        v_today date := (now() at time zone 'America/New_York')::date;
begin
  insert into ncaab_matchup_edge_log (game_id, trigger_key, team_id, game_date, market, side, line)
  select f.game_id, f.trigger_key, f.team_id, f.game_date, f.market, f.side, f.line
  from ncaab_matchup_edge_fires(v_today, 1) f
  where f.starts_at is null or f.starts_at > now()
  on conflict (game_id, trigger_key, team_id) do update set line = excluded.line
  where ncaab_matchup_edge_log.result is null;
  get diagnostics v_logged = row_count;

  with g as (
    select l.game_id, l.trigger_key, l.team_id,
           case l.market
             when 'spread'    then (case when l.team_id = h.home_team_id then 1 else -1 end) * (h.home_score - h.away_score) + l.line
             when 'h1_spread' then (case when l.team_id = h.home_team_id then 1 else -1 end) * (h.home_h1 - h.away_h1) + l.line
             else (case l.side when 'under' then -1 else 1 end) * ((h.home_h1 + h.away_h1) - l.line)
           end as margin
    from ncaab_matchup_edge_log l
    join ncaab_games_hist h on h.cbbd_id = l.game_id
    where l.result is null and l.line is not null and h.home_score is not null
      and (l.market = 'spread' or h.home_h1 is not null)
  )
  update ncaab_matchup_edge_log l
  set result = case when g.margin > 0 then 'win' when g.margin < 0 then 'loss' else 'push' end, graded_at = now()
  from g where g.game_id = l.game_id and g.trigger_key = l.trigger_key and g.team_id = l.team_id;
  get diagnostics v_graded = row_count;
  return jsonb_build_object('logged', v_logged, 'graded', v_graded);
end;
$$;

-- ---------------------------------------------------------------------------
-- The story detector. One row per bet: every combo backing the same team (or
-- the same first-half total direction) is one story with several pieces.
-- A game with combos on both teams, or on both the under and the over, fires
-- nothing on that market: those games graded as a coin flip.
-- ---------------------------------------------------------------------------
create or replace function public.story_detect_ncaab_matchup(p_date date, p_days int default 1)
returns table(situation text, group_key text, sport text, subject_key text, subject_label text,
              game_label text, starts_at timestamptz, score numeric, facts jsonb)
language sql stable security definer set search_path = public set statement_timeout = '25s' as $$
  with f as (select * from ncaab_matchup_edge_fires(p_date, p_days)),
  season as (
    select trigger_key, count(*) filter (where result = 'win') w, count(*) filter (where result = 'loss') l
    from ncaab_matchup_edge_log group by 1
  ),
  -- the bet a firing argues for: a team for side markets, a direction for the first-half total
  b as (
    select f.*, case when f.side = 'team' then 'side' else 'total' end fam,
           case when f.side = 'team' then f.team_id::text else f.side end bet_side
    from f
  ),
  conflicted as (select game_id, fam from b group by 1, 2 having count(distinct bet_side) > 1),
  grouped as (
    select b.game_id, b.fam, b.bet_side, min(b.game_date) game_date, min(b.starts_at) starts_at,
           min(b.away_team) away_team, min(b.home_team) home_team,
           -- a full-game spread combo sets the market; a first-half one only when it stands alone
           case when b.fam = 'total' then 'h1_total'
                when bool_or(b.market = 'spread') then 'spread' else 'h1_spread' end market,
           min(b.team) filter (where b.side = 'team') bet_team,
           min(b.opp) filter (where b.side = 'team') bet_opp,
           count(*) pieces_count,
           jsonb_agg(jsonb_build_object(
             'key', b.trigger_key, 'team', b.team, 'opp', b.opp, 'market', b.market, 'line', b.line,
             'card_text', d.card_text, 'hist_wins', d.hist_wins, 'hist_losses', d.hist_losses, 'hist_since', d.hist_since,
             'season_wins', coalesce(s.w, 0), 'season_losses', coalesce(s.l, 0), 'detail', b.detail)
             order by d.sort_order, b.team) pieces
    from b
    join ncaab_matchup_edge_defs d on d.trigger_key = b.trigger_key
    left join season s on s.trigger_key = b.trigger_key
    where not exists (select 1 from conflicted c where c.game_id = b.game_id and c.fam = b.fam)
    group by b.game_id, b.fam, b.bet_side
  ),
  lined as (
    select g.*,
           (select (p->>'line')::numeric from jsonb_array_elements(g.pieces) p
             where p->>'market' = g.market limit 1) line
    from grouped g
  )
  select 'ncaab_matchup'::text, ''::text, 'ncaab'::text,
         'ncaab:' || l.game_id || ':' || l.market || ':' || l.bet_side,
         case when l.fam = 'total'
              then '1H ' || initcap(l.bet_side) || ' ' || trim(to_char(l.line, 'FM999990.0'))
              else case when l.market = 'h1_spread' then '1H ' else '' end || l.bet_team || ' '
                   || case when l.line > 0 then '+' else '' end || trim(to_char(l.line, 'FM999990.0')) end,
         l.away_team || ' @ ' || l.home_team, l.starts_at, l.pieces_count::numeric,
         jsonb_build_object(
           'market', l.market, 'bet_team', l.bet_team, 'bet_opp', l.bet_opp,
           'bet_direction', case when l.fam = 'total' then l.bet_side end,
           'bet', case when l.fam = 'total' then upper(l.bet_side) || ' ' || trim(to_char(l.line, 'FM999990.0'))
                       else l.bet_team || ' ' || case when l.line > 0 then '+' else '' end || trim(to_char(l.line, 'FM999990.0')) end,
           'line', l.line, 'away', l.away_team, 'home', l.home_team,
           'pieces_count', l.pieces_count, 'pieces', l.pieces,
           'how_to_read', 'Each piece is a league-wide combo of a situation and a KenPom profile. hist_wins-hist_losses is its record from the side being bet since hist_since; season_wins-season_losses is this season. Only quote a season record when it is a winning one.')
  from lined l
  where l.line is not null;
$$;

revoke all on function public.ncaab_matchup_edge_fires(date, int) from public, anon, authenticated;
revoke all on function public.ncaab_matchup_edge_log_run() from public, anon, authenticated;
revoke all on function public.story_detect_ncaab_matchup(date, int) from public, anon, authenticated;
grant execute on function public.ncaab_matchup_edge_fires(date, int) to service_role;
grant execute on function public.ncaab_matchup_edge_log_run() to service_role;
grant execute on function public.story_detect_ncaab_matchup(date, int) to service_role;
alter table public.ncaab_matchup_edge_defs enable row level security;
alter table public.ncaab_matchup_edge_log enable row level security;
grant select on public.ncaab_matchup_edge_defs, public.ncaab_matchup_edge_log to service_role;

-- Every 30 minutes, 8am-1am Eastern (UTC 13-23 and 0-6), same cadence as the story detectors.
select cron.unschedule('ncaab-matchup-edge-log') where exists (select 1 from cron.job where jobname = 'ncaab-matchup-edge-log');
select cron.schedule('ncaab-matchup-edge-log', '5,35 0-6,13-23 * * *', $cron$select public.ncaab_matchup_edge_log_run()$cron$);
