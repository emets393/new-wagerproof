-- =============================================================================
-- Works out the 38 agent medals that settled bet history can prove.
--
-- A SQL port of AgentMedalEvaluator.swift (catalogue version 1). Change both
-- together: supabase/tests/agent-history-parity.test.mjs compares them.
--
-- Read-only. It stores nothing, grades nothing and schedules nothing. Not here:
--   * Quick Start, which was dropped from the catalogue.
--   * Patience and the five Standing medals, which need run logs, followers and
--     ranking snapshots.
--
-- Returns one row per medal, dated on the game day the rule was first met.
-- Specialist and Market Craft return one row per grade earned (1 bronze,
-- 2 silver, 3 gold), each with its own date. Everything else is grade 1.
-- `p_today` is the Eastern date; later game days are ignored.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.agent_history_medals(p_avatar_id uuid, p_today date)
RETURNS TABLE (achievement_id text, grade integer, earned_on date)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = '' AS $$
WITH
-- 1e-9 absorbs rounding in long sums, so exactly 5% passes and exactly 0 does not.
eps AS (SELECT 1e-9::float8 AS e),

-- ---------------------------------------------------------------------------
-- Source rows
-- ---------------------------------------------------------------------------
picks AS (
  SELECT p.id, p.sport, p.game_id, p.game_date AS day, p.bet_type,
         coalesce(p.period, 'full') AS period, coalesce(p.result, 'pending') AS result,
         p.units::float8 AS units, p.confidence, p.created_at, p.pick_selection,
         p.prop_player, p.prop_market, p.prop_direction, o.odds,
         -- Bad odds or a bad stake still count as a day worked, and nowhere else.
         o.odds IS NOT NULL AND p.units > 0 AND p.units <> 'NaN' AS usable,
         CASE coalesce(p.result, 'pending')
           WHEN 'won' THEN p.units::float8 * CASE WHEN o.odds > 0 THEN o.odds / 100 ELSE -100 / o.odds END
           WHEN 'lost' THEN -p.units::float8
           ELSE 0 END AS net
  FROM public.avatar_picks p
  -- Usable odds: a whole number with an optional sign, 100 to 10000 either way.
  -- The trim list is Swift's `.whitespaces`: tab and the Unicode space marks.
  -- OFFSET 0 makes Postgres parse each price once instead of at every use.
  CROSS JOIN LATERAL (SELECT btrim(p.odds, E' \t\u00A0\u1680\u2000\u2001\u2002\u2003\u2004\u2005\u2006\u2007\u2008\u2009\u200A\u202F\u205F\u3000') AS txt OFFSET 0) t
  CROSS JOIN LATERAL (SELECT CASE WHEN t.txt ~ '^[+-]?[0-9]{1,30}$' THEN t.txt::numeric END AS n OFFSET 0) v
  CROSS JOIN LATERAL (SELECT CASE WHEN abs(v.n) BETWEEN 100 AND 10000 THEN v.n::float8 END AS odds OFFSET 0) o
  WHERE p.avatar_id = p_avatar_id AND p.game_date <= p_today
),
parlays AS (
  SELECT k.id, d.day, coalesce(k.result, 'pending') AS result, k.units, k.scope, k.legs_count,
         k.combined_odds, k.ai_audit_payload -> 'settled_decimal' AS settled_decimal,
         l.legs, l.legs_won, l.sports
  FROM public.avatar_parlays k
  LEFT JOIN LATERAL (
    SELECT count(*) AS legs, count(*) FILTER (WHERE g.leg_result = 'won') AS legs_won,
           count(DISTINCT g.sport) AS sports, min(g.game_date) AS first_day
    FROM public.avatar_parlay_legs g WHERE g.parlay_id = k.id
  ) l ON true
  CROSS JOIN LATERAL (SELECT coalesce(k.target_date, l.first_day) AS day) d
  WHERE k.avatar_id = p_avatar_id AND d.day <= p_today
),

