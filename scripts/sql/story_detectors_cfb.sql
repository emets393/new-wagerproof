-- =============================================================================
-- Edge Stories — candidate detectors on the SPORTS (CFB) database.
--
-- Each function finds every subject on the slate that matches ONE situation
-- (birthday, sharp split, hot signal...) and returns them in a uniform shape.
-- The agents-v3 `story-detectors` task calls story_detect_all(), groups rows by
-- (situation, group_key, slate date) into ONE candidate per situation per day,
-- and upserts them into MAIN.story_candidates for the owner to review.
--
-- `facts` is the locked fact sheet the story page renders its numbers from —
-- the LLM writes prose around it and never supplies a number of its own.
-- See .claude/docs/36_edge_stories.md.
--
-- Applied by hand to the CFB project (jpxnjuwglavsjbgbasnl); supabase/migrations
-- is the MAIN project's history and must not carry these.
-- =============================================================================

-- ---------------------------------------------------------------------------
-- 1. Birthdays — a player with a prop on the board plays on his birthday.
-- ---------------------------------------------------------------------------
create or replace function public.story_detect_birthdays(p_date date, p_days int default 1)
returns table(situation text, group_key text, sport text, subject_key text, subject_label text,
              game_label text, starts_at timestamptz, score numeric, facts jsonb)
language sql stable security definer set search_path = public set statement_timeout = '25s' as $$
  with dob as (
    select distinct on (athlete_id) athlete_id, date_of_birth
    from nba_rosters where date_of_birth is not null order by athlete_id, season desc
  ),
  szn as (
    select athlete_id, season, avg(points) pts, count(*) gp
    from nba_player_box where not coalesce(did_not_play, false) and minutes >= 10 group by 1, 2
  ),
  -- How the whole league has scored on birthdays vs each player's own season average.
  league as (
    select count(*) games, round(avg(b.points - s.pts)::numeric, 2) pts_vs_season_avg,
           count(*) filter (where b.points > s.pts) above_avg,
           count(*) filter (where b.points < s.pts) below_avg
    from nba_player_box b
    join dob r using (athlete_id)
    join szn s on s.athlete_id = b.athlete_id and s.season = b.season and s.gp >= 10
    where to_char(b.game_date, 'MM-DD') = to_char(r.date_of_birth, 'MM-DD')
      and not coalesce(b.did_not_play, false) and b.minutes >= 10
  ),
  lprops as (
    select p.market_label label,
           count(*) filter (where p.result = 'over') overs,
           count(*) filter (where p.result = 'under') unders
    from nba_slate_props p join dob r using (athlete_id)
    where to_char(p.game_date, 'MM-DD') = to_char(r.date_of_birth, 'MM-DD')
      and p.result in ('over', 'under')
    group by 1
  ),
  own as (
    select b.athlete_id,
           jsonb_agg(jsonb_build_object('date', b.game_date, 'ha', b.home_away, 'min', b.minutes,
                     'pts', b.points, 'reb', b.rebounds, 'ast', b.assists, 'fg3m', b.fg3m)
                     order by b.game_date desc) games
    from nba_player_box b join dob r using (athlete_id)
    where to_char(b.game_date, 'MM-DD') = to_char(r.date_of_birth, 'MM-DD')
      and not coalesce(b.did_not_play, false)
    group by 1
  ),
  today as (
    select p.athlete_id, p.game_date, min(p.player_name) player_name, min(p.team) team,
           min(p.opponent) opponent, min(p.game) game, min(p.commence_time) commence_time,
           min(p.headshot_url) headshot_url,
           jsonb_agg(jsonb_build_object('market', p.market, 'label', p.market_label, 'line', p.line,
                     'over_price', p.over_price, 'under_price', p.under_price, 'l10_avg', p.l10_avg,
                     'szn_avg', p.szn_avg, 'over_rate_l10', p.over_rate_l10) order by p.market) props
    from nba_slate_props p
    where p.game_date between p_date and p_date + p_days
    group by p.athlete_id, p.game_date
  )
  select 'birthday', '', 'nba', 'nba:' || t.athlete_id, t.player_name, t.game, t.commence_time,
         jsonb_array_length(t.props)::numeric,
         jsonb_build_object(
           'player', t.player_name, 'team', t.team, 'opponent', t.opponent,
           'headshot_url', t.headshot_url, 'birth_date', r.date_of_birth,
           'turning_age', extract(year from age(t.game_date, r.date_of_birth))::int,
           'props', t.props,
           'own_birthday_games', coalesce(o.games, '[]'::jsonb),
           'league_birthday', (select to_jsonb(league) from league),
           'league_birthday_props', (select coalesce(jsonb_agg(to_jsonb(lprops)), '[]'::jsonb) from lprops))
  from today t
  join dob r on r.athlete_id = t.athlete_id
            and to_char(r.date_of_birth, 'MM-DD') = to_char(t.game_date, 'MM-DD')
  left join own o on o.athlete_id = t.athlete_id

  union all

  select 'birthday', '', 'nfl', 'nfl:' || x.player_id, x.player_name, x.game_label, x.kickoff,
         jsonb_array_length(x.props)::numeric,
         jsonb_build_object('player', x.player_name, 'team', x.team, 'opponent', x.opponent,
           'headshot_url', x.headshot_url, 'birth_date', x.birth_date,
           'turning_age', extract(year from age(x.gameday, x.birth_date))::int, 'props', x.props)
  from (
    select p.player_id, min(p.player_name) player_name, min(p.team) team, min(p.opponent) opponent,
           min(g.away_ab || ' @ ' || g.home_ab) game_label, min(g.kickoff) kickoff,
           min(g.gameday::date) gameday, min(pr.birth_date::date) birth_date,
           min(coalesce(p.headshot_url, pr.headshot_url)) headshot_url,
           jsonb_agg(jsonb_build_object('market', p.market, 'line', p.close_line,
                     'over_price', p.over_price, 'under_price', p.under_price, 'l10_avg', p.l10_avg,
                     'szn_avg', p.szn_avg, 'over_rate_l10', p.over_rate_l10) order by p.market) props
    from nfl_slate_props p
    join nfl_slate_games g using (game_id)
    join (select distinct on (gsis_id) gsis_id, birth_date, headshot_url
          from nfl_player_profiles where birth_date is not null order by gsis_id, season desc) pr
      on pr.gsis_id = p.player_id
    -- Football is a weekly slate: look three extra days ahead so Thursday can prep Sunday.
    where g.gameday::date between p_date and p_date + p_days + 3
      and g.final_home is null
      and to_char(pr.birth_date::date, 'MM-DD') = to_char(g.gameday::date, 'MM-DD')
    group by p.player_id
  ) x;
$$;

