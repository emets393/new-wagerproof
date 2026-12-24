"""Create the mich_* tables (schema.sql) and upsert data/rows/*.json into the CFB warehouse.

DDL goes through the Management API (needs SUPABASE_PAT in .env.local); rows go through
PostgREST with the service key. Upsert on each table's primary key, so re-running after a
fresh pull/build is safe and never empties a table first.
Usage: research/.venv/bin/python research/michigan-trivia/load_supabase.py [--schema-only|--rows-only]
"""
import json, os, sys, requests

HERE = os.path.dirname(__file__)
PROJ = "jpxnjuwglavsjbgbasnl"   # CFB warehouse — the sports-data instance
ENV = {}
for ln in open(os.path.join(HERE, "..", "..", ".env.local")):
    if "=" in ln and not ln.startswith("#"):
        k, v = ln.strip().split("=", 1)
        ENV[k] = v

# Parents before children (FKs to mich_games / mich_coaches).
ORDER = ["mich_coaches", "mich_coach_seasons", "mich_seasons", "mich_games", "mich_game_team_stats",
         "mich_drives", "mich_plays", "mich_team_season_stats", "mich_roster", "mich_recruits", "mich_draft_picks",
         "mich_awards", "mich_poll_ranks", "mich_wiki_sections", "mich_letterwinners", "mich_player_game_stats",
         "mich_player_season_stats", "mich_records", "mich_nfl_careers", "mich_player_clues", "mich_season_starters", "mich_formations", "mich_jersey_best", "mich_jersey_scoring", "mich_player_aliases", "mich_starter_seasons", "mich_q_players", "mich_jersey_wear", "mich_jersey_points", "mich_top5_lists", "mich_statline_cards", "mich_statline_config", "mich_season_trivia", "mich_the_game"]


def apply_schema():
    r = requests.post(f"https://api.supabase.com/v1/projects/{PROJ}/database/query",
                      headers={"Authorization": f"Bearer {ENV['SUPABASE_PAT']}", "Content-Type": "application/json",
                               "User-Agent": "SupabaseCLI/2.107.0"},   # default UA gets Cloudflare 1010
                      json={"query": open(os.path.join(HERE, "schema.sql")).read()}, timeout=120)
    if r.status_code >= 300:
        raise SystemExit(f"schema failed {r.status_code}: {r.text[:500]}")
    print("schema applied")


def upsert_rows(chunk=1000):
    key = ENV["SUPABASE_SERVICE_KEY"]
    h = {"apikey": key, "Authorization": f"Bearer {key}", "Content-Type": "application/json",
         "Prefer": "resolution=merge-duplicates,return=minimal"}
    for t in ORDER:
        rows = json.load(open(os.path.join(HERE, "data", "rows", f"{t}.json")))
        for i in range(0, len(rows), chunk):
            r = requests.post(f"https://{PROJ}.supabase.co/rest/v1/{t}", headers=h,
                              data=json.dumps(rows[i:i + chunk]), timeout=120)
            if r.status_code >= 300:
                raise SystemExit(f"{t} rows {i}: {r.status_code} {r.text[:400]}")
        # Derived tables are renumbered on every build: prune ids past the new end AFTER the upsert
        # succeeded, so the table is never empty or half-written while the game reads it.
        idcol = {"mich_player_game_stats": "row_id", "mich_player_season_stats": "row_id", "mich_records": "record_id"}.get(t)
        if idcol:
            r = requests.delete(f"https://{PROJ}.supabase.co/rest/v1/{t}?{idcol}=gt.{len(rows)}", headers=h, timeout=120)
            if r.status_code >= 300:
                raise SystemExit(f"{t} prune: {r.status_code} {r.text[:300]}")
        print(f"  {t:28s} {len(rows):>7,}")


def sql(q):
    r = requests.post(f"https://api.supabase.com/v1/projects/{PROJ}/database/query",
                      headers={"Authorization": f"Bearer {ENV['SUPABASE_PAT']}", "Content-Type": "application/json",
                               "User-Agent": "SupabaseCLI/2.107.0"}, json={"query": q}, timeout=300)
    if r.status_code >= 300:
        raise SystemExit(f"sql failed {r.status_code}: {r.text[:500]}")
    return r.json()


def prune_stale():
    """Delete rows whose primary key is no longer in the build (e.g. a draft pick whose number changed),
    children first. Runs only after every upsert succeeded, so live tables are never emptied."""
    for t in reversed(ORDER):
        pk = [r["column_name"] for r in sql(
            "select a.attname as column_name from pg_index i join pg_attribute a on a.attrelid = i.indrelid "
            f"and a.attnum = any(i.indkey) where i.indrelid = 'public.{t}'::regclass and i.indisprimary "
            "order by array_position(i.indkey, a.attnum)")]
        rows = json.load(open(os.path.join(HERE, "data", "rows", f"{t}.json")))
        cols = ", ".join(f'"{c}"' for c in pk)
        # Diff keys here, not in SQL: sending every key of a 56k-row table is too large for one request.
        # Compare as text, since that is how both JSON and the live table render a key.
        want = {tuple(str(r[c]) for c in pk) for r in rows}
        live = sql(f"select json_build_array({cols})::text k from public.{t}")
        stale = [json.loads(x["k"]) for x in live if tuple(str(v) for v in json.loads(x["k"])) not in want]
        for i in range(0, len(stale), 500):
            cond = " or ".join("(" + " and ".join(f'"{c}"::text = ' + "'" + str(v).replace("'", "''") + "'"
                                                for c, v in zip(pk, key)) + ")" for key in stale[i:i + 500])
            sql(f"delete from public.{t} where {cond}")
        if stale:
            print(f"  pruned {len(stale)} stale rows from {t}")


if __name__ == "__main__":
    if "--rows-only" not in sys.argv:
        apply_schema()
    if "--schema-only" not in sys.argv:
        upsert_rows()
        prune_stale()