-- ---------------------------------------------------------------------------
-- Foundation: distinct game days with a settled pick or parlay
-- ---------------------------------------------------------------------------
foundation AS (
  SELECT m.id, 1 AS grade, w.day
  FROM (
    SELECT s.day, row_number() OVER (ORDER BY s.day) AS n
    FROM (SELECT p.day FROM picks p WHERE p.result <> 'pending'
          UNION SELECT k.day FROM parlays k WHERE k.result <> 'pending') s
  ) w
  JOIN (VALUES ('agent.foundation.cornerstone', 10), ('agent.foundation.pillar', 40),
               ('agent.foundation.archway', 100), ('agent.foundation.institution', 200),
               ('agent.foundation.monument', 400)) AS m(id, target) ON m.target = w.n
),

-- ---------------------------------------------------------------------------
-- Treasury: units banked, from every ticket rather than positions so the total
-- matches the profile
-- ---------------------------------------------------------------------------
tickets AS (
  SELECT p.day, p.result, p.net FROM picks p WHERE p.usable
  UNION ALL
  -- The grader stores settled_decimal 0 for a loss and 1 for a push, so only a
  -- won parlay needs a price above 1.0.
  SELECT k.day, k.result,
         CASE k.result WHEN 'won' THEN k.units::float8 * w.payout WHEN 'lost' THEN -k.units::float8 ELSE 0 END
  FROM parlays k
  CROSS JOIN LATERAL (SELECT CASE WHEN jsonb_typeof(k.settled_decimal) = 'number' THEN k.settled_decimal::numeric END AS dec,
                             btrim(k.combined_odds, E' \t\u00A0\u1680\u2000\u2001\u2002\u2003\u2004\u2005\u2006\u2007\u2008\u2009\u200A\u202F\u205F\u3000') AS txt) t
  CROSS JOIN LATERAL (SELECT CASE WHEN t.txt ~ '^[+-]?[0-9]{1,30}$' THEN t.txt::numeric END AS n) v
  -- Long parlays pass +10000, so quoted odds only have the lower limit. The
  -- upper bounds here are Swift's number range, not a rule.
  CROSS JOIN LATERAL (SELECT CASE
      WHEN t.dec > 1 AND t.dec < 1e300 THEN t.dec::float8 - 1
      WHEN v.n BETWEEN 100 AND 9223372036854775807 THEN v.n::float8 / 100
      WHEN v.n BETWEEN -9223372036854775808 AND -100 THEN -100 / v.n::float8 END AS payout) w
  WHERE k.units > 0 AND k.units <> 'NaN' AND (k.result <> 'won' OR w.payout IS NOT NULL)
),
ticket_days AS (
  SELECT t.day,
         sum(sum(t.net)) OVER (ORDER BY t.day) AS total,
         sum(count(*) FILTER (WHERE t.result <> 'pending')) OVER (ORDER BY t.day) AS settled,
         greatest(0, max(max(t.net)) OVER (ORDER BY t.day)) AS biggest_win,
         bool_or(bool_or(t.result = 'pending') AND p_today - t.day < 7) OVER (ORDER BY t.day) AS blocked
  FROM tickets t GROUP BY t.day
),
treasury AS (
  SELECT m.id, 1 AS grade, min(d.day) AS day
  FROM ticket_days d CROSS JOIN eps
  JOIN (VALUES ('agent.treasury.seedling', 5, 25, false), ('agent.treasury.stack', 20, 75, true),
               ('agent.treasury.bullion', 60, 200, true), ('agent.treasury.strongbox', 125, 400, true),
               ('agent.treasury.vault', 250, 1000, true)) AS m(id, units, settled, limits_biggest_win)
    ON d.total >= m.units - eps.e AND d.settled >= m.settled
   AND (NOT m.limits_biggest_win OR d.biggest_win <= 0.35::float8 * d.total + eps.e)
  WHERE NOT d.blocked
  GROUP BY m.id
),