-- ---------------------------------------------------------------------------
-- 2. Sharp split — ticket majority on one side, money majority on the other,
--    and the line has moved toward the money.
-- ---------------------------------------------------------------------------
create or replace function public.story_detect_sharp_splits(p_date date, p_days int default 1)
returns table(situation text, group_key text, sport text, subject_key text, subject_label text,
              game_label text, starts_at timestamptz, score numeric, facts jsonb)
language sql stable security definer set search_path = public set statement_timeout = '25s' as $$
  with s as (
    select l.*,
      -- Totals are stored away = OVER, home = UNDER (see action_public_splits.sql).
      case when l.market = 'total' then 'Over' else l.away end away_label,
      case when l.market = 'total' then 'Under' else l.home end home_label,
      -- "Toward" a side: its spread number or moneyline price got shorter. For a
      -- total, the number rising is toward the over and falling toward the under.
      case when l.market = 'total' then coalesce(l.away_move, l.home_move) > 0 else l.away_move < 0 end toward_away,
      case when l.market = 'total' then coalesce(l.away_move, l.home_move) < 0 else l.home_move < 0 end toward_home
    from action_public_splits_latest l
    where l.start_time > now()
      and (l.start_time at time zone 'America/New_York')::date
          between p_date and p_date + p_days + case when l.sport in ('nfl', 'cfb') then 3 else 0 end
      and l.tickets >= 200
      and l.bets_away is not null and l.money_away is not null
  ),
  picked as (
    select s.*, 'away' money_side from s
      where s.bets_home >= 65 and s.money_away >= 55 and s.toward_away
    union all
    select s.*, 'home' from s
      where s.bets_away >= 65 and s.money_home >= 55 and s.toward_home
  )
  select 'sharp_split', '', p.sport, p.sport || ':' || p.game_id || ':' || p.market,
         case when p.money_side = 'away' then p.away_label else p.home_label end || ' (' || p.market || ')',
         p.away || ' @ ' || p.home, p.start_time,
         (case when p.money_side = 'away' then p.money_away - p.bets_away else p.money_home - p.bets_home end)::numeric,
         jsonb_build_object(
           'market', p.market, 'away', p.away, 'home', p.home,
           'money_side', case when p.money_side = 'away' then p.away_label else p.home_label end,
           'public_side', case when p.money_side = 'away' then p.home_label else p.away_label end,
           'money_pct_on_money_side', case when p.money_side = 'away' then p.money_away else p.money_home end,
           'bets_pct_on_money_side', case when p.money_side = 'away' then p.bets_away else p.bets_home end,
           'bets_pct_on_public_side', case when p.money_side = 'away' then p.bets_home else p.bets_away end,
           'tickets', p.tickets,
           'open', case when p.money_side = 'away' then p.away_open else p.home_open end,
           'current', case when p.money_side = 'away' then p.away_close else p.home_close end,
           'move', case when p.money_side = 'away' then p.away_move else p.home_move end,
           'as_of', p.snap_ts)
  from picked p;
$$;

-- ---------------------------------------------------------------------------
-- 3. Hot signal — a game signal firing today whose season ROI is positive or
--    which has won its last 4+ graded bets. One story per signal.
-- ---------------------------------------------------------------------------
create or replace function public.story_detect_hot_signals(p_date date, p_days int default 1)
returns table(situation text, group_key text, sport text, subject_key text, subject_label text,
              game_label text, starts_at timestamptz, score numeric, facts jsonb)
language sql stable security definer set search_path = public set statement_timeout = '25s' as $$
  with bb_flags as (
    select 'nba' sport, f.id, f.game_id::text game_id, f.espn_game_id, f.game_date, f.game, f.signal_key,
           f.market, f.side, f.conviction, f.trigger_text, f.result, f.created_at, f.bet_team, f.bet_direction
    from nba_slate_flags f
    union all
    select 'ncaab', f.id, f.game_id::text, f.espn_game_id, f.game_date, f.game, f.signal_key,
           f.market, f.side, f.conviction, f.trigger_text, f.result, f.created_at, f.bet_team, f.bet_direction
    from ncaab_slate_flags f
  ),
  bb_defs as (
    select 'nba' sport, signal_key, display_name, one_liner, record_text, backtest_wins, backtest_losses,
           backtest_roi, season_wins, season_losses, season_roi, season_record_text from nba_signal_defs
    union all
    select 'ncaab', signal_key, display_name, one_liner, record_text, backtest_wins, backtest_losses,
           backtest_roi, season_wins, season_losses, season_roi, season_record_text from ncaab_signal_defs
  ),
  -- Current run of graded results per signal, newest first.
  graded as (
    select sport, signal_key, result,
           row_number() over (partition by sport, signal_key order by game_date desc, id desc) rn
    from bb_flags where result in ('win', 'loss')
  ),
  streak as (
    select g.sport, g.signal_key,
           (select result from graded x where x.sport = g.sport and x.signal_key = g.signal_key and x.rn = 1) last_result,
           coalesce(min(g.rn) filter (where g.result <> f.result) - 1, count(*)) len,
           string_agg(case g.result when 'win' then 'W' else 'L' end, '' order by g.rn) filter (where g.rn <= 10) last10
    from graded g
    join graded f on f.sport = g.sport and f.signal_key = g.signal_key and f.rn = 1
    group by g.sport, g.signal_key
  ),
  tips as (
    select 'nba' sport, espn_game_id, tip_utc from nba_schedule
  )
  select 'hot_signal', f.sport || ':' || f.signal_key, f.sport, f.sport || ':' || f.id,
         f.side, f.game,
         coalesce(t.tip_utc, (f.game_date + time '19:00') at time zone 'America/New_York'),
         coalesce(d.season_roi, 0)::numeric,
         jsonb_build_object(
           'signal_key', f.signal_key, 'signal_name', d.display_name, 'one_liner', d.one_liner,
           'market', f.market, 'bet', f.side, 'conviction', f.conviction, 'trigger', f.trigger_text,
           'bet_team', f.bet_team, 'bet_direction', f.bet_direction,
           'is_model', f.signal_key like '%originator%',
           'season_record', d.season_record_text, 'season_wins', d.season_wins,
           'season_losses', d.season_losses, 'season_roi', d.season_roi,
           'backtest_wins', d.backtest_wins, 'backtest_losses', d.backtest_losses,
           'backtest_roi', d.backtest_roi, 'backtest_record', d.record_text,
           'current_streak', case when s.last_result = 'win' then s.len else 0 end, 'last10', s.last10)
  from bb_flags f
  join bb_defs d on d.sport = f.sport and d.signal_key = f.signal_key
  left join streak s on s.sport = f.sport and s.signal_key = f.signal_key
  left join tips t on t.sport = f.sport and t.espn_game_id = f.espn_game_id
  where f.game_date between p_date and p_date + p_days
    and f.result is null
    and ((d.season_roi > 0 and coalesce(d.season_wins, 0) + coalesce(d.season_losses, 0) >= 5)
         or (s.last_result = 'win' and s.len >= 4))

  union all

  -- Football signals have no per-flag grade; the season record lives in signal_performance.
  select 'hot_signal', x.sport || ':' || x.signal_key, x.sport, x.sport || ':' || x.id,
         x.side, x.game, x.kickoff, round(sp.roi * 100, 1),
         jsonb_build_object(
           'signal_key', x.signal_key, 'signal_name', x.display_name, 'one_liner', x.one_liner,
           'market', x.market, 'bet', x.side, 'conviction', x.conviction,
           'bet_team', x.bet_team, 'bet_direction', x.bet_direction,
           'season_wins', sp.wins, 'season_losses', sp.losses,
           'season_record', sp.wins || '-' || sp.losses, 'season_roi', round(sp.roi * 100, 1))
  from (
    select 'nfl' sport, f.id, f.signal_key, f.market, f.side, f.game, f.conviction, f.season,
           f.bet_team, f.bet_direction, g.kickoff, d.display_name, d.one_liner
    from nfl_slate_flags f
    join nfl_slate_games g using (game_id)
    left join nfl_signal_defs d using (signal_key)
    where g.final_home is null
      and (g.kickoff at time zone 'America/New_York')::date between p_date and p_date + p_days + 3
  ) x
  join signal_performance sp
    on sp.sport = x.sport and sp.signal_key = x.signal_key and sp.season = x.season
  where sp.roi > 0 and sp.n >= 5;
