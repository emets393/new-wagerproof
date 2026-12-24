"""Tables behind the question picker (public.mich_next_question in schema.sql).

The picker builds each question at request time for the season range the game asks for, so these tables hold
the raw material, not finished questions:
  mich_starter_seasons  who started (or was the main kicker/punter) in which season: the eligibility rule
                        "a question about one player needs a player who started at some point"
  mich_q_players        one row per eligible player: career span, whether he is still playing, difficulty tier
  mich_jersey_wear      which number each player wore in each season (Name Them All)
  mich_jersey_points    every Best-at-#N point with its season, so a board can be re-ranked for any range
  mich_top5_lists       the catalog of Top 5 boards (stat + single season / range total / single game)
"""
from collections import defaultdict

LAST_FINISHED_SEASON = 2025      # 2026 is still being played: it feeds no question until it ends

TOP5 = [  # (list_id, kind, category, stat, title)  kind: season = best single season, total = most over the
          # chosen range, game = best single game. {range} is filled in by the picker ("2000–2025").
    ("rush_yds_season", "season", "rushing", "yds", "Most rushing yards in a season ({range})"),
    ("rush_td_season", "season", "rushing", "td", "Most rushing touchdowns in a season ({range})"),
    ("pass_yds_season", "season", "passing", "yds", "Most passing yards in a season ({range})"),
    ("pass_td_season", "season", "passing", "td", "Most touchdown passes in a season ({range})"),
    ("rec_yds_season", "season", "receiving", "yds", "Most receiving yards in a season ({range})"),
    ("rec_season", "season", "receiving", "rec", "Most catches in a season ({range})"),
    ("rec_td_season", "season", "receiving", "td", "Most touchdown catches in a season ({range})"),
    ("tackles_season", "season", "defense", "tot", "Most tackles in a season ({range})"),
    ("sacks_season", "season", "defense", "sacks", "Most sacks in a season ({range})"),
    ("tfl_season", "season", "defense", "tfl", "Most tackles for loss in a season ({range})"),
    ("int_season", "season", "interceptions", "int", "Most interceptions in a season ({range})"),
    ("fg_season", "season", "field_goals", "made", "Most field goals in a season ({range})"),
    ("pts_season", "season", "scoring", "pts", "Most points scored in a season ({range})"),
    ("rush_yds_total", "total", "rushing", "yds", "Most rushing yards, {range}"),
    ("rush_td_total", "total", "rushing", "td", "Most rushing touchdowns, {range}"),
    ("pass_yds_total", "total", "passing", "yds", "Most passing yards, {range}"),
    ("pass_td_total", "total", "passing", "td", "Most touchdown passes, {range}"),
    ("rec_yds_total", "total", "receiving", "yds", "Most receiving yards, {range}"),
    ("rec_total", "total", "receiving", "rec", "Most catches, {range}"),
    ("rec_td_total", "total", "receiving", "td", "Most touchdown catches, {range}"),
    ("tackles_total", "total", "defense", "tot", "Most tackles, {range}"),
    ("sacks_total", "total", "defense", "sacks", "Most sacks, {range}"),
    ("int_total", "total", "interceptions", "int", "Most interceptions, {range}"),
    ("fg_total", "total", "field_goals", "made", "Most field goals, {range}"),
    ("pts_total", "total", "scoring", "pts", "Most points scored, {range}"),
    ("rush_yds_game", "game", "rushing", "yds", "Most rushing yards in a game ({range})"),
    ("pass_yds_game", "game", "passing", "yds", "Most passing yards in a game ({range})"),
    ("pass_td_game", "game", "passing", "td", "Most touchdown passes in a game ({range})"),
    ("rec_yds_game", "game", "receiving", "yds", "Most receiving yards in a game ({range})"),
    ("rec_game", "game", "receiving", "rec", "Most catches in a game ({range})"),
    ("tackles_game", "game", "defense", "tot", "Most tackles in a game ({range})"),
    ("sacks_game", "game", "defense", "sacks", "Most sacks in a game ({range})"),
]


def starter_seasons(lineup_rows, season_rows):
    """{(player_id, season, how): starts}. how = lineup | kicker | punter."""
    starts = defaultdict(int)
    for r in lineup_rows:
        if r["player_id"]:
            starts[(r["player_id"], r["season"], "lineup")] += r["starts"] or 1
    # Kickers and punters are not in the starting lineups: the season's main one counts as its starter
    for cat, col, how in (("field_goals", "att", "kicker"), ("punting", "punts", "punter")):
        top = {}
        for r in season_rows:
            if r["category"] == cat and r.get("player_id") and (r.get(col) or 0) > 0:
                if r["season"] not in top or r[col] > top[r["season"]][0]:
                    top[r["season"]] = (r[col], r["player_id"], r.get("games"))
        for season, (_, pid, games) in top.items():
            starts[(pid, season, how)] = games or 0
    return starts


def build(lw, lineup_rows, season_rows, jersey_rows, jersey_points, still_playing_ids):
    starts = starter_seasons(lineup_rows, season_rows)
    starter_rows = [dict(player_id=p, season=s, how=h, starts=n) for (p, s, h), n in sorted(starts.items())]

    started = defaultdict(list)
    for (pid, season, _), _n in starts.items():
        if season <= LAST_FINISHED_SEASON:
            started[pid].append(season)
    score = defaultdict(int)
    for r in jersey_rows:
        score[r["player_id"]] = max(score[r["player_id"]], r["career_score"])
    by_id = {p["player_id"]: p for p in lw}
    players = []
    for pid, seasons in started.items():
        p = by_id.get(pid)
        if p and p["first_year"]:
            players.append(dict(player_id=pid, player=p["common_name"], position=p["position"],
                                first_year=p["first_year"], last_year=p["last_year"],
                                first_start=min(seasons), last_start=max(seasons),
                                still_playing=pid in still_playing_ids, score=score[pid]))
    # difficulty by career score among eligible players: top 20% easy, next 30% medium, rest hard
    order = sorted(players, key=lambda r: -r["score"])
    for i, r in enumerate(order):
        r["tier"] = "easy" if i < 0.2 * len(order) else "medium" if i < 0.5 * len(order) else "hard"

    wear = {(r["player_id"], r["jersey"], y) for r in jersey_rows for y in r["seasons_in_number"] or []}
    wear_rows = [dict(player_id=p, jersey=j, season=y) for p, j, y in sorted(wear)]
    lists = [dict(list_id=i, kind=k, category=c, stat=s, title=t) for i, k, c, s, t in TOP5]
    return dict(mich_starter_seasons=starter_rows, mich_q_players=players, mich_jersey_wear=wear_rows,
                mich_jersey_points=jersey_points, mich_top5_lists=lists)
