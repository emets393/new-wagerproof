# WagerProof - Claude Context File

> Last verified against code: 2026-07-25. Route, flag, and file-path claims below were
> checked against `src/App.tsx`, `supabase/functions/`, and the native app trees on that date.

## Project Overview

WagerProof is a professional-grade sports betting analytics and predictions platform that provides data-driven insights for sports bettors. The app delivers predictive models, betting line analysis, live scoring, and AI-powered analysis across multiple sports leagues.

## Core Value Proposition

- Data-driven sports betting predictions using machine learning models
- Model-generated probabilities for betting outcomes (spread, moneyline, totals)
- Line movement and public betting sentiment analysis
- AI agent picks and community insights
- Multi-sport coverage: NFL, College Football (CFB), NBA, College Basketball (NCAAB), MLB

## The Four Codebases — READ THIS FIRST

There are four app codebases in this repo. Three ship; one is being phased out. Work on the
wrong one is wasted work, so confirm your target before starting.

| Codebase | Status | Stack | Ships via |
|---|---|---|---|
| `src/` | **SHIPPING** — web | React 18.3 + Vite | Netlify → wagerproof.bet |
| `wagerproof-ios-native/` | **SHIPPING** — iOS (3.6.1) | SwiftUI | Xcode Cloud on push to `main` |
| `wagerproof-android-native/` | **SHIPPING** — Android (3.6.0 / versionCode 94) | Kotlin / Compose | `.github/workflows/android-release.yml` → Play |
| `wagerproof-mobile/` | **DEPRECATED — phasing out** | React Native + Expo | nothing; no CI path |

### `wagerproof-mobile/` is deprecated

The React Native app is being retired in favor of the two native apps. It is frozen as a
release target — `app.json` still declares version 3.5.6 / buildNumber 40 and has not been
touched since 2026-06-09, while iOS shipped 3.6.0 and Android moved to versionCode 94. It
claims the same bundle id (`com.wagerproof.mobile`) as the native apps, so it *cannot* ship
alongside them.

**Do not add new features to `wagerproof-mobile/`.** New mobile work goes to
`wagerproof-ios-native/` and `wagerproof-android-native/`. Touch the RN tree only for
bug fixes that matter to users still on an old build, or for deletions as the phase-out
proceeds. It already lags badly: 21-step v1 onboarding vs iOS's 25-step v2, RevenueCat's
stock paywall vs the custom SwiftUI one, and no Parlay God or Systems implementation at all.

The RN app is also the **only remaining caller of the V2 agent-generation engine**
(`wagerproof-mobile/services/agentPicksService.ts`). When it goes, V1 and V2 can go with it.

## Tech Stack

### Web (`src/`)
- **Framework**: React 18.3 + Vite
- **Styling**: Tailwind CSS, shadcn-ui components
- **Routing**: React Router DOM v6
- **State**: React Query (TanStack Query), React Context
- **UI**: Radix UI primitives, Recharts for visualization

### iOS native (`wagerproof-ios-native/`)
- **Framework**: SwiftUI, iOS 26+ (Liquid Glass design language)
- **Shared code**: `WagerproofKit/` SPM package — Models, Services, Stores, Design, SharedKit
- **Project file**: `project.yml` is the source of truth. The `.pbxproj` is GENERATED —
  run `xcodegen generate` after adding files; never hand-edit or `git checkout` the pbxproj.

### Android native (`wagerproof-android-native/`)
- **Framework**: Kotlin + Jetpack Compose
- **Structure**: `core/` (models, services, stores, design) + `features/`
- **Parity tracking**: `wagerproof-android-native/docs/PARITY.md`

### Backend & Services
- **Database**: Supabase (PostgreSQL) — two instances, see Data Architecture below
- **Auth**: Supabase Authentication + Google Sign-In
- **Subscriptions**: RevenueCat
- **Payments**: Stripe
- **Analytics**: Mixpanel
- **Agent pick generation**: Trigger.dev worker in `agents-v3/`
- **MCP connector**: `wagerproof-mcp/` (Cloudflare Worker) + `wagerproof-tool-core/`

## Project Structure

