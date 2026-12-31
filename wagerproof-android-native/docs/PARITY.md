# Parity Tracker

Status of the Android port vs the iOS source of truth. One row per iOS area; a row is ✅ only when
the Android implementation, navigation, loading/error/empty states, and iOS-aligned presentation
have been audited. Backend-dependent launch gates are listed separately below.

## December 24 integration branch

- The [unified feed](../../.claude/docs/34_home_feed.md) combines games and props, with the matchup view in the same filter row. It includes the NFL cheat sheet and Spotlight history. Agent faces load in visible rows and react as checks finish.
- [Watchlist](../../.claude/docs/35_watchlist.md) uses Material swipe actions, per-account local storage, exact-line price matching, one included leg per game, a stake slider and the Android share chooser. Its bolt is on Picks, Agents and Outliers. Same-game tickets save as one unpriced item. The counted-pick footer opens a sportsbook betslip and uses the same logo chip to change books.
- Props opened from Home, links, agent tickets, parlay legs and the Watchlist go to the player page through `AppRoute.PlayerProp`. The private iOS debug sportsbook experiment is outside this port.
- My Agents and Following support six shared pins, reordering and discovery previews. The builder suggests names locally using sport, style and risk. It keeps the reacting face visible while editing strategy.
- Agent profiles share one page for owners and followers: a hero that folds into the top bar, pinned Picks, Performance and Activity tabs, seven days of tickets, full history, and share cards. Owners can pause an agent, expand Check again above existing picks and swipe to delete pending tickets. Opening Check again never starts a job. A second swipe confirms a manual review. The roster and profile use the same ten-agent activation limit as the builder. The activity log reads `agent_generation_runs` for owners only. Speech bubbles use fixed lines, without an on-device model.
- Grades use settled picks and parlays. The 44 agent achievements appear separately from account achievements. [Return recaps and grouped alerts](../../.claude/docs/agents/26_RESULTS_RECAP_AND_WIN_ALERTS.md) have distinct availability checks. Android alert enrollment requires the server to advertise Android and a registered FCM token.
- Picks, Agents and Outliers have Glance widgets and a size-aware in-app gallery. The Picks widget reads the latest unfiltered snapshot published by the app.

Use `./gradlew :core:models:test testDebugUnitTest :app:lintDebug :app:assembleDebug :app:lintRelease :app:bundleRelease` for the model, Android and release checks. Debug fixture commands are in the feed notes. They do not establish that a paid agent job, live push delivery or the Play upload works.

## December 30 comparison with iOS

Both apps were run side by side with matching fixtures. These behaviours are easy to undo by accident:

- The roster's seven-day trend line needs `canViewAgentPicks`. A locked profile shows the letter grade but not its breakdown, because the breakdown reveals net units.
- `nflTeamColors` turns the abbreviation on a prop row into a full team name first. Without that, every NFL prop page falls back to one blue.
- Choosing the current creation style again keeps tuned settings.
- A failed pick report keeps the typed text and offers Try again.
- Football reports (`FootballReportScreen`) include splits and game drilldowns. Signed-out readers see why splits are missing.
- iOS keeps the My agents filter on a locked Picks feed. Android hides it.

## Earlier audits

Legend: ⬜ not started · 🔨 in progress · ✅ source-complete/validated · 🧪 physical-device evidence pending · 🎫 waiver(s) attached

