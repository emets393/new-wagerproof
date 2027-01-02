# 36. Edge Stories

> **STATUS: BUILT, PARTLY VERIFIED (2026-12-30).** Detection, the owner screens, the writer,
> the story page, the send step and the reader (iOS + Android) are merged to `main`.
>
> **Live in production:** the detector functions (sports DB) and tables + agent functions
> (MAIN); the `story-detectors` Trigger.dev schedule (worker version `20261231.1`, with
> `CFB_SUPABASE_SERVICE_ROLE_KEY` set in Trigger.dev prod) — first verified run found 158
> detections and created 25 candidates; the `story-writer` and `admin-push-broadcast`
> edge functions.
>
> **Never run end to end:** a real or test send from the owner screen, the writer loop
> from the app, and the public `/stories/*` route on the website. Sections still marked
> PROPOSAL describe intent, not code.

## What it is

Action-Network-style insight alerts. Automated detectors find situations worth telling
users about ("it's this player's birthday", "the money is against the public", "this
signal is 9-1"). The owner reviews them and decides which go out. Each one that goes
out is a push notification that opens a story page.

Two rules shape the design:

- **Nothing reaches users without the owner.** Detectors only fill a queue.
- **One story per situation per day.** If three players have a birthday, that is one
  candidate with three subjects — never three alerts. A subject found after the story
  was sent joins it (`added_after_send`) with no second push.

## Flow

```
SQL detectors (CFB db + MAIN db)
        │  one row per matching subject
        ▼
agents-v3  story-detectors  (Trigger.dev, every 30 min, 8am–11pm ET)
        │  story_ingest_detections(rows, situations_that_ran)
        ▼
MAIN.story_candidates  ──<  story_candidate_subjects      ← owner reviews (PROPOSAL)
        │
        ▼
MAIN.stories  → push broadcast → story page               ← PROPOSAL
```

## Detectors

Every detector returns the same shape: `situation, group_key, sport, subject_key,
subject_label, game_label, starts_at, score, facts`. `facts` is the locked fact sheet:
the story page renders its numbers from it, and the writer model never supplies a
number of its own (the retired widget-headline pipeline got sides backwards doing that —
see `17_widget_headlines.md`).

`group_key` splits a situation into separate stories where one story would be
incoherent: each signal is its own story, as is each streak kind (ATS / O-U / SU).

Sports database — `scripts/sql/story_detectors_cfb.sql`:

| Situation | Fires when | Sports |
|---|---|---|
| `birthday` | A player with a prop on the board plays on his birthday | NBA, NFL |
| `sharp_split` | ≥65% of bets one side, ≥55% of money the other, line moved toward the money | NFL, CFB, NBA, NCAAB |
| `hot_signal` | A signal firing today has positive season ROI (5+ bets) or won its last 4+ | NBA, NCAAB, NFL |
| `prop_signal` | A research flag is on a prop **and that flag is winning this season** (55%+, 20+ graded) | NBA |
| `prop_context` | Four or more pieces of matchup context agree on one prop and none disagree (three in rebounds, assists, reb+ast). See "NBA prop context" below | NBA |
| `ncaab_matchup` | A league-wide combo of a situation and a KenPom profile fires on a game (nine combos, some limited to months). Several on the same bet are one story. See "College basketball matchup edge" below | NCAAB |
| `recap` | Picks from yesterday's published stories have results. One trigger for the day, one subject per pick. Not a bet: see "Recaps" below | all |
| `prop_streak` | Player over/under this kind of line in 8+ of his last 10 | NFL |
| `team_streak` | 5+ straight covers / non-covers / overs / unders / wins / losses | NBA, NFL |
| `team_spot` | Team is 75%+ ATS or O/U in tonight's situation (rest, after loss, road dog…), 8+ games | NBA |
| `ref_lean` | Tonight's crew chief is ≥55% or ≤45% to the over, 100+ games | NBA |
| `weather` | Outdoor game with 15+ mph wind | NFL |
| `star_out` | High-impact player listed Out after playing his team's previous game | NBA |

Main database — `supabase/migrations/20261229120000_edge_stories.sql`:

| Situation | Fires when |
|---|---|
| `agent_consensus` | Public agents agree on a side (same rule as `get_game_agent_consensus`); facts carry a record of past consensus sides only when it is winning: the 30-day record, else the 15-, 10- or 5-day one (`record_wins` / `record_losses` / `record_days`, all null when no window is winning, and the story page then shows no record) |
| `hot_agent_combo` | 3+ hot agents are on the same pick. Hot = 65%+ on at least 6 graded picks in the 7 days before the game. Fires ONLY when past combos have a winning record (30-day, else 15/10/5); facts carry that record and the agents' names |
| `hot_agent` | A public agent on a 5+ win streak has a pick still to play |
| `agents_model` | 5+ agents and more than half of a market are on a side AND our model is on it too |
| `agents_model_signal` | Same, plus a signal on that side. A pick lands in only one of these two: the three-way one when its record is winning, else `agents_model` |
| `agent_fade` | FADE: an agent majority one way, a basketball signal with a winning season record the other, and neither our model nor a winning signal on the agents' side. The story backs the signal's side |
| `stacked` | Built by the ingest: a game that appears under 3+ situations |

Football detectors look three extra days ahead, because the slate is weekly.

### NBA prop context (`scripts/sql/nba_prop_context.sql`)

A prop is a story when several facts about *this player in this game* point the
same way, not when one flag fires. Three views compile the team-defense side for
every position (G / F / C — the only positions the data carries) and all ten prop
markets on the board. They are plain views, so they are current on every read;
current season only.

| View | One row per | Says |
|---|---|---|
| `nba_def_vs_position` | team × position × market | What the defense gives up to that position per game, the league average, and its rank (1 = allows the most) |
| `nba_def_vs_position_lines` | team × position × market | How players at that position did against their own posted line vs this team (overs / unders) |
| `nba_def_vs_scorer_rank` | team × scorer rank × market | The same against a team's 1st scorer, 2nd scorer, and everyone else (rank 3). Rank comes from `nba_prop_scorer_rank`: season scoring average among teammates with a points line that night |

`story_detect_prop_context` checks every open line against eight pieces. A piece
only votes when it is lopsided:

| Piece | Votes when |
|---|---|
| `position_allowed` | Opponent is top 5 or bottom 5 in the stat allowed to his position (10+ games) |
| `position_line` | His position is 60%+ one way against the line vs this opponent (15+ lines) |
| `scorer_rank_line` | His scorer rank is 60%+ one way vs this opponent (12+ lines) |
| `vs_opponent` | He is 75%+ one way against tonight's line vs this team (4+ games, since Oct 2025) |
| `weekday`, `rest`, `venue` | 75% / 70% / 70% one way in that spot **and** 15 points better than his everyday rate against the same line. Without the second test these only restate "the line is below his average" |
| `flag` | A research flag on the line that is winning this season |

Fires at four agreeing pieces with none opposed, or three in rebounds, assists and
reb+ast. Graded on this season's lines with only prior data: four pieces 53-37;
three pieces 232-162 in those three markets and about even in the scoring markets.
One story per player (his best-supported market); lines under 1.5 and prices worse
than -160 are skipped.

A **book gap** (one book hanging a number a full point better than another, in the
pick's direction) is attached to the story as `facts.book_gap` and drawn as a "Best
number" card. It is context only: it does not count toward the bar and no longer
fires a story by itself (`story_detect_book_gaps` exists but nothing calls it).

**Priority.** Game-level evidence (models, agents, splits) can never agree with a
prop, so a matchup edge scores its own pieces as confluence (`matchupPieces` in
`agents-v3/src/stories/scoring.ts`): base 36 (40 with a book gap) plus 8-12 per
piece, more for a lopsided one. Three pieces lands near 65, four near 75, five near
90. Each piece shows in the owner's "why" list in plain words ("NOP allow the 2nd
fewest rebounds to guards").

This replaced two NBA triggers. "8+ of his last 10" went 1,257-1,266 this season
and is gone for the NBA (NFL keeps it). "Owns this opponent" is now the
`vs_opponent` piece; `story_detect_owns_opponent` still exists but nothing calls it.

### College basketball matchup edge (`scripts/sql/ncaab_matchup_edge.sql`)

College basketball has no player props, so its matchup edge is about teams: a
**situation** (losing streak, failing to cover lately, big underdog, neutral site, tight
spread) paired with a **KenPom profile** of the team or its opponent (rank, defense, bench
minutes, experience, offensive rebounding, three-point rate).

How the nine combos were chosen (2026-12-30): 129 conditions on ~64,000 team-games over six
seasons with KenPom ratings as of game day, every 2-, 3- and 4-way mix, five markets. A
combo had to win at 55%+ on 2020-21 to 2023-24, then on two seasons it had never seen,
then on 2026-27 to date. Two-condition combos held (spread 54.9% unseen, 54.3% this
season); three- and four-condition stacks fell back to 50%, and so did team-specific and
coach-specific records in a spot (65%+ earlier -> 50.1% later; 80%+ through December ->
49.7% from January). Those are therefore not triggers.

| Combo | Bet | Months | Record |
|---|---|---|---|
| `cold_vs_top25` — missing the spread by 5+ a game over the last 5, opponent KenPom top 25 | team spread | all | 371-270 |
| `skid_short_bench` — lost 3+ straight, bottom-quarter bench minutes | team spread | Dec-Feb | 743-554 |
| `skid_experienced` — lost 3+ straight, top-quarter experience | team spread | Dec-Feb | 523-402 |
| `h1_dog_soft_boards` — underdog of 10+, favorite bottom-quarter offensive rebounding | team 1H spread | all | 486-368 |
| `h1_under_cold_low3` — a team missing the spread, opponent bottom-quarter three-point rate | 1H under | Nov-Feb | 569-442 |
| `h1_under_low3_tight` — a bottom-quarter three-point-rate team, spread within 3 | 1H under | all | 1,026-835 |
| `h1_under_cold_young` — a team missing the spread with bottom-quarter experience | 1H under | Nov-Jan | 480-345 |
| `h1_under_neutral_bad_d` — neutral site, a bottom-fifth KenPom defense | 1H under | all | 355-257 |
| `h1_over_top25_cold` — a KenPom top-25 team missing the spread | 1H over | all | 131-100 |

First-half lines only go back to 2023-24. The month limits come from month-by-month
records over all six seasons and were NOT held out the way the combos were. A tenth combo
(team total over) passed the tests but is not a trigger: the Watchlist cannot save a team total.

- `ncaab_matchup_edge_defs` holds the table above. `ncaab_matchup_edge_fires(date, days)`
  returns raw firings from `v_cbb_input_values` (today's lines), `ncaab_games_hist` (form)
  and `ncaab_team_ratings` (today's KenPom snapshot, as league percentiles).
- `story_detect_ncaab_matchup` groups firings into one story per bet. A game with combos
  on both teams, or on both the first-half under and over, fires nothing on that market.
- **`ncaab_matchup_edge_log` exists because the season record cannot be recomputed:** the
  DB keeps only today's KenPom snapshot. pg_cron job `ncaab-matchup-edge-log` (:05 and
  :35, 8am-1am ET) saves each firing, refreshes its line until tip, and grades it the
  morning after. Rows with `source = 'backfill'` are 2026-27 through 12-29 replayed from
  the test at closing lines (760 rows).
- First-half lines post on game day, so first-half combos do not appear for tomorrow's games.
- The live rebounding and three-point tiers read KenPom's numbers; the six-season test
  used box-score versions of the same stats.
- **Priority:** base 36 plus 12-18 per combo by its record (`ncaabPieces` in
  `scoring.ts`); one combo lands near 50, two near 64. Models, agents and sharp money on
  the same side add to it as for any game bet.

### Recaps (`agents-v3/src/stories/recap.ts`, `scripts/sql/story_grade_picks.sql`)

"How did yesterday's picks do" as a story. Three parts:

- **Grading.** Every detector run, the worker takes picks on published stories that
  tipped 2+ hours ago and have no grade, sends them to `story_grade_picks` (sports DB)
  and saves the answers in `stories.pick_results`, aligned by index with `stories.picks`.
  A pick is graded on **its own line** — the number the story showed — not the close.
  Sources: `all_game_results` (NBA, NCAAB, full game and first half), `nfl_slate_games` /
  `cfb_slate_games` finals, `nba_slate_props.actual_value`.
  **Not graded:** NFL and college football player props and anytime touchdowns (no
  actuals in `nfl_slate_props`); they stay "pending".
- **The trigger.** Once any pick from yesterday (Eastern date of the start time) has a
  result, the run adds one `recap` candidate (`group_key` = that date) with a subject per
  distinct bet. Its facts hold `graded_pick` — deliberately not `pick`, so nothing about a
  recap is saveable — plus `result`, `final_text` and the day's `record`. Priority is 75
  on a winning day and 45 otherwise: a losing day still reaches the inbox, the owner
  decides. It never counts as an angle toward a `stacked` story (migration
  `20261231150000_story_recap.sql`). The inbox has a **Recaps** filter.
- **The story.** `story-writer` treats `recap` as past-tense results with no new bet; the
  story is created with `include_picks = false`, `pick_access = 'everyone'`. The page draws
  one results list (won / lost / push / not final, with the final score) and the big record
  card only on a winning day.

### Not built yet

Steam moves and game-line book disagreement (NBA odds snapshots carry only 2 books),
Polymarket-vs-book, revenge games (no transactions table — derive former team from box
scores), milestone watch (no career totals), NBA soft-matchup, MLB anything (birthdates
and umpire tendencies missing; offseason), agents-vs-public (needs a cross-database
name match), system-fired, Parlay God.

`stacked` matches on `game_label`, which is team abbreviations for NBA/NFL detectors
but short team names for `sharp_split` and full names for `agent_consensus`, so those
two do not yet count toward a stack.

## The standard pick (`facts.pick`)

Triggers key games by whatever their source uses (ESPN id, Action id, a team
abbreviation), which the app cannot save or open. After scoring, the worker
(`agents-v3/src/stories/picks.ts`) joins every trigger to the app's own game feed and
writes one object into its fact sheet:

| Field | Meaning |
|---|---|
| `game_id`, `game_key` | The feed's id; `game_key` is `<sport>|<id>`, the key the feed and Watchlist use |
| `away`, `home` | `{name, abbr}`. College teams also carry `logo` (ESPN URL) and get their school code as `abbr` (`WKU`), both from `ncaab_team_mapping` / `cfb_team_mapping` via `story_slate_games` (`*_logo`, `*_short`). The page's matchup row shows the code so two schools fit one line; the cover keeps full names. Pro logos are derived from `abbr` on the page |
| `market`, `side`, `line`, `price` | `spread` / `moneyline` / `total` / `prop`; `away` / `home` / `over` / `under`; American odds |
| `period` | `full` or `h1`. A first-half bet keeps its own line and never borrows the full-game one |
| `player`, `prop_market` | Props only |
| `title` | How it reads to a user: `Bucks Spread (+12.5)`, `Hawks Moneyline (-216)`, `Under 226.5 (-109)` |
| `away`, `home`, `matchup`, `starts_at` | For the page header and the game link |

Two sports-DB functions feed it: `story_slate_games` (the NBA, NCAAB, NFL and CFB games
with current spread, total and moneylines; CFB reads `cfb_slate_games`, not the feed
view, which drops a game six hours after kickoff) and `story_slate_prices` (Action's consensus spread
and total with the price per side, matched to feed games by team name).

Rules the code holds to:

- **The pick is today's posted line, not the line the trigger saw** (owner call
  2026-12-29). Agents and signals stay on their side when a line moves, and a user can
  only bet what is posted now. Full-game spreads and totals take the consensus line and
  its price, then the feed's line; the trigger's own number is the last resort and is
  kept in `trigger_line` when it differs.
- **Nothing is invented.** No game match means no `pick`. A game with no posted line, or a
  moneyline with no price, gives a `pick` with the game but `market: null`.
- **Odds are required only where they are the bet** (owner call 2026-12-29): a moneyline
  or an anytime touchdown with no price is not a pick. A spread, total, first-half line
  or other prop may show its number alone.
- First-half bets keep the trigger's own line and have no price: no feed carries one.
- A streak or spot is ridden: a run of losses or non-covers points at the other team.
- Triggers with no bet of their own (birthday, star out) get the game and player only.

On 2026-12-29's live triggers: 65 of 68 found their game, 56 got a full bet, 36 a price
(the 20 without are 19 college first-half bets and one CFB pick).
The misses were games with no line posted yet and three college games outside the feed.
CFB agent picks keep their game id and line but have no feed row, so no price.

## Audience and pick access

Set per story on the **Audience** screen (`StoryAudienceView.swift`, from the writer chat)
and stored on the `stories` row (migration `20261230100000_story_audience.sql`, installed).

| Setting | Column | Values |
|---|---|---|
| Who gets the alert | `target_subscription` | `all`, `pro`, `free` |
| Which phones | `target_platforms` | `ios`, `android` |
| Include the pick | `include_picks` | off = information only |
| Who sees the pick | `pick_access` | `pro` (default) or `everyone` |
| Dramatic intro | `dramatic_intro` | off by default; on plays the hold-to-open intro first |
| What the intro says | `intro_title` | free text, 1-24 characters, default `Big Play` |

- **A story may have no pick.** `stories.picks` is each subject's `facts.pick`, snapshotted
  when the story is first written; a birthday or an owner-written article leaves it empty.
  Such a story has no Save pick button and nothing to lock.
- **Locking is enforced by the database, not the app.** The story page is meant to be a
  public web page too, so the `stories` table is admin-only and every other reader goes
  through `get_story(id)`, callable signed out. When the pick is locked for the caller it
  returns the headline and `teaser` only, with `picks_locked: true`: no picks, no fact
  sheet and no write-up, since the write-up names the bet. Subscribers
  (`profiles.subscription_active`) and admins get everything.
- **The teaser** is written by the story writer alongside each draft and shown to the
  owner in the chat. The guard rejects a teaser containing any number.

Not built: the send itself. These settings are saved but nothing reads
`target_subscription` / `target_platforms` yet.

## Sending a story

Migration `20261230130000_story_publish.sql` (installed in MAIN). A story's notification
is an ordinary `push_broadcasts` row with `deep_link_route = 'story'` and
`extra_data.story_id`, so it rides the existing leased sender, cron and kill switch
(`cancel_push_broadcast`). No second sender exists.

| Function | What it does |
|---|---|
| `prepare_story_broadcast(story)` | Admin. Creates or refreshes the story's DRAFT broadcast from its push text and audience. Sends nothing. |
| `publish_story(story, notify default true)` | Admin. One transaction: story → `published`, trigger → `sent`, and (if `notify`) the broadcast is queued. Refuses a story that is not `ready`, so a second tap cannot send twice. |
| `get_story(id)` | Now also returns a `ready` story to an admin, for previews and test notifications. |
| `list_stories(limit)` | Public. Published stories, newest first: title, teaser, time. No picks. |

On iPhone, `Admin/StorySendView.swift` ("Review & send" from the writer chat) shows the
notification as it will land, who gets it with a live count, the pick's access and how it
opens, then: Preview the story, Send a test to my phone, Send now (confirmed, with the
count), or Publish without a notification. A tapped story notification reaches
`AppDelegate`, becomes `DeepLinkRoute.story(id)` (`wagerproof://story/<id>`), and
`MainTabView.openDeepLink` hands it to `StoryPresenter.open(id:)`. App builds from before
stories read the unknown route as `feed` and open the home feed.

The owner can rewrite the notification on that screen ("Edit the header and message":
header up to 65 characters, message up to 240, live counts). It saves straight to
`stories.push_title` / `push_body`, and what is stored is what sends. The writer's emoji
rule does not apply to the owner's own wording. Asking the writer for another draft in
the chat overwrites both lines again, so edit the notification last.

**Not live, and not proven end to end.** The database functions were exercised inside
rolled-back transactions (publish, refuse a second publish, queue for an audience, lock
for anon). No story has been sent. Still needed before a real send works: the website
deployed (the page the app loads), `admin-push-broadcast` redeployed for test sends to
carry the story id, and an app build with this code. Preview:
`-uiScreenshotMode mainTabs -offlineBackend -storySendPreview` (add `-storySendEditing`
for the notification editor).

### A story the owner writes himself

`Admin/StoryComposeView.swift`, from the pencil button on the trigger inbox: headline, the
story, and an optional pick typed as it should read ("Celtics Moneyline (-250)"). No pick
means information only. Two ways on:

- **Use my words** calls `create_manual_story(title, body, pick_title)` (migration
  `20261230140000_story_manual.sql`, installed in MAIN). No model call. The story is
  stored `source = 'manual'`, `situation = 'custom'`, `ready`, with blank lines as
  paragraph breaks and a notification drafted from the headline and first paragraph, then
  opens Review & send. When there is a pick, the teaser is a fixed neutral line, because
  the opening paragraph may name the pick and the teaser is what a locked reader sees.
- **Have AI write it from my notes** calls the writer's `start_manual` action and opens
  the usual chat. His notes are the whole fact sheet. Needs `story-writer` deployed.

The page draws a typed pick as its own "The play" card (it has no matchup to sit in, so
no logos, and no Save pick or Open game in the app: a typed pick names no game).

### The Stories list (iPhone)

`Reader/StoryListView.swift`, opened from the side menu's "Stories" row
(`MainTabStore.isStoriesPresented`). It reads `list_stories` and shows each story's type,
title, teaser, age, and "Big play" / "Pick inside" tags. Tapping a row closes the list and
then opens the story, because the reader is a full-screen cover on the same shell and iOS
will not present one over an open sheet. Closing a story therefore returns to the tab, not
the list. Only checked with sample rows (`-storyListPreview`); no story is published yet,
so the real list is empty.

## The story page

One pure function, `src/features/stories/page/renderStoryPage.ts`, turns what `get_story`
returns into a complete HTML page. `netlify/functions/story-page.mts` serves it at
`/stories/<anything>-<story id>`, rendered on request rather than at build time like
`/guides`, because a story has to exist the moment the owner sends it.

Both native readers load the same responsive blog post as the website. The canonical
URL is `/stories/<id>`. Legacy links with `?view=app` return the same markup. Posts
use the long article, falling back to the read block for manual and older stories.
The archive at `/stories/` and its sitemap at `/stories/sitemap.xml` use the latest
100 published summaries. The app passes the user's token for protected picks.
Post responses are private and never cached. The public archive uses anonymous access.

The writer supplies sentences only. Every number and graphic is drawn from the story's
fact sheet: agents count, hot-agent list, model card, signal record with last-10 dots,
team-spot tally, streak game tiles, money meter, prop bar chart against the line, referee
gauge, wind field. Rules the renderer enforces, each with a test: a record is drawn only
when it is winning; an over/under spot record is read from the side being bet; a
moneyline price change is never called a move in points; an information-only story shows
no play even though its facts carry one; a locked reader's page contains nothing about
the bet (the server sent no facts). `star_out` has no graphic yet and
render header, reasons and words only.

**Not live:** the route ships with the website, so it exists only after this branch
reaches production, and no story is published yet. Tests:
`npx vitest run src/features/stories`.

## Story reader (iOS)

`Reader/StoryFlowView.swift` is a story from start to finish: the big-play intro when
`dramatic_intro` is on, then the story page. `StoryPresenter.shared.current` is the one
story on screen; the tab shell presents it full screen through the `StoryCover` modifier
(`MainTabView`). The page loads underneath the intro, so it is ready when the intro ends.

The page is a web page shown in the app (`Reader/StoryWebView.swift`, `WKWebView`) under a
native header (close, address, share) and a native bottom bar. Tapped HTTPS links open externally without the reader token. The page never has to know it is in an app,
because everything that touches the app is a native button:

| Button | What it does |
|---|---|
| **Save pick** | `StoryPickActions.watchlistPick` turns the standard pick into a `WatchlistPick` with the same builders the game cards use, so a pick saved here and the same pick saved from its game card are one entry. Tapping again removes it. The button reads Saved from the Watchlist itself. Several picks: "Save all N picks". |
| **Open game** | Closes the story and opens the game card (`MainTabView.openStoryGame`, matched on `game_key`). A game that is not on the loaded slate lands on that league's feed. |
| **Open player** | For a prop: closes the story and opens the player's prop page (`tabStore.openProps`). |
| **Unlock the pick** | Shown instead of Save pick when `get_story` returns `picks_locked`. Closes the story and opens the paywall. |

A story about several games gets "Open games" and a chooser. An information-only story
has no Save pick button.

`StoryReaderService.fetch(id:)` reads a story through `get_story` into `StoryPage`.
`StoryPresenter.open(id:)` does the same and loads the page from
`wagerproof.bet/stories/<id>` with the user's token. Notification taps and the
Stories list both use this presenter. In Debug builds, Settings → Preferences → Trigger Last Article Push
schedules one local notification after eight seconds. It uses the newest published
story’s title and public teaser. If the archive is empty it uses the writer preview
bundled in StoryPreview/writer-preview.json, with the Bucks story as a fallback.
Open Test Article opens the bundled preview directly. These controls do not send
a broadcast. The bundled preview has sharing disabled and is excluded from Release.
What’s New replays the tour. Developer → Simulate Freemium selects legacy free
for the current session. Turning it off restores actual access.
For an automated preview, launch with
`-uiScreenshotMode mainTabs -offlineBackend -storyFlowPreview` (add
`-storyRevealArt team|player|over|under`). The preview plays the intro and saves the pick
by itself; Open game needs a tap.

## Big-play intro (iOS)

`Reader/StoryRevealView.swift`. Only for stories the owner switches it on for; every other
alert opens the story directly. The sequence:

1. The owner's phrase slams in while streaks race into the centre. It is `stories.intro_title`
   (default "Big Play", 24 characters at most), set on the Audience screen with quick picks
   for Big Play, Huge Edge, Major Insight, Sharp Alert and Lock In. The same phrase is the
   small label above the prompt and above the pick.
2. A charging core with **HOLD TO UNLOCK** in large type directly above it. The user
   holds for three seconds: a 3-2-1 count replaces the bolt, the ring fills, rays lengthen,
   streaks accelerate, the screen shakes harder and the haptic ticks tighten, with a thud
   on each count. Letting go early resets it.
3. It detonates: white flash, four shockwaves, 260 streaks.
4. **The pick is the hero** ("THE PLAY" over the pick title), the headline is the tag line
   under it, and a **Read the full story** button appears. There is no auto-advance: the
   button is the only way on, so the pick stays up as long as they want it.

The reveal carries one picture so a glance says what the play is (`StoryRevealView.Art`):
a spread or moneyline shows the **team logo**, a player prop shows the **player's face**
with a small over/under arrow, and a total shows **both teams' logos** (a total names no
team, so without them nobody knows which game it is) with a **green up arrow** (over) or
a **red down arrow** (under). The view takes image addresses; choosing them from a real pick is
part of the notification wiring, which is not built.

The hold is timed against the clock (`holdSeconds = 3`), not counted in timer ticks: a
busy main thread fires the timer late, and counting ticks stretched it to about six
seconds. Measured at 3.0s in a simulator recording.

An information-only or locked story has no pick, so the headline is the hero. With Reduce
Motion on, the field, flash and shake are dropped and the count and ring still work.
The picture is chosen from the pick by `StoryPickActions.art`: team logos from the
app's own logo tables (a school with no logo on file shows its short name), and the
player's photo from today's prop boards (initials when the player is not on one). A story
with several picks leads with the first and adds "+N more picks inside".

**Not wired to a notification yet.** To watch it: launch with
`-uiScreenshotMode mainTabs -offlineBackend -storyRevealPreview` (holds itself).

## Owner screens (iOS)

Admin-only, reached from Settings → Admin → Story triggers (also first on the Developer
page). The row is
hidden unless `AdminModeStore.isAdmin`, and the tables are RLS-gated to admins as well.

- `Wagerproof/Features/Stories/Admin/StoryInboxView.swift` — candidates from yesterday
  onward, best first, with tier, trigger type, lead pick and top three reasons. Filters:
  All, Major, Agents, Players, Sent.
- `StoryTriggerDetailView.swift` — the score reasons with their points, the subjects with
  a checkbox each (writes `removed`), and Dismiss (sets the candidate `dismissed`).
- `WagerproofServices/StoryAdminService.swift` reads and updates the tables directly;
  there is no RPC in front of them. Models are in `WagerproofModels/EdgeStory.swift`.

- The trigger screen also has the notes box and **Write it up**, which opens
  `StoryWriterChatView.swift`: the owner's notes, each draft (headline, the notification
  as it will arrive, the public teaser and full article), "Use this one" on earlier drafts, and a reply box.