### Web App (`/src`)
```
src/
├── pages/              # Route pages (Agents.tsx, Scoreboard.tsx, admin/, support/)
├── features/           # Split-view feature modules — each has its own README
│   ├── games/          # Unified /games split view (all 5 sports)
│   │   ├── api/        # Per-sport data adapters (fetch+merge, ex-page logic)
│   │   ├── hooks/      # useGamesFeed, useGamesUrlState...
│   │   ├── components/ # Feed panel, sport picker, game list cards
│   │   └── detail/     # Detail pane + per-sport widget sections
│   ├── picks/          # /picks unified feed (models + props + agent tickets)
│   ├── search/         # /search: games, player lines, agents, outliers
│   ├── research/       # Game or player research pane opened from Picks and Search
│   ├── agentSwarm/     # Agent Swarm banner on your own agent's profile
│   ├── watchlist/      # /watchlist with inline sportsbook review; browser-local
│   ├── analysis/       # /historical-trends workbench + saved Systems
│   ├── trendsToday/    # /todays-trends
│   ├── mlbTools/       # /mlb/f5-splits, /mlb/pitcher-matchups, regression report
│   ├── outliers/       # Outliers board
│   └── parlayGod/      # Parlay God engine surfaces
├── components/         # React components
│   ├── ui/            # shadcn-ui primitives
│   ├── ios/           # iOS-style primitives (GlassCard, FilterPill, shimmer...)
│   ├── surface/       # iOS look shared by the signed-in list pages (`.wps-*`)
│   ├── layout/        # SplitViewLayout (master/detail shell)
│   ├── agents/        # Agent components (+ split/ for the split view)
│   └── PolymarketWidget, etc.
├── api/               # API route helpers
├── data/              # Static/mock data sets
├── services/          # API clients
├── contexts/          # React Context (Auth, Theme, RevenueCat)
├── hooks/             # Custom React hooks
├── integrations/      # Supabase clients (main + college-football)
├── utils/             # Helper functions
├── types/             # TypeScript interfaces
├── dev/appDemo/       # DEV-only fixture demo at /app-demo.html (never built)
└── __tests__/         # Vitest tests
```

### iOS native (`/wagerproof-ios-native`)
```
wagerproof-ios-native/
├── Wagerproof/
│   ├── Features/          # Games, Agents, Outliers, Props, Search, Onboarding, Paywall...
│   └── Info.plist         # version strings
├── WagerproofKit/         # SPM package: Models, Services, Stores, Design, SharedKit
├── WagerProofWidgetExtension/  # TopOutliersWidget, AgentMonitorWidget
├── ci_scripts/            # Xcode Cloud hooks (ci_post_clone.sh runs xcodegen)
└── project.yml            # XcodeGen source of truth
```

## Key Features

### 1. Game Predictions (`/games`)
- Machine learning models generate win/spread/total probabilities
- Compare model odds vs Vegas lines to find value
- Weather data integration for outdoor games
- ONE unified iOS-style split-view page for all 5 sports (`/games?sport=nfl|cfb|nba|ncaab|mlb&game=<id>`): left = feed list (sport picker, search, sort), right = detail pane (per-sport widget sections in `src/features/games/detail/sections/`)
- Legacy routes `/nfl`, `/college-football`, `/nba`, `/ncaab`, `/mlb` redirect into `/games`
- The per-game MLB tools (`/mlb/f5-splits`, `/mlb/pitcher-matchups`) are themselves split views under `src/features/mlbTools/` — see that folder's README

### 2. Historical Trends (`/historical-trends`) and Today's Trends (`/todays-trends`)
- `/historical-trends` — the trends workbench (`src/features/analysis/`): filter taxonomy, as-of aggregation, saved "Systems" with a leaderboard
- `/todays-trends` — today's slate through the same filter engine (`src/features/trendsToday/`)
- The old per-sport analytics routes (`/nfl-analytics`, `/cfb-analytics`, `/mlb-analytics`) and per-sport betting-trends pages now redirect here via `LegacyTrendsRedirect` / `LegacyTodaysTrendsRedirect`
- **Documentation**: `.claude/docs/trends-systems/`

### 3. Live Scores (`/scoreboard`)
- Real-time game updates via ESPN/Sports API
- Live score tracking with prediction overlays

### 4. Editor's Picks (Retired)
- Human-curated picks with a win/loss stats dashboard, previously at `/editors-picks`.
- **Retired** — replaced functionally by AI Agents (§6), which track performance the same way (W-L-P, +/- units) but are AI-generated and user-configurable.
- Removed from the web route/nav and from the iOS native app's side menu. `EditorsPicks.tsx` and `ValueFindsSection.tsx` remain on disk on web as dead code (not yet deleted); iOS native's equivalent files were deleted outright. The RN app still routes a `picks.tsx` tab — it dies with the RN phase-out.
- **Still live, do not delete**: `EditorPickCard.tsx` (used by the routed `/free-picks` page) and `ValueFindEditorCard.tsx` (used by the admin-only `AIValueFindsPreview` on `/admin/ai-settings`).
- The `editors_picks` Supabase table and WagerBot's `get_editor_picks` chat tool remain queryable for historical/AI-chat purposes only.

### 5. WagerBot
- Agentic AI chat powered by a Supabase Edge Function + OpenAI Responses API (gpt-4o)
- 11 custom data tools (predictions, odds, Polymarket, editor picks, `present_analysis`) + built-in web search
- SSE streaming with real-time tool execution status; ContentBlock message model with thread persistence
- **No web UI.** `/wagerbot-chat` redirects to `/account`; `src/pages/WagerBotChat.tsx` is unrouted dead code. WagerBot ships in the native apps only.
- A parallel multi-provider edge function (`wagerbot-agent`, OpenAI + DeepSeek) exists alongside the live `wagerbot-chat`
- **Documentation**: `.claude/docs/02_chat_wagerbot.md`

