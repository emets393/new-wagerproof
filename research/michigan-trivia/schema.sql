-- Michigan football trivia warehouse, 1986-2026. Only the trivia game reads these.
-- See research/michigan-trivia/README.md for sources and coverage by year.
-- Every table is prefixed mich_ so it can never be confused with the betting tables
-- living in the same project. Data is public history: RLS on, anon SELECT allowed, no writes.

-- ── Seasons & coaches ────────────────────────────────────────────────────────
create table if not exists public.mich_seasons (
  season            int primary key,
  head_coach        text,
  conference        text,
  wins int, losses int, ties int,
  conf_wins int, conf_losses int, conf_ties int,
  home_wins int, home_losses int, away_wins int, away_losses int,
  neutral_wins int, neutral_losses int,
  points_for int, points_against int,
  preseason_ap_rank int, final_ap_rank int, final_coaches_rank int, final_cfp_rank int,
  bowl_name text, bowl_result text,
  recruiting_class_rank int, recruiting_class_points numeric,
  captains text[], mvp text,
  wiki_title text
);

create table if not exists public.mich_coaches (
  coach_id    int primary key,          -- CFBD coach id
  first_name  text, last_name text, full_name text,
  hire_date   date,
  first_season int, last_season int,
  wins int, losses int, ties int
);

create table if not exists public.mich_coach_seasons (
  coach_id int references public.mich_coaches(coach_id),
  season   int,
  games int, wins int, losses int, ties int,
  preseason_rank int, postseason_rank int,
  srs numeric, sp_overall numeric, sp_offense numeric, sp_defense numeric,
  primary key (coach_id, season)
);

-- ── Games ───────────────────────────────────────────────────────────────────
create table if not exists public.mich_games (
  game_id        bigint primary key,    -- CFBD game id
  season         int not null,
  week           int,
  season_type    text,                  -- regular | postseason
  start_date     timestamptz,
  venue          text, venue_id int, neutral_site boolean,
  conference_game boolean,
  attendance     int,
  home_away      text,                  -- Michigan's side: home | away | neutral
  opponent       text, opponent_conference text, opponent_classification text,
  mich_points    int, opp_points int,
  result         text,                  -- W | L | T
  mich_line_scores int[], opp_line_scores int[],
  mich_rank      int, opp_rank int,     -- AP rank entering the game
  mich_pregame_elo int, opp_pregame_elo int,
  mich_win_prob_postgame numeric,
  excitement_index numeric,
  notes          text,                  -- bowl names etc.
  rivalry        text                   -- 'The Game' (Ohio State), 'Paul Bunyan' (MSU), 'Little Brown Jug' (Minnesota)...
);
create index if not exists mich_games_season_idx on public.mich_games(season);
create index if not exists mich_games_opponent_idx on public.mich_games(opponent);

-- Team box score, long format: one row per (game, team, stat). 2004+.
create table if not exists public.mich_game_team_stats (
  game_id bigint references public.mich_games(game_id),
  team    text,
  is_michigan boolean,
  stat    text,
  value   text,                         -- raw ("3-11", "267"); value_num when numeric
  value_num numeric,
  primary key (game_id, team, stat)
);

create table if not exists public.mich_drives (
  drive_id text primary key,
  game_id  bigint references public.mich_games(game_id),
  offense text, defense text, is_michigan_offense boolean,
  drive_number int, start_period int, start_yards_to_goal int, end_yards_to_goal int,
  plays int, yards int, elapsed_seconds int, drive_result text, scoring boolean
);

create table if not exists public.mich_plays (
  play_id  text primary key,
  game_id  bigint references public.mich_games(game_id),
  drive_id text,
  offense text, defense text, is_michigan_offense boolean,
  period int, clock_seconds int,
  offense_score int, defense_score int,
  down int, distance int, yards_to_goal int, yards_gained int,
  play_type text, play_text text, scoring boolean, ppa numeric
);
create index if not exists mich_plays_game_idx on public.mich_plays(game_id);

-- ── Season stats ────────────────────────────────────────────────────────────
create table if not exists public.mich_team_season_stats (
  season int, stat text, value numeric,
  primary key (season, stat)
);

-- ── People ──────────────────────────────────────────────────────────────────
create table if not exists public.mich_roster (
  season int, player text, player_id text,
  first_name text, last_name text,
  jersey int, position text, class_year text,   -- Fr/So/Jr/Sr (Wikipedia) or 1-5 (CFBD)
  height_in int, weight_lb int,
  home_city text, home_state text,
  source text,                                  -- cfbd | wikipedia
  primary key (season, player)
);
create index if not exists mich_roster_player_idx on public.mich_roster(player);

create table if not exists public.mich_recruits (
  recruit_id text primary key,
  year int, name text, athlete_id text,
  position text, high_school text, city text, state text,
  height_in numeric, weight_lb int, stars int, rating numeric, national_rank int,
  recruit_type text
);

