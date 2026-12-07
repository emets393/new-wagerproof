-- all_game_results: add first-half scores + 1H moneyline result for NBA and NCAAB (2026-12-07).
-- The agent grader (supabase/functions/grade-avatar-picks, gradePickFromView) already routes a
-- period='h1' pick to h1_home_score / h1_away_score / h1_ml_result; these columns existed only on
-- football_game_results, so a basketball 1H pick could never grade and agents were barred from the
-- 1H markets. NBA 1H scores come from nba_games_hist (ESPN) joined on date + home abbreviation
-- (241/241 games matched 2026-11-01..12-05, no duplicate keys); NCAAB from ncaab_games_hist directly.
-- Columns are appended, so CREATE OR REPLACE keeps every existing reader working.
-- 'push' (lower-case) matches the grader's F5/H1 ML push convention.
CREATE OR REPLACE VIEW public.all_game_results AS
 WITH nba_latest_inputs AS (
         SELECT i.service_date_et,
            i.archived_at_utc,
            i.game_id,
            i.season,
            i.game_date,
            i.game_type,
            i.home_team_id,
            i.home_abbr,
            i.home_team,
            i.away_team_id,
            i.away_abbr,
            i.away_team,
            i.home_moneyline,
            i.home_spread,
            i.total_line,
            i.home_adj_off_rtg_pregame,
            i.home_adj_def_rtg_pregame,
            i.home_adj_pace_pregame,
            i.home_adj_off_rtg_pregame_l3,
            i.home_adj_def_rtg_pregame_l3,
            i.home_adj_pace_pregame_l3,
            i.home_adj_off_rtg_pregame_l5,
            i.home_adj_def_rtg_pregame_l5,
            i.home_adj_pace_pregame_l5,
            i.home_adj_off_rtg_pregame_l3_trend,
            i.home_adj_def_rtg_pregame_l3_trend,
            i.home_adj_pace_pregame_l3_trend,
            i.home_adj_oreb_pct_pregame,
            i.home_adj_dreb_pct_pregame,
            i.home_adj_oreb_pct_pregame_l3,
            i.home_adj_dreb_pct_pregame_l3,
            i.home_ft_pct_pregame_mean,
            i.home_ft_pct_pregame_mean_l3,
            i.home_adj_fg2_pct_pregame,
            i.home_adj_fg3_pct_pregame,
            i.home_adj_fg2_pct_pregame_l3,
            i.home_adj_fg3_pct_pregame_l3,
            i.home_adj_stl_rate_pregame,
            i.home_adj_blk_rate_pregame,
            i.home_adj_blk_rate_pregame_l3,
            i.home_luck,
            i.home_ovr_rtg,
            i.home_consistency,
            i.away_adj_off_rtg_pregame,
            i.away_adj_def_rtg_pregame,
            i.away_adj_pace_pregame,
            i.away_adj_off_rtg_pregame_l3,
            i.away_adj_def_rtg_pregame_l3,
            i.away_adj_pace_pregame_l3,
            i.away_adj_off_rtg_pregame_l5,
            i.away_adj_def_rtg_pregame_l5,
            i.away_adj_pace_pregame_l5,
            i.away_adj_off_rtg_pregame_l3_trend,
            i.away_adj_def_rtg_pregame_l3_trend,
            i.away_adj_pace_pregame_l3_trend,
            i.away_adj_oreb_pct_pregame,
            i.away_adj_dreb_pct_pregame,
            i.away_adj_oreb_pct_pregame_l3,
            i.away_adj_dreb_pct_pregame_l3,
            i.away_ft_pct_pregame_mean,
            i.away_ft_pct_pregame_mean_l3,
            i.away_adj_fg2_pct_pregame,
            i.away_adj_fg3_pct_pregame,
            i.away_adj_fg2_pct_pregame_l3,
            i.away_adj_fg3_pct_pregame_l3,
            i.away_adj_stl_rate_pregame,
            i.away_adj_blk_rate_pregame,
            i.away_adj_blk_rate_pregame_l3,
            i.away_luck,
            i.away_ovr_rtg,
            i.away_consistency,
            i.home_ats_pct,
            i.home_over_pct,
            i.home_win_streak,
            i.home_ats_streak,
            i.home_last_ml,
            i.home_last_ats,
            i.home_last_ou,
            i.home_last_margin,
            i.away_ats_pct,
            i.away_over_pct,
            i.away_win_streak,
            i.away_ats_streak,
            i.away_last_ml,
            i.away_last_ats,
            i.away_last_ou,
            i.away_last_margin,
            i.tipoff_time_et,
            row_number() OVER (PARTITION BY i.game_id ORDER BY i.archived_at_utc DESC) AS rn
           FROM nba_input_values_archive i
        ), nba_final_scores AS (
         SELECT hb.game_id,
            hb.pts AS home_score_actual,
            ab.pts AS away_score_actual
           FROM nba_team_boxscores hb
             JOIN nba_team_boxscores ab ON ab.game_id = hb.game_id AND ab.is_home = 0
          WHERE hb.is_home = 1
        ), nba_typed AS (
         SELECT li.game_id,
            li.game_date,
            li.home_team,
            li.away_team,
            fs.home_score_actual,
            fs.away_score_actual,
            gh.home_h1 AS h1_home,
            gh.away_h1 AS h1_away,
                CASE
                    WHEN TRIM(BOTH FROM COALESCE(li.home_spread::text, ''::text)) ~* '^(pk|pick|pickem|pick''em)$'::text THEN 0::numeric
                    WHEN TRIM(BOTH FROM COALESCE(li.home_spread::text, ''::text)) ~ '^[+-]?\d+(\.\d+)?$'::text THEN TRIM(BOTH FROM li.home_spread::text)::numeric
                    ELSE NULL::numeric
                END AS home_spread_num,
                CASE
                    WHEN TRIM(BOTH FROM COALESCE(li.total_line::text, ''::text)) ~ '^\d+(\.\d+)?$'::text THEN TRIM(BOTH FROM li.total_line::text)::numeric
                    ELSE NULL::numeric
                END AS total_line_num
           FROM nba_latest_inputs li
             JOIN nba_final_scores fs ON fs.game_id = li.game_id
             LEFT JOIN nba_games_hist gh ON gh.date_et = li.game_date AND gh.home_abbr = li.home_abbr
          WHERE li.rn = 1
        )
 SELECT 'NBA'::text AS league,
    nba.game_id::text AS game_id,
    nba.game_date,
    nba.home_team,
    nba.away_team,
        CASE
            WHEN nba.home_score_actual > nba.away_score_actual THEN nba.home_team
            WHEN nba.home_score_actual < nba.away_score_actual THEN nba.away_team
            ELSE NULL::text
        END AS ml_result,
        CASE
            WHEN nba.home_spread_num IS NULL THEN NULL::text
            WHEN (nba.home_score_actual::numeric + nba.home_spread_num) > nba.away_score_actual::numeric THEN nba.home_team
            WHEN (nba.home_score_actual::numeric + nba.home_spread_num) < nba.away_score_actual::numeric THEN nba.away_team
            ELSE 'PUSH'::text
        END AS spread_result,
        CASE
            WHEN nba.total_line_num IS NULL THEN NULL::text
            WHEN (nba.home_score_actual + nba.away_score_actual)::numeric > nba.total_line_num THEN 'OVER'::text
            WHEN (nba.home_score_actual + nba.away_score_actual)::numeric < nba.total_line_num THEN 'UNDER'::text
            ELSE 'PUSH'::text
        END AS ou_result,
    nba.home_score_actual AS home_score,
    nba.away_score_actual AS away_score,
    nba.home_score_actual + nba.away_score_actual AS total_runs,
    nba.h1_home AS h1_home_score,
    nba.h1_away AS h1_away_score,
        CASE
            WHEN nba.h1_home IS NULL OR nba.h1_away IS NULL THEN NULL::text
            WHEN nba.h1_home > nba.h1_away THEN nba.home_team
            WHEN nba.h1_home < nba.h1_away THEN nba.away_team
            ELSE 'push'::text
        END AS h1_ml_result
   FROM nba_typed nba