-- ---------------------------------------------------------------------------
-- Positions: near-duplicate picks collapse into one opinion. The choice never
-- looks at the result, so a pending pick can be the one that is kept.
-- ---------------------------------------------------------------------------
keyed AS (
  SELECT p.*,
         CASE WHEN p.bet_type IN ('spread', 'moneyline') THEN 'sides'
              WHEN p.bet_type IN ('total', 'team_total') THEN 'scoring'
              ELSE p.bet_type END AS bucket,
         CASE WHEN p.bet_type <> 'prop' THEN p.period END AS key_period,
         CASE WHEN p.bet_type <> 'prop' THEN NULL
              WHEN p.prop_player IS NOT NULL AND p.prop_market IS NOT NULL AND p.prop_direction IS NOT NULL
                THEN ARRAY[lower(p.prop_player), lower(p.prop_market), lower(p.prop_direction)]
              -- Without the structured columns only the wording can match.
              ELSE ARRAY[lower(p.pick_selection)] END AS key_prop
  FROM picks p WHERE p.usable
),
positions AS (
  -- The day is part of the game key because some stored game ids are only
  -- `away_home`, which repeats every time those teams meet.
  SELECT DISTINCT ON (k.sport, k.day, k.game_id, k.bucket, k.key_period, k.key_prop) k.*
  FROM keyed k
  -- Sides and totals keep the biggest stake, then confidence. Props keep the
  -- earliest, since the same prop at a moved line is one opinion.
  ORDER BY k.sport, k.day, k.game_id, k.bucket, k.key_period, k.key_prop,
           CASE WHEN k.bet_type <> 'prop' THEN k.units END DESC,
           CASE WHEN k.bet_type <> 'prop' THEN k.confidence END DESC,
           k.created_at, k.id
),

