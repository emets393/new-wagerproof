"""Offline checks for the Debug slate builder. No credentials or HTTP needed."""
import datetime as dt
import json
import runpy
import unittest
from pathlib import Path

sample = runpy.run_path(str(Path(__file__).with_name('watchlist-book-sample.py')))
now = dt.datetime(2026, 12, 24, 18, 0, tzinfo=dt.timezone.utc)


def fixture():
    return {
        "sport_key": "basketball_nba", "id": "game", "commence_time": "2026-12-25T20:00:00Z",
        "home_team": "Home", "away_team": "Away", "private": "do not copy",
        "bookmakers": [
            {"key": "fanduel", "markets": [{"key": "h2h", "sid": None, "outcomes": [
                {"name": "Home", "price": -110, "sid": 42,
                 "link": "https://sportsbook.fanduel.com/addToBetslip?marketId=42.1&selectionId=42"},
                {"name": "Away", "price": 105, "link": "https://sportsbook.fanduel.com.invalid/"},
            ]}]},
            {"key": "draftkings", "markets": [{"key": "h2h", "outcomes": [
                {"name": "Home", "price": 110, "sid": "0ML1_1"},
            ]}]},
            {"key": "unrelated", "markets": []},
        ],
    }


class CaptureTests(unittest.TestCase):
    def test_keep_only_sportsbook_data(self):
        event = sample["clean"](fixture(), now)
        self.assertNotIn("private", event)
        self.assertEqual([b["key"] for b in event["bookmakers"]], ["fanduel", "draftkings"])
        home, away = event["bookmakers"][0]["markets"][0]["outcomes"]
        self.assertEqual(home["sid"], "42")
        self.assertIn("marketId=42.1", home["link"])
        self.assertNotIn("link", away)
        self.assertEqual(event["bookmakers"][1]["markets"][0]["outcomes"][0]["sid"], "0ML1_1")

    def test_game_at_kickoff_excluded(self):
        self.assertIsNone(sample["clean"](fixture(), now + dt.timedelta(hours=26)))

    def test_only_requested_prop_merges(self):
        def fetch(key, path, markets):
            if path.startswith("americanfootball"):
                return []
            event = fixture()
            if "/events/" not in path:
                return [event]
            event["bookmakers"][0]["markets"].append({"key": markets, "outcomes": [
                {"name": "Over", "description": "Player", "price": -105, "point": 23.5}
            ]})
            return event
        data = sample["collect"]("private-key", fetch, now, True)
        self.assertNotIn("private-key", json.dumps(data))
        self.assertEqual(data["capturedAt"], "2026-12-24T18:00:00Z")
        markets = data["events"][0]["bookmakers"][0]["markets"]
        self.assertEqual([m["key"] for m in markets], ["h2h", "player_points"])
        self.assertEqual(markets[1]["outcomes"][0]["point"], 23.5)

    def test_mismatched_prop_event_rejected(self):
        def fetch(key, path, markets):
            return {"id": "other"} if "/events/" in path else [fixture()]
        with self.assertRaises(ValueError):
            sample["collect"]("ignored", fetch, now, True)


if __name__ == "__main__":
    unittest.main()
