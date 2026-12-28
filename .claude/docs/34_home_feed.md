# Home feed (iOS + Android)

Home is one feed of picks. It replaced the Games tab and the separate Props tab.

- **Picks** (default) mixes game picks and player props.
- **Matchups** is the full game list with its cards, tools and sorts.
- One search field and one row of pills drive both views. The view menu scrolls horizontally with the filters. On iOS the native Picks title collapses above a pinned section header. Pulling down moves the search field and pills with the title. The controls use Liquid Glass on iOS 26 and material on older versions.
- A game row opens its matchup page. A prop row opens that player's page on the same market (`PlayerPropRoute`).
- There is no props page. Player props are browsed with Home's Props filter.

Everything is built on the client from slates the app already loads. There is no feed endpoint.

## Files

| | iOS | Android |
|---|---|---|
| Rules, ranking, filters | `WagerproofStores/HomeFeed/` | `core/stores/.../homefeed/` |
| UI | `Features/Home/`, `Features/Games/GamesView.swift` | `features/home/`, `features/games/GamesScreen.kt` |
| Tests | `HomeFeedTests.swift` | `HomeFeedTest.kt` |

The two builders follow the same rules and share test cases. Change both together.

## What gets listed

- **Game picks:** the model must sit at least a quarter of full strength from the posted number. Full strength is 4 points for an NFL spread, 6 for other spreads, 7 to 10 for totals, 1.5 runs in baseball and 12 percentage points on a moneyline (`Scale`).
- **Prop picks:** at least 5 graded games and 70% to one side, or a side the board already published.
- **Dropped:** started, finished and postponed games; NBA totals still in warm-up; a published side that contradicts its own number.
- **Prices:** shown only when one is loaded. On iOS, a matching ticket supplies its recorded odds when the slate has no price. A live quote takes precedence.

## Browsing every prop

With Props on, a prop market chosen, or a search typed, the list also includes every other player with a posted prop (`propBoard`, `otherProps`). Those rows sit under their own heading, name the line, and claim no side: the mark reads O/U, or TD for a touchdown. "For you" stays on picks.

- **Pills:** every posted market is a pill. Signals keeps only markets the board flagged.
- **Tools:** Best MLB Props and Props Cheats sit above the list, plus the NFL cheat sheet and Spotlight record on iOS. Each shows only for a league in view and only when it has content.
- **Out of season:** picking a league loads its props even when it is out of season.

## Matching a prop to its game

A prop with no loaded game is never listed. `resolveGame` tries, in order:

1. Baseball only: the game id.
2. The two teams, in either order, after normalising team codes, on the same day.
3. The same two teams starting within 36 hours.

Two equally good games are left unmatched. Unmatched players are counted in a line under the list, not shown as rows.

## Links

`wagerproof://props` selects Home, Picks and Props. It accepts `sport`, `player`, `market` and `prop_id`. A link that names no league keeps the one in view if that league has props. WagerBot's prop cards send `prop_id`, which is matched to a player and market once the slate loads. If the user changes a filter first, their choice stands.

A link that names one player and market, or a `prop_id`, also opens the player page once the slate loads. A partial name, or a player with more than one matching game, stays on the filtered list.

`PlayerPropRoute` (Android: `homefeed/PlayerPropRoute.kt` and `features/home/RoutedPlayerProp.kt`) also serves open agent props, parlay prop legs and saved props. It finds the prop on the loaded board, refreshes once if it is missing, then offers Try Again. Baseball needs the exact game id. It never opens a different game.

## Order

"For you" adds up to 45 points for the user's own agents (15 each), up to 40 for distance from the market and up to 20 for how soon the game starts. Each further pick from one game loses 12 points, so it moves down but is never hidden.

## The user's own agents

The iOS feed reads tickets from today’s Eastern date forward and joins them to the upcoming games on the loaded board. This includes football games more than three days away. A face appears only for the exact pick: same game, market, side and number. An agent that took the same side at an older number is named in a reason line instead. First-half, first-five and team-total picks get their own row in the agent's words. On iOS the price aligns with the title above up to three overlapping portraits, with the leftmost agent in front. A +N count includes any additional agents. Rows without a match keep the price and chevron centered.

## Plan gates

Props need Premium. The gate shows in place of the list, in both Picks and Matchups. Model spread numbers, conviction tiers and named signals need the plan that unlocks game insights.

## Agent checks on app open

`AgentActivityStore` posts `{}` to `agent-home-open` once per account per Eastern date in each app process, then polls `{"status_only":true}` every 20 seconds while jobs are live, for at most 10 minutes. The returned ids, plus any run an agent page is following, light the bubble on the Agents tab. When a run ends, the agent picks reload.

