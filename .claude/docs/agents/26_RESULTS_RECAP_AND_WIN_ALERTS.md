# Results recap and win alerts

Two features built on the same settled results:

- **Return recap** (iOS and Android): when an owner comes back to the app, one sheet shows what their agents won, lost and pushed since the last visit, with net units. Each result opens to show details.
- **Win alerts** (push, opt-out): one grouped notification when the owner's agents win.

The recap reads settled tickets directly. For new medals it uses the [agent medal backend](27_AGENT_MEDALS_BACKEND.md). The app displays Win Alerts when the server enables the feature. The production job checks every 15 minutes for owners with alerts enabled.

## Files

| Part | File |
|---|---|
| Recap rules and totals | `WagerproofModels/AgentResultsRecap.swift` |
| Reading settled tickets | `WagerproofServices/AgentResultsService.swift` |
| Recap state per account | `WagerproofStores/AgentResultsRecapStore.swift` |
| Recap UI and hook | `Wagerproof/Features/AgentResults/`, `MainTabView.swift` |
| Alert setting | `AgentWinAlertService.swift`, `AgentWinAlertStore.swift`, `AgentWinAlertsRow.swift`, `SettingsView.swift` |
| Alert database | `supabase/migrations/20261224160000_agent_win_alerts.sql` |
| Alert sender | `supabase/functions/send-agent-win-alerts/` |
| Tests | `AgentResultsRecapTests`, `AgentResultsRecapStoreTests`, `supabase/tests/agentWinAlerts.test.ts` |

## Recap rules

- **Source:** the owner's `avatar_picks` and `avatar_parlays` rows with `result` of won, lost or push, read under normal RLS. Both reads must succeed. A failed read records nothing and tries again on the next return.
- **Parlays:** one ticket and one stake. Legs show only inside the row.
- **Net units:** the same math as the agent page (`AgentBetItem.netUnitsContribution`). A win with no recorded price counts at −110 and is marked "est.". The SQL function `recalculate_avatar_performance` counts such a win at even money, so the two can differ.
- **First use:** everything already settled is recorded silently. No history appears.
- **No repeats:** each account keeps the results it has seen in `UserDefaults` (`agentResultsRecap.v1.<user id>`): ticket IDs, agent IDs, results, units and times. Team names and selections aren't stored. A recap counts as seen once it's on screen, so Skip is final.
- **Medals** can open the recap on their own, even without new results. The app checks for unseen awards on the signed-in owner's agents once access is known. The server marks a medal seen across devices when its section appears. Skipping before scrolling to an agent leaves its medals unseen. If acknowledgement fails, the phone retries on a later check without repeating the celebration. Historical imports stay silent.
- **Corrections:** if a seen result or its units change, it appears under "Corrected results", outside the totals.
- **Bulk regrades** of old games are recorded silently, unless the owner had seen a different result.
- **When it checks:** on launch or a return from the background, at most every 10 minutes, and up to 30 days back. It waits behind other sheets and medal celebrations. After 30 seconds it gives up until the next return.

## Alert rules

- Active push registrations enable alerts once, including at rollout. Existing Win Alerts choices and prior push opt-outs are preserved. Only wins graded after activation count. New device registrations never overwrite an existing choice.
- The initial time zone comes from the most recently updated agent with a valid time zone, falling back to America/New_York. Saving the preference or viewing a native recap can update it.
- One alert groups all waiting wins across the owner's agents. It waits 10 minutes for a grading pass to finish, then holds later wins for 4 hours.
- Sends only from 9 AM to 10 PM in the owner's time zone. Grading mostly runs overnight ET, so most alerts arrive in the morning.
- Each ticket can belong to one alert, ever (`agent_win_alert_items` primary key), even if it's regraded.
- `prepare_agent_win_alert` rereads the switch, preference, access, results and devices just before sending. A win corrected to a loss by then isn't counted.
- Wins already shown in the recap don't alert (`seen_through`).
- The lock screen shows a count only: no teams, bets, units or agent names.
- Uncertain sends aren't retried. Only an explicit 429, 500 or 503 from every device is, up to 3 attempts. A missed alert is better than a repeated one.
- If two accounts have used one phone, only the most recent account's alerts go to it.
- Tables have RLS on and no client access. Owners go through `get_agent_win_alerts`, `set_agent_win_alerts` and `mark_agent_results_seen`.

## Limitations

- Settled ticket history is per device. A second phone or a reinstall starts silently, so an alert opened there may show no recap.
- With the Android migration installed, native iOS and Android registrations are eligible. The server advertises supported platforms so an older server keeps the Android switch hidden. Expo registrations are eligible when the account has no eligible native registration on that platform.
- An alert can't be recalled if a win is corrected after it was sent. The app then shows the correction.
- The operating system decides whether and when to show a delivered push.
- Tiered customers without Pro can't read their picks, so they get neither feature.
- Turning Push Notifications off in Settings deactivates the account’s tokens. On this installation the explicit opt-out also blocks foreground registration and token rotation for that account until the user switches push back on. Other installations have separate preferences. The server-side win alert switch remains independent.

## Production rollout

1. Apply the alert migrations in order, starting with `20261224160000_agent_win_alerts.sql`, then `20261224190000_agent_win_alerts_android.sql` and `20261230180000_unified_win_alerts.sql`.
2. Deploy `send-agent-win-alerts` with JWT verification. Check that a request using the scheduler credentials returns HTTP 200 while the switch is off.
3. Run `supabase/ops/enable-agent-win-alerts.sql` in production. It enables the setting and schedules the worker. Apply `20261230180500_default_win_alerts.sql` to enroll eligible accounts and handle new registrations.
4. Check `cron.job_run_details` for the job and `net._http_response` for HTTP results. A successful empty run confirms connectivity only. Verify delivery separately on an opted-in test device.

**To stop:** `UPDATE agent_win_alert_config SET enabled = false;` stops new alerts and hides the setting. Preferences are kept. Then run `SELECT cron.unschedule('agent-win-alerts');`.

**To watch it:** `SELECT status, reason, count(*) FROM agent_win_alert_batches WHERE created_at > now() - interval '1 day' GROUP BY 1, 2;`

## Tests

- Android tests cover grading, recap reconciliation, account changes, medal acknowledgement, alert opt-in and sender availability. Run `./gradlew :core:models:test testDebugUnitTest` inside `wagerproof-android-native`.
- Swift: `AgentResultsRecapTests` (models), `AgentResultsRecapStoreTests` and `AgentWinAlertStoreTests` (stores).
- Backend: `npx vitest run supabase/tests/agentWinAlerts.test.ts` runs the real migration in an in-memory Postgres, plus the sender rules. It needs no network and sends nothing.
