-- NBA prop context — the "why this prop, tonight" layer for Edge Stories.
-- Runs on the CFB/sports Supabase (jpxnjuwglavsjbgbasnl). Re-runnable.
-- See .claude/docs/36_edge_stories.md.
--
-- Three team-defense tables, every position (G / F / C) x every prop market on
-- the board, plus one trigger that fires only when several pieces of context
-- point the same way for one player in one game.
--
-- These are plain views on purpose: the inputs are ~50k rows, a read costs well
-- under a second, and a view can never be a day stale the way a nightly table
-- is when its job dies. They cover the current season only.

-- The stat a market is graded on, from one box-score line.
create or replace function public.nba_prop_stat(
  p_market text, p_pts numeric, p_reb numeric, p_ast numeric, p_fg3m numeric, p_stl numeric, p_blk numeric)
returns numeric language sql immutable as $$
  select case p_market
    when 'player_points' then p_pts
    when 'player_rebounds' then p_reb
    when 'player_assists' then p_ast
    when 'player_threes' then p_fg3m
    when 'player_steals' then p_stl
    when 'player_blocks' then p_blk
    when 'player_points_rebounds' then p_pts + p_reb
    when 'player_points_assists' then p_pts + p_ast
    when 'player_rebounds_assists' then p_reb + p_ast
    when 'player_points_rebounds_assists' then p_pts + p_reb + p_ast
  end;
$$;

-- ---------------------------------------------------------------------------
-- 1. What each defense GIVES UP to each position, per game, in every market.
--    rank_most_allowed 1 = the softest defense in the league for that cell.
-- ---------------------------------------------------------------------------
create or replace view public.nba_def_vs_position as
with cur as (select max(season) s from nba_player_box),
teams as (select distinct home_espn_id espn_id, home_abbr abbr from nba_schedule),
pos as (
  select distinct on (athlete_id) athlete_id, position
  from nba_rosters where position is not null order by athlete_id, season desc
),
g as ( -- one row per game x defending team x position
  select b.opponent_espn_id def_id, b.espn_game_id, r.position,
         sum(b.points) pts, sum(b.rebounds) reb, sum(b.assists) ast,
         sum(b.fg3m) fg3m, sum(b.steals) stl, sum(b.blocks) blk
  from nba_player_box b join pos r using (athlete_id) cross join cur
  where b.season = cur.s and b.season_type = 2 and not coalesce(b.did_not_play, false)
  group by 1, 2, 3
),
m as (
  select g.def_id, g.position, k.market, count(*) games,
         round(avg(nba_prop_stat(k.market, g.pts, g.reb, g.ast, g.fg3m, g.stl, g.blk)), 1) allowed
  from g cross join (values ('player_points'), ('player_rebounds'), ('player_assists'), ('player_threes'),
                            ('player_steals'), ('player_blocks'), ('player_points_rebounds'),
                            ('player_points_assists'), ('player_rebounds_assists'),
                            ('player_points_rebounds_assists')) k(market)
  group by 1, 2, 3
)
select t.abbr team, m.position, m.market, m.games, m.allowed,
       round(avg(m.allowed) over w, 1) league_avg,
       (rank() over (partition by m.position, m.market order by m.allowed desc))::int rank_most_allowed,
       (count(*) over w)::int teams
from m join teams t on t.espn_id = m.def_id
window w as (partition by m.position, m.market);

-- ---------------------------------------------------------------------------
-- 2. The same defense against the LINE: when a guard / forward / center had a
--    posted line against this team, did he go over or under it?
-- ---------------------------------------------------------------------------
create or replace view public.nba_def_vs_position_lines as
select p.opponent team, p.position, p.market, min(p.market_label) market_label,
       count(*) filter (where p.result = 'over')::int overs,
       count(*) filter (where p.result = 'under')::int unders,
       round(avg(p.actual_value - p.line), 2) avg_vs_line
from nba_slate_props p
where p.result in ('over', 'under') and p.position is not null
  and p.season = (select max(season) from nba_slate_props)
group by 1, 2, 3;

-- ---------------------------------------------------------------------------
-- 3. The same defense against a team's 1st / 2nd / 3rd-and-deeper scorer.
--    Scorer rank = where a player's season scoring average sits among his
--    teammates with a points line that night.
-- ---------------------------------------------------------------------------
create or replace view public.nba_prop_scorer_rank as
select p.game_date, p.athlete_id,
       least(rank() over (partition by p.game_date, p.team order by p.szn_avg desc nulls last), 3)::int scorer_rank
