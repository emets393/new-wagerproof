# Hail Trivia: the Michigan football party game (`/play`)

A Kahoot-style family game. A laptop on the TV hosts; everyone else joins from a phone by scanning the QR code
or typing the 4-letter code. It lives outside the site's layouts and auth (no account needed) and is lazy-loaded,
so none of it ships to regular visitors. Entry points: the button at the bottom of the landing page (signed out)
and of the settings popup (signed in), both `PlayEntryButton.tsx`.

## How a match runs
- The laptop only displays the game (it opens the lobby and drives the clock). The **host is a player**: one phone
  taps “I'm the host” (`play_claim_host`) and gets the controls: season range, Kick off, the round-1 pick (no
  clock), Pause/Resume, Skip video / Next, Rematch. All of these go through `play_host`, which checks the seat and
  then uses the lobby's key server-side. The host role frees up if the host's phone is gone for a minute.
- **Pause** sets `paused_at`. Every clock freezes at that moment (TV, phones, clue schedule, reveal countdown, video,
  music), answers and hints are refused, and Resume shifts `phase_started_at`/`phase_ends_at` forward by the pause.
- 10 rounds × 3 questions. A new game type every 2 rounds, picked by whoever is in last (the host picks round 1;
  the TV auto-picks if the picker stalls).
- Every round opens with a clip from `public/play/videos/` (five, in rotation: `VIDEOS` in `games.ts`; the server
  stores `video = round - 1` and the client takes it mod the clip count).
- The first round of each game type then shows a how-to-play screen (phase `rules`: directions + scoring from
  `GAMES[].rules/scoring`) until the host taps **Ready**.
- Each question has a server-side deadline. The server pulls it in as soon as every connected phone has locked
  in or pressed **Give up**, so nobody waits out the clock.
- Phones are controllers only: timer, answer input, **Hint** (−200 points, private to that phone), **Give up**.
  The question itself is on the TV.

## Leaving, ending, starting over
- **Home** (TV top bar, TV setup screen, phone header) goes to `/play` and ends nothing.
- **End game** (TV top bar, host phone bar; two taps) calls `play_end`: the lobby jumps to `finished`, phones
  show final standings with **Leave game**, and the TV drops its saved session and shows the setup screen.
- The `/play` start page never auto-resumes: **New game** / **Join with a code** clear the saved session first;
  **Resume** / **Rejoin** buttons appear only when one is saved.

## Files
| File | What it is |
|---|---|
| `PlayApp.tsx` | Routes: `/play` (choose), `/play/host` (TV), `/play/join` and `/play?code=` (phone) |
| `HostScreen.tsx` | The TV. Drives the game: closes questions at the deadline, plays videos, auto-advances reveals. Renders on a fixed 1600×900 canvas scaled to the window |
| `PhoneScreen.tsx` | Join form, game picker (for last place), answer inputs, per-question result |
| `components/GamePicker.tsx` | The coach in the middle with the 9 games around him; he points at the selected one. Tiles are hand-placed (`SLOTS`), and the pose is the nearest of his 8 (`public/play/coach/`, `up-left` is the mirrored `up-right`) to the real angle from his shoulder to the tile, so moving a tile re-aims him. The two tiles under his feet share `down`. Tap, then Start. The TV mirrors a phone picker live via `play_preview` |
| `components/tv.tsx` | Per-game TV question and reveal stages |
| `components/visuals.tsx` | US map pin, formation field, box score, stat card, jersey |
| `api.ts` / `useLobby.ts` | RPC wrappers, saved sessions, realtime lobby state and server clock |
| `match.ts` | Typo-tolerant name suggestions for the phone (prefix, substring, or 1–2 typos per word). Players tap a name instead of spelling it |
| `callAudio.ts` | Hear the Call clip URLs (`public/play/calls/`) |
| `components/PhotoPuzzle.tsx` | Photo Puzzle board: the photo cut 5×4, pieces dropping in on the TV's clock |
| `sound.ts` | Synthesized SFX and drumline. Drop a licensed recording at `public/play/audio/victors.mp3` and it plays during questions instead |