-- ---------------------------------------------------------------------------
-- Running record for the whole agent ('all') and for each graded medal, which
-- uses its own medal id as the scope.
-- ---------------------------------------------------------------------------
games AS (
  SELECT s.scope, p.day, p.sport, p.game_id,
         count(*) FILTER (WHERE p.result IN ('won', 'lost')) AS decided,
         count(*) FILTER (WHERE p.result = 'won') AS won,
         coalesce(sum(p.units) FILTER (WHERE p.result IN ('won', 'lost')), 0) AS staked,
         sum(p.net) AS net,
         bool_or(p.result = 'pending') AS pending,
         count(*) FILTER (WHERE p.result IN ('won', 'lost') AND p.confidence BETWEEN 4 AND 5) AS sure_decided,
         coalesce(sum(p.units) FILTER (WHERE p.result IN ('won', 'lost') AND p.confidence BETWEEN 4 AND 5), 0) AS sure_staked,
         coalesce(sum(p.net) FILTER (WHERE p.confidence BETWEEN 4 AND 5), 0) AS sure_net,
         count(*) FILTER (WHERE p.result IN ('won', 'lost') AND p.confidence BETWEEN 1 AND 3) AS unsure_decided,
         coalesce(sum(p.units) FILTER (WHERE p.result IN ('won', 'lost') AND p.confidence BETWEEN 1 AND 3), 0) AS unsure_staked,
         coalesce(sum(p.net) FILTER (WHERE p.confidence BETWEEN 1 AND 3), 0) AS unsure_net
  FROM positions p
  CROSS JOIN LATERAL (VALUES
    ('all'),
    (CASE p.sport WHEN 'nfl' THEN 'agent.specialist.gridiron' WHEN 'cfb' THEN 'agent.specialist.saturday'
                  WHEN 'nba' THEN 'agent.specialist.hardwood' WHEN 'ncaab' THEN 'agent.specialist.bracket'
                  WHEN 'mlb' THEN 'agent.specialist.nine-innings' END),
    (CASE WHEN p.bet_type = 'spread' AND p.period = 'full' THEN 'agent.craft.caliper'
          WHEN p.bet_type = 'moneyline' AND p.odds >= 120 THEN 'agent.craft.slingshot'
          WHEN p.bet_type IN ('total', 'team_total') AND p.period = 'full' THEN 'agent.craft.barometer'
          WHEN p.bet_type = 'prop' THEN 'agent.craft.spotlight' END)
  ) AS s(scope)
  WHERE s.scope IS NOT NULL
  GROUP BY s.scope, p.day, p.sport, p.game_id
),
-- Picks on one game tend to win and lose together, so the confidence test
-- groups by game. A game never spans two days, so its squares add up by day.
days AS (
  SELECT g.scope, g.day,
         sum(g.decided) AS decided, sum(g.won) AS won, sum(g.staked) AS staked, sum(g.net) AS net,
         count(*) FILTER (WHERE g.decided > 0) AS games,
         sum(g.net * g.net) AS nn, sum(g.net * g.staked) AS ns, sum(g.staked * g.staked) AS ss,
         sum(g.sure_decided) AS sure_decided, sum(g.sure_staked) AS sure_staked, sum(g.sure_net) AS sure_net,
         sum(g.unsure_decided) AS unsure_decided, sum(g.unsure_staked) AS unsure_staked, sum(g.unsure_net) AS unsure_net,
         -- A day stays open while a pick on it is pending, for 7 days at most.
         bool_or(g.pending) AND p_today - g.day < 7 AS is_open
  FROM games g GROUP BY g.scope, g.day
),
-- Running totals stop at the first open day: a late grade could still change
-- everything after it, and a medal should not appear and then vanish.
final_days AS (
  SELECT f.* FROM (
    SELECT d.*, bool_or(d.is_open) OVER (PARTITION BY d.scope ORDER BY d.day) AS blocked FROM days d
  ) f
  WHERE NOT f.blocked AND f.decided > 0
),
running AS (
  SELECT f.scope, f.day, f.decided AS day_decided, f.staked AS day_staked, f.net AS day_net,
         sum(f.decided) OVER w AS decided, sum(f.staked) OVER w AS staked, sum(f.net) OVER w AS net,
         sum(f.games) OVER w AS games, sum(f.nn) OVER w AS nn, sum(f.ns) OVER w AS ns, sum(f.ss) OVER w AS ss,
         sum(f.sure_decided) OVER w AS sure_decided, sum(f.sure_staked) OVER w AS sure_staked, sum(f.sure_net) OVER w AS sure_net,
         sum(f.unsure_decided) OVER w AS unsure_decided, sum(f.unsure_staked) OVER w AS unsure_staked, sum(f.unsure_net) OVER w AS unsure_net
  FROM final_days f
  WINDOW w AS (PARTITION BY f.scope ORDER BY f.day)
),