from nba_slate_props p
where p.market = 'player_points' and p.season = (select max(season) from nba_slate_props);

create or replace view public.nba_def_vs_scorer_rank as
select p.opponent team, s.scorer_rank, p.market, min(p.market_label) market_label,
       count(*) filter (where p.result = 'over')::int overs,
       count(*) filter (where p.result = 'under')::int unders,
       round(avg(p.actual_value), 1) avg_actual,
       round(avg(p.actual_value - p.line), 2) avg_vs_line
from nba_slate_props p
join nba_prop_scorer_rank s using (game_date, athlete_id)
where p.result in ('over', 'under')
group by 1, 2, 3;

-- ---------------------------------------------------------------------------
-- 4. The trigger. Every open line is checked against eight pieces of context;
--    a piece only "votes" when it is lopsided. A story fires when four or more
--    pieces vote the same way and none vote the other (three is enough in
--    rebounds, assists and reb+ast). One row per player: the
--    market with the most pieces behind it.
--
--    A book gap (one book hanging a better number) is attached as context when
--    there is one; it is not a piece and does not fire a story by itself.
--
--    Pieces: defense vs position (allowed), defense vs position (line), defense
--    vs scorer rank (line), player vs this team, player on this weekday, player
--    on this rest, player home/away, and a research flag with a winning season.
-- ---------------------------------------------------------------------------
create or replace function public.story_detect_prop_context(p_date date, p_days int default 1)
returns table(situation text, group_key text, sport text, subject_key text, subject_label text,
              game_label text, starts_at timestamptz, score numeric, facts jsonb)