## Backend
Everything runs on the CFB Supabase project. The tables are `mich_play_*`, and scoring and the clock live in
security-definer RPCs, so a phone can't see answers or fake a score. Schema and rules:
`research/michigan-trivia/play_schema.sql` (apply with `play_load.py`). Questions come from `mich_next_question`;
see `research/michigan-trivia/README.md`.

## Name That Lineup (`guess_season`)
Despite the id, players no longer guess the season: the season is shown, with its starting offense and defense
(circles colored by drafting NFL team), and players name starters. Each right name returns its circle index(es)
(`spots`) and gets a check; wrong names are free. 100 per starter; the hint pulses an unnamed starter's circle
with his first name (−100). The TV shows how many players have named each starter.
Circles show the drafting team's logo (ESPN CDN; old names use the franchise's current logo). Transfers, drafted
out of another school, say so under their circle ("via UCLA"; `via` comes from `mich_player_clues.clue4_note`),
the same fact the old Guess the Player draft clue showed. Hints only point at drafted starters.

## Hear the Call (`hear_the_call`)
A famous Michigan broadcast call (≤15 s, giveaway names, teams and years bleeped) plays on the TV once; players
pick the game from four choices (single choice, never typed). Scoring and the 50/50 hint are Season Trivia's;
50 seconds, so the host's "Play again" (TV button, or the host phone's bar → `play_host('replay_call')` →
`call_replays`) fits several listens. The reveal is silent (normal 12 s) unless the host taps Play again, which plays the clean version. Answers read
"2024 - Michigan vs. Ohio St." (`mich_game_label`; no bowl names, State → St.).
- Audio is served from the site: `public/play/calls/{bleeped,clean}/NN.mp3`, where NN = `mich_calls.call_id`.
- Clip metadata: `research/michigan-trivia/hear_the_call_clips.json` → `load_calls.py` → `mich_calls`. Decoys
  are three real Michigan games labeled the same way (`mich_game_label`): the same opponent another year,
  another game that season, one nearby; only conference, bowl, ranked or Notre Dame games; never the same label
  as the answer.

## Photo Puzzle (`photo_puzzle`)
Replaced Guess the Player in the picker (owner call 2026-12-21: nobody was getting those; `guess_player` still
works on the server but isn't offered). An in-game photo of one notable player (never a headshot) is cut into
20 pieces (5×4) on the TV; one is in at the start and another drops in every 2 s, so all are in by 38 s of 45.
The order is seeded from the photo id (a refreshed TV rebuilds the same board) and saves the middle, where the
face and number usually are, for late. Players type the name; scoring is Guess the Player's (400–1,000 by
time left). Hints: position and years, then first name (−200 each). The reveal shows the whole photo.
- Photos are served from the site: `public/play/photos/<photo_id>.jpg` (≤1400 px).
- Pool: players who were drafted or are in the easy tier, not still playing. Photos come from each player's
  Wikimedia Commons category, checked by eye: game action, Michigan uniform, the player clearly the subject.
- List: `research/michigan-trivia/photo_puzzle_photos.json` (photo, player, season, credit, source page) →
  `load_photos.py` → `mich_photos`. A player is in play when any of his Michigan years falls in the range.

## Hints
Every hint on a multi-answer game points at a different player: `mich_play_answers.hinted` remembers who this
phone has been hinted, and players it already named are skipped. Hints give the first name (list games add
position and years; Name That Lineup lights up the circle). Stat Line: jersey, then first name. Photo Puzzle:
position and years, then first name.

## Phone layout rule
The phone is a controller; the TV carries the question. The keyboard covers the bottom half of a phone, so on
typing games everything needed while typing sits at the top: sticky timer, hints (newest first), Hint / Give up,
the name box, suggestions (4 while the keyboard is up), and the right/wrong result right under the box.
`useKeyboardOpen()` (visualViewport) hides the page header, host bar and pick list while the keyboard is up.
Tapping a suggestion keeps the box focused (pointerdown preventDefault); Go on the keyboard takes the top
suggestion. The picker's Start bar is pinned to the bottom of the phone.