## The writer

`supabase/functions/story-writer/` was deployed and previewed on 2026-12-30.
Editor writes require a user JWT and `has_role('admin')`. Preview reads the
two admin-only tables with the caller’s credentials under RLS and never switches
to the service key. Generation needs `OPENAI_API_KEY`. `STORY_WRITER_MODEL` overrides the default
`gpt-5.6-luna`. It calls `/v1/responses` with a strict JSON schema.

| Action | Body | Does |
|---|---|---|
| `preview_candidate` | `candidate_id`, optional `subject_id`, `notes` | Returns a draft, warnings and facts without changing the candidate or creating a story |
| `start` | `candidate_id`, `notes` | Snapshots the fact sheet into `stories.facts`, writes the first draft. A trigger that already has a story continues its thread instead |
| `start_manual` | `notes`, optional `pick_title` | Writes from the owner’s own notes without a trigger |
| `reply` | `story_id`, `message` | Replays the thread and writes a new full draft |
| `use_draft` | `story_id`, `message_id` | Makes an earlier draft the current one, no model call |

Nothing calls it on a schedule: a story is written only when the owner asks.

The model returns `headline`, `push_title`, `push_body`, `teaser`, `article` and `note`.
The voice guidance in `writer.ts` starts with the editor’s opinion and the game situation.
One angle can run as a single section with an empty heading. Change sections when the
subject changes. The iPhone editor and the web reader show the full article. Older
clients get the first two paragraphs in the `read` block, derived from that same article.

