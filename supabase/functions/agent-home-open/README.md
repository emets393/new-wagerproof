# Research on first open

Home builds its list on the device. This endpoint only starts eligible research and returns active agent IDs. It never supplies recommendations, scores or ranking.

An authenticated POST with an empty JSON object requests first-open checks. A POST with `{"status_only":true}` only reads the signed-in user's active daily Trigger jobs. The response is `{"active_avatar_ids":[...]} `. Clients should refresh picks as IDs leave this set. A completed job may have passed. The active window is 12 minutes, matching the manual gateway. No client supplies user IDs, agent IDs, model names or dates.

The start path verifies Pro access before calling a service-only database function. With the schedule fallback migration, opening the app includes active agents whether or not they have a backup time. The same transaction refreshes the owner's activity timestamp at most every 12 hours. Polls never refresh activity. Paused agents stay paused.

The scheduler considers the saved local time only if the owner has been active in the last five days. Both paths exclude daily attempts already recorded for the Eastern date, including manual checks, passes and failures. They also skip recent work across midnight. The unique automatic run index prevents two automatic claims racing each other. Manual allowances remain separate. Football-only background schedules retain their weekly limit. The legacy automatic uniqueness index can also suppress a daily insert when an automatic weekly ledger entry already exists for that date.

Each new claim goes to the existing V3 worker as automatic work, subject to its spend and concurrency limits. The notification handler excludes the home-open marker so visiting the app does not enable scheduled push alerts.

## Rollout

Keep `AGENT_HOME_CHECKS_ENABLED` unset or false while applying the migration and releasing the notification handler and new Edge function. The function uses the existing Supabase, RevenueCat and Trigger credentials. Verify the status-only response and job accounting on staging before setting the switch to `true`. Turning it off stops new first-open requests and preserves status reads and in-flight work.

Run local tests from the repository root with dependencies installed.

```sh
node --test supabase/tests/agent-home-open.test.mjs
deno test --no-lock --node-modules-dir=none --allow-env supabase/functions/agent-home-open/handler_test.ts
```
