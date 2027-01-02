-- =============================================================================
-- story_game_context — background on a game for the Edge Stories writer.
--
-- A trigger's fact sheet only holds what made the trigger fire. The writer is
-- asked for a real column, so it also gets the rest of what we know about the
-- game: each team's form, who is out, and what our model expects. Everything
-- here lands in the story's fact sheet, which is the ONLY place the writer may
-- take a number from (supabase/functions/story-writer/guard.ts).
--
--   select story_games_context('[{"sport":"nba","game_id":"21718432"}]'::jsonb);
--   -> { "nba:21718432": { ... }, ... }
--
-- Runs on the sports database (jpxnjuwglavsjbgbasnl). SECURITY DEFINER because
-- the edge function calls it with the anon key; it only returns the figures
-- below, for at most 12 games a call. Every sport is wrapped so a missing table
-- or a renamed column costs that game its context, never the story.
-- See .claude/docs/36_edge_stories.md.
-- =============================================================================

-- One college basketball team: record, where KenPom ranks it, and who is out.
create or replace function public.story_cbb_team(p_team_id int, p_team text, p_ap_rank numeric)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_strip_nulls(jsonb_build_object('team', p_team, 'ap_rank', p_ap_rank)
    || coalesce((select jsonb_build_object('record', r.wins || '-' || r.losses, 'conference', r.conference, 'coach', r.coach,
          'kenpom_rank', r.rating_rank, 'offense_rank', r.adj_offense_rank, 'defense_rank', r.adj_defense_rank,
          'pace_rank', r.tempo_rank, 'experience_rank', r.experience_rank, 'bench_minutes_rank', r.bench_rank)
        from ncaab_team_ratings r where r.team_id = p_team_id order by r.as_of_date desc limit 1), '{}'::jsonb)
    || jsonb_build_object('out', (select jsonb_agg(i.player || coalesce(' (' || nullif(i.detail, 'Undisclosed') || ')', '') order by i.player)
        from ncaab_injury_report i
        where i.team_id = p_team_id and i.status = 'Out'
          and i.snapshot_date = (select max(snapshot_date) from ncaab_injury_report))))
$$;

