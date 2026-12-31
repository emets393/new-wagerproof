-- Edge Stories — grade the picks a story gave out (sports DB, jpxnjuwglavsjbgbasnl).
--
-- The agents-v3 story worker sends the standard picks off published stories
-- (see agents-v3/src/stories/recap.ts) and gets back a result per pick, graded
-- on the pick's OWN line: the number the story showed, not the close.
--
-- p_picks: [{i, sport, game_id, market, side, line, period, player, prop_market}]
--   market: spread | moneyline | total | prop     side: home | away | over | under
--   line:   the picked team's spread, or the total / prop number
-- Returns one row per pick that has a final: {i, result, away_score, home_score, actual}.
-- A pick with no final yet (or a market with no result feed) is simply absent.
--
-- Not graded: NFL/CFB player props (nfl_slate_props carries no actuals) and
-- anytime touchdowns. They stay "pending" on a recap.
create or replace function public.story_grade_picks(p_picks jsonb)
returns jsonb
language sql stable security definer set search_path = public set statement_timeout = '25s' as $$
  with p as (
    select * from jsonb_to_recordset(coalesce(p_picks, '[]'::jsonb)) as x(
      i int, sport text, game_id text, market text, side text, line numeric,
      period text, player text, prop_market text)
  ),
  finals as (
    select p.i, case when p.period = 'h1' then r.h1_home_score else r.home_score end::numeric hs,
                case when p.period = 'h1' then r.h1_away_score else r.away_score end::numeric as_
    from p join all_game_results r on r.league = upper(p.sport) and r.game_id::text = p.game_id
    where p.sport in ('nba', 'ncaab') and p.market <> 'prop'
    union all
    select p.i, case when p.period = 'h1' then n.h1_home else n.final_home end::numeric,
                case when p.period = 'h1' then n.h1_away else n.final_away end::numeric
    from p join nfl_slate_games n on n.game_id::text = p.game_id
    where p.sport = 'nfl' and p.market <> 'prop' and n.final_home is not null
    union all
    select p.i, case when p.period = 'h1' then c.h1_home else c.final_home end::numeric,
                case when p.period = 'h1' then c.h1_away else c.final_away end::numeric
    from p join cfb_slate_games c on c.game_id::text = p.game_id
    where p.sport = 'cfb' and p.market <> 'prop' and c.final_home is not null
  ),
  team as (
    select p.i, f.hs, f.as_, null::numeric actual,
           case p.market
             when 'spread'    then (case p.side when 'home' then 1 else -1 end) * (f.hs - f.as_) + p.line
             when 'moneyline' then (case p.side when 'home' then 1 else -1 end) * (f.hs - f.as_)
             when 'total'     then (case p.side when 'under' then -1 else 1 end) * ((f.hs + f.as_) - p.line)
           end margin
    from p join finals f on f.i = p.i
    where f.hs is not null and f.as_ is not null
      and (p.market = 'moneyline' or p.line is not null)
      and (p.market in ('spread', 'moneyline') and p.side in ('home', 'away')
           or p.market = 'total' and p.side in ('over', 'under'))
  ),
  props as (
    select p.i, null::numeric hs, null::numeric as_, max(s.actual_value)::numeric actual,
           (case p.side when 'under' then -1 else 1 end) * (max(s.actual_value) - p.line) margin
    from p join nba_slate_props s
      on s.game_id::text = p.game_id and s.market = p.prop_market and lower(s.player_name) = lower(p.player)
    where p.sport = 'nba' and p.market = 'prop' and p.line is not null and p.side in ('over', 'under')
      and s.actual_value is not null
    group by p.i, p.side, p.line
  )
  select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
           'i', g.i, 'result', case when g.margin > 0 then 'win' when g.margin < 0 then 'loss' else 'push' end,
           'away_score', g.as_, 'home_score', g.hs, 'actual', g.actual))), '[]'::jsonb)
  from (select * from team union all select * from props) g
  where g.margin is not null;
$$;
revoke all on function public.story_grade_picks(jsonb) from public, anon, authenticated;
grant execute on function public.story_grade_picks(jsonb) to service_role;
