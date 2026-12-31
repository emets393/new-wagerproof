# Watchlist (iOS and Android)

Saved picks, kept on the device under the account that saved them. The bolt on Picks, Agents and Outliers opens one sheet with the upcoming picks, a combined estimate and a wager slider.

Code: `wagerproof-ios-native/Wagerproof/Features/Watchlist/`. `WatchlistPick.swift` holds the numbers and the shared text and imports only Foundation. `WatchlistSheet.swift` draws them.

Tests: `wagerproof-ios-native/scripts/test-watchlist.sh`. It needs no app build, simulator or network.

Android uses Material swipe actions, a modal sheet and the system share chooser. `features/watchlist/WatchlistStore.kt` keeps the saved selections and slider value in preferences scoped to the account. `core/stores` contains the pricing and ticket conversion rules in `homefeed/Watchlist.kt`. `WatchlistBody.kt` draws the sheet and `WatchlistCoverage.kt` decides which saved picks each book can fill. Run `./gradlew :core:stores:testDebugUnitTest --tests "*WatchlistTest"` from the Android project.

## Same-game tickets on Android

`SavedPick.sameGame` saves two to four legs from one game as a single item. `ParlayTicket.sameGameLegs` converts a Parlay God ticket and returns null if any leg cannot be stated exactly. NFL team legs are refused because their prices are assumed.

- Duplicate markets, opposite teams, alternate lines, invalid prices and legs from another game are refused.
- Each leg keeps its own price. There is no combined price, and a ticket never enters the estimate.
- A ticket with no posted start cannot be saved on game day and leaves the active list that day.
- `ParlayGodDetailSheet(saveTicket = …)` shows the save button. `Modifier.watchTap` adds double tap to save on other bets. `SavedPick.matchup` and `SavedPick.playerProp` build those picks.
- All five matchup pages save recommended plays and market sections on double tap (`Modifier.matchupSave`). NFL and MLB save Matchup Parlays as tickets. CFB saves its spread and total parlay with the book that posted both prices.

A saved prop opens its player page. Its checkbox controls the estimate.

## Android books and results

- Each book states how many counted picks it can fill. Partial coverage and a changed line or price both open a review dialog before the book opens. A missing selection never blocks the rest.
- A book that has not posted a price yet shows the pick as pending. A failed or slow price request can be retried.
- Started picks move to results. `SavedPick.outcome` grades them from `WatchlistResults`. An unknown final stays pending. A market or player it cannot match stays ungraded.
- The bolt art has three stages and is grey when nothing is saved.

## Estimate

- One pick per game counts. Same-game prices are never multiplied, because only a sportsbook can price that correlation.
- A pick with no price, or a posted prop with no side, never counts.
- "$25 to win $66.12" is profit. The wager is not included. It comes from the unrounded combined price, so it can differ by cents from the rounded odds beside it.
- Implied chance is one over the combined decimal price. It includes the sportsbook's margin and is not a WagerProof prediction. The slider does not change it.
- The slider stops at fixed amounts from $1 to $1,000 (`WatchlistWager.stops`). The amount is stored on the device as `watchlist.wager`.

## Sharing

The share button and Copy list use the same text (`WatchlistShare`): each bet, its price, matchup and day, then the combined odds, wager, profit and implied chance. Picks outside the estimate are listed separately. Started picks are left out. The text contains no account, agent or saved time.

## Sportsbook bet button

When at least one counted pick has a live betslip link, the footer shows a bet button for the user’s preferred launch book (DraftKings, FanDuel, Caesars, Fanatics). The button keeps that book’s name and, for a single pick, the book’s point and price. The button stays hidden until a pick is counted. Same-game tickets stay out of this handoff.

A smaller Liquid Glass chip sits to the right of the bet button and shows the selected book’s logo. Tap it to open the other launch books that can fill the same slip, each with its logo. Choosing one updates the bet button. The chip is omitted when only one of those books can fill the slip.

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