`guard.ts` checks numeric tokens against the fact sheet and the owner's notes (including
rounded decimals and shares as percentages). It also flags empty sections, duplicate
paragraphs, stock setups, generic headings, exposed prop sides and certain inverted
grading claims. For prop streaks, the writer receives results at both historical and
current lines. The chart colors the bars against the current line. The writer makes one repair attempt and
returns outstanding warnings to the editor. These checks cannot verify a number’s meaning
or catch spelled-out numbers. Run `deno test --no-lock supabase/functions/story-writer`.

**Notification text.** The owner's rule is that every notification carries emojis and
reads as a tagline people want to tap, without him asking. The prompt says so and the
guard enforces it: `push_title` must start with an emoji and `push_body` must contain
one, or the draft goes back for its one repair pass. `read` and `article` must have none.

## Agent combination triggers

`agents_model`, `agents_model_signal` and `agent_fade` are built in the worker
(`agents-v3/src/stories/agentCombos.ts`), not in SQL, because agent picks are in MAIN
and models/signals in the sports DB. Two feed functions return one jsonb array each
(a table result would be cut at PostgREST's 1000 rows): `story_agent_majorities`
(MAIN) and `story_signal_sides` (sports DB). They are joined by game id. NBA and NCAAB only.

- **Fires only on a winning record.** Each trigger counts how past games like it did:
  the 30-day record if winning, else 15, 10, then 5 days. No winning window, no trigger.
- **The record is re-counted every run** from graded picks, so the number on a story is
  current the day it shows. Facts carry `record_wins` / `record_losses` / `record_days`
  for users and `season_wins` / `season_losses` for the owner.
- **A fade needs a winning signal.** `story_signal_sides` carries each signal's
  `season_wins` / `season_losses`. A fade fires only on a signal that is winning this
  season, and not when our model or a winning signal backs the agents. The same rule
  is applied to past games, so the fade record counts only fades that would have fired.
- **Consensus vs majority.** A pick that passes the consensus rule reads the record of
  past consensus picks first (`record_level`), then falls back to all majorities.

## Priority scoring

`agents-v3/src/stories/scoring.ts` gives every subject a 0–100 **priority** so the
review screen can sort by usefulness. It is deterministic; the LLM never ranks anything.

- **Base (0–40)** — the trigger's own strength: size of the money/ticket gap, streak
  length, season ROI of the signal, agents on the side, and so on (`baseScore`).
- **Confluence** — what else on the slate points the same way. Agreement adds the
  weight below; a conflict subtracts half of it.

| Supporting evidence | Weight |
|---|---|
| Our model on the same side | 25 |
| A prop flag on the same player and direction | 25 |
| A hot signal on the same side | 20 |
| Sharp split on the same side | 20 |
| Agent consensus on the same side | 15 |
| Player's last-10 form, same direction | 15 |
| Player's history vs this opponent / a team spot | 12 |
| Any other signal firing | 10 |
| Money lean, team ATS or O/U streak, referee | 8 |
| Top agents (top 15 on the leaderboard or on a 4+ win streak) | +6 each for (max 24), −3 each against (max 12) |

Each reason is stored as a plain sentence in `story_candidate_subjects.confluence`
(`[{kind, agrees, points, text}]`) — shown to the owner and handed to the story writer.
Candidate `priority` is its best subject's; `tier` is `major` (70+), `strong` (45+) or
`standard`.

Supporting evidence comes from the triggers themselves plus three evidence functions
that are never stories on their own: `story_evidence` (every signal on the slate hot or
not, model sides, money leans), `story_evidence_agents` (top agents' pending picks) and
`story_team_directory` (so "LAC @ IND", "LA Clippers @ Indiana Pacers" and "Clippers @
Pacers" resolve to one game).

Rules that exist because the first live run got them wrong:

- Two readings of the splits feed (a sharp split on the spread and one on the
  moneyline) never confirm each other.
- A straight-up win/loss streak is never evidence for or against a spread.
- A hot agent's own picks do not confirm the hot agent.
- A prop and a game bet say nothing about each other.

## Editor loop

Nothing is written automatically. The owner picks a candidate, adds notes, and asks for
a draft; the writer gets the fact sheets, the confluence sentences and the notes. The
owner then replies with changes ("lead with the birthday angle, cut the second player")
until the draft is right, and publishes. Each note and each returned draft is a row in
`story_messages`, so earlier drafts can be restored. Manual stories use the same loop
with `stories.source = 'manual'` and no candidate.

## Tables (MAIN)

- `story_candidates` — one per `(situation, group_key, slate_date)`. Status
  `new → dismissed | drafted → sent`, or `expired` once the slate day passes unreviewed.
- `story_candidate_subjects` — the matching players/teams/games. `removed` = owner took
  it out (detectors will not re-add it). `still_firing = false` = a later run no longer
  finds it.
- `story_messages` — the owner↔writer thread for a story (notes and drafts, in order).
- `stories` — what users open. `blocks` is a server-driven block list so a new story
  type needs no app release. Admin-only until `status = 'published'`.

All four are admin-only under RLS (`has_role(auth.uid(), 'admin')`); published stories
are readable by any signed-in user.

## Operating notes

- **Runs 32 times a day**: every 30 minutes from 8:00am to 11:30pm ET. Each run
  re-detects everything; the ingest only adds or retires subjects, so re-checking
  never creates a second candidate for the same situation and day.
- **Look-ahead is on purpose.** Basketball triggers cover today and tomorrow, football
  the next several days, and each subject is filed under its own game day, so a story
  can go out a day or more before the game. A game with no line posted yet carries a
  pick with the game but no bet; the next run fills it in when the line appears.
- **Started games are dropped** (`dropStarted` in `picks.ts`) once the feed's real start
  time has passed. A start that is only a placeholder (`start_time_known: false`)
  never drops a row.
- **The headline follows today's line.** For signal and agent triggers `subject_label`
  is replaced by the pick's title, so it cannot disagree with the pick under it.

- **The worker needs `CFB_SUPABASE_SERVICE_ROLE_KEY`** in the Trigger.dev environment.
  Detectors are revoked from `anon` so tomorrow's stories cannot be read off the wire
  with the key that ships in the apps.
- **One RPC per detector, not `story_detect_all()`.** PostgREST pins an 8s statement
  timeout per request; `story_detect_all()` exists for running by hand in the SQL editor.
- **A failed detector must not empty its candidates.** The worker passes the list of
  situations whose detector succeeded, and the ingest only marks subjects "stopped
  firing" within that list.
- The NBA prop board and referee assignments are empty until mid-morning ET, so the
  prop and ref detectors return nothing before then. That is expected.
- The sports-database functions are applied by hand to the CFB project;
  `supabase/migrations/` is the MAIN project's history.

## Delivery gap

On 2026-12-29 `user_push_tokens` held 394 iOS tokens and 1 Android token. Android is
not registering devices for push, so a story push would reach almost no Android users
until that is fixed.

## Android

STATUS: the reader side is ported. The intro, story page, Save pick, the game chooser,
the locked page and the Stories list were run on an emulator with local fixtures
(2026-12-30). Opening a story from a real notification has not been run. The owner's
screens are deliberately NOT ported: the owner runs everything from an iPhone.

| Piece | Android | Where |
|---|---|---|
| Story notification opens the story | built | `WagerproofMessagingService.pushRoute`, `MainActivity`, `DeepLinkRoute.Story`, `RootHost` |
| Story page inside the app (WebView, links refused, Share, Save pick, Unlock) | built | `features/stories/StoryFlowScreen.kt` |
| Big-play intro (3-second hold, owner's phrase, burst, pick, button into the story) | built, same sequence as iPhone, with the pick picture (team logo; player face; both teams with a green up / red down arrow on totals) | `features/stories/StoryReveal.kt` |
| Stories list from the side menu | built | `features/stories/StoryListScreen.kt` |
| Open game / Open player from a story | built | `openPick` in `StoryFlowScreen.kt` |
| Owner screens (trigger inbox, writer chat, audience, review & send, write a story) | not ported, by the owner's choice | |

**Android cannot receive any notification today.** Firebase is skipped when
`app/google-services.json` is absent, the release workflow has never run, and hand builds
had no such file: on 2026-12-29 `user_push_tokens` held one Android row (inactive)
against 394 iOS. A signed release now fails to build without the file
(`app/build.gradle.kts`). Getting Android users registered needs the file from the
Firebase console and a new Play release.

Debug preview of the intro: launch `MainActivity` with `--es story_preview team|player|over|under`
and optionally `--es story_title 'Huge Edge'`.

## Story page: how the data cards are grouped

`renderStoryPage.ts` draws each SIGNAL once per story, however many plays match it.
`signalsOf()` returns, for a subject, its signals (`hot_signal`, each `ncaab_matchup`
piece, and those inside a `stacked` game's angles) as `{ key, head, why, pick }`:
`head` is what is true of the signal itself (name, definition, records) and `why` is
the line about one game. The page merges signals by `key` across every subject and
draws one card per signal: definition, records, then the list of plays that match it
(`playRow`: matchup, bet, why it fires in that game). A single-play story labels that
last part "Why it fires in this game".

Everything that is not a signal (agent counts, team spots, props, weather) still goes
through `triggerGroups()` / `group()`: one card per trigger for the lead play, and one
card per later play under "Also in this story". A later play backed only by signals
gets no card of its own; it is already listed under each signal.

Records always headline with the WIN PERCENTAGE and print the record under it
(`recordBig`, and `statCell` for the side-by-side "This season" / "Past seasons" pair).
The one exception is a recap's day record ("3-1"), which stays a record.

## Story page: the picks come first

When a story shows its picks, every bet sits ABOVE the article: the broadcast ticket
carries the lead bet and `picksOnTop()` lists the rest, grouped by game. Nobody has to
read the column to find the bet.

A `stacked` game keeps its bets on its angles (`facts.angles[].facts.pick`), one per
trigger, often several different bets on one game. Both the page (`picksOf`) and the
writer (`picksOf` in `story-writer/index.ts`, which fills `stories.picks`) read them from
there and de-duplicate by title. Reading only the top-level `facts.pick` left every
stacked story with `picks = []`, which makes `has_picks` false and hides the bet
everywhere. `reply` repairs an older draft's empty `picks` the next time it is revised.

## The writer: voice, what it is given, and what is checked

`supabase/functions/story-writer/writer.ts` holds the prompt. The writer is a confident,
slightly smart-ass sports voice that explains things in plain words; the pick is stated
plainly near the top of every play's section; a single play runs roughly 350 to 600 words,
and a multi-play story explains a shared signal ONCE and spends each later section on what
is different about that game.

Before the first draft, `enrich()` in `index.ts` widens the fact sheet (both fail soft):

| Added | From | Notes |
|---|---|---|
| `subjects[].context` | `story_games_context` RPC on the sports DB (`scripts/sql/story_game_context.sql`) | Team form and streaks, who is listed out, our model's numbers, KenPom ranks. Called with `CFB_SUPABASE_URL` + `CFB_SUPABASE_ANON_KEY`. Keyed by the pick's `sport:game_id` |
| `research` | A separate OpenAI call with the built-in `web_search` tool (`STORY_RESEARCH_MODEL`, default the writer's model; 40s cap) | News from the last five days, one sentence per item with source and date |

The writer itself has NO search tool. Research joins the sheet first, so the rule "every
number comes from the fact sheet" still holds, and the writer lists the news it used in its
note to the owner. Recaps are not enriched.

`guard.ts` sends a draft back once when it breaks a rule. Added 2027-01-02:

- The notification has a fixed format, modelled on Action Network's:

  ```
  📈 66% BOWL SYSTEM 🏆
  This 82-42 postseason system is active for the Liberty Bowl 👉
  ```

  `push_title`: capitals, at most 32 characters (`PUSH_TITLE_MAX`, one line of a lock
  screen; iOS `StoryAdminService.pushTitleMax` must match), exactly two different emojis,
  one at each end, leading with the strongest number. `push_body`: one sentence of at most
  110 characters (`PUSH_BODY_TARGET`) ending with 👉 and no other emoji.
- A win percentage is the one number the writer may derive. `winRates()` adds the rate
  for every record on the sheet to the allowed numbers, so "62%" passes when the sheet
  holds 38-23 and a wrong percentage is still sent back.
- Header emojis used by the last five stories are passed in and rejected (`recentEmojis`),
  so alerts do not all open with the same picture. The closing 👉 is exempt.
- An agent named in the article must be introduced as an agent in the paragraph where it
  first appears (`agentNames` / `unexplainedAgents`): agent names can be anything, including
  a real athlete's.
