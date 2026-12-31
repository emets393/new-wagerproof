# Picks (`/picks`)

One list of upcoming bets across every in-season sport: model sides, player props and the viewer's agents' open tickets. The same bet from several sources is one row.

## How a row is made

`usePicksFeed` loads each source on its own (game feeds, NBA/NFL props, agent tickets), then `buildPicks` merges them and `withPrices` adds live odds.

- **Game picks** come from the same per-sport adapters as `/games`. At most one side of each market. Weak edges, started and postponed games, and a published side that contradicts its own number are left out.
- **Props** need a published signal or a trend of at least 70% over five or more games.
- **Agent tickets** attach to the exact bet they took (`agents`). A ticket on the same side at another number stays on that number and shows as `moved`. Halves, team totals and unreadable tickets keep the agent's own words and can't be saved.
- **Prices** come from `betslip_links_live` for the exact line only. A better price on another number is a different bet.

A percentage appears only when the model publishes a probability for that market. Otherwise the row shows the gap to the line, or recent hits for a prop.

## Files

| File | Purpose |
|---|---|
| `buildPicks.ts` | Pure merge, ticket parsing and pricing |
| `filterPicks.ts` | Tabs, search, matchup, sort, "For you" ranking, the two free picks |
| `picksData.ts` | Props, agent tickets and book rows from Supabase |
| `usePicksFeed.ts` | Queries and entitlements. Also used by `/agents` for "moved" status |
| `usePicksUrl.ts` | Filters and the open pick live in the URL |
| `pickId.ts` | Reads the game, player and market back out of a pick id, so a link works on any screen |
| `MatchupsList.tsx`, `MatchupRow.tsx` | The matchups view: every game with its lines and consensus |
| `PicksPage.tsx`, `PickRow.tsx` | The page. A pick opens the game's or player's own research (`src/features/research/`): beside the list on desktop, full screen on a phone |

Tapping the agent heads on a row opens `AgentsPopover`: each agent's record, confidence and reasoning. Agents that took another number are listed apart and never counted as agreeing.

The look copies the iOS app (large title, glass search field, filter pills, open rows, bottom tab bar). It lives in `src/components/surface/` and is shared with Search, Agents, Watchlist, Games, Props and Outliers: `surface.css` holds the `.wps-*` styles and light/dark tokens, `SurfaceHeader`, `FeedControls` and `PhoneTabBar` the page frame, `TeamPair`, `MarketMark` and `AgentBits` the row pieces. Change the look there, not per page.

On a desktop, sorting and filters open as dropdowns (`Sheet` with `menu`). On a phone they open as a bottom sheet.

On touch screens, swiping a row left saves or removes it. With a mouse, a save button appears on hover.

## Access

The route is `allowFreemium`. Free accounts see the same two unlocked picks however they filter, and locked rows never contain the real pick. Props need Premium and agent tickets need Pro, matching `/props` and `/agents`.

Saving picks: [Watchlist](../watchlist/README.md). Trying it without an account: [fixture demo](../../dev/appDemo/README.md).
