from unittest import TestCase
from unittest.mock import patch, Mock
import requests
from watchlist_links import publish_halves


class WatchlistLinksTests(TestCase):
    @patch("watchlist_links.requests.post")
    def test_publish_is_scoped_and_failure_does_not_abort_next_event(self, post):
        ok = Mock()
        ok.json.return_value = 12
        post.side_effect = [requests.Timeout(), ok]
        events = [{"id": "gone"}, {"id": "next", "bookmakers": []}]
        self.assertEqual(publish_halves("https://example.org", {}, "cfb", events, "stamp"), 12)
        self.assertEqual(post.call_count, 2)
        request = post.call_args.kwargs["json"]
        self.assertEqual(request["p_event"], events[1])
        self.assertEqual(request["p_markets"], ["h2h_h1", "spreads_h1", "totals_h1"])
        self.assertEqual(request["p_stamp"], "stamp")
