#!/usr/bin/env python3
"""Fetch a short-lived slate for the iOS Debug URL test. Never writes the key."""
import argparse
import datetime as dt
import json
import os
from pathlib import Path
import sys
import tempfile
from urllib.error import HTTPError
from urllib.parse import urlencode, urlsplit
from urllib.request import build_opener, HTTPRedirectHandler

BOOKS = {"draftkings", "fanduel"}
LEAGUES = {"basketball_nba": "player_points", "americanfootball_nfl": "player_reception_yds"}
MAIN = "h2h,spreads,totals"


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args):
        # Never forward the query key to another host.
        return None


def keep(obj, fields):
    return {k: obj[k] for k in fields.split() if obj.get(k) is not None}


def instant(raw):
    return dt.datetime.fromisoformat(raw.replace("Z", "+00:00"))


def clean(event, now):
    if instant(event["commence_time"]) <= now or event["sport_key"] not in LEAGUES:
        return None
    row = keep(event, "id sport_key home_team away_team commence_time")
    row["bookmakers"] = []
    for book in event["bookmakers"]:
        if book.get("key") not in BOOKS:
            continue
        item = keep(book, "key sid last_update")
        item["markets"] = []
        for market in book["markets"]:
            out = keep(market, "key sid last_update")
            out["outcomes"] = []
            for offer in market["outcomes"]:
                line = keep(offer, "name description point price sid")
                # Selection identifiers are opaque, even if a book sends an integer.
                if "sid" in line:
                    line["sid"] = str(line["sid"])
                link = offer.get("link")
                if link:
                    url = urlsplit(link)
                    host = "sportsbook." + book["key"] + ".com"
                    if (url.scheme == "https" and not url.username and not url.password and
                            (url.hostname == host or (url.hostname or "").endswith("." + host))):
                        line["link"] = link
                out["outcomes"].append(line)
            item["markets"].append(out)
        row["bookmakers"].append(item)
    return row if row["bookmakers"] else None


def collect(key, fetch, now, props):
    rows = []
    for sport, prop in LEAGUES.items():
        fixtures = fetch(key, sport + "/odds", MAIN)
        slate = sorted(filter(None, (clean(e, now) for e in fixtures)), key=lambda e:e["commence_time"])
        if props and slate:
            # One market on one upcoming event per league keeps test usage bounded.
            first = slate[0]
            extra = fetch(key, sport + "/events/" + first["id"] + "/odds", prop)
            if extra.get("id") != first["id"]:
                raise ValueError("Wrong event")
            details = clean(extra, now)
            if details:
                for book in first["bookmakers"]:
                    for other in details["bookmakers"]:
                        if book["key"] == other["key"]:
                            book["markets"].extend(m for m in other["markets"] if m["key"] == prop)
        rows.extend(slate)
    return {"capturedAt": now.strftime("%Y-%m-%dT%H:%M:%SZ"), "events": rows}


def fetch(key, path, markets):
    args = urlencode(dict(apiKey=key, bookmakers="draftkings,fanduel", markets=markets,
                          includeLinks="true", includeSids="true", oddsFormat="american"))
    url = "https://api.the-odds-api.com/v4/sports/" + path + "?" + args
    with build_opener(NoRedirect).open(url, timeout=15) as response:
        print(path.split("/")[0], markets, "credits used:", response.headers.get("x-requests-last"),
              "remaining:", response.headers.get("x-requests-remaining"))
        return json.load(response)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--key-file", type=Path, help="Private file with the key, or set ODDS_API_KEY")
    parser.add_argument("--props", action="store_true")
    args = parser.parse_args()
    key = (args.key_file.read_text() if args.key_file else os.getenv("ODDS_API_KEY", "")).strip()
    if not key or len(key) < 10 or not key.isalnum():
        sys.exit("A valid Odds API key is required.")
    now = dt.datetime.now(dt.timezone.utc)
    data = collect(key, fetch, now, args.props)
    raw = json.dumps(data, separators=(",", ":"), allow_nan=False)
    if key in raw or "apikey=" in raw.lower() or not data["events"]:
        sys.exit("Unsafe or empty sample. Nothing written.")
    with tempfile.NamedTemporaryFile(mode="w", dir=args.output.parent, delete=False) as tmp:
        tmp.write(raw)
    os.replace(tmp.name, args.output)
    for book in sorted(BOOKS):
        games = [b for e in data["events"] for b in e["bookmakers"] if b["key"] == book]
        offers = [o for b in games for m in b["markets"] for o in m["outcomes"]]
        print(book, len(games), "games,", sum("link" in o for o in offers), "links,",
              sum("sid" in o for o in offers), "selection IDs")


if __name__ == "__main__":
    try:
        main()
    except HTTPError as ex:
        sys.exit(f"Odds API HTTP {ex.code}. No sample written.")
    except Exception as ex:
        # Network exceptions can include the full request URL.
        sys.exit(f"Could not capture a sample ({type(ex).__name__}).")