$$;

-- ---------------------------------------------------------------------------
-- 4. Prop signal — a research flag on the NBA prop board (cold shooter with a
--    raised line, teammate in/out of the lineup, ref matchup...). One story
--    per flag, every flagged player inside it.
-- ---------------------------------------------------------------------------
create or replace function public.story_detect_prop_signals(p_date date, p_days int default 1)
returns table(situation text, group_key text, sport text, subject_key text, subject_label text,
              game_label text, starts_at timestamptz, score numeric, facts jsonb)
language sql stable security definer set search_path = public set statement_timeout = '25s' as $$
  with hist as (
    -- Season record of each flag, graded from the board's own results.
    select f flag,
           count(*) filter (where (f like '%\_over' and p.result = 'over') or (f like '%\_under' and p.result = 'under')) wins,
           count(*) filter (where (f like '%\_over' and p.result = 'under') or (f like '%\_under' and p.result = 'over')) losses
    from nba_slate_props p, unnest(p.flags) f
    where p.result in ('over', 'under') and p.game_date < p_date
    group by 1
  )
  select 'prop_signal', 'nba:' || f, 'nba', 'nba:' || p.athlete_id || ':' || p.market || ':' || f,
         p.player_name || ' ' || case when f like '%\_over' then 'Over' else 'Under' end || ' ' || p.line || ' ' || p.market_label,
         p.game, p.commence_time, coalesce(h.wins - h.losses, 0)::numeric,
         jsonb_build_object(
           'flag', f, 'player', p.player_name, 'team', p.team, 'opponent', p.opponent,
           'headshot_url', p.headshot_url, 'market', p.market, 'market_label', p.market_label,
           'direction', case when f like '%\_over' then 'over' else 'under' end,
           'line', p.line, 'over_price', p.over_price, 'under_price', p.under_price,
           'l5_avg', p.l5_avg, 'l10_avg', p.l10_avg, 'szn_avg', p.szn_avg,
           'prev_line', p.prev_line, 'recent_games', p.recent_games,
           'detail', p.flag_detail -> f,
           'flag_season_wins', coalesce(h.wins, 0), 'flag_season_losses', coalesce(h.losses, 0))
  from nba_slate_props p
  cross join lateral unnest(p.flags) f
  left join hist h on h.flag = f
  where p.game_date between p_date and p_date + p_days
    and p.result is null
    -- Only a flag that is winning this season is a story. Most of them hover
    -- around even; a flat flag still counts as evidence elsewhere, never a headline.
    and h.wins + h.losses >= 20 and h.wins >= 0.55 * (h.wins + h.losses);
$$;

-- ---------------------------------------------------------------------------
-- 5. Prop hit streak — a player has gone over (or under) tonight's kind of line
--    in 8+ of his last 10. One row per player: his most lopsided market.
-- ---------------------------------------------------------------------------
create or replace function public.story_detect_prop_streaks(p_date date, p_days int default 1)
returns table(situation text, group_key text, sport text, subject_key text, subject_label text,
              game_label text, starts_at timestamptz, score numeric, facts jsonb)
language sql stable security definer set search_path = public set statement_timeout = '25s' as $$
  -- NFL only. The NBA version went 1,257-1,266 this season: "8 of his last 10"
  -- on its own is a coin flip there, so NBA props fire from story_detect_prop_context
  -- (scripts/sql/nba_prop_context.sql), where recent form is one fact among several.
  select * from (
    select distinct on (p.player_id)
           'prop_streak'::text, ''::text, 'nfl'::text, 'nfl:' || p.player_id || ':' || p.market,
           p.player_name || ' ' || case when p.over_rate_l10 >= 0.8 then 'Over' else 'Under' end || ' ' || p.close_line || ' ' || replace(replace(p.market, 'player_', ''), '_', ' '),
           g.away_ab || ' @ ' || g.home_ab, g.kickoff,
           round(greatest(p.over_rate_l10, 1 - p.over_rate_l10) * 10)::numeric,
           jsonb_build_object(
             'player', p.player_name, 'team', p.team, 'opponent', p.opponent,
             'headshot_url', p.headshot_url, 'market', p.market,
             'direction', case when p.over_rate_l10 >= 0.8 then 'over' else 'under' end,
             'line', p.close_line, 'over_price', p.over_price, 'under_price', p.under_price,
             'hits_last10', round(greatest(p.over_rate_l10, 1 - p.over_rate_l10) * 10)::int,
             'over_rate_l5', p.over_rate_l5, 'over_rate_l10', p.over_rate_l10,
             'l5_avg', p.l5_avg, 'l10_avg', p.l10_avg, 'szn_avg', p.szn_avg,
             'recent_games', p.recent_games)
    from nfl_slate_props p
    join nfl_slate_games g using (game_id)
    where g.final_home is null
      and (g.kickoff at time zone 'America/New_York')::date between p_date and p_date + p_days + 3
      and p.gp_prior >= 10
      and (p.over_rate_l10 >= 0.8 or p.over_rate_l10 <= 0.2)
      and coalesce(p.report_status, '') not in ('Out', 'Doubtful')
      and case when p.over_rate_l10 >= 0.8 then p.over_price else p.under_price end >= -160
    order by p.player_id, greatest(p.over_rate_l10, 1 - p.over_rate_l10) desc,
             greatest(p.over_rate_l5, 1 - p.over_rate_l5) desc nulls last
  ) nfl;