The schedule fallback migration lets the first open claim all active agents, including those with backup times. The service-only claim also refreshes the owner’s activity timestamp, throttled to 12 hours. Only the open path can do this. A scheduled check requires activity within five days, the saved local time and no earlier daily attempt. A manual review or a pass counts as an attempt. Only a scheduled background result with picks is eligible for an automatic push, subject to notification preferences.

Nothing is sent when signed out, on a plan without agent picks, with no active agent, during an entitlement preview, or on fixtures. Any failure ends quietly.

## iOS Agents overview

Picks and Agents share `FeedControls`. Search and the horizontal filter row follow the large title on pull-down, then pin together. Each control has its own glass capsule. My Agents shows the pin grid and collapsible roster, three leaderboard entries and the first five Top Picks agents with their full ticket rails. The view menu and both View all buttons use the same destinations and stores. Only the full Top Picks feed paginates. Search and roster filters include agents inside collapsed sections and the pin grid. Leaderboard search preserves the original ranks.

A pin drag previews the insertion as the pointer crosses slot midpoints and saves the order on release. Tapping a mascot uses its measured window frame to animate into the profile. Scroll progress moves the name and avatar into the toolbar. If the agent is paused or researching, the optional tap reaction is unavailable and the face keeps its normal brightness. Public profiles use the signed-in viewer’s loaded following list while the detail snapshot loads. Streak labels use the performance cache even when there are no L7D grades.

The tab indicator and individual roster and profile bubbles share the current set of running IDs. Home refreshes owned picks on foreground and each run completion. An exact match that arrives on the visible Picks feed gets a short spring animation. Arrival tracking uses the full slate, account, date, pick and agent identities to avoid replay on filter changes or row reuse. Visible iOS portraits scan the title and supporting facts and occasionally turn to the reader for a smile, wink, tilt or nod. A seed based on the agent and pick staggers reactions. A row first displays the saved shape and color without a timeline. After a 45 ms grace period, the feed starts at most one new portrait every 32 ms. The second and third faces wait an additional 85 and 170 ms respectively, and use half the leading face’s frame rate. Scrolling suspends motion and cancels pending starts. Offscreen portraits pause. Reduce Motion keeps a still leftward gaze and skips the pop and avatar flight.

An agent on an exact game pick with normalized strength 1 wears animated flames. This is the full-strength model threshold for the specific market. Other markets on the same matchup, player props, agreement counts and start times cannot light it. Fire temporarily replaces the crown. The flames curl upward, shed embers and light the top of the face. Translucent tips overlap the bottom of the odds. Reduce Motion keeps them still. The screenshot harness accepts `-homeFire` alongside `-uiScreenshotMode homeFeed -offlineBackend` to exercise single and stacked flames.

The Android Picks list uses Material swipe actions. The iOS Picks list uses native swipe actions. A short left swipe exposes Save or Unsave and a full swipe commits it. The toolbar count reflects upcoming saved picks. See the [Watchlist](35_watchlist.md) for pricing and sharing. Keep button styles on row content because a list-wide button style suppresses the system actions.

## Roster motion

My Agents and Following collapse independently. A pair of small faces marks a follow. Hold an agent for its own actions. Owned and followed agents share six ordered pins per account on this device. The initial three featured agents become the default pins when there are no saved pins. When the pin grid is shown on iPhone, it reserves two rows of three. The Pin agent menu in the second row offers unpinned owned and followed agents while space is available. Each menu row uses a full-color portrait from the same shape and color as its roster entry. Larger layouts use a single row of six. List-only mode and accessibility text sizes keep all agents in rows. Choose Reorder from a pin's menu to enable dragging. Done or a tap outside the grid ends editing. Ordinary scrolling does not change the order.

The main Search tab includes owned and followed agents before the public leaderboard, with duplicate IDs removed. Roster records are lifetime totals. L7D uses seven local calendar days of settled wins and losses, the same grades shown by the sparkline. A dash means no decisions or unavailable data. Sport symbols overlap beside the record.

The Home feed and roster use the best placement across overall, recent run and longest streak. Bottom 100 never awards a crown. The leaderboard shows the podium of its current positive ranking. The mascot renderer fits crowns to the head shape and projects them with the face. Sleep uses closed eyes, breathing and rising Zs. Reduced motion keeps the static sleeping expression.

Loading, refreshing and sorting the roster leave each mascot in its own idle or paused motion. While an agent checks for picks, its thinking bubble takes the place of the unread dot. The dot returns when the run ends if picks remain unread. A newly created, unread pending ticket from the Home feed can trigger a short nod on its active owner's visible row. The roster allows one such cue every five seconds and drops simultaneous cues. Existing tickets and a check with no picks do not trigger a celebration. Completed checks refresh the profile inline. An automatic check that starts after the profile loads uses the same server activity IDs. Home counts the latest automatic or manual check on the Eastern game date.

