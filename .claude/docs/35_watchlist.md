# Watchlist (iOS and Android)

Saved picks, kept on the device under the account that saved them. The bookmark on Picks and Agents opens one sheet with the upcoming picks, a combined estimate and a wager slider.

Code: `wagerproof-ios-native/Wagerproof/Features/Watchlist/`. `WatchlistPick.swift` holds the numbers and the shared text and imports only Foundation. `WatchlistSheet.swift` draws them.

Tests: `wagerproof-ios-native/scripts/test-watchlist.sh`. It needs no app build, simulator or network.

Android uses Material swipe actions, a modal sheet and the system share chooser. `features/watchlist/WatchlistStore.kt` keeps the saved selections and slider value in preferences scoped to the account. `core/stores` contains the pricing and ticket conversion rules in `homefeed/Watchlist.kt`. Run `./gradlew :core:stores:testDebugUnitTest --tests "*WatchlistTest"` from the Android project.

## Estimate

- One pick per game counts. Same-game prices are never multiplied, because only a sportsbook can price that correlation.
- A pick with no price, or a posted prop with no side, never counts.
- "$25 to win $66.12" is profit. The wager is not included. It comes from the unrounded combined price, so it can differ by cents from the rounded odds beside it.
- Implied chance is one over the combined decimal price. It includes the sportsbook's margin and is not a WagerProof prediction. The slider does not change it.
- The slider stops at fixed amounts from $1 to $1,000 (`WatchlistWager.stops`). The amount is stored on the device as `watchlist.wager`.

## Sharing

The share button and Copy list use the same text (`WatchlistShare`): each bet, its price, matchup and day, then the combined odds, wager, profit and implied chance. Picks outside the estimate are listed separately. Started picks are left out. The text contains no account, agent or saved time.

## Sportsbook handoff in iOS Debug builds

Open Watchlist and tap the hammer to try two upcoming home moneylines without changing saved picks. With at least two counted picks, tap **Review in a sportsbook (test)** to inspect those picks instead. The sheet uses DraftKings by default unless FanDuel is the only one of those two in the user’s preferences. Switch books to compare prices.

- The sample is a snapshot. It expires after 12 hours. The hammer needs two games at least ten minutes away.
- Every counted pick must match the sport, teams, game, market, side, player when applicable and exact line. A changed price is highlighted. An ambiguous or missing selection, started game, duplicate game or stale capture blocks the entire link.
- The only outgoing data is the selected book’s identifiers. The user chooses whether to open the link. WagerProof never sends a stake or places a bet. A successful iOS open only confirms that iOS accepted the URL. Verify every leg in the sportsbook.
- The existing odds tables omit sportsbook IDs. A snapshot explicitly marked `"pricesOnly": true` supports price comparison and always blocks links. No WagerProof or provider event ID substitutes for a book selection.
- [The Odds API](https://the-odds-api.com/liveapi/guides/v4/index.html) can supply selection links and IDs through `includeLinks` and `includeSids`. The multi-leg URL formats are experimental. Compare **Copy link for testing** with the Open button when checking whether FanDuel accepts escaped brackets.

### Refreshing the test data

From `wagerproof-ios-native`, run `python3 scripts/watchlist-book-sample.py --props /tmp/WatchlistBookSample.json` with `ODDS_API_KEY` supplied privately in the environment or via `--key-file`. It fetches NBA and NFL moneylines, spreads and totals, plus one player market for one event per league with `--props`. It uses provider quota. Keep the file outside the repository.

Pass `WP_BOOK_SAMPLE_PATH=/tmp/WatchlistBookSample.json` to a Debug build. Alternatively copy the file as `Library/Caches/WatchlistBookSample.json` in the development app’s data container and relaunch. The app reads the newer capture at launch. Release builds omit the handoff and the bundled sample. There is no automatic refresh or production service.

Run `bash scripts/test-watchlist-handoff.sh`, `bash scripts/test-watchlist.sh` and `python3 scripts/test-watchlist-book-sample.py` for offline checks. Only a physical device with the book installed and a fresh capture can confirm a prefilled slip.
