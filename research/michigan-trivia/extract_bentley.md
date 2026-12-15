# Reading the Bentley stat sheets (1986–1999)

Source PDFs are in `data/raw/bentley_pdf/<season>_<file>.pdf`. They are scanned official
NCAA "Final Statistics" packages with no text layer. A reader, either a person or Claude
looking at page images, transcribes the per-player tables into
`data/bentley_json/<pdf name without .pdf>.json`. `validate_bentley.py` then checks the
arithmetic.

## Finding the pages

```bash
pdftoppm -r 40 -gray -png IN.pdf /scratch/thumb     # thumbnails: find the per-player pages
pdftoppm -r 150 -f N -l N -gray -png IN.pdf /scratch/pg   # read those pages at 150 dpi
pdftoppm -r 300 -f N -l N -x X -y Y -W W -H H -gray -png IN.pdf /scratch/zoom  # zoom a doubtful cell
```

Each team has one or two "individual statistics" pages: a RUSHING / PASSING / RECEIVING /
PUNTING / FIELD GOAL / PUNT RETURNS / KICK OFF RETURNS / DEFENSE / PASS DEFENSE block with
a TOTAL row under each table. Read **both teams**. Skip the cover, the team-stats page and
the play-by-play. Older seasons may use a different layout; map it onto the same keys.

## Output format

```json
{
  "pdf": "1995_1995osu.pdf", "season": 1995, "date": "1995-11-25", "opponent": "Ohio State",
  "pages_read": [3, 4],
  "left_margin_cropped": {"Michigan": true, "Ohio State": false},
  "rows": [
    {"team": "Michigan", "jersey": "4", "name": "GRIESE", "category": "rushing",
     "att": 5, "gain": 2, "loss": 23, "yds": -21, "td": 1, "long": 2}
  ],
  "totals": [
    {"team": "Michigan", "category": "rushing", "att": 57, "gain": 414, "loss": 33, "yds": 381, "td": 3, "long": 44}
  ],
  "notes": "free text: anything unreadable or odd"
}
```

`team` is `"Michigan"` or the opponent's school name. `name` is copied exactly as printed,
for example `C.WILLIAMS` or `BIAKABUTUKA`. Mapping to full names happens later from rosters.
`jersey` is a string copied as printed. If the page's left edge is cut off (for example the
header reads `NN ARBOR` instead of `ANN ARBOR`), the tens digit is probably missing: set
`left_margin_cropped` for that team and still copy what is visible.

| category | keys (canonical; sheet header in brackets) |
|---|---|
| rushing | att, gain [YD+], loss [YD-], yds [TYD/NET], td, long [LNG] |
| passing | att, comp [COM], int, yds, td, long |
| receiving | rec [NO], yds, td, long |
| punting | punts [NO], yds, long, blocked [BLK] |
| field_goals | made, att, long (from the TOT made/att column) |
| punt_returns | ret [NO], yds, td, long |
| kick_returns | ret [NO], yds, td, long |
| defense | solo [TAC/UA], ast, tot, tfl, tfl_yds, sacks [SAC], sack_yds, fum_rec [F-REC], ff (if shown) |
| interceptions | int, yds, td, long, pbu [BRK-UP] (the PASS DEFENSE block) |

- Do not record averages or completion %. They can be derived.
- A trailing minus is a negative number: `21-` → `-21`.
- Leave out a key the sheet doesn't print.
- Put any column that isn't in the table above into `"extra": {...}` on the row.

## Check before finishing

Run `research/.venv/bin/python research/michigan-trivia/validate_bentley.py <json>`. Every
`FAIL` line means a number was misread: zoom into that table at 300 dpi and fix it. A sheet
whose own TOTAL row really disagrees with its rows happens occasionally. Re-read it once,
and if the disagreement is real, record it in `notes` with the words `sheet error`.