$$;

-- ---------------------------------------------------------------------------
-- 6. Owns this opponent — NBA player has cleared (or missed) tonight's line in
--    nearly every recent meeting with tonight's opponent.
-- ---------------------------------------------------------------------------
create or replace function public.story_detect_owns_opponent(p_date date, p_days int default 1)
returns table(situation text, group_key text, sport text, subject_key text, subject_label text,
              game_label text, starts_at timestamptz, score numeric, facts jsonb)
language sql stable security definer set search_path = public set statement_timeout = '25s' as $$
  with teams as (
    select distinct home_espn_id espn_id, home_abbr abbr from nba_schedule
  ),
  vs as (
    select p.id, p.athlete_id, p.player_name, p.team, p.opponent, p.headshot_url, p.game,
           p.commence_time, p.market, p.market_label, p.line, p.over_price, p.under_price, p.szn_avg,
           b.game_date,
           case p.market when 'player_points' then b.points when 'player_rebounds' then b.rebounds
                         when 'player_assists' then b.assists when 'player_threes' then b.fg3m end val
    from nba_slate_props p
    join teams t on t.abbr = p.opponent
    join nba_player_box b on b.athlete_id = p.athlete_id and b.opponent_espn_id = t.espn_id
                         and b.game_date < p.game_date and not coalesce(b.did_not_play, false)
                         and b.minutes >= 15
    where p.game_date between p_date and p_date + p_days and p.result is null
      and p.market in ('player_points', 'player_rebounds', 'player_assists', 'player_threes')
      and coalesce(p.report_status, '') not in ('Out', 'Doubtful')
  ),
  agg as (
    select id, athlete_id, player_name, team, opponent, headshot_url, game, commence_time, market,
           market_label, line, over_price, under_price, szn_avg,
           count(*) n, count(*) filter (where val > line) overs, count(*) filter (where val < line) unders,
           round(avg(val)::numeric, 1) avg_vs,
           jsonb_agg(jsonb_build_object('date', game_date, 'value', val) order by game_date desc) games
    from vs group by 1,2,3,4,5,6,7,8,9,10,11,12,13,14
  )
  select * from (
    select distinct on (a.athlete_id)
           'owns_opponent'::text, ''::text, 'nba'::text, 'nba:' || a.athlete_id || ':' || a.market,
           a.player_name || ' ' || case when a.overs >= a.unders then 'Over' else 'Under' end || ' ' || a.line || ' ' || a.market_label || ' vs ' || a.opponent,
           a.game, a.commence_time, greatest(a.overs, a.unders)::numeric,
           jsonb_build_object(
             'player', a.player_name, 'team', a.team, 'opponent', a.opponent,
             'headshot_url', a.headshot_url, 'market', a.market, 'market_label', a.market_label,
             'direction', case when a.overs >= a.unders then 'over' else 'under' end,
             'line', a.line, 'over_price', a.over_price, 'under_price', a.under_price,
             'meetings', a.n, 'hits', greatest(a.overs, a.unders),
             'avg_vs_opponent', a.avg_vs, 'szn_avg', a.szn_avg, 'games_vs_opponent', a.games)
    from agg a
    where a.n >= 3 and greatest(a.overs, a.unders) = a.n
    order by a.athlete_id, a.n desc, abs(a.avg_vs - a.line) desc
  ) x;
$$;

-- ---------------------------------------------------------------------------
-- 7. Team streak — a team playing in the window has 5+ straight covers, non-
--    covers, overs, unders, wins or losses. One story per streak kind.
-- ---------------------------------------------------------------------------
create or replace function public.story_detect_team_streaks(p_date date, p_days int default 1)
returns table(situation text, group_key text, sport text, subject_key text, subject_label text,
              game_label text, starts_at timestamptz, score numeric, facts jsonb)
language sql stable security definer set search_path = public set statement_timeout = '25s' as $$
  with slate as (
    select 'nba' sport, t.team_abbr, t.team_name, t.su_record, t.ats_w, t.ats_l, t.ou_o, t.ou_u,
           t.game_log, s.away_abbr || ' @ ' || s.home_abbr game_label, s.tip_utc starts_at,
           case when s.home_abbr = t.team_abbr then s.away_abbr else s.home_abbr end opp
    from nba_team_trends t
    join nba_schedule s on t.team_abbr in (s.home_abbr, s.away_abbr)
    where t.season = (select max(season) from nba_team_trends)
      and s.game_date between p_date and p_date + p_days and not coalesce(s.completed, false)
    union all
    select 'nfl', t.team_abbr, t.team_name, t.su_record, t.ats_w, t.ats_l, t.ou_o, t.ou_u,
           t.game_log, g.away_ab || ' @ ' || g.home_ab, g.kickoff,
           case when g.home_ab = t.team_abbr then g.away_ab else g.home_ab end
    from nfl_team_trends t
    join nfl_slate_games g on t.team_abbr in (g.home_ab, g.away_ab)
    where t.season = (select max(season) from nfl_team_trends)
      and t.through_week = (select max(through_week) from nfl_team_trends
                            where season = (select max(season) from nfl_team_trends))
      and g.final_home is null
      and (g.kickoff at time zone 'America/New_York')::date between p_date and p_date + p_days + 3
  )
  select 'team_streak', k.kind, sl.sport, sl.sport || ':' || sl.team_abbr || ':' || k.kind,
         sl.team_name || ' — ' || st.len || ' straight ' ||
           case k.kind || st.v when 'atsW' then 'covers' when 'atsL' then 'non-covers'
                when 'ouO' then 'overs' when 'ouU' then 'unders'
                when 'suW' then 'wins' else 'losses' end,
         sl.game_label, sl.starts_at, st.len::numeric,
         jsonb_build_object(
           'team', sl.team_name, 'team_abbr', sl.team_abbr, 'opponent', sl.opp,
           'kind', k.kind, 'direction', st.v, 'streak', st.len,
           'su_record', sl.su_record, 'ats_record', sl.ats_w || '-' || sl.ats_l,
           'ou_record', sl.ou_o || '-' || sl.ou_u, 'recent_games', st.recent)
  from slate sl
  cross join (values ('ats'), ('ou'), ('su')) k(kind)
  cross join lateral (
    with g as (
      select e ->> k.kind v, e,
             row_number() over (order by e ->> 'date' desc) rn
      from jsonb_array_elements(sl.game_log) e
      where e ->> k.kind in ('W', 'L', 'O', 'U')
    )
    select (select v from g where rn = 1) v,
           coalesce((select min(rn) - 1 from g where v <> (select v from g where rn = 1)),
                    (select count(*) from g))::int len,
           (select jsonb_agg(jsonb_build_object('date', e ->> 'date', 'opp', e ->> 'opp_abbr',
                     'result', v, 'team_pts', e -> 'team_pts', 'opp_pts', e -> 'opp_pts',
                     'spread', e -> 'spread', 'total', e -> 'total') order by rn)
            from g where rn <= 8) recent
  ) st
  where st.len >= 5;
