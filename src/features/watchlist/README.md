# Watchlist (`/watchlist`)

Saved picks for one account, **kept in this browser only** (`localStorage`, `wagerproof:watchlist:v1:<userId>`). The native apps also keep theirs on the device, so nothing syncs between them.

## Rules

- `bet.ts` defines what makes two bets the same (`betId`) and what can't sit together (`conflictBetween`). Both sides of one question conflict, including a spread against the other side's moneyline. A new number on the same side replaces the old one. Every save, replace and remove can be undone.
- A saved pick keeps the line and price shown when it was saved. Later quotes never overwrite it.
- Picks on the same game sit together. Unticking a pick leaves it saved but out of the estimate and the slip.
- A pick moves to “Started or finished” when its game starts. `grade.ts` grades the saved number against the final-score tables. A missing score or stat stays "Awaiting result", never a loss. MLB props are not graded, because no box-score source is wired here.

## Same-game tickets

`ticket.ts` saves several picks from one game as **one** entry (`SavedPick.ticket`). One tap saves it, and one undo removes it. It is offered on the same-game card in game details (`games/detail/sections/SameGameParlaySection.tsx`) and on an agent's one-game parlay.

- Two to four priced legs from the same game, one line per question, and never both teams. A game today needs a known start time. Anything else can't be saved.
- Leg prices are kept as saved. A sportsbook prices a same-game ticket as a whole and we have no such quote, so tickets stay out of the estimate and the sportsbook review.
- A ticket doesn't conflict with single picks on the same game.
- One lost leg loses it. Otherwise it stays "Awaiting result" until every leg is known.
- A damaged ticket in storage is dropped on load instead of being shown as a single pick.

## Sportsbook review

The page is one screen: saved picks, and the estimate with its sportsbooks (beside the list from 1024px, under it on a phone). `?book=` selects a book. `/books` redirects here.

`reviewBook` compares every ticked pick with one book's current rows from `betslip_links_live`:

| Status | Meaning |
|---|---|
| Exact | Same line. A different price is still called out |
| Changed | The book only has another number |
| Omitted | Game started, or the book has no matching market |

If anything changed or is missing, opening the book first shows a dialog that lists what is left out and what moved. Changes also show on each row. Prices older than 90 minutes are flagged and refetched up to three times. When a book can't take the selections in one link, each opens separately. WagerProof never places a bet.