### 6. AI Agents
- **Premium Feature**: Free users get 1 active agent; Pro users can create up to 30 AI-powered "Virtual Picks Experts" with up to 10 active at once; admins are unlimited
- Personalized betting agents with 50+ tunable parameters
- On-demand pick generation based on agent personality; automated performance tracking (W-L-P, +/- units); public leaderboard for shared agents
- Web: `/agents` is an iOS-style split view (left: My agents / Top agents / Following / Top picks; right: unified detail pane in `src/components/agents/split/`). The profile has Picks / Performance / Activity tabs, and `?ticket=<id>` opens one ticket. Faces are `AgentHead` (8 shapes, `avatar_profiles.sprite_index`). The headline record is all-time with a letter grade (`src/utils/agentGrade.ts`); 7/30/90 day records are counted from graded tickets by `useAgentRecords`. Legacy `/agents/:id` + `/agents/public/:id` redirect to `/agents?selected=<id>`; Create (iOS's 8 steps) and Settings remain separate pages built from `creation/fields.tsx` + `creation/sections.tsx`
- **Generation engine**: see the next section — this is the most confusing part of the codebase
- **Documentation**: `.claude/docs/agents/` — but note the accuracy warnings there

### 7. Parlay God
- 100%-streak parlay engine, Pro-gated, multi-sport (MLB + NFL team legs)
- Surfaces: Outliers rail, Search, Props Cheats, MLB/NFL matchup widgets
- **Documentation**: `.claude/docs/16_parlay_god.md`. iOS and web (`src/features/parlayGod/README.md`) — no Android or RN port yet.

### 8. Widget Headline Summaries
- One bold plain-language sentence at the top of each game-detail widget, answering
  that card's question ("Model lays points with DEN -4.5 — its own line is -8.2")
- **Deterministic**, computed client-side by pure formatters in
  `src/features/games/detail/headlines/`. Each takes values the component has
  ALREADY derived and rendered, so a headline cannot contradict the numbers under
  it. Returns `string | null`; `null` = no headline, which is a normal outcome
- **The LLM pipeline is DEPRECATED** — a writer LLM → gate → LLM judge job
  (`daily-widget-summaries` in `agents-v3/`) writing `ai_completions.headline_text`.
  It kept getting side attribution backwards (calling a −3.3 home edge "+3.3 for
  the home team"), which QC did not reliably catch. Code and schedule are still on
  disk; do not build on them
- **No LLM read remains.** `getGameHeadlines()` and the `headlines` prop are
  deleted; `useAiCompletions` now fetches completion bodies only
- **NFL has no model fair line.** `nfl_predictions_epa` is a CLASSIFIER (cover /
  OU probabilities only) with no `model_fair_*` or `pred_*_score` columns, so
  `home_spread_diff` / `over_line_diff` are permanently null for NFL and its
  headlines quote confidence rather than a model-vs-Vegas gap. Do NOT try to fix
  this by widening the `.select()` in `api/nflGames.ts` — the columns don't exist
- **Web + iOS.** iOS renders headlines across all five detail sheets (33 `headline:`
  call sites); the Android port is in progress as part of the parity push
- **Documentation**: `.claude/docs/17_widget_headlines.md`, and
  `src/features/games/detail/headlines/README.md` for how to add one

### 9. Agent Consensus on game cards
- A row on each `/games` feed card showing what the public AI agents bet, plus a
  green **CONSENSUS** chip on the rare games where they strongly agree
- The flag keys off AGREEMENT, not participation: "any agent bet this" fires on
  96% of a slate because agents bet nearly everything. The calibrated rule
  (`≥max(8, 8% of the day) on one side AND ≥55% agreement`) fires on ~21%
- **The cards state a VERDICT and hide the mechanism** (Consensus / Lean / Split /
  Too few). They used to print "flag needs 13" — one of the two gates — so a card
  could show 18 ≥ 13 and still not flag, contradicting itself. Never render
  `threshold`. The detail bar is three segments (leader · runner-up · other) with
  a slate rank, not a fill with a threshold tick
- **Prod drifts from the migration history**: on 2026-08-15 the deployed RPC was
  still the 20260726 original (no `market_agents` / `market_label`). Call the RPC
  before assuming a column exists
- Served by the `get_game_agent_consensus` RPC — **SECURITY DEFINER**, because
  `avatar_picks` is RLS-gated and the anon key sees ZERO rows. Picks live in MAIN
  and the feed in CFB, so there is no SQL join: clients merge by `game_id` lookup,
  and it must be a LEFT join (picks exist before predictions populate)
- **Shipped on web, iOS, and Android.** MLB is the only sport exercising it today (others offseason).
  The feed-card strip is on all three; the game-detail widget is web + iOS only;
  the Outliers matchup-tile row is web only
- **Documentation**: `.claude/docs/18_agent_consensus.md`

### 10. MCP Connector (`/connect-ai`)
- Public read-only MCP server (`wagerproof-mcp/`, Cloudflare Worker) sharing tool logic with `wagerproof-tool-core/`
- Users connect it from `/connect-ai` on web or Settings in iOS native
- Deployed at a `*.workers.dev` subdomain (the `mcp.wagerproof.bet` custom domain is not yet live)
- Consent page offers **Google, Apple, and email** sign-in (`GOOGLE_ENABLED` /
  `APPLE_ENABLED` / `EMAIL_ENABLED` vars). Copy is deliberately provider-neutral
  ("your AI provider"), never "Claude" — the connector also serves ChatGPT et al.
- **Apple web sign-in needs a client-secret JWT that expires every 6 months** and
  fails silently because native iOS Apple sign-in uses a different mechanism with
  no secret. Symptom: `Unable to exchange external code`. See the
  `apple-web-signin-secret` skill and `.claude/docs/06_auth_seo_deploy.md`
- The Supabase redirect allowlist glob-matches the WHOLE `redirect_to` and falls
  back to Site URL on mismatch, so the consent page keeps its `ls` handle in
  localStorage, not a query param — don't "tidy" it back into the URL

### 10. Meta Attribution
- Acquisition funnel reported to Meta Ads: install, CompleteRegistration, ViewContent
  (paywall), InitiateCheckout, StartTrial/Subscribe — on iOS native, Android native, and web
- iOS fires through `MetaAnalyticsService` + `PaywallConversionTracker` (never inline in a
  paywall view — the tracker dedupes by order id and covers all 8 paywall surfaces);
  Android mirrors both files
- **Android sent Meta nothing from launch until 2026-08-13**: the SDK credentials were
  build-time injected and nothing injected them, so the app id compiled to `""` and every
  event no-oped. They are committed defaults now, and
  `wagerproof-android-native/scripts/verify-meta-attribution.sh` fails any release
  artifact missing the app id (both Android workflows + `/build-android` run it)
- Web uses the browser pixel (`src/lib/metaPixel.ts`) for top-of-funnel only
- **`Subscribe`/`StartTrial` are sent server-side by RevenueCat's Facebook integration.
  This repo sends NO purchase conversion to Meta from the webhook or the browser — a second
  sender has no shared `event_id` and would double-count every subscription**
- **Documentation**: `.claude/docs/18_meta_attribution.md`

### 11. Picks Expiry Hold (iOS native only)
- A 3-hour clock on the picks a new user's agent just generated: an amber
  countdown pill on `CustomPaywallView`, plus a **Live Activity** (Lock Screen +
  Dynamic Island) started the moment they leave the paywall without subscribing
- One window persisted in the App Group drives both surfaces. The clock is
  `Text(timerInterval:)` on both sides, so the Live Activity is **never updated
  after it starts** — no push channel, no background runtime, no update budget
- `PicksExpiryAttributes` MUST stay in `WagerproofModels`: ActivityKit matches a
  running activity to its renderer by attributes type, and a duplicated local
  copy in either target compiles fine and then silently never renders
- Explicit leave-without-buying paths funnel through
  `PostOnboardingPaywall.dismissWithoutPurchase(_:)`; minimizing starts the
  activity from the foreground-capable `.inactive` transition. Purchase ends it
- Note the post-onboarding gate ships HARD (`paywall_close_enabled` defaults
  false), so in production the activity mostly starts from the
  plans-unavailable escape and soft-mode builds until that metadata is flipped
- **Documentation**: `.claude/docs/19_picks_expiry_hold.md`

### 12. Admin Push Broadcasts (`/admin/push-notifications`)
- Admins compose a title/body, pick a deep link (`feed` / `agents` / `outliers`), filter by platform and Pro/free, test-send to their own devices, then blast or schedule
- Backend: `push_broadcasts` + `push_broadcast_recipients` (leased, resumable). Transport is `supabase/functions/shared/pushTransport.ts`
- iOS captures the APNs device token in `Wagerproof/App/AppDelegate.swift` and writes `apns_env` on upsert. Debug = sandbox, Release/TestFlight = production.
- Kill switch: `SELECT public.cancel_push_broadcast('<id>')`
- **Documentation**: `.claude/docs/agents/11_PUSH_NOTIFICATIONS.md`

### 13. Picks, Search and Watchlist (web)
- `/picks` merges model sides, player props and the viewer's agents' open tickets into one list. Agents stay on the number they actually took
- `/watchlist` keeps saved picks in `localStorage` per account. It does not sync with the native apps
- A same-game ticket (game details for NBA, CFB, NFL, or an agent's one-game parlay) saves as one Watchlist entry with one undo. It stays out of the estimate and sportsbook review, because no book quote exists for it
- The Watchlist compares saved picks with each launch book and confirms before opening one with changed or missing selections. `/books` redirects there
- `/search` finds games, player lines, agents and outliers and opens each at its own page
- Tapping a pick opens the game's or player's research directly. Saves are shared by every screen that shows a line
- Desktop shows detail in the pane beside a list and uses dropdowns. Bottom sheets and nested ticket cards are for phones only
- All are `allowFreemium`; free accounts get two unlocked picks. The signed-in default route is unchanged
- Try them without an account at `/app-demo.html` on the dev server (fixtures only, not built for production)
- **Documentation**: `src/features/picks/README.md`, `src/features/watchlist/README.md`, `src/features/search/README.md`, `src/dev/appDemo/README.md`

### Disabled / flagged-off surfaces
These exist in code but are switched off. Do not describe them as features:
- **Bet Slip Grader** (`/bet-slip-grader`) — `ENABLE_BET_SLIP_GRADER = false` (`src/App.tsx:78`), renders `<AccessDenied />`
- **Community Voting** (`/community-voting`) — `ENABLE_COMMUNITY_PICKS = false` (`src/App.tsx:77`), renders `<AccessDenied />`
- **Teaser Sharpness Tool** — no route, no page. Only a `LearnTeaserTool` lesson inside `src/pages/LearnWagerProof.tsx`.
- **Today in Sports** (`/today-in-sports`, `/admin/today-in-sports`) — **DEPRECATED 2026-08-06**.
  The routes still render and the edge function still deploys, but
  `generate-today-in-sports-completion` has produced nothing since 2025-11-20 and no
  cron calls it. The pages read cached rows from `today_in_sports_completions`, so they
  show nine-month-old content. Do not migrate its model or wire a schedule to it —
  retire the routes, then delete the function.

## Agent Pick Generation — which engine actually runs

Four generations of the engine exist in the repo. Get this right before touching generation code.

| Engine | Location | Status |
|---|---|---|
| **V3 / Trigger.dev** | `agents-v3/trigger/generateV3Picks.ts` (task `generate-v3-picks`) | **CANONICAL** — what web + iOS native call |
| V3 edge mirror | `supabase/functions/process-agent-generation-job-v3/` | Diverged fork of `agents-v3/src/loop/` — same module names, different code. **LIVE, not orphaned** (pg_cron dispatches it every minute) but it claims only legacy `engine_version='v3'` rows, of which none are currently enqueued. ALL `v3_trigger` runs — auto AND manual — execute on Trigger.dev; auto runs just leave `trigger_run_id` NULL, so a NULL there does NOT mean this mirror ran it (verified 2026-08-26 via the caller's `node` user-agent in edge logs) |
| V2 queue | `process-agent-generation-job-v2` + `request-avatar-picks-generation-v2` | Legacy; only the deprecated RN app calls it |
| V1 | `supabase/functions/generate-avatar-picks/` | Dead — only a test script calls it |

- Web entry: `src/services/agentPicksService.ts` → edge fn `trigger-v3-run` → Trigger.dev
- iOS entry: `WagerproofKit/Sources/WagerproofServices/AgentPicksService.swift`
- Run status is polled through the `trigger-run-status` edge proxy (uses the SECRET key).
  Do NOT fetch `api.trigger.dev` directly from a client — hand-rolled public tokens 401.
- `agents-v3` must run `runtime: "node-22"` in `trigger.config.ts` — supabase-js ≥2.108 throws
  at `createClient` on Node 21 and this took prod down once.
- **The edge mirror is NOT unreferenced.** pg_cron `v3-dispatch-workers` runs
  `dispatch_generation_workers_v3(5)` EVERY MINUTE and pg_net POSTs that edge function;
  `v3-circuit-daily-reset` re-arms its breaker daily. Both verified active in prod
  `cron.job` on 2026-08-06. Treating it as dead is how it sat broken for four days
  (108 runs, 0 successes, 2026-08-02 → 08-06) with nobody paged: auto-gen failures land
  in the ledger silently. Check `agent_generation_runs` by `engine_version` before
  concluding any engine is idle.
- **Two wires, one routing decision.** `resolveProvider()` in
  `agents-v3/src/loop/runV3Generation.ts`: `deepseek*` → `/v1/chat/completions`,
  everything else → `/v1/responses`. Only the Trigger.dev engine has this — the edge
  mirror and V2 are still chat/completions-only, which is why the model remap is scoped
  by `engine_version` (`20260806143000`).
- **Default model is OpenAI `gpt-5.6-luna`**, reasoning effort from `V3_REASONING_EFFORT`
  (currently `high`; code default `xhigh`). Pin the FULL id — bare `gpt-5.6` routes to Sol.
  Luna **refuses function tools alongside any non-"none" reasoning effort on
  /v1/chat/completions** (HTTP 400) — that combination only works on `/v1/responses`.
  Do not "fix" a 400 there by pinning effort to `none`: it silences the error and takes
  the reasoning with it (measured: output tokens 5,540 → 655, turns 23 → 9, zero-pick
  runs 46% → 72%). The ledger's `model_name` wins over every code constant.
- **`agent_generation_runs.model_name` is rewritten on INSERT** by
  `hotfix_remap_deepseek_model_on_insert` — NULL/`deepseek*` become `gpt-5.6-luna` for
  `v3_trigger` and `gpt-4.1-mini` for every other engine. Both shipping native clients
  still send an explicit `deepseek-v4-flash`, so this trigger is load-bearing; dropping
  it sends them back to the DeepSeek account that 402'd in July.
- Migration history is out of sync with prod: `select_due_auto_avatars_v3_trigger` is called
  by `dailyAutoGenV3.ts` but exists in no migration file.

## Data Sources & APIs

### Sports Data
- **Predictions Database**: Supabase tables with model-generated predictions
- **Live Scores**: `liveScoresService.ts` - ESPN/Sports API integration
- **Weather**: Weather service for game conditions

### Betting Data
- **The Odds API** (`theOddsApi.ts`): Real-time odds from US sportsbooks
- **Polymarket** (`polymarketService.ts`): Blockchain prediction market odds
- **Public Betting Splits**: Money/percentage on each side

### AI Services
- **AI Completions** (`aiCompletionService.ts`): Game analysis and insights
- **Value Finds**: AI-identified high-value betting opportunities (admin-only surface)

## Key Service Files

| File | Purpose |
|------|---------|
| `src/services/polymarketService.ts` | Polymarket API integration |
| `src/services/liveScoresService.ts` | Live game scores |
| `src/services/theOddsApi.ts` | Sportsbook odds and betslip links |
| `src/services/aiCompletionService.ts` | AI-generated analysis |
| `src/services/agentPicksService.ts` | Agent pick generation (V3 entry point) |
| `src/integrations/supabase/client.ts` | Main Supabase client |
| `src/integrations/supabase/college-football-client.ts` | CFB Supabase client (all sports predictions) |

## Data Architecture

### Supabase Instances
- **Main** (`gnjrklxotmbvnxbnnqgq`): Auth, user data, agents, AI completions, Polymarket cache
- **CFB** (`jpxnjuwglavsjbgbasnl`): ALL sports predictions data (NFL, CFB, NBA, NCAAB, MLB)
- Edge functions reach sports data via the `CFB_SUPABASE_URL` secret; the web app uses
  `VITE_CFB_SUPABASE_URL`. **Both must be set or the app cannot load predictions.**

### Data Tables by Sport
| Sport | Input Table | Predictions Table |
|-------|-------------|-------------------|
| NFL | `v_input_values_with_epa` | `nfl_predictions_epa` |
| CFB | `cfb_slate_games` (+ `_flags`/`_picks`; clients read the `cfb_slate_feed` view, which hides played games) | same — model output IS the slate row |
| NBA | `nba_input_values_view` (today + tomorrow) | `nba_model_preds` (originator spread + total, one row per market; `nba_predictions.home_win_prob` = Φ(originator margin / 14.2), written by the same nightly; the old xgboost model is deleted) + `nba_slate_flags` / `nba_signal_defs` for signals; first-half markets in `nba_model_preds_h1` — contract `.claude/docs/24_nba_first_half.md`; every signal def carries back-test + current-season record columns — `.claude/docs/26_nba_signal_lifecycle.md` |
| NBA props | `nba_player_props` (+ `_current` view) | `nba_slate_props` board + `nba_prop_defs` — contract in `.claude/docs/23_nba_player_props.md`; backend in cfb_automation, frontend pending |
| NCAAB | `v_cbb_input_values` | `ncaab_model_preds` (originator spread + total per game, `tier = bet` inside the 1.5–4 band) + `ncaab_predictions` (apps' moneyline surface, every column derived from the originator) + `ncaab_slate_flags` / `ncaab_signal_defs` for signals (doc 27) |
| MLB | Statcast pregame tables | `mlb_training_snapshots` + model predictions |

**The old CFB system is DEAD (owner call 2026-08-31).** `cfb_live_weekly_inputs` and
`cfb_api_predictions` are permanently empty: their writer (`cfb_model.py` in
cfb_automation) is deleted and every shipping surface (web, iOS, Android, V3 agents)
reads the `cfb_slate_*` tables. The empty tables are intentionally KEPT so old RN
builds degrade to an empty feed instead of erroring — do not repopulate or query them.

### Data Availability (matters for AI Agents)
- **NFL/CFB**: Model predictions, weather, public betting labels — NO team ratings, NO trends
- **NBA**: Richest data — team ratings, L3/L5 trends, streaks, ATS%, luck, consistency. Model spread/total come from the
  originator models in `cfb_automation/scripts/cfb/nba_model/` (2026-10-13); `nba_predictions.model_fair_*` is dead (zero
  correlation with results) and is no longer rendered. Signals share the football flag contract (`nba_slate_flags`).
  V3 agents, WagerBot (`get_nba_predictions`) and the MCP `get_sport_predictions` read `nba_model_preds` +
  `nba_slate_flags` too (2026-10-16); the old `nba_todays_games_predictions_with_accuracy*` chain has no reader
  left in this repo except the web/iOS/Android accuracy widgets -- see `cfb_automation/sql/nba_drop_legacy.sql`.
- **NCAAB**: Team ratings, rankings, context flags — NO trends, NO streaks. Model spread/total come from the originator in
  `cfb_automation/scripts/cfb/ncaab_model/` (2026-10-27; the market-aware xgboost `cbb_predictions.py` is deleted).
- **MLB**: Rich — Statcast pregame (SP, bullpen, batting), game signals, park factors, power ratings, situational trends, model predictions (ML, O/U, F5)

### SQL layout
SQL lives in `supabase/migrations/` (182 files) and `scripts/sql/`. **There is no
`supabase/sql/` directory** — older docs that reference one are wrong.

There are ~30 pg_cron jobs across the migrations (V2/V3 dispatch, 8 `grade-avatar-picks-*`
windows, 5 `refresh_mlb_*_daily`, `value-finds-scheduler-master`,
`update-polymarket-cache-hourly`, `reconcile-avatar-performance`). None are enumerated in
any doc — read the migrations.

## Authentication & Monetization

### Auth Flow
- Email/password via Supabase
- Google Sign-In (native on mobile)
- Onboarding guard before main app access
- Web OAuth redirects to `/agents` after sign-in

### Freemium Model
- **Free tier**: Limited predictions (`allowFreemium=true` on the route)
- **Pro/Premium**: Full access via RevenueCat subscriptions
- **Web RevenueCat is live** — `RevenueCatProvider` (`src/contexts/RevenueCatContext.tsx`) is
  mounted in `src/App.tsx`, and `src/services/revenuecatWeb.ts` drives offerings, the custom
  paywall (`src/components/paywall/CustomPaywall.tsx`), and entitlement checks
  (`useAccessControl`, `useAgentEntitlements`, `ProGate`). Its `rcb_` billing public keys are
  hardcoded in `revenuecatWeb.ts:21-22`, not read from env — don't "clean up" that path.
- iOS uses a custom SwiftUI paywall (`Features/Paywall/CustomPaywallView.swift`) gated by
  RevenueCat offering metadata flags (`custom_paywall_enabled`, `paywall_close_enabled`)
- **Documentation**: `.claude/docs/03_payments_billing.md`

## Deployment

- **Web**: Netlify (`netlify.toml`) → wagerproof.bet
- **iOS**: Xcode Cloud on push to `main`. The shared scheme MUST be declared in `project.yml`
  — regenerating without it means no TestFlight build. Version strings are hardcoded in
  several files; bump them together.
- **Android**: `.github/workflows/android-release.yml` (manual dispatch or an `android-v*`
  tag) → `:app:bundleRelease` → Play. `android-native.yml` runs on every push but only
  VERIFIES — it never publishes, so a push to `main` does NOT ship Android. `versionCode`
  is bumped by hand and must exceed the live Play build; see `/build-android`.
- **Agent worker**: Trigger.dev prod (`agents-v3`), deployed with `npx trigger deploy`
- **Research crons**: `render.yaml` runs 15 cron services against `research/`. One research
  job runs in GitHub Actions instead — `action-splits-hourly.yml`, the hourly Action Network
  public-splits capture — because the repo is public (free minutes) and it needs no build.
  Keep timing-critical work on Render: GitHub's scheduler is routinely 5-20 minutes late.

## Common Development Tasks

```bash
npm run dev          # web app
npm test             # vitest
cd agents-v3 && npm run dev   # Trigger.dev worker (CLI bin is `trigger`, not `trigger.dev`)
xcodegen generate    # after adding iOS files, from wagerproof-ios-native/
```

## Notes for Development

- Game details open in bottom sheets (native) or split-view detail panes (web)
- Dark mode is fully supported via ThemeContext
- Most data fetching uses React Query with aggressive caching
- AI features require API keys and have admin controls
- Canonical unit math (Formula B) lives in `src/utils/unitsCalculation.ts` with 28 tests

## Documentation Accuracy Warnings

A freshness audit on 2026-07-25 found these docs materially wrong. Verify against code
before trusting them:

- `.claude/docs/00_CODEBASE_OVERVIEW.md` — says "two main applications"; there are four
- `.claude/docs/01_buildship_api.md` — mobile chat moved off BuildShip to an edge function
- `.claude/docs/04_sports_predictions.md` — names 8 deleted web files
- `.claude/docs/05_ui_design_theme.md` — predates `src/components/ios/` and `SplitViewLayout`
- `.claude/docs/08_database_caching.md` — documents a deleted hook; edge-fn list superseded by `11_`
- `.claude/docs/11_edge_functions.md` — verified March 2026; 13 of ~46 functions are undocumented
- `.claude/docs/agents/01_DATA_PAYLOADS.md`, `06_IMPLEMENTATION.md` — describe the pre-V2 engine
- `.claude/docs/agents/03_DATABASE_SCHEMA.md` — omits `agent_generation_runs`, `avatar_parlays`, prop columns
- `.claude/docs/agents/20_PIXEL_OFFICE_FULL_SPEC.md` + `21_` — **PROPOSAL, not built**
- `docs/` (root-level) — frozen ≤2026-06-22 and unmaintained. `.claude/docs/` is authoritative.
- `docs/wagerproof-migration/` — archive of the finished RN→SwiftUI port; paths in it are wrong

## Inline Code Comments

Write inline comments that help future developers (and AI agents) understand **why** code exists, not what it does. The code itself shows what — comments explain the reasoning, constraints, and non-obvious decisions.

### When to comment

- **Architecture decisions**: Why this approach was chosen over alternatives. E.g. `// PagerView instead of FlatList — native paging runs on UI thread, zero JS bridge work`
- **Non-obvious constraints**: Business rules, platform quirks, or race conditions. E.g. `// Must cache locally FIRST — if DB write fails, user should never re-see onboarding`
- **Integration boundaries**: Where this code talks to external systems and what assumptions it makes. E.g. `// RevenueCat SDK caches offerings after first fetch — subsequent calls resolve from cache`
- **"Why not" explanations**: When you intentionally avoided the obvious approach. E.g. `// Don't await this — Supabase sync is background-only, never blocks the user`
- **Feature doc references**: When a block implements a documented feature, link to the doc. E.g. `// See .claude/docs/agents/10_GENERATION_V2_QUEUE.md for the queue architecture`

### When NOT to comment

- Self-explanatory code (`const userId = user.id` does not need a comment)
- Type annotations that already describe intent
- Simple CRUD operations, standard React patterns, obvious hooks
- Restating what the next line of code does (`// Set loading to true` before `setLoading(true)`)

### Style

- Keep comments to 1-2 lines. If you need more, the code might need refactoring or a doc file.
- Use `//` for inline. Use `/** */` JSDoc only for exported functions/components that aren't self-documenting.
- Write in plain language, not formal prose. `// Hack: iOS crashes if we hide splash before our view paints` is better than `// This addresses a known iOS rendering lifecycle issue`.
- When referencing a feature doc, use relative paths from repo root: `// See .claude/docs/agents/01_DATA_PAYLOADS.md`

### Comment density

Aim for comments on ~10-20% of logical blocks. A 100-line file might have 3-5 comments. A file with zero comments is fine if the code is truly self-explanatory. A file where every other line has a comment is over-documented.

## Documentation Standards

### Rule: Always Update Docs With Code Changes

When you modify, add, or delete code, you MUST check whether any .md files document the affected area. If they do, update them in the same commit. This is not optional — stale docs are worse than no docs.

Specifically:
- If you change a module's behavior → update its README or doc
- If you add a new feature, endpoint, or system → add documentation for it
- If you rename or move files → update any docs that reference old paths
- If you delete code → check for and remove/update docs that reference it
- If you change env vars, config, or dependencies → update setup/config docs
- If you change architecture or data flow → update architecture docs

### Rule: Documentation Lives Next to Code

- Module-level docs go in the module directory as README.md
- Project-level docs go in /docs or the repo root
- Don't create deeply nested doc structures — keep it flat and findable

### Rule: Doc Quality Standards

- Write for someone who knows the tech stack but is new to this codebase
- Start with WHAT it does and WHY, then HOW
- Include example usage when it helps
- No aspirational content — only document what currently exists
- Keep it concise. If a doc is over 200 lines, consider splitting it

### Rule: Mark Status Explicitly

Every doc describing something not yet built MUST carry a `STATUS: PROPOSAL` banner at the
top. Every doc describing something retired MUST say so in its first paragraph. A spec that
reads as documentation for a shipped feature but describes unbuilt work is the worst failure
mode in this repo.

### Rule: After Multi-File Changes, Do a Doc Sweep

If a task touches 5+ files or changes architecture, do a quick scan of all .md files in affected directories to make sure nothing is stale. Mention what you checked in your commit message.

### Rule: Never Create Stub Docs

Don't create placeholder docs that say "TODO" or "Coming soon." Either write the doc properly or don't create the file. Empty docs create false confidence that something is documented.

### Rule: PR Description as Doc Check

Before finalizing any PR or set of changes, ask yourself: "If someone reads only the docs, will they understand the current state of this system?" If not, fix the docs.