$$;

-- ---------------------------------------------------------------------------
-- 8. Team spot — an NBA team is in a situation tonight (rest edge, after a
--    loss, road dog...) where it has covered or gone over/under 75%+ of the time.
-- ---------------------------------------------------------------------------
create or replace function public.story_detect_team_spots(p_date date, p_days int default 1)
returns table(situation text, group_key text, sport text, subject_key text, subject_label text,
              game_label text, starts_at timestamptz, score numeric, facts jsonb)
language sql stable security definer set search_path = public set statement_timeout = '25s' as $$
  with u as (
    select v.game_id, v.game_date, v.team_abbr, v.team_name, x.*
    from nba_game_situational_trends_today v
    cross join lateral (values
      ('ats', v.last_game_situation,   v.ats_last_game_record,     v.ats_last_game_cover_pct),
      ('ats', v.fav_dog_situation,     v.ats_fav_dog_record,       v.ats_fav_dog_cover_pct),
      ('ats', v.side_spread_situation, v.ats_side_fav_dog_record,  v.ats_side_fav_dog_cover_pct),
      ('ats', v.rest_bucket,           v.ats_rest_bucket_record,   v.ats_rest_bucket_cover_pct),
      ('ats', v.rest_comp,             v.ats_rest_comp_record,     v.ats_rest_comp_cover_pct),
      ('ou',  v.last_game_situation,   v.ou_last_game_record,      v.ou_last_game_over_pct),
      ('ou',  v.fav_dog_situation,     v.ou_fav_dog_record,        v.ou_fav_dog_over_pct),
      ('ou',  v.side_spread_situation, v.ou_side_fav_dog_record,   v.ou_side_fav_dog_over_pct),
      ('ou',  v.rest_bucket,           v.ou_rest_bucket_record,    v.ou_rest_bucket_over_pct),
      ('ou',  v.rest_comp,             v.ou_rest_comp_record,      v.ou_rest_comp_over_pct)
    ) x(kind, spot, record, pct)
    where v.game_date between p_date and p_date + p_days
  ),
  r as (
    select u.*, split_part(u.record, '-', 1)::int a, split_part(u.record, '-', 2)::int b from u
    where u.record ~ '^\d+-\d+' and u.spot is not null
  )
  select * from (
    -- One row per team: its most lopsided spot, so a team is never listed twice.
    select distinct on (r.team_abbr)
           'team_spot'::text, r.kind, 'nba'::text, 'nba:' || r.team_abbr || ':' || r.kind || ':' || r.spot,
           r.team_name || ' ' || case when r.kind = 'ats' then case when r.pct >= 50 then 'covers' else 'fails to cover' end
                                      else case when r.pct >= 50 then 'overs' else 'unders' end end
             || ' ' || greatest(r.a, r.b) || '-' || least(r.a, r.b) || ' ' || replace(replace(r.spot, 'is_', ''), '_', ' '),
           s.away_abbr || ' @ ' || s.home_abbr, s.tip_utc,
           greatest(r.pct, 100 - r.pct)::numeric,
           jsonb_build_object(
             'team', r.team_name, 'team_abbr', r.team_abbr, 'kind', r.kind, 'spot', r.spot,
             'record', r.record, 'pct', r.pct,
             'direction', case when r.kind = 'ats' then case when r.pct >= 50 then 'cover' else 'fade' end
                               else case when r.pct >= 50 then 'over' else 'under' end end)
    from r
    left join nba_schedule s on s.game_date = r.game_date and r.team_abbr in (s.home_abbr, s.away_abbr)
    where r.a + r.b >= 8 and (r.pct >= 75 or r.pct <= 25)
    order by r.team_abbr, greatest(r.pct, 100 - r.pct) desc, r.a + r.b desc
  ) x;
$$;

-- ---------------------------------------------------------------------------
-- 9. Referee lean — tonight's NBA crew chief has a strong over/under history.
-- ---------------------------------------------------------------------------
create or replace function public.story_detect_ref_leans(p_date date, p_days int default 1)
returns table(situation text, group_key text, sport text, subject_key text, subject_label text,
              game_label text, starts_at timestamptz, score numeric, facts jsonb)
language sql stable security definer set search_path = public set statement_timeout = '25s' as $$
  select 'ref_lean', '', 'nba', 'nba:' || o.espn_game_id,
         o.crew_chief || ' — ' || case when r.over_pct >= 0.5 then 'over' else 'under' end || ' lean',
         o.away_abbr || ' @ ' || o.home_abbr, s.tip_utc,
         round(abs(r.over_pct - 0.5) * 100, 1),
         jsonb_build_object(
           'referee', o.crew_chief, 'crew', jsonb_build_array(o.crew_chief, o.referee, o.umpire),
           'career_games', r.career_games, 'over_pct', r.over_pct,
           'direction', case when r.over_pct >= 0.5 then 'over' else 'under' end,
           'avg_total_vs_line', r.avg_total_vs_line, 'fouls_per_game', r.fouls_per_game,
           'fta_per_game', r.fta_per_game, 'home_cover_pct', r.home_cover_pct, 'last_30', r.last_30)
  from nba_officials o
  join nba_referee_trends r on r.referee = o.crew_chief
  left join nba_schedule s on s.espn_game_id = o.espn_game_id
  where o.game_date between p_date and p_date + p_days
    and o.home_pts is null
    and r.career_games >= 100
    and (r.over_pct >= 0.55 or r.over_pct <= 0.45);
$$;

-- ---------------------------------------------------------------------------
-- 10. Weather — an outdoor NFL game with 15+ mph wind.
-- ---------------------------------------------------------------------------
create or replace function public.story_detect_weather(p_date date, p_days int default 1)
returns table(situation text, group_key text, sport text, subject_key text, subject_label text,
              game_label text, starts_at timestamptz, score numeric, facts jsonb)
language sql stable security definer set search_path = public set statement_timeout = '25s' as $$
  select 'weather', '', 'nfl', 'nfl:' || g.game_id, g.wx_summary,
         g.away_ab || ' @ ' || g.home_ab, g.kickoff, g.wx_wind_mph::numeric,
         jsonb_build_object('home', g.home_team, 'away', g.away_team, 'wind_mph', g.wx_wind_mph,
           'temp_f', g.wx_temp_f, 'precip_mm', g.wx_precip_mm, 'summary', g.wx_summary,
           'total_open', g.fg_total_open, 'total_current', g.fg_total_close)
  from nfl_slate_games g
  where g.final_home is null and not coalesce(g.wx_indoors, false)
    and g.wx_wind_mph >= 15
    and (g.kickoff at time zone 'America/New_York')::date between p_date and p_date + p_days + 3;
