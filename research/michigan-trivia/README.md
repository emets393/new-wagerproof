# Michigan football trivia warehouse

Michigan Wolverines football data for 1986–2026, stored in `mich_*` tables in the CFB
Supabase warehouse (`jpxnjuwglavsjbgbasnl`). Only the Michigan trivia game uses these
tables: no betting surface, model or agent reads them. RLS is on and lets the anon key
read; there are no client writes.

The game mostly asks four kinds of question:

- most X in a game, a season, or a career
- who led the team in X in a given season
- jersey numbers
- hometowns

The player tables below exist to answer those.

## Tables

| Table / view | What | Years |
|---|---|---|
| `mich_letterwinners` | Every letterwinner in program history: jersey(s), position, letter years, hometown, high school, and NFL draft (`draft_year`, `draft_round`, `draft_overall`, `draft_team`; null = never drafted). **`player_id` is the join key for all player stats.** It is renumbered on each rebuild, so don't store it in the game: key saved questions by name and letter years. | all-time |
| `mich_player_game_stats` | One row per player × game × category (rushing, passing, receiving, defense, interceptions, kick/punt returns, field goals, punting, fumbles, scoring), both teams | 1986–2026 |
| `mich_player_season_stats` | One row per Michigan player × season × category; `source` says whether it is the official season report or a sum of game rows | 1986–2026 |
| `mich_player_career_stats` (view) | Sum of the season rows per player | |
| `mich_season_leaders` (view) | Top 5 per season × category on the headline stat (`team_rank`) | |
| `mich_records` | Official record book top-N lists: game, season and career; individual, team and opponent | all-time |
| `mich_games` | Schedule, score, venue, attendance, both teams' AP rank going in, rivalry name | 1986–2026 |
| `mich_seasons` | Record splits, final AP/Coaches/CFP rank, bowl result, captains, MVP | 1986–2026 |
| `mich_coaches`, `mich_coach_seasons` | Head coaches and records by season | all-time |
| `mich_game_team_stats` | Team box score | 2004–2026 |
| `mich_team_season_stats` | Team season totals | 1986–2026 |
| `mich_drives`, `mich_plays` | Drive and play-by-play | 2001–2026 |
| `mich_roster` | Per-season roster (CFBD from 2004, Wikipedia earlier; `source` column) | 1986–2026 |
| `mich_draft_picks` | Every Michigan NFL draft pick, all-time (Wikipedia's list, with CFBD filling gaps): round, pick, overall, position. `nfl_team` is the team's name at the time (1998 Woodson = Oakland Raiders). `pro_bowl` / `mvp` / `hall_of_fame` come from Wikipedia's highlighting. `player_id` links to `mich_letterwinners`, and all 199 picks since 1987 are linked. | 1937–2026 |
| `mich_nfl_careers` | NFL career of every Michigan player who made a roster: one row per stint with a franchise, in order (Woodson: Raiders 1998–2005, Packers 2006–12, Raiders 2013–15). `team_name` is the team's name when the stint began. A season counts when he was active, inactive, or on a reserve or injured list, or recorded a stat. Practice squad, cut and free-agent weeks don't count. From nflverse rosters (weekly from 2002) and game stats (1999+). | 1987–2026 |
| `mich_player_clues` | The progressive map game: one row per letterwinner, with clue columns in reveal order. (1) position plus his real letter years (`clue1_window_start`/`_end` = first and last letter season; this was a fuzzed 5-year window until 2026-12-14, which showed years players never played); (2) high school, hometown, state and map pin (`clue2_lat`/`clue2_lon`); (3) jersey(s); (4) drafted by, or `clue4_drafted = false`, with a `clue4_note` for transfers drafted from another school ("drafted out of Clemson"); (5) every NFL team after the drafting one. `fame_score` (honors, draft round, NFL seasons, Pro Bowl/MVP/HOF) is for picking recognizable players: `last_year >= 1986 and fame_score > 0` gives 346. | all-time |
| `mich_player_aliases` | Every name a fan might type for a player, for checking typed guesses: `display` (the name shown everywhere), `formal` (the letterwinner list: "Christopher Calloway", "Tshimanga Biakabutuka"), `printed` (variants seen in box scores and other sources), `nickname` (Chris/Christopher, Mike/Michael, quoted nicknames like "Jumbo"), `famous` ("Shoelace", "Touchdown Tim", "Old 98") and `surname`. Match on `alias_norm`: lowercase with spaces, punctuation and accents removed, so "Chris Calloway" becomes `chriscalloway`. Surnames match several players by design; the game decides whether a surname alone counts. | all-time |
| `mich_jersey_best` | "Best player to wear #N": one row per number per player who wore it, ranked by `score_in_number` (points earned while wearing it). `breakdown` lists every point, e.g. `{"points": 15, "what": "1997 Heisman Trophy"}`, so the reveal can show why. Season honors go to that season's number (Braylon Edwards: #1 = 63, #80 = 4). For pre-1986 players with several numbers and no record of which season went with which, the whole career counts under each number and `jersey_years_known = false` (Harmon #6/#98). Built by `jersey_best.py`. | all-time |
| `mich_jersey_players` (view) | The numbers game, "name players who wore #N", with no ranking: one row per player per number, with position, years and `fame_score` for weighting answers. Numbers start in 1913 and are near-complete from the 1920s. Since 1986 a number has 13 players at the median (#3: 22); a few are rare (#98: 1). | 1913–2026 |
| `mich_jersey_scoring` | The points rules behind it, so the game can show them: Heisman 15, consensus All-American 10, first-team All-American 6, national award 8, Big Ten MVP/POY 6, first-team All-Big Ten 4, team MVP 4, team stat leader 2 each, record-book top-10 1 each (max 5), first-round pick 5, College Football Hall of Fame 10, and so on. Stat-leader points exist only from 1986 on, so older players lean on honors. | — |
| `mich_formations` | The formation game ("guess the Michigan season"). For each season and side there are 11 spots, each with the player who started there most, his `jersey`, `nfl_team` (the team that drafted him, or `'N/A'`) and `x`/`y` to draw him: offense behind the line is negative y, defense upfield is positive. `role` is QB/RB/FB/WR/TE/LT/LG/C/RG/RT/OL or DE/DT/NT/LB/CB/S/DB. A player who led two spots fills only one. When a source lists more than 11 spots (3 WR, 2 TE), the ones with the fewest starts are dropped. 1998 and 2003 defense and the 2020 offense list 10. Names are as fans know them ("Greg Skrepenak"). | 1986–2026 |
| `mich_season_starters` | Every player who started at each lineup spot, with games started (the full depth behind `mich_formations`). 1986–2022 and 2025 come from the Bentley Library team pages; 2023, 2024 and 2026 have no Bentley capture and are counted from MGoBlue box-score starter flags, which use generic OL and DB roles. | 1986–2026 |
| `mich_awards` | Every honor, one row per player, honor and season (2,645 rows). `category` groups them: All-American, All-Big Ten, National award, Big Ten award, Big Ten weekly, Hall of Fame, Academic, Coaching, Team award, Special award. All-American and All-Big Ten collapse every selector into one row: `team` is the best team any selector gave, and `selectors` lists each one (`AP-1, Walter Camp-1, FWAA-2`). Consensus All-American is a separate award row. `result` is winner / co-winner / finalist / semifinalist / quarterfinalist / candidate / consensus / inducted, or a Heisman finish such as `5th`. Finalists are included, so filter `result = 'winner'` for "who won". Hall of Fame rows use the induction year as `season`. `player_id` links to `mich_letterwinners` (about 98% of player rows since 1986). | 1898–2026 |
| `mich_recruits`, `mich_poll_ranks` | Recruits, weekly AP/Coaches/CFP top 25 | various |
| `mich_wiki_sections` | Wikipedia article text by section, for writing questions | 1986–2026 |

## Sources by year for player stats

| Years | Per-game lines (`source`) | Season totals (`source`) |
|---|---|---|
| 1986–1996 | Bentley Historical Library official game sheets: scanned, transcribed by reading the images, arithmetic-checked (`bentley`) | sum of game lines, with record-book override where the player-season is in a record-book list |
| 1997–2026 | MGoBlue official box scores (StatCrew, both teams, defense included, jerseys) (`mgoblue_box`) | official MGoBlue season report (`official_report`); 2018, and 2008 defense, are box-score sums because those reports are missing |
| 2004–2026 fallback | CFBD box scores (`cfbd`), only for a game with no MGoBlue box score | |

Precedence per game: MGoBlue box score, then Bentley, then CFBD. A Bentley or CFBD line
that disagrees with a record-book single-game record is set to the record-book value, and
`source` ends in `; record book override`. The same applies to game-sheet season sums. Game
sheets can be short of the official figure because of a missing sheet or a later film
revision of defensive stats.

After the build, `check_against_record_book.py` compares every 1986+ individual game and
season record to these tables. The 7 remaining disagreements are between two official
sources, and the tables keep the report or box-score value:

- the record book has the wrong date for Navarre's 4-TD 2002 game;
- Foote 2001, Crable 2007, Winovich 2017, Woodley 2005, and Charlton 2016 sacks/TFL differ by a half or one.

Season reports can be pulled with `parse_season_reports.py` (1997–2026, no 2018).

## Pipeline

```bash
V=research/.venv/bin/python
$V research/michigan-trivia/pull_cfbd.py            # CFBD -> data/raw/<kind>/
$V research/michigan-trivia/pull_wikipedia.py       # season + program articles
$V research/michigan-trivia/pull_bentley.py         # Bentley game-sheet PDFs (Wayback Machine copies)
$V research/michigan-trivia/repair_bentley.py       # re-fetch captures truncated at 1 MiB
$V research/michigan-trivia/pull_mgoblue_box.py     # every 1997-2026 box score from mgoblue.com stats pages
$V research/michigan-trivia/parse_season_reports.py # official season stat reports -> data/season_reports_json/
#   -> transcribe sheets per extract_bentley.md into data/bentley_json/, check with validate_bentley.py
#   -> season reports into data/season_reports_json/, record book into data/record_book.json
$V research/michigan-trivia/parse_letterwinners.py  # MGoBlue all-time letterwinners PDF
$V research/michigan-trivia/parse_all_big_ten.py    # media guide All-Big Ten first team + Academic All-Big Ten
$V research/michigan-trivia/parse_all_big_ten_wiki.py  # 2nd/3rd team + selectors from Wikipedia's yearly All-Big Ten articles
#   honors pages (All-Americans, national awards, HOF, Big Ten awards, players of the week) were transcribed
#   from the media guide's page images into data/honors_json/conquering_heroes.json; honors.py merges it all
$V research/michigan-trivia/pull_bentley_lineups.py # Bentley season team pages (starting lineups) via Wayback -> data/raw/bentley_teams/
$V research/michigan-trivia/pull_nflverse.py        # NFL player master, rosters 1987+, weekly rosters + game stats -> data/raw/nflverse/
#   hometown map pins use the Census 2023 gazetteer (places + county subdivisions) in data/raw/census/
$V research/michigan-trivia/build_rows.py           # games/seasons/coaches/polls/... -> data/rows/
$V research/michigan-trivia/build_players.py        # player game/season tables + records + name matching
$V research/michigan-trivia/load_supabase.py        # schema.sql via Management API, upsert, then delete rows whose key left the build
```

Name matching: stat sheets print `C.WILLIAMS`, season reports print `Williams, Clarence`,
and CFBD prints `Clarence Williams`. `build_players.py` matches each Michigan line to a
letterwinner using:

- last name;
- the season falling within the player's letter years, ±1;
- a compatible first name or initial (nicknames allowed);
- the last digit of the jersey number.

Unmatched names, mostly walk-ons who never lettered, keep `player_id` null and are listed
in `data/unmatched_players.json`.

## Known gaps

- Games with no per-game player lines: 1986 Hawai'i, 1987 Northwestern, 1991 Rose Bowl
  (Washington), 1997 Northwestern, and 2001 Western Michigan.
  - For the three 1986–1991 games, the archive has no sheet or no complete copy.
  - For 1997 Northwestern and 2001 Western Michigan, MGoBlue's box-score page returns an
    error. Their official season reports still include those games.
  - 2013 Northwestern and 2020 Rutgers have the same MGoBlue error and use CFBD lines
    instead.
  - The 1988 Miami sheet has Michigan's side only.
- `mich_player_career_stats` sums season rows. For careers that include 1986–1996 seasons
  it can run a little under the official figure: Wheatley shows 4,110 rushing yards against
  the official 4,178. Use `mich_records` career lists for "most in a career" questions, and
  this view for players outside those lists.
- MGoBlue box scores link about 1% of player lines to the wrong roster profile; for
  example, Gibbons' kicks show as "Jeremy Clark". The build uses the StatCrew name
  (`checkName`) whenever the two surnames disagree.
- Bentley sheets with inconsistent printed arithmetic keep the printed numbers, with
  "sheet error" in that JSON's `notes`.
- Some Bentley pages are cropped at the left edge, which cuts the tens digit off jersey
  numbers. Treat `jersey` on Bentley rows as printed; use `mich_letterwinners.jerseys` for
  real numbers.
- About 2% of modern letterwinner entries have no hometown, because of typos in the source
  PDF. They are listed in `data/letterwinners_needs_review.json`.
- Unmatched names, mostly walk-ons who never lettered, keep `player_id` null. They are
  listed in `data/unmatched_players.json`.

### Player names
Every table shows a player under one **display name**, the one fans know ("Greg Skrepenak", "Tim Biakabutuka",
"Chris Calloway"), not the letterwinner list's formal name ("Gregory Skrepenak"). `build_players.py` picks it by
weighted vote across the sources that print everyday names: nflverse (6), the draft list (4), Bentley lineups (3),
MGoBlue box scores (2 per game) and Wikipedia rosters (1). A player none of them name gets his formal name without
middle names or initials. The formal name stays in `mich_letterwinners.full_name` and in `mich_player_aliases`.


## The question picker (for the game)

The game gets every question from one function call:

```js
const { data } = await supabase.rpc('mich_next_question', {
  p_game: 'guess_player',   // guess_player | guess_season | name_them_all | best_at_number | top5
                            // | guess_stat_line | season_trivia | the_game
  p_user: deviceOrUserId,   // any stable id; used only to avoid repeats
  p_from: 2000, p_to: 2025, // season range (defaults). Clamped to 1986 (first lineup data) and 2025
  p_difficulty: null,       // easy | medium | hard, guess_player only
})
```

- **Built per request for the season range.** Best at #N and Top 5 boards are re-ranked using only seasons in the
  range. Career-only points (draft, Hall of Fame, career records, honors given after a player's career) count
  only when the whole career is inside the range.
- **Starter rule.** Every player in any question started at least once, or was a season's main kicker or punter
  (`mich_starter_seasons`, `mich_q_players`). There is no lineup data before 1986.
- **Guess the Player is drafted players only** (owner call 2026-12-14): 124 over 2000–2025. The draft and
  other-NFL-teams clues are what make a player guessable.
- **Guess the Season shows offense and defense together** (`side: 'both'`, 22 spots, each with its `side`), and
  only for seasons with 3+ drafted starters. One side alone was too hard. Every season 2000–2025 qualifies.
- **2026 is excluded** until the season ends (`LAST_FINISHED_SEASON` in `questions.py`, and the clamp in the
  function). Players on the 2026 roster are never a Guess the Player answer.
- **No repeats.** Each serve is written to `mich_question_history` (clients cannot read or write it). Unseen
  questions come first, in random order. When all are seen, the one served longest ago returns. For the board
  games, "seen" is per season range.
- **Board sizes.** Top 5 boards are always 5. Best at #N boards are 3 to 5 (`board_size`), because usually only
  one starter wears a number at a time and a short range can't fill 5. Over 2000–2025, 47 numbers fill 5.
- **Difficulty** (`mich_q_players.tier`): career score from `mich_jersey_scoring`, with the top 20% easy, the
  next 30% medium and the rest hard.
- **Errors.** An unknown game or an empty range raises an error with a readable message. A range with no
  questions returns `{"error": "no questions for this season range"}`.
- **Guess the Stat Line** (`p_game: 'guess_stat_line'`, built by `statline.py`): one player's season as a card.
  What each position shows is in `mich_statline_config` and applies when the card is served. Edit a row to
  change which stats, honors, spot or starts appear. QB, K and P are one per season, so they show a 5-year
  window instead of the year. Offensive linemen have no stats, so their card is spot + starts + honors, and
  only seasons with an All-American, All-Big Ten (first to third team), national or Big Ten award, or a
  captaincy make a card. Honors shown are those plus team MVP: no academic, weekly or internal team awards.
  `hint_jersey` is for an optional extra clue. The thresholds for which seasons get a card (`min_to_qualify`,
  e.g. 100 pass attempts) apply at build time. 2023 and 2024 linemen and DBs show the generic spot OL/DB.
  Over 2000–2025 there are 660 cards.
- **Season Trivia** (`p_game: 'season_trivia'`, `team_games.py`): multiple choice about a season, with the answer
  and three wrong options in `choices`. Kinds: wins, record, Big Ten record, head coach, final AP rank, bowl
  game ("No bowl game" is an answer in 2008, 2009, 2014 and 2020), postseason opponent, and how far Michigan
  went in the playoff (2021–2023). 280 questions over 1986–2025. Bowl names are in the game notes only from 2002;
  `BOWL_BY_SEASON` names the earlier ones, and the build checks each against the opponent on the game row.
  Bowls keep the name they had that year (2007 Capital One Bowl, 2024 ReliaQuest Bowl).
- **The Game** (`p_game: 'the_game'`): the Michigan-Ohio State team box score, guess the season. 2004+ uses the
  official box. 1986–2003 is rebuilt from player lines with core stats only. That rebuild matches the official
  rushing totals exactly, and its passing equals its receiving in all 18 of those games. `hints` come in reveal
  order (rankings, Michigan coach, final score), plus `quarters` where line scores exist (2003+). Possession and
  penalties are left off where the feed is broken (possession before 2012). 39 games; there was none in 2020.
- To add a Top 5 board, add a row to `TOP5` in `questions.py`: a stat column from `mich_player_season_stats`
  or `mich_player_game_stats`, and a kind (`season`, `total` or `game`).
