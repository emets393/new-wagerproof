# Player props

The props feeds (MLB, NFL, NBA) and the player pages they open.

## Player pages

All three sports share one page so they look and behave the same. Each sport's
screen only maps its own feed into the shared parts in `detail/`.

| Entry point | Opens on | Access gate |
|---|---|---|
| `PlayerPropDetailScreen(selection, initialLine, onBack)` (MLB) | `selection.preferredMarket`, at `initialLine` if that line is posted | Own gate (Premium) |
| `NflPropDetailScreen(selection, initialLine, onBack)` | `selection.preferredMarket`, even if only the served player page has it | Own gate (Premium) |
| `NbaPropDetailScreen(row, rows, defs, onMarket, initialLine, onBack)` | the market of `row` | Own gate (Premium) |

| Shared part | Job |
|---|---|
| `PropDetailPage.kt` | Header, compact bar, one card per market, and the market index that follows the scroll. `PropDetailFrame` keeps Back usable over a locked preview |
| `PropMarketCard.kt` | One market: offer, last ten games, and the analysis sheet |
| `PropPrices.kt` | Price tiles; double-tap saves to the Watchlist |
| `PropLineScrubber.kt` | The line slider |
| `PropMarketIndex.kt` | Short labels and scroll-tracking rules (unit tested) |

## Rules worth keeping

- **A price belongs to one exact line.** `PropLineScale` (core/models) and
  `nbaBestQuote` never match a nearby line. Moving the slider to a line nobody
  posts shows "What if" with no price, and that line cannot be saved.
- **Pushes count for neither side** on the card and its hit rate.
- **Moving the slider regrades the last ten games, not the research.** Only MLB
  can recompute its splits at another posted line. NFL and NBA analysis stays on
  the published line, and the sheet title says which line it describes.
- iOS has the same page in `Features/Props`. Change both together.