| Area | iOS files | Inventory doc | Status |
|---|---|---|---|
| Gradle scaffold / modules | — | PLAN.md | ✅ compiles |
| :core:models | 46 | 01_models.md | ✅ compiles |
| :core:services | 38 (41 files) | 02_services.md | ✅ compiles |
| :core:stores | 54 | 03_stores.md | ✅ compiles (59 files) |
| :core:design tokens/typography/animations | 26+2 | 04_design.md | ✅ compiles |
| Design: shimmer/skeleton/staggered-appear | | 04_design.md | ✅ compiles |
| Design: PixelGlyphField / PixelDotBackground / WaveBackground / PixelWaveBackground | | 04_design.md | ✅ compiles |
| Design: liquidGlassBackground (haze) + AppIcon enum (145 symbols) | | 04_design.md | ✅ compiles |
| Design: PixelOffice assets + Canvas sim | | 04_design.md + 05 part4 | ✅ compiles |
| :core:shared widget-payload store | 2 | 02/08 | ✅ compiles |
| App shell: RootRouter phases / MainTabView / tab bar / deep links | 5 | 08 | ✅ onboarding enabled; entitlement resolver fails closed before exposing shell |
| Auth (8) | 8 | 08 | ✅ compiles (🎫 #201 Apple sign-in dropped — owner-confirmed 2026-07-31; adds reset-password screen) |
| Onboarding (23 steps, 20 carousel pages + 3 cinematics) | 22 | 06 | ✅ Research estimates, Sports Agents, three pitch slides, leaderboard, eight builder steps and generation/reveal/time summary. Android omits ATT. |
| Paywall (6) + RevenueCat | 6 | 08 | ✅ custom checkout + generic gates, soft onboarding close (✕ and back), exact offer terms, restore/sign-out/error/accessibility paths, customer center, attribution, app-to-web checkout link-out (URL shapes unit-tested in `PaywallPlanResolverTest`) |
| Games feed + GameCards (universal GameRowCard, MatchupWidgetScroll) | 21 | 07 | ✅ audited expanded and compact layouts |
| Sport detail pages: NFL / CFB / NBA / NCAAB / MLB bottom sheets | 31 | 07 | ✅ audited heroes, cards, charts, sheets, locked states, and compact layouts. NBA adds first-half markets from `nba_model_preds_h1` and signal pills from `nba_slate_flags` + `nba_signal_defs`. |
| Scoreboard (live polling) | 6 | 07 | ✅ compiles |
| Agents: hub / detail / public / settings / stats | 8 | 05 part1 | ✅ 2026-08-05 parity wave: opaque hero mask + transparent bar, leaderboard/stats pull-to-refresh, sticky Top Picks header, MY AGENTS header + sort menu, full-swipe delete, hub haptics, settings fast-paint, todaysBetItems on public page, 160-pt chart downsampling (🎫 #231, #336) |
| Agents: creation wizard (6 steps + intro + celebration + inputs) | 17 | 05 part2 | ✅ PixelWave launch builder + existing wizard (🎫 #079); copy-build hides the bottom bar |
| Agents: tickets / folder / focus printer / feed | 15 | 05 part3 | ✅ share exports a rendered ticket PNG, measured printer feed (#214 resolved), rolodex pile physics + two-stage sheet (#212 narrowed), scroll-gated parallax (🎫 #203, #215) |
| Agents: office sim, cards, charts, HR/regen/autopilot sheets | 28 | 05 part4 | ✅ generation card visual suite (desk avatar, glyph matrix, thinking verbs, pulse waves), swipe-to-generate pill (#305 resolved), AutoPilot notifications card, office pauses off-tab (🎫 #205 chrome-only, #071, #301) |
| Chat: WagerBot (SSE, ContentBlocks, threads) | 17 | 06 | ✅ compiles; assistant messages are selectable and copyable |
| Chat: voice mode (OpenAI Realtime PTT) | | 06 | ✅ retained as developer-only code; no production entry point (owner decision) |
| Props (16) | 16 | 06 | MLB, NFL and NBA use [shared market cards](../app/src/main/java/com/wagerproof/app/features/props/README.md), a scrolling index, adjustable lines and double-tap saves. NBA board reads `nba_slate_props` + `nba_prop_defs` (both record lines), shop-the-line `nba_player_props_current`, movement `nba_player_props`. NBA game detail reads `nba_slate_flags` + `nba_signal_defs` (record_text and season_record_text) and `nba_model_preds_h1`. The NBA model-accuracy tool is removed. |
| Outliers (29) | 29 | 06 | Feed controls, quick search, filters and sorting, expanded play labels, preferred NFL/CFB sportsbook quotes with close fallback. |
| Analytics / Historical Trends (13) | 13 | 08 | ✅ full filters, MLB route/copy, hero/narrative/share, Saved Systems + leaderboard, NL filter chat |
| LearnMore (11) | 11 | 08 | ✅ compiles |
| Settings (9) + Secret Settings | 9 | 08 | ✅ includes server-backed account deletion and comprehensive agent stats |
| Search (4) | 4 | 08 | Player lines across MLB, NFL and NBA, matchup queries in either direction, direct market navigation and recent searches. |
| FeatureRequests (4) | 4 | 08 | ✅ compiles |
| Roast (6) | 6 | 08 | ✅ compiles (🎫 #061 mic seam carried) |
| Navigation components (5) | 5 | 08 | ✅ compiles |
| Earlier widgets audit (Glance) | 8 | 08 | ✅ Agent Monitor + per-instance configurable Top Outliers markets; installed-domain sync + Pro-safe Parlay cache/render gate (🎫 #210 gradient, #211 symbols) |
| Visual regression matrix | 50 scenarios | [VISUAL_REGRESSION.md](VISUAL_REGRESSION.md) | 🧪 main surfaces compared with iOS on an emulator (2026-12-30) using fixtures; physical-device checks pending |
| Play-Store build readiness (release bundle, R8 rules, icon, signing docs) | — | — | ✅ locally verifiable; production credentials and store configuration remain launch gates |

## Cross-platform features (not from the iOS inventory)

Features built for all clients at once rather than ported from an existing iOS screen. They are
not counted in `docs/inventory/`, which is a snapshot of the iOS tree at port time.

| Feature | Android files | Doc | Status |
|---|---|---|---|
| Agent Consensus on game cards | `core/models/GameAgentConsensus.kt`, `core/services/AgentConsensusService.kt`, `core/stores/AgentConsensusStore.kt`, `app/features/gamecards/AgentConsensusStrip.kt`, `app/features/games/GameConsensusKey.kt` | [18_agent_consensus.md](../../.claude/docs/18_agent_consensus.md) | ✅ three tiers, both card layouts, all 5 sports |
| Parlay God | `core/models/ParlayGod.kt`, `core/services/ParlayGod*.kt`, `core/stores/ParlayGodStore.kt`, `app/features/parlaygod/*` | — | ✅ engine + shared store + Outliers, Props Cheats, Search, MLB/NFL matchup surfaces, paywall/detail states, widget market |
| Play In-App Review | `core/stores/ReviewPromptCoordinator.kt`, `app/features/settings/PlayStoreReview.kt`, `app/nav/RootHost.kt` | 08 | ✅ six value triggers + threshold/cooldown/version/manual guards; real prompt requires Play-distributed testing |
| Preferred sportsbooks | `core/models/SportsbookQuote.kt`, `core/services/SportsbookOddsService.kt`, `core/stores/SportsbookPreferenceStore.kt`, `app/features/gamecards/BestBookChip.kt`, Settings "My Sportsbooks" | 07 / WIDGET_DESIGN §13 | ✅ NFL/CFB/MLB game detail + NFL props; empty preference = best number anywhere; never hide a better line |

Notes on the consensus port:

- One RPC per **slate**, driven from `GamesScreen`, never per card — the flag threshold scales
  with the whole day's pick volume. Every distinct feed date goes in one call (MLB spans today
  and tomorrow).
- `AgentConsensusStore` sits beside `GamesStore` in `AppGraph` rather than inside it:
  `GamesStore` reads the CFB project, consensus reads MAIN, and the merge is a client-side left
  join on `game_id`.
- The strip is its own row after `BottomRow` in both `StandardLayout` and `BreakdownLayout`. It is
  deliberately **not** in the bottom pill row — MAMMOTH is a model signal and BET is a
  crowd signal, and that bottom row is the one that previously blew cards up to ~300dp tall.
- The NFL/CFB bottom pill row (O/U · SPREAD · amber signal count) scrolls horizontally behind a
  pinned single-line time pill (2026-09-02, mirrors iOS `extraInfoRow`). It used to be a FlowRow
  that wrapped the third pill; the signal pill is icon + count only, no "SIGNALS" word, because
  that word is what overflowed the row on iOS. `signalCount` lives on `GameRowCardModel`, computed
  by `cfbSignalCount` / `nflSignalCount` through `FootballBlanketSignals.displayKeys`.
- `AgentOverlapFooter.kt`'s avatar stack was promoted to a public `AgentAvatarStack` +
  `AgentAvatarChip` so the footer and the strip share one renderer at different sizes/rings.
- Search reuses the same `*GameCard` composables but passes no consensus (the parameter defaults
  to null), so strips stay hidden there — matching iOS.
- Games reserves a row for loading, empty, failed and populated agent picks on all five sports.
  The active feed refreshes every 90 seconds. Restored rows expire after 15 minutes on disk
  and revalidate immediately. Requests for overlapping dates share work with detail.
- `GameAgentConsensus` decodes `market_agents` / `market_label` (market-scoped agreement, from the
  iOS/web commit b506e291) for the feed and detail widget. Both fall back the way web does (`market_agents ?? agents`) for pre-migration rows.
- `AgentConsensusStore.ensureLoaded(sport, date)` now hydrates the shared detail widget; the feed path
  continues using the slate-date list overload.

## Detail-page audit notes

- **Shared matchup page (iOS PR 250).** All five sports use `MatchupWidgetScroll`: the hero scrolls away and a
  one-row odds bar pins beside the back button. Tap the bar to return to the top. The matchup strip hides on
  scroll down. Sections are open, with a help button from `MatchupHelp`, instead of boxed cards.
- Each page builds one list of `MatchupPick` (`gamecards/MatchupPick.kt`, plus `*MatchupPicks.kt` per sport).
  Recommended Plays, the market section and the double-tap save all read that instance, so they cannot name
  different sides or lines. Add a market there, not in a widget.
- The check marks the projected winner. The recommended moneyline can be the other team when its price is better.
- CFB leans come only from the published play. A projection without a play shows as Slim, whatever its gap.
  NFL leans measure the gap between Vegas and the model, with the same cut-offs as iOS `leanStrength`.
- MLB shows full-game and 1st 5 markets together. The old toggle hid the 1st 5 numbers.
- CFB quotes a same-game parlay only when the spread and total are both official plays at one book.
- NBA, NCAAB and MLB use one public board snapshot for betting splits and a separate Line Movement section.
  NFL and CFB have their own movement feeds. NFL includes ticket and money pies above the detailed splits.
- Agent agreement uses the number of agents on the same market as its denominator. NFL props and same-game
  tickets share one game and date filter. NFL, CFB and MLB hero precipitation respects reduced motion.
- The game-detail carousel and all five sport detail hosts share the same safe-area and collapse
  behavior. The compact bar keeps both teams, moneylines, spread and total. Date and status stay in the
  expanded hero.
- NFL detail includes public betting and head-to-head data; head-to-head is sourced from
  `nfl_matchup_history`. Line movement is a separate source — see the next note.
- NFL and CFB line-movement charts read the game-keyed `nfl_line_movement` / `cfb_line_movement`
  consensus views by slate `game_id`. The slate's `fg_*_open` is the labelled opener — slate close
  is used only as an explicitly relabelled fallback — and a series with fewer than 2 distinct values
  is not charted at all. The chart labels distinguish archived samples from live values.
- CFB pick cards render `counter_signal_keys` as amber "argues against" chips (2026-08-25,
  mirrors iOS `relevantSignals`; NFL already carried stance via the embedded `signals` jsonb).
  Counter keys always land in the contradicting bucket with the opposite side attached.
- MLB regression cards distinguish aligned, contradictory, and unavailable signals. NCAAB cards
  use mapped ESPN team artwork and known school colors, with deterministic initials/colors for
  schools missing upstream brand metadata.
- When a backend table returns no rows, the associated section is intentionally omitted or shows
  the iOS-equivalent unavailable state. This is data absence, not a UI placeholder.
- Every market section draws one chart, `MatchupRail` in `gamecards/MatchupParts.kt`: a white dot for the
  market, a green dot for the model, and the gap between them. It draws nothing unless both numbers exist.
  The older `SpreadCoverBar`, `ModelEdgeRail` and `MoneylineEdgeBar` in `core/design/components/` are no longer
  used by matchup pages.

## Historical Trends notes

The Android workbench now carries the full requested iOS surface and the earlier correctness fixes:

- Complete sport-aware filter taxonomy, active chips, fold/search behavior, MLB pitcher selection,
  snapshot round-tripping, and MLB copy/venue routes.
- Contextual hero and narrative, share-card rendering through a package-derived FileProvider URI,
  Saved Systems creation/decoding, grader-compatible payloads, and systems leaderboard/hub.
- Natural-language filter dock patches the typed filter snapshot instead of maintaining a divergent
  second query state. Unit contracts cover filter chips, MLB search, snapshots, share context,
  narrative/hero text, system payloads, and save flow.

## Production launch gates

The native feature implementation is complete, but a production release still requires validation
with the real distribution identity and external dashboards:

- Firebase Android registration and `google-services.json`; verify FCM token persistence. The
  backend dispatch path now exists in code, so what remains is to set `FCM_SERVICE_ACCOUNT_JSON` and
  deploy `send-agent-pick-ready-notification`, then verify end-to-end delivery.
- Google OAuth registration for `com.wagerproof.mobile` with the final Play signing SHA-1/SHA-256.
- Play App Signing/release keystore, monotonically increasing version code, listing, privacy/data
  safety declarations, and internal-track install testing.
- RevenueCat Android products, entitlement `WagerProof Pro`, offerings/placements, Play package,
  and web-purchase redemption callback verified against the release application ID.
- Meta Android package/activity, client token/app ID, and final signing key hashes.
- Play In-App Review must be exercised from an internal/test track; sideloaded debug builds cannot
  provide authoritative prompt/rating evidence and the API deliberately reports no completion result.

These are external release checks; the side-by-side `.debug` build cannot resolve Play products
registered only for the production application ID.

## Edge Stories (2026-12-29)

Reader side ported: story notification route, in-app story page, big-play intro with the
pick picture, Stories list, Open game / player. The screens run on an emulator; a real
notification has not been tested. Owner screens are not
ported by the owner's choice (he works from an iPhone). Details and the Android push-registration gap:
`.claude/docs/36_edge_stories.md` § Android.