$$;

-- ---------------------------------------------------------------------------
-- 11. Star out — a high-impact NBA player is listed Out after playing in his
--     team's previous game. Facts carry the teammates' props for the same game.
-- ---------------------------------------------------------------------------
create or replace function public.story_detect_star_out(p_date date, p_days int default 1)
returns table(situation text, group_key text, sport text, subject_key text, subject_label text,
              game_label text, starts_at timestamptz, score numeric, facts jsonb)
language sql stable security definer set search_path = public set statement_timeout = '25s' as $$
  with latest as (
    select * from nba_injury_report
    where as_of_ts = (select max(as_of_ts) from nba_injury_report)
      and game_date_et between p_date and p_date + p_days
      and status = 'Out' and avg_pie_season >= 0.12
  ),
  last_game as (
    select team_abbr, max(game_date) d from nba_player_box where game_date < p_date group by 1
  ),
  played as (
    -- Injury report and box score use different player ids, so match on name + team.
    select b.team_abbr, lower(b.display_name) nm, b.minutes, b.points, b.rebounds, b.assists
    from nba_player_box b join last_game g on g.team_abbr = b.team_abbr and g.d = b.game_date
    where not coalesce(b.did_not_play, false) and b.minutes >= 15
  )
  select 'star_out', '', 'nba', 'nba:' || l.player_id || ':' || l.game_date_et,
         l.player_name || ' (' || l.team_abbr || ') is out', l.matchup, l.datetime_utc,
         round((l.avg_pie_season * 100)::numeric, 1),
         jsonb_build_object(
           'player', l.player_name, 'team', l.team_abbr, 'note', l.note, 'status', l.status,
           'impact_pie', l.avg_pie_season, 'last_game', jsonb_build_object('min', p.minutes,
             'pts', p.points, 'reb', p.rebounds, 'ast', p.assists),
           'as_of', l.as_of_ts,
           'teammate_props', (
             select coalesce(jsonb_agg(jsonb_build_object('player', sp.player_name, 'market_label', sp.market_label,
                      'line', sp.line, 'prev_line', sp.prev_line, 'szn_avg', sp.szn_avg,
                      'over_price', sp.over_price, 'under_price', sp.under_price) order by sp.line desc), '[]'::jsonb)
             from nba_slate_props sp
             where sp.game_date = l.game_date_et and sp.team = l.team_abbr
               and sp.market in ('player_points', 'player_points_rebounds_assists')))
  from latest l
  join played p on p.team_abbr = l.team_abbr and p.nm = lower(l.player_name);
$$;

-- ---------------------------------------------------------------------------
-- 12. Book gap — one book offers the over at a lower number than another
--     offers the under on the same NBA prop.
--     NOT a trigger any more: nothing calls this. The gap now rides along as
--     context on a prop_context story (scripts/sql/nba_prop_context.sql).
-- ---------------------------------------------------------------------------
create or replace function public.story_detect_book_gaps(p_date date, p_days int default 1)
returns table(situation text, group_key text, sport text, subject_key text, subject_label text,
              game_label text, starts_at timestamptz, score numeric, facts jsonb)
language sql stable security definer set search_path = public set statement_timeout = '25s' as $$
  select * from (
    select distinct on (p.athlete_id)
           'book_gap'::text, ''::text, 'nba'::text, 'nba:' || p.athlete_id || ':' || p.market,
           p.player_name || ' ' || p.market_label || ': ' || p.best_over_line || ' at ' || p.best_over_book
             || ' vs ' || p.best_under_line || ' at ' || p.best_under_book,
           p.game, p.commence_time, (p.best_under_line - p.best_over_line)::numeric,
           jsonb_build_object(
             'player', p.player_name, 'team', p.team, 'opponent', p.opponent,
             'headshot_url', p.headshot_url, 'market', p.market, 'market_label', p.market_label,
             'consensus_line', p.line, 'line_range', p.line_range, 'books', p.n_books,
             'best_over', jsonb_build_object('book', p.best_over_book, 'line', p.best_over_line, 'price', p.best_over_price),
             'best_under', jsonb_build_object('book', p.best_under_book, 'line', p.best_under_line, 'price', p.best_under_price),
             'l10_avg', p.l10_avg, 'szn_avg', p.szn_avg)
    from nba_slate_props p
    where p.game_date between p_date and p_date + p_days and p.result is null
      and p.n_books >= 3 and p.line >= 3.5
      -- A real gap: the over is offered at a lower number than the under elsewhere.
      and p.best_under_line - p.best_over_line >= 1
      and p.best_over_price >= -150 and p.best_under_price >= -150
      and p.best_over_book is distinct from p.best_under_book
    order by p.athlete_id, (p.best_under_line - p.best_over_line) / nullif(p.line, 0) desc
  ) x;
$$;