UNION ALL
 SELECT 'NCAAB'::text AS league,
    h.cbbd_id::text AS game_id,
    h.date_et AS game_date,
    h.home_team,
    h.away_team,
        CASE
            WHEN h.home_score > h.away_score THEN h.home_team
            WHEN h.home_score < h.away_score THEN h.away_team
            ELSE NULL::text
        END AS ml_result,
        CASE
            WHEN h.close_spread IS NULL THEN NULL::text
            WHEN (h.home_score::numeric + h.close_spread) > h.away_score::numeric THEN h.home_team
            WHEN (h.home_score::numeric + h.close_spread) < h.away_score::numeric THEN h.away_team
            ELSE 'PUSH'::text
        END AS spread_result,
        CASE
            WHEN h.close_total IS NULL THEN NULL::text
            WHEN (h.home_score + h.away_score)::numeric > h.close_total THEN 'OVER'::text
            WHEN (h.home_score + h.away_score)::numeric < h.close_total THEN 'UNDER'::text
            ELSE 'PUSH'::text
        END AS ou_result,
    h.home_score,
    h.away_score,
    h.home_score + h.away_score AS total_runs,
    h.home_h1 AS h1_home_score,
    h.away_h1 AS h1_away_score,
        CASE
            WHEN h.home_h1 IS NULL OR h.away_h1 IS NULL THEN NULL::text
            WHEN h.home_h1 > h.away_h1 THEN h.home_team
            WHEN h.home_h1 < h.away_h1 THEN h.away_team
            ELSE 'push'::text
        END AS h1_ml_result
   FROM ncaab_games_hist h
  WHERE h.home_score IS NOT NULL AND h.away_score IS NOT NULL;;