-- ---------------------------------------------------------------------------
-- Edge, Specialist and Market Craft: pass at two checkpoints in a row. A
-- checkpoint is the end of a day that crosses a multiple of the step, however
-- many multiples it crosses.
-- ---------------------------------------------------------------------------
checkpoints AS (
  SELECT r.scope, r.day, r.decided, x.roi,
         -- Null under 30 games, where no confidence rule may pass.
         CASE WHEN r.games >= 30 THEN
           sqrt(r.games::float8 / (r.games - 1)::float8
                * greatest(0, r.nn - 2 * x.roi * r.ns + x.roi * x.roi * r.ss)) / r.staked END AS se
  FROM running r
  CROSS JOIN LATERAL (SELECT r.net / r.staked AS roi, CASE WHEN r.scope = 'all' THEN 50 ELSE 25 END AS step) x
  WHERE div(r.decided, x.step) > div(r.decided - r.day_decided, x.step)
),
bars AS (
  SELECT 'all'::text AS scope, b.* FROM (VALUES
    ('agent.edge.flint', 1, 100, 0.05::float8, NULL::float8), ('agent.edge.chisel', 1, 250, 0.05, 0.8416),
    ('agent.edge.razor', 1, 500, 0.05, 1.2816), ('agent.edge.scalpel', 1, 1000, 0.04, 1.6449),
    ('agent.edge.lightcutter', 1, 2500, 0.03, 1.96)) AS b(id, grade, decided, roi, z)
  UNION ALL
  SELECT s.id, s.id, b.* FROM unnest(ARRAY[
    'agent.specialist.gridiron', 'agent.specialist.saturday', 'agent.specialist.hardwood',
    'agent.specialist.bracket', 'agent.specialist.nine-innings', 'agent.craft.caliper',
    'agent.craft.slingshot', 'agent.craft.barometer', 'agent.craft.spotlight']) AS s(id)
  CROSS JOIN (VALUES (1, 75, 0.03::float8, NULL::float8), (2, 200, 0.04, 0.8416), (3, 500, 0.04, 1.2816))
    AS b(grade, decided, roi, z)
),
roi_medals AS (
  SELECT t.id, t.grade, min(t.day) AS day
  FROM (
    SELECT j.*, lag(j.passed) OVER (PARTITION BY j.id, j.grade ORDER BY j.day) AS passed_before
    FROM (
      SELECT b.id, b.grade, c.day,
             c.roi >= b.roi - eps.e AND (b.z IS NULL OR coalesce(c.roi - b.z * c.se > eps.e, false)) AS passed
      FROM bars b JOIN checkpoints c ON c.scope = b.scope AND c.decided >= b.decided CROSS JOIN eps
    ) j
  ) t
  WHERE t.passed AND t.passed_before
  GROUP BY t.id, t.grade
),

-- ---------------------------------------------------------------------------
-- Composure
-- ---------------------------------------------------------------------------
highs AS (
  SELECT r.*, r.staked / r.decided::float8 AS average_stake,
         -- The record starts at a high point of zero.
         greatest(0, max(r.net) OVER (ORDER BY r.day)) - r.net AS drawdown,
         r.net > eps.e + greatest(0, max(r.net) OVER (ORDER BY r.day ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING)) AS new_high,
         coalesce(lag(r.day_net) OVER (ORDER BY r.day), 0) AS previous_net
  FROM running r CROSS JOIN eps WHERE r.scope = 'all'
),
falls AS (
  SELECT h.*, max(h.drawdown) OVER w AS worst_drawdown,
         count(*) FILTER (WHERE h.new_high) OVER w AS high_number,
         h.drawdown >= 10 * h.average_stake - eps.e AS fell_far,
         -- Active days, picks and units staked on the day after a result.
         count(*) FILTER (WHERE h.previous_net < -eps.e) OVER w AS loss_days,
         sum(h.day_decided) FILTER (WHERE h.previous_net < -eps.e) OVER w AS loss_picks,
         sum(h.day_staked) FILTER (WHERE h.previous_net < -eps.e) OVER w AS loss_units,
         count(*) FILTER (WHERE h.previous_net > eps.e) OVER w AS win_days,
         sum(h.day_decided) FILTER (WHERE h.previous_net > eps.e) OVER w AS win_picks,
         sum(h.day_staked) FILTER (WHERE h.previous_net > eps.e) OVER w AS win_units
  FROM highs h CROSS JOIN eps
  WINDOW w AS (ORDER BY h.day)
),
composure AS (
  SELECT m.id, 1 AS grade, min(f.day) AS day
  FROM (
    -- The last high after which the record fell far. If that was the high just
    -- before this one, this new high is the recovery.
    SELECT f.*, max(f.high_number) FILTER (WHERE f.fell_far)
                  OVER (ORDER BY f.day ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING) AS fell_after
    FROM falls f
  ) f
  CROSS JOIN eps
  CROSS JOIN LATERAL (VALUES
    ('agent.composure.plumb-line',
      f.decided >= 200 AND f.net > eps.e AND f.worst_drawdown <= 10 * f.average_stake + eps.e),
    ('agent.composure.rebound',
      f.new_high AND f.decided >= 50 AND f.fell_after = f.high_number - 1),
    ('agent.composure.even-keel',
      f.decided >= 100 AND f.loss_days >= 20 AND f.win_days >= 20
        AND f.loss_units / f.loss_picks::float8 <= 1.05::float8 * f.win_units / f.win_picks::float8 + eps.e),
    ('agent.composure.true-pitch',
      f.sure_decided >= 75 AND f.unsure_decided >= 75
        AND f.sure_net / nullif(f.sure_staked, 0) > eps.e
        AND f.sure_net / nullif(f.sure_staked, 0) >= f.unsure_net / nullif(f.unsure_staked, 0) + 0.05::float8 - eps.e)
  ) AS m(id, met)
  WHERE m.met
  GROUP BY m.id
),

