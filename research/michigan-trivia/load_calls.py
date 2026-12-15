"""Load the Hear the Call clip list (hear_the_call_clips.json) into mich_calls.

The JSON is written by the clip pipeline (cut to <=15 s, giveaways bleeped); the mp3s themselves stay off the
site. Labels are built in SQL with mich_game_label so answers and decoys read the same way.
Usage: research/.venv/bin/python research/michigan-trivia/load_calls.py
"""
import json, os
import load_supabase as L

HERE = os.path.dirname(os.path.abspath(__file__))
clips = json.load(open(os.path.join(HERE, "hear_the_call_clips.json")))
# the clip list spells a few opponents differently from CFBD
SPELL = {"Appalachian State": "App State"}
q = lambda v: "'" + str(v).replace("'", "''") + "'"
vals = ",".join(f"({q(c['n'])},{c['season']},{q(SPELL.get(c['opp'], c['opp']))},{q(c['title'])},{q(c['score'])})" for c in clips)
L.sql(f"""
with v(call_id, season, opponent, title, score) as (values {vals})
insert into public.mich_calls (call_id, season, opponent, home_away, label, title, score)
select v.call_id, v.season, v.opponent, coalesce(g.home_away, 'away'),   -- 1985 at Iowa: before mich_games
       public.mich_game_label(v.season, v.opponent, coalesce(g.home_away, 'away')), v.title, v.score
  from v left join public.mich_games g on g.season = v.season and g.opponent = v.opponent
on conflict (call_id) do update set season = excluded.season, opponent = excluded.opponent,
  home_away = excluded.home_away, label = excluded.label, title = excluded.title, score = excluded.score;
delete from public.mich_calls where call_id not in (select call_id from (values {vals}) v(call_id, a, b, c, d));
""")
print(len(clips), "calls loaded")