## iOS agent details

The shared profile in `AgentDetailHero.swift` puts sports, record, net units, win rate and streak above three pinned tabs. The avatar and name collapse into the toolbar. The owner's switch changes `is_active` and leaves the schedule intact. Tapping the status label opens scheduling. Autopilot adds a backup time to the app-open check. Active means app-open checks only. Paused suspends automatic checks. Manual requests remain available within the daily allowance. Public profiles keep Follow and Copy build.

- **Picks** shows today's and upcoming tickets from the snapshot, with dates for upcoming games. It then groups the previous six game dates, including pending tickets and days without picks since creation. Game dates use Eastern time to match the snapshot. The full history sheet includes pending and graded tickets. History and mistake reporting are on this tab.

  Ticket rows rotate up to four reasons. Known decision trace metrics retain their labels and units, followed by descriptive key factors or a summary fallback. Tapping opens a shareable bottom sheet, paged through that day's tickets or the filtered history list. On the profile and in full history, swipe left for native Save or Unsave on eligible tickets. A parlay saves its open legs. Only the owner's pending tickets offer Delete, which requires a tap and confirmation. A full swipe never deletes. Failed deletes restore the ticket and show an error. Completed requests never open a ticket automatically.
  The opened ticket shows confidence as five stars, a faint ball for the sport behind its header, and "Why [agent] picked it" beside the agent's mascot. Parlay legs from different sports get no ball. `PickReasoning` in WagerproofModels turns the saved trace into a short summary and a list of factors, and `AgentPickReasons.swift` draws them. Tapping a factor pushes its page inside the drawer, with previous and next buttons, a chart when the value supports one, the agent's explanation and the source. Single picks open Data audit from the source row. Parlays have no audit. The shared image has the same reasons (at most five) with a still portrait and no controls. It reuses cached team logos, with initials if a logo hasn’t loaded.

  How `PickReasoning` reads a trace:
  - It prefers `ai_audit_payload.model_response_payload.decision_trace`, because the server's normalized `ai_decision_trace` drops `source_tool_call_id`. It ignores metrics the server filled in when the agent gave none.
  - A factor says Supports or Caution only when its own number, compared with the recorded bet, proves it. The team, period and market must match, and a signal must name the side that was bet. A backtest without a recorded ROI stays neutral because hit rate alone cannot establish profit. Everything else is neutral context, including every parlay factor.
  - When a factor supports the pick, the summary states the numbers and any projection against it in place of the agent's prose, which can call an opposing projection an edge. Otherwise it shortens the prose. The full text is one tap away unless the summary had to add a projection against the pick.
  - Metrics it doesn't recognize keep a readable title and their saved value. A pick with no trace falls back to its key factors, then its prose. `personality_trait` is never shown.

- **Performance** derives the units curve, sport and market splits, and returns from settled tickets over seven days, thirty days or all time. It opens on the shortest range with grades. The header shows cached lifetime stats.
- **Activity** groups checks, published picks, grades and creation by the viewer's local day. Earlier days load a week at a time. There is no settings edit log. Only the owner with server-granted pick access can load the run ledger. `AgentActivityService` filters on owner and agent, excludes dry runs and selects timing, status, counts and outcome flags. `AgentDetailStore` pages through 30 runs at a time, deduplicates overlapping pages and retains loaded rows on retry. Public profiles use the existing authorized snapshot and ticket data.

## Agent Swarm on iOS

The owner's Picks tab separates WagerProof's scheduled research from the personal review. `AgentSwarmCard` shows the research, remaining allowance and a swipe to start the existing daily review. The first swipe waits for the snapshot and, if the server omitted ticket access, the fallback history read. A failed load offers retry. Existing tickets, a recorded pass or a completed check without current tickets keep the first swipe hidden. Tapping the collapsed shortlist explains the research. Only Check again opens a separate repeat swipe. The activity timeline labels app-open checks using the ledger’s home-open marker. The schedule sheet groups tickets by publication date in Eastern time so an upcoming game cannot appear as a future run. The manual allowance counts distinct daily manual ledger rows for the Eastern slate, excluding cancellations and terminal failures, with the legacy counter as a fallback. The roster, creation and detail activation controls share the ten-agent Pro limit. A saved backup time accepts both HH:mm and HH:mm:ss. The same review can include a weekly parlay when the agent has that setting, sport and allowance. Public profiles have no review controls.

The Agent Swarm heading opens an explainer. The top of the diagram represents WagerProof’s ongoing research. It keeps moving while the owner’s agent checks the shortlist and full board against the owner’s strategy, history, prices and injury reports. The example starts with an empty ticket slot and ends with three illustrated picks. The numbers in the research report describe the available slate. The three example tickets illustrate a possible outcome and never enter the agent’s history or the Home feed. Opening or replaying the explanation does not request a generation or consume a review.

