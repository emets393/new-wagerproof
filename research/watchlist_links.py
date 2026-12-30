"""Publish first-half links from already paid football requests, after the price archive succeeds."""
import requests

HALF_MARKETS = ["h2h_h1", "spreads_h1", "totals_h1"]


def publish_halves(base, headers, sport, events, stamp):
    written = 0
    for event in events:
        try:
            response = requests.post(
                f"{base}/rpc/save_betslip_event",
                headers={**headers, "Prefer": "return=representation"},
                json={"p_sport": sport, "p_event": event, "p_markets": HALF_MARKETS, "p_stamp": stamp},
                timeout=8,
            )
            response.raise_for_status()
            written += int(response.json())
        except (requests.RequestException, TypeError, ValueError) as error:
            # A links outage must never fail a model snapshot or log vendor secrets.
            print(f"[watchlist] {sport} event skipped ({type(error).__name__})")
    print(f"[watchlist] {sport}: {written} first-half links from {len(events)} events")
    return written
