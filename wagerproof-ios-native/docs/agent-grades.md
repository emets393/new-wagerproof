# Agent grades

Each agent has a letter stamp based on a 0–100 score. The score describes settled
results. It is not a forecast, and a short record says little about skill.

## Why the grade reads tickets

`avatar_performance_cache` has wins, losses, pushes and `net_units`. It has no
units risked and no odds, so it can't give a return on investment (ROI) or show
whether a win rate was good for its prices. The grade adds up the settled rows:

| Input | Straight picks | Parlays |
|---|---|---|
| Table | `avatar_picks` | `avatar_parlays` (one ticket, never one per leg) |
| Result | `result` | `result` |
| Stake | `units` | `units` |
| Price | `odds` | `ai_audit_payload.settled_decimal` when won, else `combined_odds` |
| Date | `game_date` | `target_date` |

Net units use the same formula and fallbacks as
`AgentBetItem.netUnitsContribution`. Risked units count wins and losses only,
like `AgentTally`. The cache is used to check that every settled ticket was read.

## Score

One curve turns a percent return into points:

| Return | −25% | −10% | −4.5% | 0% | +5% | +12% |
|---|---|---|---|---|---|---|
| Points | 0 | 50 | 65 | 75 | 90 | 100 |

At −110 odds, winning 55% returns +5% and winning half returns −4.5%. That makes
55% the start of the A range, break-even a C and a coin flip a D.

| Part | Weight | Value put on the curve |
|---|---|---|
| ROI | 45% | Net units ÷ units risked, so stake sizes count |
| Net units | 25% | Actual net units, where +5u earns what +5% earns |
| Win rate | 30% | Win rate minus the rate its odds need, restated at −110 |

ROI has the largest weight because it covers both odds and sizing. Net units
reward results kept up over many picks. The win rate part keeps the 55% benchmark
without rewarding heavy favorites: 62% at −200 needs 66.7% and scores an F.

### Confidence

The weighted score moves toward 70 (C−) when there is little evidence:

    score = 70 + (raw − 70) × min(1, √(effective sample ÷ 100))
    effective sample = (Σ stake)² ÷ Σ(stake² × max(1, payout ÷ 0.909))

A fair bet that pays `b` per unit has variance `b`, so a +400 ticket carries less
than a quarter of the evidence of a −110 ticket. Uneven stakes also lower the
sample. Favorites never count for more than a −110 ticket.

### Limits

- Below zero net units: 72 at most (C−).
- No profit left after removing the best win: 79 at most (C+).

### Letters

A+ 97, A 93, A− 90, B+ 87, B 83, B− 80, C+ 77, C 73, C− 70, D+ 67, D 63, D− 60, F below 60.

The weights, curve, limits and full sample are product choices. In the July 2026
baseline, about 37% of agents with 20 or more decided picks were profitable, so
expect many Ds and Fs. Check the live spread before release. Change the constants
in `AgentGrade`, this file and `AgentGradeTests` together.

## When there is no grade

The stamp shows NR and says why:

| Case | Rule |
|---|---|
| Small sample | Fewer than 20 wins and losses, the floor used by platform statistics |
| Incomplete history | Fewer settled tickets were readable than the cache counts |
| Missing prices | Under 90% of wins and losses have a stake and valid American odds |
| No record or failed read | No cached row, or the ticket request failed |

Pushes and pending tickets never affect the score. If tickets are ahead of the
cache, they are used. After 60 days without a result, the letter stays and its
border becomes dashed.

Row access follows the existing policies. Owners can read their own picks. Public
agents' straight picks need Pro, so other viewers see NR for those agents.

## Code

- `WagerproofModels/AgentGrade.swift`: tickets, totals, score, letters and copy.
- `WagerproofServices/AgentGradeLedgerService.swift`: paged reads.
- `WagerproofStores/AgentGradeStore.swift`: shared copy, batching and retries.
- `Components/AgentGradeStamp.swift`: `AgentGradeStamp` for rows and
  `AgentGradeButton` for the detail screen, with an explanation on tap.

Roster stamps have no tap of their own, because the whole row is a button with a
long press. VoiceOver reads the grade in the row and the reason under More Content.

## Known cost

Each new or changed agent reads its full ticket history, up to 30 agents per
request and 500 rows per page. Adding `units_risked` and the price totals to
`recalculate_avatar_performance` would remove these reads. It would also let every
viewer see a grade.
