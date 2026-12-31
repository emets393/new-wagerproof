# Search (`/search`)

One search across games, player lines, agents and outliers. It replaces the old behavior where the Search tab opened Outliers.

With no query it shows recent searches and Explore tiles. With one, results appear by kind, and pills narrow to a single kind.

| Result | Opens |
|---|---|
| Game | That game's research, in the pane beside the list on desktop |
| Player line | That player's page on that market. Over and Under can be saved from the row |
| Agent | The agent's profile on `/agents` |
| Outlier | The trend sheet, with its line and matchup |

## How it works

- `useSearchData.ts` reads the same cached queries as Picks, Props, Agents and Outliers. It adds no endpoints, and a kind loads only when it is needed.
- `searchIndex.ts` does the matching. Every word must start a word in the result, `vs`, `at` and `@` are ignored, and accents don't matter.
- `useRecents.ts` keeps the last five searches in this browser.
- The URL holds everything: `q`, `scope`, `browse` (an Explore tile) and `open` (a pick id, see `../picks/pickId.ts`).

Access follows the destination pages. Free accounts can open the first two games of each league. Player lines and outliers need Premium, and agents' picks need Pro.