create or replace function public.story_game_context(p_sport text, p_game_id text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  j jsonb;
begin
  if lower(p_sport) = 'nba' then
    select jsonb_strip_nulls(jsonb_build_object(
      'matchup', v.away_team || ' at ' || v.home_team,
      'home', jsonb_build_object('team', v.home_team,
        'win_streak', nullif(v.home_win_streak, 0), 'cover_streak', nullif(v.home_ats_streak, 0),
        'last_game', case when v.home_last_margin is null then null
                          when v.home_last_margin > 0 then 'won by ' || v.home_last_margin::int
                          else 'lost by ' || abs(v.home_last_margin)::int end,
        'covered_pct_this_season', round((v.home_ats_pct * 100)::numeric),
        'games_over_pct_this_season', round((v.home_over_pct * 100)::numeric),
        'listed_out', (select p.home_out from nba_model_preds p where p.game_id::text = v.game_id::text and p.home_out is not null limit 1)),
      'away', jsonb_build_object('team', v.away_team,
        'win_streak', nullif(v.away_win_streak, 0), 'cover_streak', nullif(v.away_ats_streak, 0),
        'last_game', case when v.away_last_margin is null then null
                          when v.away_last_margin > 0 then 'won by ' || v.away_last_margin::int
                          else 'lost by ' || abs(v.away_last_margin)::int end,
        'covered_pct_this_season', round((v.away_ats_pct * 100)::numeric),
        'games_over_pct_this_season', round((v.away_over_pct * 100)::numeric),
        'listed_out', (select p.away_out from nba_model_preds p where p.game_id::text = v.game_id::text and p.away_out is not null limit 1)),
      'posted', jsonb_build_object('home_spread', v.home_spread, 'total', v.total_line),
      'our_model', (select jsonb_build_object(
          'home_margin', round(max(p.model_home_margin) filter (where p.market = 'spread')::numeric, 1),
          'total', round(max(p.model_total) filter (where p.market = 'total')::numeric, 1),
          'home_win_pct', round((max(p.home_win_prob) * 100)::numeric))
        from nba_model_preds p where p.game_id::text = v.game_id::text),
      'how_to_read', 'Streaks are current; a negative streak is a losing one. listed_out is the injury report our model used. our_model.home_margin is how many points the model has the home team winning by (negative means losing).'))
    into j from nba_input_values_view v where v.game_id::text = p_game_id limit 1;

  elsif lower(p_sport) = 'ncaab' then
    select jsonb_strip_nulls(jsonb_build_object(
      'matchup', c.away_team || ' at ' || c.home_team,
      'neutral_site', nullif(c.neutral_site, false), 'conference_game', nullif(c.conference_game, false),
      'home', public.story_cbb_team(c.home_team_id::int, c.home_team, c.home_ranking::numeric),
      'away', public.story_cbb_team(c.away_team_id::int, c.away_team, c.away_ranking::numeric),
      'posted', jsonb_build_object('home_spread', c.spread, 'total', c.over_under),
      'how_to_read', 'kenpom_rank, offense_rank and defense_rank are national ranks out of about 365 (1 is best). pace_rank 1 is the fastest team. bench_minutes_rank 1 uses its bench the most. ap_rank is the poll. out is the latest injury report.'))
    into j from v_cbb_input_values c where c.game_id::text = p_game_id limit 1;

  elsif lower(p_sport) = 'nfl' then
    select jsonb_strip_nulls(jsonb_build_object(
      'matchup', n.away_team || ' at ' || n.home_team, 'week', n.week,
      'weather', case when n.wx_indoors then 'indoors' else n.wx_summary end,
      'referee', n.assigned_referee,
      'posted', jsonb_build_object('home_spread', n.fg_spread_close, 'total', n.fg_total_close),
      'our_model', jsonb_build_object('home_points', round(n.fg_pred_home_pts::numeric, 1), 'away_points', round(n.fg_pred_away_pts::numeric, 1),
        'home_win_pct', round((n.fg_home_win_prob * 100)::numeric))))
    into j from nfl_slate_games n where n.game_id::text = p_game_id limit 1;

  elsif lower(p_sport) = 'cfb' then
    select jsonb_strip_nulls(jsonb_build_object(
      'matchup', c.away_team || ' at ' || c.home_team, 'week', c.week, 'neutral_site', nullif(c.neutral_site, false),
      'home', jsonb_build_object('team', c.home_team, 'conference', c.home_conf, 'ap_rank', c.home_rank),
      'away', jsonb_build_object('team', c.away_team, 'conference', c.away_conf, 'ap_rank', c.away_rank),
      'weather', case when c.wx_indoors then 'indoors' else c.wx_summary end,
      'posted', jsonb_build_object('home_spread', c.fg_spread_close, 'total', c.fg_total_close),
      'our_model', jsonb_build_object('home_points', round(c.fg_pred_home_pts::numeric, 1), 'away_points', round(c.fg_pred_away_pts::numeric, 1),
        'home_win_pct', round((c.fg_home_win_prob * 100)::numeric))))
    into j from cfb_slate_games c where c.game_id::text = p_game_id limit 1;
  end if;
  return j;
exception when others then
  return null;
end $$;

create or replace function public.story_games_context(p_games jsonb)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_object_agg(k, ctx) filter (where ctx is not null), '{}'::jsonb)
  from (select distinct on (k) k, public.story_game_context(g->>'sport', g->>'game_id') ctx
        from (select g, lower(g->>'sport') || ':' || (g->>'game_id') k
              from jsonb_array_elements(coalesce(p_games, '[]'::jsonb)) g
              where g->>'sport' is not null and g->>'game_id' is not null limit 12) x) y
$$;

grant execute on function public.story_game_context(text, text) to anon, authenticated, service_role;
grant execute on function public.story_cbb_team(int, text, numeric) to anon, authenticated, service_role;
grant execute on function public.story_games_context(jsonb) to anon, authenticated, service_role;
