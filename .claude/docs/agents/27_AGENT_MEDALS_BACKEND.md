# Agent medals backend

The server decides and stores which of the 44 agent medals an agent has earned. Awards are permanent: a cold run, a regrade or losing followers never removes one. Quick Start isn't part of the catalogue. No grading code is involved.

These are separate from the account achievements (`user_achievement_*`).

## Files

| Part | File |
|---|---|
| 38 medals from settled bets | `supabase/migrations/20261224170000_agent_history_medals.sql` |
| Other 6 medals, storage, queue, app functions | `supabase/migrations/20261224180000_agent_achievements.sql` |
| Tests | `supabase/tests/agent-history-*.test.mjs`, `supabase/tests/agent-achievements.test.mjs` |

Apply them in that order. The second refuses to install without the first.

## App functions

Signed-in users only. Tables have no client access.

| Function | Returns |
|---|---|
| `get_agent_medals(p_avatar_id)` | `achievement_id, grade, earned_on`. The owner always; others only while the agent is public, otherwise no rows. |
| `get_unseen_agent_medals()` | `avatar_id, achievement_id, grade, earned_on` for the caller's own agents. |
| `ack_agent_medals(p_awards)` | Nothing. Takes `[{avatar_id, achievement_id, grade}]`; entries for other people's agents are ignored. |

- Both reads return each medal **once, at its highest grade**. Every grade is stored. Acknowledging a grade also covers the lower ones.
- Tiered customers without Pro get error `42501` from `get_agent_medals`, like the other agent reads. `get_unseen_agent_medals` returns no rows for them, and the medals stay unseen.

## Rules added here

- **Patience:** 50 settled tickets and 10 finished days with a real pass. A real pass is a successful daily run with games available, model output, a clean empty answer, and no pick or parlay for that date from any run. Runs for owners without Pro are also stored as `succeeded` with 0 picks, so status alone isn't enough. Slates skipped for being too small don't count.
- **Word of Mouth, Beacon:** 10 or 100 current followers, each for 7 days or more, not counting the owner. Public agents only. A trigger sets `followed_at` for signed-in users, so a client can't backdate a follow.
- **Contender, Headliner, Titleholder:** in the top 100, top 10 or first place for 7 captured days in a row, with 100 settled tickets on the day it's awarded. Public agents only.

## Ranking snapshots

- `capture_agent_rank_snapshot()` saves the top 100 from `get_leaderboard_v2` (all time, overall), so the order always matches the leaderboard. The first capture of an Eastern day stands.
- A day that wasn't captured neither counts nor breaks a run, and is never filled in later. An empty leaderboard isn't captured.
- An agent missing from a captured day loses its run. So does going private, even between two snapshots.
- No ranking history existed before this, so the first of these medals can arrive on the seventh captured day.

## How it runs

1. Triggers on picks, parlays, legs and agent visibility add a queue row. They calculate nothing, so grading doesn't wait for medals.
2. `drain_agent_medal_queue()` checks one agent at a time and commits after each. A failure is saved in `agent_medal_state.last_error` and retried up to 5 times, then again by the daily job.
3. A primary key on agent, medal and grade prevents duplicates.

| Cron job (UTC) | When |
|---|---|
| `agent-medals-drain` | Every minute, for about 20 seconds at most |
| `agent-medals-rank-snapshot` | 11:30; 12:30 and 13:30 do nothing unless the first failed |
| `agent-medals-daily` | 11:40. Finds medals that needed time to pass: closed days and months, passes, follows |

## Which medals celebrate

- Agents that existed at install are checked once and those medals are saved as already seen.
- Agents created later celebrate from their first medal.
- A medal dated more than 45 days ago is saved quietly, so a bulk regrade doesn't set off old celebrations.
- A lower grade earned after a higher one is saved quietly.

## Operations

```sql
-- Import progress and errors
SELECT count(*) FILTER (WHERE needs_import) AS waiting, count(*) FILTER (WHERE last_error IS NOT NULL) AS errors FROM agent_medal_state;
SELECT count(*), min(run_after) FROM agent_medal_queue;

-- Check one agent now
SELECT refresh_agent_medals('<agent id>');

-- Pause. The queue keeps collecting; run the cron.schedule line from the migration to resume.
SELECT cron.unschedule('agent-medals-drain');
```

Run `CALL drain_agent_medal_queue();` on its own, outside a transaction, because it commits as it goes.

## Limits

- A medal earned from a wrong grade stays after the grade is corrected. Removing one is a manual delete.
- Unfollowing deletes the row, so only today's followers can count.
- Medals update about 1 to 2 minutes after grading, longer during the first import.