-- ---------------------------------------------------------------------------
-- Evidence — supporting facts that are NOT stories on their own but decide how
-- strong a story is: every signal on the slate (hot or not), the model's own
-- side, and where the money leans. Same row shape as a detector, situation
-- prefixed 'ev:'. The worker scores candidates against these and never ingests
-- them as candidates. See agents-v3/src/stories/scoring.ts.
-- ---------------------------------------------------------------------------
-- Model and signal sides, past and pending, for the agent COMBINATION triggers:
-- every basketball flag (team totals and voids left out) with its game id, side
-- and result. The worker joins these to agent majorities from MAIN by game id.
-- See agents-v3/src/stories/agentCombos.ts.
--
-- Returns ONE jsonb array: a season of flags is ~3,000 rows and PostgREST caps
-- a table result at 1000. The long trigger text rides only on pending flags.
-- ---------------------------------------------------------------------------
-- Slate games — the app's own game feed for every sport a trigger can name,
-- with the current lines. The worker joins triggers to these rows so each one
-- carries a pick the app can save and a game card it can open: the triggers
-- themselves key games by whatever their source uses (ESPN, Action, a team
-- abbreviation), and only these ids match the feed. One jsonb array, because
-- PostgREST caps a table result at 1000 rows.
-- Spread and total prices are null: the feeds carry the number, not the juice.
-- ---------------------------------------------------------------------------
create or replace function public.story_slate_games(p_date date, p_days int default 1)
returns jsonb
language sql stable security definer set search_path = public set statement_timeout = '25s' as $$
  select coalesce(jsonb_agg(to_jsonb(g)), '[]'::jsonb) from (
    select 'nba'::text as sport, v.game_id::text as game_id, v.game_date::date as game_date,
           v.tipoff_time_et as starts_at, v.away_team, v.home_team, v.away_abbr, v.home_abbr,
           v.home_spread::numeric as home_spread, v.total_line::numeric as total,
           v.home_moneyline::numeric as home_ml, v.away_moneyline::numeric as away_ml,
           -- Pro logos come from the abbreviation on the page; colleges need a URL.
           null::text as away_logo, null::text as home_logo,
           -- A short name for a college team ("WKU"). Kept apart from away_abbr/home_abbr:
           -- the worker matches trigger text against those, and 360 school codes would collide.
           null::text as away_short, null::text as home_short
    from nba_input_values_view v
    where v.game_date::date between p_date and p_date + p_days
    union all
    select 'ncaab', c.game_id::text, c.game_date_et::date,
           -- tipoff is Eastern wall-clock text ("14:00"); TBD games have no instant.
           case when c.tipoff_time_et ~ '^[0-9]{1,2}:[0-9]{2}' and not coalesce(c.time_tbd, false)
                then (c.game_date_et::date + c.tipoff_time_et::time) at time zone 'America/New_York' end,
           c.away_team, c.home_team, null, null,
           c.spread::numeric, c.over_under::numeric, c."homeMoneyline"::numeric, c."awayMoneyline"::numeric,
           -- Same ESPN logo the app's game cards use (NCAABTeamMappingStore).
           (select 'https://a.espncdn.com/i/teamlogos/ncaa/500/' || m.espn_team_id || '.png'
              from ncaab_team_mapping m where m.api_team_id = c.away_team_id and m.espn_team_id is not null limit 1),
           (select 'https://a.espncdn.com/i/teamlogos/ncaa/500/' || m.espn_team_id || '.png'
              from ncaab_team_mapping m where m.api_team_id = c.home_team_id and m.espn_team_id is not null limit 1),
           (select nullif(m.team_abbrev, '') from ncaab_team_mapping m where m.api_team_id = c.away_team_id limit 1),
           (select nullif(m.team_abbrev, '') from ncaab_team_mapping m where m.api_team_id = c.home_team_id limit 1)
    from v_cbb_input_values c
    where c.game_date_et::date between p_date and p_date + p_days
    union all
    -- NFL triggers look a few days ahead (weather, props), so the window is wider.
    select 'nfl', n.game_id::text, (n.kickoff at time zone 'America/New_York')::date, n.kickoff,
           n.away_team, n.home_team, n.away_ab, n.home_ab,
           n.fg_spread_close::numeric, n.fg_total_close::numeric,
           n.fg_ml_home_close::numeric, n.fg_ml_away_close::numeric, null, null, null, null
    from nfl_slate_games n
    where n.final_home is null
      and (n.kickoff at time zone 'America/New_York')::date between p_date and p_date + p_days + 6
    union all
    -- College football. The table, not cfb_slate_feed: the feed drops a game six
    -- hours after kickoff, and the worker needs the kickoff to know it started.
    select 'cfb', c.game_id::text, (c.kickoff at time zone 'America/New_York')::date, c.kickoff,
           c.away_team, c.home_team, null, null,
           c.fg_spread_close::numeric, c.fg_total_close::numeric,
           c.fg_ml_home_close::numeric, c.fg_ml_away_close::numeric,
           (select m.logo_light from cfb_team_mapping m where m."api" = c.away_team limit 1),
           (select m.logo_light from cfb_team_mapping m where m."api" = c.home_team limit 1),
           (select nullif(m.abbreviation, '') from cfb_team_mapping m where m."api" = c.away_team limit 1),
           (select nullif(m.abbreviation, '') from cfb_team_mapping m where m."api" = c.home_team limit 1)
    from cfb_slate_games c
    where c.final_home is null
      and (c.kickoff at time zone 'America/New_York')::date between p_date and p_date + p_days + 6
  ) g;
$$;

-- ---------------------------------------------------------------------------
-- Slate prices — the juice on each game's spread and total, which the game
-- feeds do not carry. Action's consensus line and price per side (away = over
-- on a total). Keyed by Action's own game id and team names, so the worker
-- matches these to story_slate_games by name; that match also lets a sharp
-- money trigger, which only knows Action's id, find its game.
-- ---------------------------------------------------------------------------
create or replace function public.story_slate_prices(p_date date, p_days int default 1)
returns jsonb
language sql stable security definer set search_path = public set statement_timeout = '25s' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'sport', l.sport, 'game_id', l.game_id, 'market', l.market, 'away', l.away, 'home', l.home,
           'away_cons', l.away_cons, 'home_cons', l.home_cons,
           'away_cons_price', l.away_cons_price, 'home_cons_price', l.home_cons_price)), '[]'::jsonb)
  from action_public_splits_latest l
  where l.market in ('spread', 'total') and l.sport in ('nba', 'ncaab', 'nfl', 'cfb')
    and l.slate_date between p_date and p_date + p_days + 6;
$$;

-- ---------------------------------------------------------------------------
create or replace function public.story_signal_sides(p_date date, p_days int default 1, p_back int default 150)
returns jsonb
language sql stable security definer set search_path = public set statement_timeout = '25s' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'sport', f.sport, 'game_id', f.game_id::text, 'game_date', f.game_date, 'market', f.market,
           'bet_team', f.bet_team, 'bet_direction', f.bet_direction, 'side', f.side,
           'signal_key', f.signal_key, 'is_model', f.signal_key like '%originator%',
           'signal_name', d.display_name, 'season_record', d.season_record_text,
           -- Counted, not parsed from the text: the fade trigger only trusts a winning signal.
           'season_wins', d.season_wins, 'season_losses', d.season_losses,
           'trigger', case when f.result is null then f.trigger_text end, 'result', f.result)), '[]'::jsonb)
  from (
    select 'nba' sport, game_id, game_date, market, bet_team, bet_direction, side, signal_key, trigger_text, result
    from nba_slate_flags
    union all
    select 'ncaab', game_id, game_date, market, bet_team, bet_direction, side, signal_key, trigger_text, result
    from ncaab_slate_flags
  ) f
  left join (
    select 'nba' sport, signal_key, display_name, season_record_text, season_wins, season_losses from nba_signal_defs
    union all
    select 'ncaab', signal_key, display_name, season_record_text, season_wins, season_losses from ncaab_signal_defs
  ) d on d.sport = f.sport and d.signal_key = f.signal_key
  where f.game_date between p_date - p_back and p_date + p_days
    and f.market <> 'team_total'
    and f.result is distinct from 'void'
$$;


-- ---------------------------------------------------------------------------
create or replace function public.story_evidence(p_date date, p_days int default 1)
returns table(situation text, group_key text, sport text, subject_key text, subject_label text,
              game_label text, starts_at timestamptz, score numeric, facts jsonb)