language sql stable security definer set search_path = public set statement_timeout = '25s' as $$
  with teams as (select distinct home_espn_id espn_id, home_abbr abbr from nba_schedule),
  open_lines as (
    select p.*, t.espn_id team_id, o.espn_id opp_id
    from nba_slate_props p
    left join teams t on t.abbr = p.team
    left join teams o on o.abbr = p.opponent
    where p.game_date between p_date and p_date + p_days and p.result is null
      and coalesce(p.report_status, '') not in ('Out', 'Doubtful')
  ),
  -- Days off before each team game, for "on this rest" (0 = second night of a back-to-back).
  team_days as (
    select team_espn_id, game_date,
           least(game_date - lag(game_date) over (partition by team_espn_id order by game_date) - 1, 3) rest
    from (select distinct team_espn_id, game_date from nba_player_box) d
  ),
  tonight as (
    select l.id, least(l.game_date - max(d.game_date) - 1, 3) rest
    from open_lines l join team_days d on d.team_espn_id = l.team_id and d.game_date < l.game_date
    group by l.id, l.game_date
  ),
  -- Every past game of the player, graded against TONIGHT's line.
  hist as (
    select l.id, b.game_date, b.opponent_espn_id, b.home_away, d.rest,
           nba_prop_stat(l.market, b.points, b.rebounds, b.assists, b.fg3m, b.steals, b.blocks) val, l.line
    from open_lines l
    join nba_player_box b on b.athlete_id = l.athlete_id and b.game_date < l.game_date
                         and not coalesce(b.did_not_play, false) and b.minutes >= 15
    left join team_days d on d.team_espn_id = b.team_espn_id and d.game_date = b.game_date
  ),
  flag_record as (
    select f flag,
           count(*) filter (where (f like '%\_over' and p.result = 'over') or (f like '%\_under' and p.result = 'under')) wins,
           count(*) filter (where (f like '%\_over' and p.result = 'under') or (f like '%\_under' and p.result = 'over')) losses
    from nba_slate_props p, unnest(p.flags) f
    where p.result in ('over', 'under') and p.game_date < p_date
    group by 1
  ),
  pieces as (
    -- Defense vs position: top or bottom five in what it allows.
    select l.id, 'position_allowed' piece, case when v.rank_most_allowed <= 5 then 'over' else 'under' end dir,
           jsonb_build_object('rank', v.rank_most_allowed, 'teams', v.teams, 'allowed', v.allowed,
                              'league_avg', v.league_avg, 'games', v.games) detail
    from open_lines l join nba_def_vs_position v
      on v.team = l.opponent and v.position = l.position and v.market = l.market
    where v.games >= 10 and (v.rank_most_allowed <= 5 or v.rank_most_allowed > v.teams - 5)
    union all
    -- Defense vs position, against the line.
    select l.id, 'position_line', case when v.overs > v.unders then 'over' else 'under' end,
           jsonb_build_object('hits', greatest(v.overs, v.unders), 'games', v.overs + v.unders, 'avg_vs_line', v.avg_vs_line)
    from open_lines l join nba_def_vs_position_lines v
      on v.team = l.opponent and v.position = l.position and v.market = l.market
    where v.overs + v.unders >= 15 and greatest(v.overs, v.unders) >= 0.6 * (v.overs + v.unders)
    union all
    -- Defense vs this scorer rank, against the line.
    select l.id, 'scorer_rank_line', case when v.overs > v.unders then 'over' else 'under' end,
           jsonb_build_object('scorer_rank', s.scorer_rank, 'hits', greatest(v.overs, v.unders),
                              'games', v.overs + v.unders, 'avg_vs_line', v.avg_vs_line)
    from open_lines l
    join nba_prop_scorer_rank s on s.game_date = l.game_date and s.athlete_id = l.athlete_id
    join nba_def_vs_scorer_rank v on v.team = l.opponent and v.scorer_rank = s.scorer_rank and v.market = l.market
    where v.overs + v.unders >= 12 and greatest(v.overs, v.unders) >= 0.6 * (v.overs + v.unders)
    union all
    -- Player splits, each graded against tonight's line. The opponent split
    -- stands on its own; weekday / rest / venue only vote when the spot is
    -- clearly better than his everyday rate against the same line. Without
    -- that they just restate "the line is under his average".
    select x.id, x.piece, case when x.o > x.u then 'over' else 'under' end,
           jsonb_build_object('hits', greatest(x.o, x.u), 'games', x.o + x.u, 'avg', x.avg_val, 'spot', x.spot,
                              'everyday_hits', case when x.o > x.u then a.o else a.u end, 'everyday_games', a.o + a.u)
    from (
      select h.id, 'vs_opponent' piece, null::text spot, count(*) filter (where h.val > h.line) o,
             count(*) filter (where h.val < h.line) u, round(avg(h.val), 1) avg_val, 4 need, 0.75 share, 0.0 lift
      from hist h join open_lines l using (id) where h.opponent_espn_id = l.opp_id group by h.id
      union all
      select h.id, 'weekday', trim(to_char(min(l.game_date), 'Day')), count(*) filter (where h.val > h.line),
             count(*) filter (where h.val < h.line), round(avg(h.val), 1), 4, 0.75, 0.15
      from hist h join open_lines l using (id)
      where extract(dow from h.game_date) = extract(dow from l.game_date) group by h.id
      union all
      select h.id, 'rest', min(t.rest)::text, count(*) filter (where h.val > h.line),
             count(*) filter (where h.val < h.line), round(avg(h.val), 1), 5, 0.7, 0.15
      from hist h join tonight t using (id) where h.rest = t.rest group by h.id
      union all
      select h.id, 'venue', case when min(l.is_home::int) = 1 then 'home' else 'away' end,
             count(*) filter (where h.val > h.line), count(*) filter (where h.val < h.line),
             round(avg(h.val), 1), 8, 0.7, 0.15
      from hist h join open_lines l using (id)
      where (lower(h.home_away) = 'home') = l.is_home group by h.id
    ) x
    join (select id, count(*) filter (where val > line) o, count(*) filter (where val < line) u
          from hist group by id) a using (id)
    where x.o + x.u >= x.need and greatest(x.o, x.u) >= x.share * (x.o + x.u)
      and (x.lift = 0 or greatest(x.o, x.u)::numeric / (x.o + x.u)
                         - (case when x.o > x.u then a.o else a.u end)::numeric / nullif(a.o + a.u, 0) >= x.lift)
    union all
    -- A research flag on the line, but only one that is winning this season.
    select l.id, 'flag', case when f like '%\_over' then 'over' else 'under' end,
           jsonb_build_object('flag', f, 'wins', r.wins, 'losses', r.losses)
    from open_lines l cross join lateral unnest(l.flags) f
    join flag_record r on r.flag = f
    where r.wins + r.losses >= 20 and r.wins >= 0.55 * (r.wins + r.losses)
  ),
  votes as (
    select id, count(*) filter (where dir = 'over') overs, count(*) filter (where dir = 'under') unders,
           jsonb_agg(jsonb_build_object('piece', piece, 'direction', dir) || detail order by piece) pieces
    from pieces group by id
  )
  select * from (
    select distinct on (l.athlete_id)
           'prop_context'::text, ''::text, 'nba'::text, 'nba:' || l.athlete_id || ':' || l.market,
           l.player_name || ' ' || case when v.overs > 0 then 'Over' else 'Under' end || ' ' || l.line || ' ' || l.market_label,
           l.game, l.commence_time, greatest(v.overs, v.unders)::numeric,
           jsonb_build_object(
             'player', l.player_name, 'team', l.team, 'opponent', l.opponent, 'position', l.position,
             'headshot_url', l.headshot_url, 'market', l.market, 'market_label', l.market_label,
             'direction', case when v.overs > 0 then 'over' else 'under' end,
             'line', l.line, 'over_price', l.over_price, 'under_price', l.under_price,
             'pieces_count', greatest(v.overs, v.unders), 'pieces', v.pieces,
             -- A better number at one book than the rest. Context only: it never counts
             -- toward the bar above, it rides along on a story that already fired.
             'book_gap', case
               when l.n_books >= 3 and l.best_under_line - l.best_over_line >= 1
                    and l.best_over_book is distinct from l.best_under_book
                    and v.overs > 0 and l.best_over_line < l.line and l.best_over_price >= -150
                 then jsonb_build_object('book', l.best_over_book, 'line', l.best_over_line,
                                         'price', l.best_over_price, 'consensus_line', l.line, 'books', l.n_books)
               when l.n_books >= 3 and l.best_under_line - l.best_over_line >= 1
                    and l.best_over_book is distinct from l.best_under_book
                    and v.unders > 0 and l.best_under_line > l.line and l.best_under_price >= -150
                 then jsonb_build_object('book', l.best_under_book, 'line', l.best_under_line,
                                         'price', l.best_under_price, 'consensus_line', l.line, 'books', l.n_books)
             end,
             -- For the writer: the pieces are terse, so say once how to read them.
             'how_to_read', 'Every piece points the same way as the pick. position_allowed: where the opponent ranks in this stat allowed to the player''s position (rank 1 = allows the most). position_line and scorer_rank_line: in hits of games, players at his position / at his scorer rank (1 = top scorer, 3 = role player) went this direction on their own line against this opponent this season. vs_opponent, weekday, rest (days off), venue: his own games graded against tonight''s line.',
             'l10_avg', l.l10_avg, 'szn_avg', l.szn_avg, 'over_rate_l10', l.over_rate_l10,
             'recent_games', l.recent_games)
    from open_lines l join votes v using (id)
    where least(v.overs, v.unders) = 0
      -- "Under 0.5 steals" is true of half the league every night; it is not a story.
      and l.line >= 1.5
      -- Graded on this season's lines using only what was known before each
      -- game: four pieces went 53-37 in any market; three went 232-162 in
      -- rebounds, assists and reb+ast and about even in the scoring markets.
      and (greatest(v.overs, v.unders) >= 4
           or (greatest(v.overs, v.unders) = 3
               and l.market in ('player_rebounds', 'player_assists', 'player_rebounds_assists')))
      -- Nobody clicks a -300 prop.
      and coalesce(case when v.overs > 0 then l.over_price else l.under_price end, -110) >= -160
      -- The board sometimes carries a nonsense price (-18) on a thin whole-number line.
      and abs(coalesce(case when v.overs > 0 then l.over_price else l.under_price end, -110)) >= 100
    order by l.athlete_id, greatest(v.overs, v.unders) desc,
             -- Tie: a single stat reads cleaner than a combo.
             (l.market like 'player\_%\_%') asc, l.market
  ) x;
$$;

revoke all on function public.story_detect_prop_context(date, int) from public, anon, authenticated;
grant execute on function public.story_detect_prop_context(date, int) to service_role;
grant select on public.nba_def_vs_position, public.nba_def_vs_position_lines,
                public.nba_def_vs_scorer_rank, public.nba_prop_scorer_rank to anon, authenticated, service_role;