`AgentSwarmExplainer` draws the diagram with the current agent’s face and the report’s coverage. Tap the counts for individual update times, a node to jump to its step, or the ticket stack to replay the reveal. `AgentSwarmDemo` tracks the research clock separately from the selected step. With Reduce Motion enabled the diagram stays still. Tap the ticket stack to step through one ticket at a time.

`AgentSwarmService` reads the sports database for the agent's leagues in parallel and caches successful league reports for five minutes. Pull down to refresh. `AgentSwarm.swift` scopes football to the first Tuesday–Monday Eastern week with upcoming games, and other sports to the current Eastern day. It excludes started games, deduplicates game markets and player markets, then adds qualifying game picks and props. User picks, leaderboards and feed filters do not affect the counts.

- NFL and college football use the published play flag and exclude display-only and No Bet rows. NFL props require a ranked A-validated entry.
- NBA and college basketball use active game signals. NBA props require one signal direction and exclude out and doubtful players.
- MLB uses daily report suggestions excluding watch entries, plus elite, strong and lean player props. The posted prop board supplies coverage.
- Tap a metric for the breakdown or the heading for the source times. Each board supplies its newest included row timestamp. The card uses the oldest available board time in the viewer's time zone. Unavailable sources and unpublished boards are distinct from zero qualifying picks. A partial report identifies missing coverage.

`AgentReviewProgress` maps worker phases and reported tool calls to the three review steps. Explanations rotate locally. Only worker updates advance progress, and retries within a run never move the step backward. The card can follow an existing run from the snapshot, including an app-open check that first arrives without its run id. The review log belongs to the current card. The Activity tab retains the full timeline. Confirmed picks appear inline above history. A pass, interruption or delayed result stays in the card. Try again returns to the swipe.

## iOS agent setup

AgentBuilderView supplies an AgentSetupDock to the shared setup pages during creation and Copy build. Scrolling moves the reacting preview above the progress bar. Reduce Motion switches between sizes without the travel. Onboarding keeps its existing layout. In AgentSettingsView the toolbar takes over the preview when the identity row scrolls away. Loading the saved name leaves Save disabled. Changes to the name, appearance, sports and strategy controls trigger reactions on the visible face.

## Looking at it without production data

- For the iOS review, use `-uiScreenshotMode agentsLoaded -offlineBackend -agentDetailPreview swarm -swarmPace 3`. Swipe to simulate a review without starting a job. Replace `swarm` with `swarmPicks`, `swarmPass`, `swarmError`, `swarmAutopilot`, `swarmLimit`, `swarmMulti` or `swarmDown` for existing picks, a pass, retry, an app-open check, exhausted allowance, partial coverage or unavailable research.
- iOS Agents: launch with `-uiScreenshotMode agentsLoaded -offlineBackend -agentDetailPreview` followed by `mixedPins`, `builder` or `settings`. The mixed roster includes two followed agents. To preview the profile, use `owner`, `new`, `empty`, `working`, `paused`, `limit`, `parlay`, `reasons`, `public` or `locked` instead. `reasons` has a real NFL trace whose model opposes the pick, unrecognized metrics, a prose-only pick and a parlay, and the same picks graded in History. To inspect the rendered share image in a Debug simulator, set the launch environment variable `WP_QA_TICKET_EXPORT=1` alongside screenshot mode. Open a ticket and tap Share. The app writes the exact PNG to `tmp/ticket-export.png` in its data container before opening the system share sheet.

- iOS: `-uiScreenshotMode homeFeed -offlineBackend`, plus `-agentsThinking`, `-homeEmpty`, `-homeFailed`, `-homeLoading` or `-homeProps "wagerproof://props?sport=nfl"`. For the gate: `-uiScreenshotMode propsLoaded -tieredTestAccess standard`.
- Android: `VisualRegressionActivity` with `--es scenario home-loaded` (also `home-thinking`, `home-empty`, `home-failed`, `home-loading`, `props-loaded`, `props-locked`). Add `--es props "wagerproof://props?sport=nfl"` to open a link.

## Android

The native NFL board includes Spotlight, unanimous leans, the cheat sheet and Spotlight record. `HomeMatchPortrait` draws a still face until the row is visible and scrolling settles. It staggers active faces so a batch of arriving recommendations does not start every animation together.

Use `home-loaded` to tap through Picks, Watchlist and Agents. `home-recap` opens an offline results sheet. `agent-owner-detail`, `agent-public-detail`, `agent-owner-working`, `agent-owner-empty`, `agent-first-picks`, `agent-create`, `agent-settings` and `widget-gallery` exercise individual views. These scenarios are debug-only.