language sql stable security definer set search_path = public set statement_timeout = '25s' as $$
  -- Every pending basketball flag. subject_key matches story_detect_hot_signals
  -- so the scorer can tell a hot signal and its evidence twin are the same bet.
  select case when f.signal_key like '%originator%' then 'ev:model' else 'ev:signal' end,
         f.signal_key, f.sport, f.sport || ':' || f.id, f.side, f.game, null::timestamptz,
         coalesce(d.season_roi, 0)::numeric,
         jsonb_build_object('signal_key', f.signal_key, 'signal_name', d.display_name,
           'market', f.market, 'bet', f.side, 'bet_team', f.bet_team,
           'bet_direction', f.bet_direction, 'conviction', f.conviction,
           'season_record', d.season_record_text, 'trigger', f.trigger_text)
  from (
    select 'nba' sport, id, signal_key, side, game, market, bet_team, bet_direction, conviction,
           trigger_text, game_date, result from nba_slate_flags
    union all
    select 'ncaab', id, signal_key, side, game, market, bet_team, bet_direction, conviction,
           trigger_text, game_date, result from ncaab_slate_flags
  ) f
  left join (
    select 'nba' sport, signal_key, display_name, season_roi, season_record_text from nba_signal_defs
    union all
    select 'ncaab', signal_key, display_name, season_roi, season_record_text from ncaab_signal_defs
  ) d on d.sport = f.sport and d.signal_key = f.signal_key
  where f.game_date between p_date and p_date + p_days and f.result is null

  union all

  select 'ev:signal', f.signal_key, 'nfl', 'nfl:' || f.id, f.side, g.away_ab || ' @ ' || g.home_ab,
         g.kickoff, 0::numeric,
         jsonb_build_object('signal_key', f.signal_key, 'signal_name', d.display_name,
           'market', f.market, 'bet', f.side, 'bet_team', f.bet_team,
           'bet_direction', f.bet_direction, 'conviction', f.conviction)
  from nfl_slate_flags f
  join nfl_slate_games g using (game_id)
  left join nfl_signal_defs d using (signal_key)
  where g.final_home is null
    and (g.kickoff at time zone 'America/New_York')::date between p_date and p_date + p_days + 3

  union all

  -- NFL model sides. 'NEUTRAL' means the model has no bet, which is not evidence.
  select 'ev:model', m.market, 'nfl', 'nfl:model:' || g.game_id || ':' || m.market, m.pick,
         g.away_ab || ' @ ' || g.home_ab, g.kickoff, abs(coalesce(m.edge, 0))::numeric,
         jsonb_build_object('signal_name', 'WagerProof model', 'market', m.market, 'bet', m.pick,
           'edge', m.edge, 'conviction', g.conviction_tier,
           'bet_team', case when m.market = 'spread' then
                         case when split_part(m.pick, ' ', 1) = g.home_ab then g.home_team else g.away_team end end,
           'bet_direction', case when m.market = 'total' then lower(split_part(m.pick, ' ', 1)) end)
  from nfl_slate_games g
  cross join lateral (values ('spread', g.fg_spread_pick, g.fg_spread_edge),
                             ('total', g.fg_total_pick, g.fg_total_edge)) m(market, pick, edge)
  where g.final_home is null and m.pick is not null and m.pick <> 'NEUTRAL'
    and (g.kickoff at time zone 'America/New_York')::date between p_date and p_date + p_days + 3

  union all

  -- Where the money leans: money share at least 15 points above ticket share.
  select 'ev:money', l.market, l.sport, l.sport || ':' || l.game_id || ':' || l.market,
         case when l.money_minus_bets_away > 0
              then case when l.market = 'total' then 'Over' else l.away end
              else case when l.market = 'total' then 'Under' else l.home end end,
         l.away || ' @ ' || l.home, l.start_time, abs(l.money_minus_bets_away)::numeric,
         jsonb_build_object('market', l.market, 'away', l.away, 'home', l.home,
           'bet_team', case when l.market <> 'total' then
                         case when l.money_minus_bets_away > 0 then l.away else l.home end end,
           'bet_direction', case when l.market = 'total' then
                         case when l.money_minus_bets_away > 0 then 'over' else 'under' end end,
           'money_pct', case when l.money_minus_bets_away > 0 then l.money_away else l.money_home end,
           'bets_pct', case when l.money_minus_bets_away > 0 then l.bets_away else l.bets_home end,
           'tickets', l.tickets)
  from action_public_splits_latest l
  where l.start_time > now() and l.tickets >= 200
    and abs(l.money_minus_bets_away) >= 15
    and (l.start_time at time zone 'America/New_York')::date
        between p_date and p_date + p_days + case when l.sport in ('nfl', 'cfb') then 3 else 0 end;
$$;

-- Abbreviation <-> full name for the pro leagues, so "LAC @ IND" (prop board),
-- "LA Clippers @ Indiana Pacers" (agents) and "Clippers @ Pacers" (Action) can
-- be recognised as the same game. College names are matched fuzzily instead.
create or replace function public.story_team_directory()
returns table(sport text, abbr text, name text)
language sql stable security definer set search_path = public as $$
  select distinct 'nba', home_abbr, home_name from nba_schedule
  where season = (select max(season) from nba_schedule)
  union
  select distinct 'nfl', home_ab, home_team from nfl_slate_games
  where season = (select max(season) from nfl_slate_games);
$$;

-- ---------------------------------------------------------------------------
-- All detectors in one call. A detector that throws must not take the others
-- down, so each runs in its own exception block and failures come back as a
-- row the worker logs.
-- ---------------------------------------------------------------------------
create or replace function public.story_detect_all(p_date date default null, p_days int default 1)
returns table(situation text, group_key text, sport text, subject_key text, subject_label text,
              game_label text, starts_at timestamptz, score numeric, facts jsonb)
language plpgsql stable security definer set search_path = public set statement_timeout = '120s' as $$
declare
  d date := coalesce(p_date, (now() at time zone 'America/New_York')::date);
  fn text;
begin
  foreach fn in array array[
    'story_detect_birthdays', 'story_detect_sharp_splits', 'story_detect_hot_signals',
    'story_detect_prop_signals', 'story_detect_prop_streaks', 'story_detect_prop_context',
    'story_detect_ncaab_matchup',
    'story_detect_team_streaks', 'story_detect_team_spots', 'story_detect_ref_leans',
    'story_detect_weather', 'story_detect_star_out']
  loop
    begin
      return query execute format('select * from public.%I($1, $2)', fn) using d, p_days;
    exception when others then
      return query select '_error'::text, fn, ''::text, fn, sqlerrm, ''::text,
                          null::timestamptz, 0::numeric, '{}'::jsonb;
    end;
  end loop;
end;
$$;

-- Detectors read only what the apps already show, but there is no reason for a
-- signed-out client to call them: the worker uses the service role.
do $$
declare f record;
begin
  for f in select oid::regprocedure sig from pg_proc
           where pronamespace = 'public'::regnamespace
             and (proname like 'story\_detect\_%' or proname in ('story_evidence', 'story_team_directory', 'story_signal_sides', 'story_slate_games', 'story_slate_prices'))
  loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
  end loop;
end $$;