-- ---------------------------------------------------------------------------
-- Orbit
-- ---------------------------------------------------------------------------
-- One closed day is enough here; earlier open days do not matter.
shooting_star AS (
  SELECT 'agent.orbit.shooting-star'::text AS id, 1 AS grade, min(d.day) AS day
  FROM days d WHERE d.scope = 'all' AND NOT d.is_open AND d.decided >= 3 AND d.won = d.decided
),
crescent AS (
  SELECT 'agent.orbit.crescent'::text AS id, 1 AS grade, min(t.day) AS day
  FROM (
    SELECT r.day, count(*) OVER w AS days, min(r.day_net) OVER w AS worst, sum(r.day_decided) OVER w AS decided
    FROM running r WHERE r.scope = 'all'
    WINDOW w AS (ORDER BY r.day ROWS BETWEEN 4 PRECEDING AND CURRENT ROW)
  ) t CROSS JOIN eps
  WHERE t.days = 5 AND t.worst > eps.e AND t.decided >= 10
),
-- A month counts once it is over and nothing in it is still open. It is dated
-- on its last game day.
good_months AS (
  SELECT m.*, lag(m.month, 2) OVER (ORDER BY m.month) AS two_before
  FROM (
    SELECT x.month, sum(d.net) / nullif(sum(d.staked), 0) AS roi, max(d.day) FILTER (WHERE d.decided > 0) AS last_day
    FROM days d CROSS JOIN eps
    CROSS JOIN LATERAL (SELECT (extract(year FROM d.day) * 12 + extract(month FROM d.day))::integer AS month) x
    WHERE d.scope = 'all' AND d.day < date_trunc('month', p_today::timestamp)::date
    GROUP BY x.month, eps.e
    HAVING NOT bool_or(d.is_open) AND sum(d.decided) >= 20 AND sum(d.net) > eps.e
  ) m
),
months AS (
  SELECT 'agent.orbit.full-moon'::text AS id, 1 AS grade, min(m.last_day) AS day
  FROM good_months m CROSS JOIN eps WHERE m.roi >= 0.05::float8 - eps.e
  UNION ALL
  SELECT 'agent.orbit.constellation', 1, min(m.last_day) FROM good_months m WHERE m.two_before = m.month - 2
),
-- A sliding window of 365 days, both ends included.
solar_year AS (
  SELECT 'agent.orbit.solar-year'::text AS id, 1 AS grade, min(t.day) AS day
  FROM (
    SELECT a.day, a.month_number - min(a.month_number) OVER w + 1 AS months,
           sum(a.decided) OVER w AS decided, sum(a.staked) OVER w AS staked, sum(a.net) OVER w AS net,
           sum(a.games) OVER w AS games, sum(a.nn) OVER w AS nn, sum(a.ns) OVER w AS ns, sum(a.ss) OVER w AS ss
    FROM (
      SELECT f.*, f.day - DATE '2000-01-01' AS day_number,
             -- Counts only months the agent was active in.
             dense_rank() OVER (ORDER BY date_trunc('month', f.day::timestamp)) AS month_number
      FROM final_days f WHERE f.scope = 'all'
    ) a
    WINDOW w AS (ORDER BY a.day_number RANGE BETWEEN 364 PRECEDING AND CURRENT ROW)
  ) t
  CROSS JOIN eps
  CROSS JOIN LATERAL (SELECT t.net / t.staked AS roi) x
  WHERE t.decided >= 300 AND t.months >= 9 AND t.net > eps.e
    AND CASE WHEN t.games >= 30 THEN
          x.roi - 0.8416::float8 * sqrt(t.games::float8 / (t.games - 1)::float8
            * greatest(0, t.nn - 2 * x.roi * t.ns + x.roi * x.roi * t.ss)) / t.staked > eps.e
        ELSE false END
),

