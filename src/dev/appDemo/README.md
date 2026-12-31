# Fixture demo (development only)

Runs the real signed-in pages with invented data. No account is needed and nothing reaches a live service.

**Open `/app-demo.html` on the Vite dev server**, for example `http://localhost:5186/app-demo.html`. Routes sit after the hash: `#/picks`, `#/agents`, `#/search`, `#/watchlist`, `#/games?sport=nba`, `#/props?sport=nba`, `#/today-in-sports`, `#/agents/create`.

The yellow "Fixture data" control switches between Pro and Free, signs out and in, and resets the data.

## How it works

- `installBackend.ts` is imported first. It swaps `fetch` and `localStorage` before the Supabase clients load, so the app's own queries run against `fixtures.ts` through a small PostgREST stand-in (`fakeSupabase.ts`, `backend.ts`).
- Storage is separate from the real app on the same origin and lasts for the browser tab.
- `DemoApp.tsx` mounts `AppRoutes` from `src/App.tsx` with stand-in auth and plan contexts.
- A content security policy in `app-demo.html` also blocks requests to other hosts. Team logos and fonts still load from their CDNs.
- Links to other sites, including sportsbooks, stop with a notice.
- Creating, editing, following and running agents all work on the fixture rows. A run takes about nine seconds and adds one pick.

Vite builds only `index.html`, so none of this is in the production bundle.

## Limits

The pages above have fixtures. Other pages open but are mostly empty, and MLB has none. Head-to-head history has no fixtures, and the NFL one logs "Failed to load historical data". Polymarket prices cover one NBA and one NFL game. Sports outside their season stay hidden, as in the app, so the NFL and basketball picks appear from November to mid-February.