-- Every Michigan player taken in the NFL draft, all-time (Wikipedia list; CFBD fills gaps). nfl_team is the
-- name at the time (1998 Woodson = Oakland Raiders). Honors per Wikipedia's highlighting; pro_bowl null =
-- not stated (the page colors only a Hall of Famer's highest honor). player_id -> mich_letterwinners.
create table if not exists public.mich_draft_picks (
  year int, overall int, round int, pick int,
  name text, position text, nfl_team text,
  height_in numeric, weight_lb int,
  pro_bowl boolean, mvp boolean, hall_of_fame boolean,
  player_id int, source text,
  primary key (year, overall)
);
alter table public.mich_draft_picks add column if not exists pro_bowl boolean;
alter table public.mich_draft_picks add column if not exists mvp boolean;
alter table public.mich_draft_picks add column if not exists hall_of_fame boolean;
alter table public.mich_draft_picks add column if not exists player_id int;
alter table public.mich_draft_picks add column if not exists source text;

-- One row per player, honor and season. Rebuilt with a text key in 2026-12 (was season/player/award),
-- so drop the old shape once; selectors for All-American / All-Big Ten collapse into one row.
do $$ begin
  if exists (select 1 from information_schema.tables where table_schema = 'public' and table_name = 'mich_awards')
     and not exists (select 1 from information_schema.columns where table_schema = 'public'
                     and table_name = 'mich_awards' and column_name = 'award_key') then
    drop table public.mich_awards cascade;
  end if;
end $$;
create table if not exists public.mich_awards (
  award_key  text primary key,           -- season|player|award|detail
  season     int,                        -- season of the honor; Hall of Fame rows = induction year
  player     text,                       -- letterwinner common name when linked, else as printed
  player_id  int,                        -- -> mich_letterwinners (renumbered each build)
  position   text,
  award      text,                       -- 'Heisman Trophy', 'All-American', 'Consensus All-American', 'All-Big Ten', 'Butkus Award', 'Team MVP'...
  category   text,                       -- All-American | All-Big Ten | National award | Big Ten award | Big Ten weekly | Hall of Fame | Academic | Coaching | Team award | Special award
  team       text,                       -- first / second / third / fourth / honorable mention (best any selector gave)
  result     text,                       -- winner, co-winner, finalist, semifinalist, '2nd' (Heisman finish), consensus, inducted
  selectors  text,                       -- 'AP-1, Walter Camp-1, FWAA-2'
  detail     text,                       -- week date, year range, notes as printed
  source     text
);


-- NFL careers of Michigan players (nflverse rosters + game stats). One row per stint with a franchise;
-- a return after playing elsewhere is a new stint. Practice squad / cut / free-agent weeks don't count.
create table if not exists public.mich_nfl_careers (
  gsis_id      text,                     -- nflverse player id
  stint        int,                      -- 1 = first NFL team
  player_id    int,                      -- -> mich_letterwinners (renumbered each build)
  player       text,
  franchise    text,                     -- 'Raiders' (stable across moves)
  team_name    text,                     -- name when the stint began: 'Oakland Raiders'
  first_season int, last_season int, seasons int,
  primary key (gsis_id, stint)
);

-- The progressive map clue: one row per letterwinner, clue columns in the order the game reveals them.
-- Rebuilt every load (player_id renumbers); fame_score ranks how recognisable a player is.
create table if not exists public.mich_player_clues (
  player_id int primary key, player text,
  clue1_position text, clue1_window_start int, clue1_window_end int,   -- his letter years at Michigan (first, last)
  clue2_high_school text, clue2_city text, clue2_state text, clue2_country text,
  clue2_lat double precision, clue2_lon double precision,               -- hometown center point (map pin)
  clue3_jerseys int[],
  clue4_drafted boolean, clue4_draft_team text, clue4_draft_year int, clue4_draft_round int,
  clue4_note text,                                                      -- 'drafted out of Clemson' (transfers)
  clue5_other_nfl_teams text[],                                         -- every NFL team after the drafting one
  nfl_seasons int, first_year int, last_year int, fame_score int
);

-- Season starting lineups: every player who started at each lineup spot, with games started.
-- 1986-2022 + 2025 from the Bentley Library team pages; 2023, 2024, 2026 from MGoBlue box-score starter flags.
create table if not exists public.mich_season_starters (
  row_id int primary key,
  season int, side text,                 -- offense | defense
  slot int, label text,                  -- spot as the source prints it: 'split end', 'sam', 'nose tackle'
  role text,                             -- QB RB FB WR TE LT LG C RG RT OL | DE DT NT LB CB S DB
  player text, player_id int, name_as_printed text,
  starts int, source text
);

-- The formation game ("guess the Michigan season"): 11 spots per side per season, the player who started
-- most at each spot, his NFL draft team ('N/A' if never drafted), and x/y to draw him. x: sideline to
-- sideline (negative = left), y: offense behind the line is negative, defense upfield positive.
create table if not exists public.mich_formations (
  season int, side text, spot int,
  role text, label text, player text, player_id int, starts int, jersey int,
  drafted boolean, nfl_team text, draft_year int, draft_round int,
  x double precision, y double precision, source text,
  primary key (season, side, spot)
);

-- "Best player to wear #N": one row per number per player who wore it, ranked by points earned in it.
-- Points follow mich_jersey_scoring; every point is listed in `breakdown` so the game can show why.
create table if not exists public.mich_jersey_best (
  jersey int, player_id int,             -- player_id renumbers each build
  rank int,                              -- 1 = best at this number
  player text, position text, first_year int, last_year int,
  seasons_in_number int[],               -- letter seasons he wore this number (empty when unknown)
  score_in_number int,                   -- points earned while wearing it (ranking key)
  career_score int,                      -- all his points, any number
  jersey_years_known boolean,            -- false: several numbers, seasons unknown (pre-1986) -> full career credited to each
  breakdown jsonb,                       -- [{points, what}] e.g. {"points": 15, "what": "1997 Heisman Trophy"}
  primary key (jersey, player_id)
);
create table if not exists public.mich_jersey_scoring (
  key text primary key, points int, description text
);

-- Every name a fan might type for a player: display name, formal letterwinner name, printed variants,
-- first-name nicknames (Chris/Christopher), famous nicknames (Shoelace) and bare surname.
-- Match a guess on alias_norm (lowercase, no punctuation/accents). Surnames are ambiguous by design.
create table if not exists public.mich_player_aliases (
  player_id int, alias text, alias_norm text,
  kind text,                             -- display | formal | printed | nickname | famous | surname
  primary key (player_id, alias_norm)
);
create index if not exists mich_player_aliases_norm on public.mich_player_aliases (alias_norm);

-- ── Players: the core of the trivia game ────────────────────────────────────
-- Every letterwinner in program history (official MGoBlue list): jersey(s), hometown, high school.
-- player_id is the join key for all player stats below.
create table if not exists public.mich_letterwinners (
  player_id    int primary key,
  first_name text, last_name text, full_name text,
  common_name text,             -- name as fans/record book use it ("Jim Harbaugh"); full_name is formal ("James")
  letter_years int[], first_year int, last_year int,
  position text, jerseys int[],
  hometown_city text, hometown_state text, high_school text,
  draft_year int, draft_round int, draft_overall int, draft_team text   -- null = never drafted
);
alter table public.mich_letterwinners add column if not exists draft_year int;
alter table public.mich_letterwinners add column if not exists draft_round int;
alter table public.mich_letterwinners add column if not exists draft_overall int;
alter table public.mich_letterwinners add column if not exists draft_team text;
create index if not exists mich_lw_last_idx on public.mich_letterwinners(last_name);

-- One row per player x game x category (rushing, passing, receiving, defense, ...), both teams.
-- 1986-1996 from Bentley Library official game sheets, 1997-2026 from MGoBlue official box scores
-- (CFBD only where MGoBlue's page is broken). See README.md for the games with no lines.
create table if not exists public.mich_player_game_stats (
  row_id     int primary key,
  game_id    bigint references public.mich_games(game_id),
  season     int,
  team       text, is_michigan boolean,
  player_id  int references public.mich_letterwinners(player_id),
  player     text,              -- full name when matched to a letterwinner
  name_as_printed text, jersey text,
  category   text,
  att int, comp int, "int" int, yds int, td int, long int, rec int, gain int, loss int,
  punts int, blocked int, made int, xp_made int, xp_att int, ret int,
  solo int, ast int, tot int, tfl numeric, tfl_yds numeric, sacks numeric, sack_yds numeric,
  fum_rec int, ff int, pbu int, qb_hurries int, fumbles int, fumbles_lost int, pts int,
  two_pt int, safety int, rush int, pr int, kr int, ir int, fr int, total int, plays int, pass int,
  source     text
);
create index if not exists mich_pgs_player_idx on public.mich_player_game_stats(player_id, category);
create index if not exists mich_pgs_cat_idx on public.mich_player_game_stats(category, season);

-- One row per Michigan player x season x category. Official season report when available
-- (1997-2003), otherwise the sum of that season's game rows (source column says which).
create table if not exists public.mich_player_season_stats (
  row_id     int primary key,
  season     int,
  player_id  int references public.mich_letterwinners(player_id),
  player     text, name_as_printed text, jersey text,
  category   text,
  games      int,
  att int, comp int, "int" int, yds int, td int, long int, rec int, gain int, loss int,
  punts int, blocked int, made int, xp_made int, xp_att int, ret int,
  solo int, ast int, tot int, tfl numeric, tfl_yds numeric, sacks numeric, sack_yds numeric,
  fum_rec int, ff int, pbu int, qb_hurries int, fumbles int, fumbles_lost int, pts int,
  two_pt int, safety int, rush int, pr int, kr int, ir int, fr int, total int, plays int, pass int,
  source     text
);
create index if not exists mich_pss_player_idx on public.mich_player_season_stats(player_id, category);

-- Official record book top-N lists (game / season / career; individual, team, opponent).
create table if not exists public.mich_records (
  record_id int primary key,
  scope text, who text, category text, stat text, rank int,
  player text, value numeric, value_text text, season int, opponent text, date date, detail text,
  list_name text, page int     -- printed list heading + record book page, for tracing an answer back
);

-- Career totals = sum of season rows per player (Michigan only).
create or replace view public.mich_player_career_stats with (security_invoker = true) as
select player_id, min(player) as player, category,
       min(season) as first_season, max(season) as last_season, sum(games) as games,
       sum(att) att, sum(comp) comp, sum("int") "int", sum(yds) yds, sum(td) td, max(long) long,
       sum(rec) rec, sum(solo) solo, sum(ast) ast, sum(tot) tot, sum(tfl) tfl, sum(sacks) sacks,
       sum(pbu) pbu, sum(ff) ff, sum(fum_rec) fum_rec, sum(made) made, sum(ret) ret, sum(punts) punts, sum(pts) pts
from public.mich_player_season_stats
where player <> 'Team'
group by player_id, case when player_id is null then player end, category;

-- Team leader per season x category on the headline stat ("who led Michigan in rushing in 1997?").
create or replace view public.mich_season_leaders with (security_invoker = true) as
select * from (
  select s.*, rank() over (partition by season, category order by
           case category when 'rushing' then yds when 'passing' then yds when 'receiving' then yds
                         when 'defense' then tot when 'interceptions' then "int" when 'punting' then punts
                         when 'field_goals' then made when 'scoring' then pts
                         when 'kick_returns' then yds when 'punt_returns' then yds else yds end desc nulls last) as team_rank
  from public.mich_player_season_stats s where player <> 'Team') x
where team_rank <= 5;

-- ── Polls ───────────────────────────────────────────────────
-- Full AP / Coaches / CFP top 25 each week, so opponent ranks ("top-10 wins") are answerable.
create table if not exists public.mich_poll_ranks (
  season int, season_type text, week int, poll text,
  rank int, school text, conference text, first_place_votes int, points int,
  primary key (season, season_type, week, poll, rank, school)
);

-- ── Narrative (question-writing source) ─────────────────────────────────────
create table if not exists public.mich_wiki_sections (
  page_title text, season int, section text, ord int,
  body text,                             -- wikitext stripped to plain text
  primary key (page_title, ord)
);

-- ── Question picker (questions.py builds these; mich_next_question reads them) ─────────────────────
-- Who started (or was the season's main kicker/punter) in which season. Single-player questions only use
-- players with a start. Covers 1986+ (no lineup data before).
create table if not exists public.mich_starter_seasons (
  player_id int, season int, how text, starts int,     -- how: lineup | kicker | punter
  primary key (player_id, season, how)
);
-- One row per player who started at some point through 2025, with a difficulty tier by career score.
create table if not exists public.mich_q_players (
  player_id int primary key, player text, position text, first_year int, last_year int,
  first_start int, last_start int,
  still_playing boolean,                 -- on the 2026 roster: career unfinished, never a Guess the Player answer
  score int, tier text                   -- tier: easy (top 20% by score) | medium (next 30%) | hard
);
create table if not exists public.mich_jersey_wear (
  player_id int, jersey int, season int, primary key (player_id, jersey, season)
);
-- Every Best-at-#N point with its season (null = career item: draft, Hall of Fame, career record),
-- so the board can be re-ranked for any season range.
create table if not exists public.mich_jersey_points (
  item_id int primary key, player_id int, jersey int, season int, key text, points int, what text
);
create table if not exists public.mich_top5_lists (
  list_id text primary key,
  kind text,                             -- season (best single season) | total (most over the range) | game (best single game)
  category text, stat text, title text   -- title has a {range} placeholder
);
-- What each player has been served, so the picker skips repeats. Written only by mich_next_question.
create table if not exists public.mich_question_history (
  id bigint generated always as identity primary key,
  user_key text not null, game text not null, seed text not null,
  season_from int, season_to int, served_at timestamptz not null default now()
);
create index if not exists mich_question_history_user on public.mich_question_history (user_key, game, seed);
alter table public.mich_question_history enable row level security;   -- no policies: clients cannot read or write it

-- Guess the Stat Line: one card per player-season (statline.py). `stats` holds EVERY stat for the season;
-- mich_statline_config decides what each position shows, applied when the card is served.
create table if not exists public.mich_statline_cards (
  card_id int primary key, player_id int, season int,
  pos_group text,                        -- QB | RB | WR | TE | DB | LB | DL | OL | K | P
  spot text,                             -- exact role that season (LT, CB, NT...; OL/DB generic in 2023-24)
  starts int, stats jsonb,               -- {"passing": {"yds": 2743, ...}, "rushing": {...}}
  honors text[], jersey int
);
create table if not exists public.mich_statline_config (
  pos_group text primary key, label text,
  season_display text,                   -- window (5-year span: QB/K/P, one per season) | year
  stats jsonb,                           -- [{"cat": "passing", "col": "yds", "label": "Passing yards"}, ...] in display order
  show_awards boolean, show_spot boolean, show_starts boolean,
  require_honor boolean,                 -- OL: only seasons with an All-American/All-Big Ten/national/Big Ten honor or captaincy
  min_to_qualify jsonb                   -- build-time thresholds, e.g. {"passing.att": 100}; changing them needs a rebuild
);

-- Season Trivia (team_games.py): multiple choice, `choices` = answer + 3 wrong options in display order.
create table if not exists public.mich_season_trivia (
  question_id int primary key, season int,
  kind text,                             -- wins | record | big_ten_record | coach | final_rank | bowl | postseason_opponent | playoff
  question text, answer text, choices jsonb,
  detail text                            -- shown after answering, e.g. "Won 21-16"
);
-- The Game: Michigan-Ohio State team box score per season. 2004+ official box; 1986-2003 rebuilt from player
-- lines (core stats only: no first downs, third downs, penalties or possession).
create table if not exists public.mich_the_game (
  season int primary key, game_id bigint, location text,   -- Ann Arbor | Columbus
  michigan jsonb, ohio_state jsonb,      -- {"rushing": "30-130", "passing": "21-35-300", ...}
  mich_points int, osu_points int, result text, mich_rank int, osu_rank int,
  mich_quarters jsonb, osu_quarters jsonb, mich_coach text
);

-- RLS: public read, no client writes (loader uses the service key).
do $$
declare t text;
begin
  foreach t in array array['mich_seasons','mich_coaches','mich_coach_seasons','mich_games','mich_game_team_stats',
    'mich_drives','mich_plays','mich_team_season_stats','mich_roster','mich_recruits','mich_draft_picks',
    'mich_awards','mich_poll_ranks','mich_wiki_sections','mich_letterwinners','mich_player_game_stats',
    'mich_player_season_stats','mich_records','mich_nfl_careers','mich_player_clues','mich_season_starters','mich_formations','mich_jersey_best','mich_jersey_scoring','mich_player_aliases','mich_starter_seasons','mich_q_players','mich_jersey_wear','mich_jersey_points','mich_top5_lists','mich_statline_cards','mich_statline_config','mich_season_trivia','mich_the_game']
  loop
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists "public read" on public.%I', t);
    execute format('create policy "public read" on public.%I for select using (true)', t);
  end loop;
end $$;

alter table public.mich_letterwinners add column if not exists hometown_state_code text;
alter table public.mich_letterwinners add column if not exists hometown_country text;
alter table public.mich_letterwinners add column if not exists hometown_lat double precision;
alter table public.mich_letterwinners add column if not exists hometown_lon double precision;
alter table public.mich_player_clues add column if not exists clue4_note text;

-- The numbers game: "name players who wore #N" (no ranking). One row per player per number he wore.
-- fame_score (from mich_player_clues) lets the game weight answers: an obscure name can be worth more.
create or replace view public.mich_jersey_players as
select j.jersey, j.player, j.position, j.first_year, j.last_year, j.seasons_in_number,
       j.jersey_years_known, coalesce(c.fame_score, 0) as fame_score, j.player_id
from public.mich_jersey_best j
left join public.mich_player_clues c on c.player_id = j.player_id;
grant select on public.mich_jersey_players to anon, authenticated;


-- ── Question picker functions ─────────────────────────────────────────────────────────────────────
-- A Top 5 board for one catalog list, re-ranked for the season range. Only eligible (started) players.
-- Duplicate stat rows for the same player/season/game are collapsed with max(), never summed.
create or replace function public.mich_top5_board(p_list text, p_from int, p_to int)
returns jsonb language plpgsql stable security definer set search_path = public as $fn$
declare l public.mich_top5_lists; out jsonb;
begin
  select * into l from public.mich_top5_lists where list_id = p_list;
  if l.kind = 'season' then
    execute format($q$
      select coalesce(jsonb_agg(to_jsonb(x) order by x.rank), '[]'::jsonb) from (
        select row_number() over (order by b.v desc, b.season desc) as rank, b.player_id, q.player, b.season, b.v as value
        from (select player_id, season, max(%1$I)::numeric v from public.mich_player_season_stats
               where category = $1 and season between $2 and $3 and %1$I > 0 group by player_id, season) b
        join public.mich_q_players q using (player_id)
        order by b.v desc, b.season desc limit 5) x $q$, l.stat)
      into out using l.category, p_from, p_to;
  elsif l.kind = 'total' then
    execute format($q$
      select coalesce(jsonb_agg(to_jsonb(x) order by x.rank), '[]'::jsonb) from (
        select row_number() over (order by t.v desc, t.last_season desc) as rank, t.player_id, q.player,
               t.first_season, t.last_season, t.v as value
        from (select player_id, sum(v) v, min(season) first_season, max(season) last_season
                from (select player_id, season, max(%1$I)::numeric v from public.mich_player_season_stats
                       where category = $1 and season between $2 and $3 and %1$I > 0 group by player_id, season) a
               group by player_id) t
        join public.mich_q_players q using (player_id)
        order by t.v desc, t.last_season desc limit 5) x $q$, l.stat)
      into out using l.category, p_from, p_to;
  else
    execute format($q$
      select coalesce(jsonb_agg(to_jsonb(x) order by x.rank), '[]'::jsonb) from (
        select row_number() over (order by b.v desc, g.start_date desc) as rank, b.player_id, q.player, b.season,
               g.opponent, (g.start_date::timestamptz)::date as game_date, b.v as value
        from (select player_id, game_id, season, max(%1$I)::numeric v from public.mich_player_game_stats
               where is_michigan and category = $1 and season between $2 and $3 and %1$I > 0
               group by player_id, game_id, season) b
        join public.mich_q_players q using (player_id)
        left join public.mich_games g on g.game_id = b.game_id
        order by b.v desc, g.start_date desc limit 5) x $q$, l.stat)
      into out using l.category, p_from, p_to;
  end if;
  return out;
end $fn$;

-- Best-at-#N top 5 for the season range: season points inside the range, plus career points (draft,
-- Hall of Fame, career records) only when the whole career is inside it.
create or replace function public.mich_jersey_board(p_jersey int, p_from int, p_to int)
returns jsonb language sql stable security definer set search_path = public as $fn$
  with pts as (
    select jp.player_id, sum(jp.points) score,
           jsonb_agg(jsonb_build_object('points', jp.points, 'what', jp.what) order by jp.points desc) breakdown
      from public.mich_jersey_points jp join public.mich_q_players q using (player_id)
     where jp.jersey = p_jersey
       and (jp.season between p_from and p_to
            or (jp.season is null and q.first_year >= p_from and q.last_year <= p_to))
     group by jp.player_id)
  select coalesce(jsonb_agg(to_jsonb(x) order by x.rank), '[]'::jsonb) from (
    select row_number() over (order by p.score desc, q.last_year desc) as rank, p.player_id, q.player, q.position,
           q.first_year, q.last_year, p.score, p.breakdown
      from pts p join public.mich_q_players q using (player_id)
     order by p.score desc, q.last_year desc limit 5) x
$fn$;


-- ── Hear the Call ────────────────────────────────────────────────────────────────────────────────────
-- 50 broadcast calls (<=15 s each, giveaway words bleeped). The AUDIO is not in the database or on the site: the
-- TV loads it from a local folder (see src/features/play/README.md). Rows come from hear_the_call_clips.json.
create table if not exists public.mich_calls (
  call_id   text primary key,      -- clip file name without .mp3 ("05")
  season    int not null,
  opponent  text not null,         -- as mich_games spells it ("App State")
  home_away text not null,
  label     text not null,         -- the answer as shown: "1997 · vs Ohio State"
  title     text not null,         -- the moment: "Woodson's punt return: 'no flags'"
  score     text not null          -- "W 20-14"
);
alter table public.mich_calls enable row level security;
drop policy if exists "public read" on public.mich_calls;
create policy "public read" on public.mich_calls for select using (true);

-- Photo Puzzle: in-game (not headshot) photos of notable players, files in public/play/photos/<photo_id>.jpg.
-- Loaded from photo_puzzle_photos.json by load_photos.py.
create table if not exists public.mich_photos (
  photo_id  text primary key,      -- file name without .jpg ("woodson-1")
  player_id int not null,          -- mich_q_players / mich_players id
  season    int,                   -- season the photo is from, when known
  credit    text,                  -- photographer / source line
  source    text                   -- page the photo came from
);
alter table public.mich_photos enable row level security;
drop policy if exists "public read" on public.mich_photos;
create policy "public read" on public.mich_photos for select using (true);

-- Bowl / title-game name for a Michigan game; CFBD leaves most of these notes blank.
create or replace function public.mich_game_event(p_season int, p_opp text) returns text
language sql immutable as $$
  select e from (values
    (1986,'Arizona State','Rose Bowl'),(1987,'Alabama','Hall of Fame Bowl'),(1988,'USC','Rose Bowl'),
    (1989,'USC','Rose Bowl'),(1990,'Ole Miss','Gator Bowl'),(1991,'Washington','Rose Bowl'),(1992,'Washington','Rose Bowl'),
    (1993,'NC State','Hall of Fame Bowl'),(1994,'Colorado State','Holiday Bowl'),(1995,'Texas A&M','Alamo Bowl'),
    (1996,'Alabama','Outback Bowl'),(1997,'Washington State','Rose Bowl'),(1998,'Arkansas','Citrus Bowl'),
    (1999,'Alabama','Orange Bowl'),(2000,'Auburn','Citrus Bowl'),(2001,'Tennessee','Citrus Bowl'),
    (2002,'Florida','Outback Bowl'),(2003,'USC','Rose Bowl'),(2004,'Texas','Rose Bowl'),(2005,'Nebraska','Alamo Bowl'),
    (2006,'USC','Rose Bowl'),(2007,'Florida','Capital One Bowl'),(2010,'Mississippi State','Gator Bowl'),
    (2011,'Virginia Tech','Sugar Bowl'),(2012,'South Carolina','Outback Bowl'),(2013,'Kansas State','Buffalo Wild Wings Bowl'),
    (2015,'Florida','Citrus Bowl'),(2016,'Florida State','Orange Bowl'),(2017,'South Carolina','Outback Bowl'),
    (2018,'Florida','Peach Bowl'),(2019,'Alabama','Citrus Bowl'),(2021,'Iowa','Big Ten title game'),
    (2021,'Georgia','Orange Bowl (playoff)'),(2022,'Purdue','Big Ten title game'),(2022,'TCU','Fiesta Bowl (playoff)'),
    (2023,'Iowa','Big Ten title game'),(2023,'Alabama','Rose Bowl (playoff)'),(2023,'Washington','National title game'),
    (2024,'Alabama','ReliaQuest Bowl'),(2025,'Texas','Citrus Bowl')) v(s, o, e)
  where s = p_season and o = p_opp
$$;

-- One label format for every game, right answer or decoy (owner's format): "2024 - Michigan vs. Ohio St."
create or replace function public.mich_game_label(p_season int, p_opp text, p_home_away text) returns text
language sql immutable as $$
  select p_season || ' - Michigan vs. ' || regexp_replace(p_opp, '\mState\M', 'St.')
$$;

-- THE ENTRY POINT. One call = one question, built for the season range, skipping what this user has seen.
--   p_game: guess_player | guess_season | name_them_all | best_at_number | top5 | guess_stat_line |
--           season_trivia | the_game | hear_the_call | photo_puzzle
--   p_user: any stable id for the player (device id or account id)
--   p_from/p_to: season range, default 2000-2025; clamped to 1986 (first lineup data) and 2025 (2026 unfinished)
--   p_difficulty: easy | medium | hard (guess_player and guess_stat_line; null = any)
create or replace function public.mich_next_question(p_game text, p_user text, p_from int default 2000,
                                                     p_to int default 2025, p_difficulty text default null)
returns jsonb language plpgsql volatile security definer set search_path = public as $fn$
declare
  v_from int := greatest(coalesce(p_from, 2000), 1986);
  v_to   int := least(coalesce(p_to, 2025), 2025);
  v_range text;
  v_suffix text := '';
  v_seeds text[];
  v_seed text;
  v_q jsonb;
  r record;
  l public.mich_top5_lists;
begin
  if coalesce(p_user, '') = '' then raise exception 'p_user is required'; end if;
  if v_from > v_to then
    raise exception 'season range % to % is empty (seasons run 1986 to 2025)', p_from, p_to;
  end if;
  v_range := v_from || '–' || v_to;
  -- boards change with the range, so "seen" is per range for these games
  if p_game in ('name_them_all', 'best_at_number', 'top5') then v_suffix := '@' || v_from || '-' || v_to; end if;

  if p_game = 'guess_player' then
    -- drafted players only (owner call 2026-12-14): the draft and NFL-team clues make it guessable
    select array_agg(player_id::text) into v_seeds from public.mich_q_players
     where first_year >= v_from and last_year <= v_to and not still_playing
       and (p_difficulty is null or tier = p_difficulty)
       and player_id in (select c.player_id from public.mich_player_clues c where c.clue4_drafted);
  elsif p_game = 'guess_season' then
    -- offense AND defense together, only seasons with 3+ drafted starters (one side alone was too hard)
    select array_agg(season::text) into v_seeds from (
      select season from public.mich_formations where season between v_from and v_to
       group by season having count(distinct side) = 2 and count(*) filter (where drafted) >= 3) x;
  elsif p_game = 'name_them_all' then
    select array_agg(jersey::text) into v_seeds from (
      select w.jersey from public.mich_jersey_wear w join public.mich_q_players q using (player_id)
       where w.season between v_from and v_to group by w.jersey having count(distinct w.player_id) >= 3) x;
  elsif p_game = 'best_at_number' then
    select array_agg(jersey::text) into v_seeds from (
      select jp.jersey from public.mich_jersey_points jp join public.mich_q_players q using (player_id)
       where jp.season between v_from and v_to or (jp.season is null and q.first_year >= v_from and q.last_year <= v_to)
       group by jp.jersey having count(distinct jp.player_id) >= 3) x;   -- one starter per number at a time:
                                                                        -- short ranges can't fill 5, so boards run 3-5
  elsif p_game = 'top5' then
    select array_agg(list_id) into v_seeds from public.mich_top5_lists;
  elsif p_game = 'season_trivia' then
    select array_agg(question_id::text) into v_seeds from public.mich_season_trivia where season between v_from and v_to;
  elsif p_game = 'the_game' then
    select array_agg(season::text) into v_seeds from public.mich_the_game where season between v_from and v_to;
  elsif p_game = 'photo_puzzle' then
    -- a player is in play when any of his Michigan years falls in the range (photos are of notable players only)
    select array_agg(distinct ph.player_id::text) into v_seeds from public.mich_photos ph
      join public.mich_q_players q using (player_id)
     where q.first_year <= v_to and q.last_year >= v_from;
  elsif p_game = 'hear_the_call' then
    -- the 1985 Iowa call predates every other table; let it in whenever the range starts at the floor
    select array_agg(call_id) into v_seeds from public.mich_calls
     where season between case when v_from <= 1986 then 1985 else v_from end and v_to;
  elsif p_game = 'guess_stat_line' then
    select array_agg(c.card_id::text) into v_seeds from public.mich_statline_cards c
      join public.mich_q_players q using (player_id)
     where c.season between v_from and v_to and (p_difficulty is null or q.tier = p_difficulty);
  else
    raise exception 'unknown game %: expected guess_player, guess_season, name_them_all, best_at_number, top5, guess_stat_line, season_trivia, the_game, hear_the_call or photo_puzzle', p_game;
  end if;

  -- unseen first, in random order; once all are seen, the one served longest ago comes back first.
  -- Guess the Player balances eras: the drafted pool leans recent (68 of 124 started 2015+), so plain random
  -- served runs of 2018-2024 players. Each seed's weight is 1/(size of its 5-year bucket), so every era is
  -- equally likely (weighted random order: random()^bucket_size, descending, computed as ln(random())*bucket_size).
  for r in
    select s.seed from unnest(coalesce(v_seeds, '{}')) s(seed)
    left join (select h.seed, max(h.served_at) last_at from public.mich_question_history h
                where h.user_key = p_user and h.game = p_game group by h.seed) h on h.seed = s.seed || v_suffix
    left join lateral (select q.first_year / 5 as era from public.mich_q_players q
                        where p_game in ('guess_player', 'photo_puzzle') and q.player_id::text = s.seed) e on true   -- text compare: Top 5 seeds aren't ints
    order by h.last_at nulls first,
             -- log form of random()^bucket_size: same order, but random()^2000 underflowed and errored (Stat Line)
             ln(greatest(random(), 1e-300)) * count(*) over (partition by e.era, (h.last_at is null)) desc
  loop
    v_seed := r.seed;
    if p_game = 'guess_player' then
      select jsonb_build_object('question', 'Who is this Michigan player?', 'answer_player_id', c.player_id,
                                'answer', c.player, 'tier', q.tier, 'clues', to_jsonb(c) - 'fame_score')
        into v_q from public.mich_player_clues c join public.mich_q_players q using (player_id)
       where c.player_id = v_seed::int;
    elsif p_game = 'guess_season' then
      -- 'via' = the school a transfer was drafted out of ("UCLA" for Zach Charbonnet), so the circle can say so
      select jsonb_build_object('question', 'Which Michigan season had this starting lineup?',
                                'answer_season', v_seed::int, 'side', 'both',
                                'spots', jsonb_agg(to_jsonb(f) - 'source' - 'season'
                                                   || jsonb_strip_nulls(jsonb_build_object('via',
                                                        substring(c.clue4_note from '^drafted out of (.+)$')))
                                                   order by f.side desc, f.spot))
        into v_q from public.mich_formations f
        left join public.mich_player_clues c on c.player_id = f.player_id
       where f.season = v_seed::int;
    elsif p_game = 'name_them_all' then
      select jsonb_build_object('question', format('Name Michigan players who wore #%s (%s)', v_seed, v_range),
                                'jersey', v_seed::int,
                                'answers', jsonb_agg(jsonb_build_object('player_id', w.player_id, 'player', q.player,
                                           'position', q.position, 'seasons', w.seasons, 'score', q.score)
                                           order by q.score desc, q.player))
        into v_q
        from (select player_id, array_agg(season order by season) seasons from public.mich_jersey_wear
               where jersey = v_seed::int and season between v_from and v_to group by player_id) w
        join public.mich_q_players q using (player_id);
    elsif p_game = 'season_trivia' then
      select jsonb_build_object('question', t.question, 'kind', t.kind, 'answer', t.answer, 'choices', t.choices,
                                'detail', t.detail, 'answer_season', t.season)
        into v_q from public.mich_season_trivia t where t.question_id = v_seed::int;
    elsif p_game = 'photo_puzzle' then
      -- one of his photos at random; position and years ride along for the first hint
      select jsonb_build_object('question', 'Who is this Michigan player?', 'answer_player_id', q.player_id,
               'answer', q.player, 'tier', q.tier, 'position', q.position,
               'years', case when q.first_year = q.last_year then q.first_year::text else q.first_year || '–' || q.last_year end,
               'photo_id', (select ph.photo_id from public.mich_photos ph where ph.player_id = q.player_id
                             order by random() limit 1))
        into v_q from public.mich_q_players q where q.player_id = v_seed::int;
    elsif p_game = 'hear_the_call' then
      -- three real Michigan games as decoys: the same opponent another year, another game that season, and one
      -- more nearby; only conference, bowl, ranked or Notre Dame games, so no decoy is an obvious cupcake
      select jsonb_build_object('question', 'Which game is this call from?', 'call_id', c.call_id, 'answer', c.label,
               'answer_season', c.season, 'detail', c.title || ' · ' || c.score,
               'choices', (select jsonb_agg(x.lbl order by random()) from (
                  select c.label lbl
                  union all
                  (select d.lbl from (
                     select distinct on (lbl) public.mich_game_label(g.season, g.opponent, g.home_away) lbl,
                            case when g.opponent = c.opponent then 1 when g.season = c.season then 2 else 3 end kind
                       from public.mich_games g
                      where g.season between c.season - 8 and c.season + 8 and g.season <= 2025
                        and public.mich_game_label(g.season, g.opponent, g.home_away) <> c.label
                        and (g.conference_game or g.season_type = 'postseason' or g.opp_rank is not null
                             or g.opponent = 'Notre Dame')) d
                   order by row_number() over (partition by d.kind order by random()), d.kind
                   limit 3)) x))
        into v_q from public.mich_calls c where c.call_id = v_seed;
    elsif p_game = 'the_game' then
      -- box score first; hints in the order a game might reveal them, final score last
      select jsonb_build_object('question', 'Which season''s Michigan-Ohio State game was this?',
               'answer_season', g.season, 'location', g.location,
               'michigan', g.michigan - 'source', 'ohio_state', g.ohio_state - 'source',
               'hints', jsonb_build_array(
                  jsonb_build_object('label', 'Rankings', 'value',
                    coalesce('No. ' || g.mich_rank, 'Unranked') || ' Michigan vs ' || coalesce('No. ' || g.osu_rank, 'unranked') || ' Ohio State'),
                  jsonb_build_object('label', 'Michigan head coach', 'value', g.mich_coach),
                  jsonb_build_object('label', 'Final score', 'value',
                    format('Michigan %s, Ohio State %s', g.mich_points, g.osu_points))),
               'quarters', case when g.mich_quarters is not null
                                then jsonb_build_object('michigan', g.mich_quarters, 'ohio_state', g.osu_quarters) end,
               'result', g.result)
        into v_q from public.mich_the_game g where g.season = v_seed::int;
    elsif p_game = 'guess_stat_line' then
      -- QB/K/P get a 5-year window holding the season, placed at a fixed pseudo-random offset per card (so the
      -- season is not always the middle year) and kept inside 1986-2025
      select jsonb_build_object(
               'question', format('Whose %s season is this?', k.label),
               'answer_player_id', c.player_id, 'answer', q.player, 'answer_season', c.season, 'tier', q.tier,
               'position', k.label,
               'season_shown', case when k.season_display = 'window' then null else c.season end,
               'window_start', case when k.season_display = 'window' then w.ws end,
               'window_end',   case when k.season_display = 'window' then w.ws + 4 end,
               'spot', case when k.show_spot then c.spot end,
               'starts', case when k.show_starts then c.starts end,
               'honors', case when k.show_awards then to_jsonb(coalesce(c.honors, '{}')) else '[]'::jsonb end,
               'stats', coalesce((select jsonb_agg(jsonb_build_object('label', e->>'label',
                                                   'value', c.stats -> (e->>'cat') -> (e->>'col')) order by o)
                                    from jsonb_array_elements(k.stats) with ordinality t(e, o)
                                   where c.stats -> (e->>'cat') -> (e->>'col') is not null), '[]'::jsonb),
               'hint_jersey', c.jersey)
        into v_q
        from public.mich_statline_cards c
        join public.mich_statline_config k using (pos_group)
        join public.mich_q_players q using (player_id)
        cross join lateral (select least(greatest(c.season - (abs(hashtext(c.card_id::text)) % 5), 1986), 2021,
                                         c.season) as ws) w
       where c.card_id = v_seed::int;
    elsif p_game = 'best_at_number' then
      v_q := jsonb_build_object('question', format('Best players to wear #%s (%s)', v_seed, v_range),
                                'jersey', v_seed::int, 'board', public.mich_jersey_board(v_seed::int, v_from, v_to));
      v_q := v_q || jsonb_build_object('board_size', jsonb_array_length(v_q -> 'board'));
    else
      select * into l from public.mich_top5_lists where list_id = v_seed;
      v_q := jsonb_build_object('question', replace(l.title, '{range}', v_range), 'list_id', l.list_id,
                                'kind', l.kind, 'board', public.mich_top5_board(v_seed, v_from, v_to));
      if jsonb_array_length(v_q -> 'board') < 5 then v_q := null; end if;   -- short board in this range: try another
      v_q := v_q || jsonb_build_object('board_size', 5);
    end if;
    exit when v_q is not null;
  end loop;

  if v_q is null then
    return jsonb_build_object('game', p_game, 'error', 'no questions for this season range');
  end if;
  insert into public.mich_question_history (user_key, game, seed, season_from, season_to)
  values (p_user, p_game, v_seed || v_suffix, v_from, v_to);
  return v_q || jsonb_build_object('game', p_game, 'seed', v_seed || v_suffix, 'season_from', v_from, 'season_to', v_to);
end $fn$;
grant execute on function public.mich_next_question(text, text, int, int, text) to anon, authenticated;