-- ---------------------------------------------------------------------------
-- Range
-- ---------------------------------------------------------------------------
-- Every leg must be present and won: a pushed leg pays, but proves nothing.
parlay_medals AS (
  SELECT m.id, 1 AS grade, min(k.day) AS day
  FROM parlays k
  CROSS JOIN LATERAL (VALUES
    ('agent.range.interlock', true), ('agent.range.domino-run', k.legs >= 4),
    ('agent.range.long-haul', k.scope = 'weekly'), ('agent.range.passport', k.sports >= 2)
  ) AS m(id, met)
  WHERE m.met AND k.result = 'won' AND k.legs >= 3 AND k.legs >= k.legs_count AND k.legs_won = k.legs
  GROUP BY m.id
),
-- Each sport adds 1 on the day it qualifies and takes it back if it stops.
-- Uses the whole record's final days, so one league's open day holds up all.
all_rounder AS (
  SELECT 'agent.range.all-rounder'::text AS id, 1 AS grade, min(t.day) AS day
  FROM (
    SELECT c.day, sum(sum(c.change)) OVER (ORDER BY c.day) AS qualified
    FROM (
      SELECT q.day, q.ok - lag(q.ok, 1, 0) OVER (PARTITION BY q.sport ORDER BY q.day) AS change
      FROM (
        SELECT s.sport, s.day,
               (sum(s.decided) OVER w >= 75 AND sum(s.net) OVER w > eps.e)::integer AS ok
        FROM (
          SELECT g.sport, g.day, sum(g.decided) AS decided, sum(g.net) AS net
          FROM games g WHERE g.scope = 'all' AND g.day <= (SELECT max(f.day) FROM final_days f WHERE f.scope = 'all')
          GROUP BY g.sport, g.day
        ) s CROSS JOIN eps
        WINDOW w AS (PARTITION BY s.sport ORDER BY s.day)
      ) q
    ) c GROUP BY c.day
  ) t WHERE t.qualified >= 3
)
SELECT a.id, a.grade, a.day
FROM (
  SELECT * FROM foundation UNION ALL SELECT * FROM treasury UNION ALL SELECT * FROM roi_medals
  UNION ALL SELECT * FROM composure UNION ALL SELECT * FROM shooting_star UNION ALL SELECT * FROM crescent
  UNION ALL SELECT * FROM months UNION ALL SELECT * FROM solar_year
  UNION ALL SELECT * FROM parlay_medals UNION ALL SELECT * FROM all_rounder
) a
WHERE a.day IS NOT NULL
ORDER BY a.id, a.grade;
$$;

-- Service role only. Clients read stored awards, never this replay.
REVOKE ALL ON FUNCTION public.agent_history_medals(uuid, date) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.agent_history_medals(uuid, date) TO service_role;

COMMENT ON FUNCTION public.agent_history_medals(uuid, date) IS
  'The 38 agent medals provable from settled bets, with the game day each grade was first earned. Port of AgentMedalEvaluator.swift; read-only, service role only.';
