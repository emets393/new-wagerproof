"""Load the Photo Puzzle photo list (photo_puzzle_photos.json) into mich_photos.

The JSON is written when photos are picked and resized into public/play/photos/<photo_id>.jpg; this only
syncs the table to it (rows not in the JSON are deleted). Photos are in-game shots, never headshots.
Usage: research/.venv/bin/python research/michigan-trivia/load_photos.py
"""
import json, os
import load_supabase as L

HERE = os.path.dirname(os.path.abspath(__file__))
photos = json.load(open(os.path.join(HERE, "photo_puzzle_photos.json")))
q = lambda v: "null" if v is None else "'" + str(v).replace("'", "''") + "'"
vals = ",".join(f"({q(p['photo_id'])},{int(p['player_id'])},{p.get('season') or 'null'}::int,{q(p.get('credit'))},{q(p.get('source'))})"
                for p in photos)
L.sql(f"""
with v(photo_id, player_id, season, credit, source) as (values {vals})
insert into public.mich_photos (photo_id, player_id, season, credit, source) select * from v
on conflict (photo_id) do update set player_id = excluded.player_id, season = excluded.season,
  credit = excluded.credit, source = excluded.source;
delete from public.mich_photos where photo_id not in (select photo_id from (values {vals}) v(photo_id, a, b, c, d));
""")
print(len(photos), "photos loaded")
