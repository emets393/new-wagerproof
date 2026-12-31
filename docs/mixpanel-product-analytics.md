# WagerProof product analytics

Use the WagerProof project for the Swift iOS app, Kotlin Android app, web app and matching server events. The boards below are report definitions. Creating them in Mixpanel and checking real events require project access.

## Reporting rules

- Filter to `environment = production` and the first instrumented build or later. Exclude staff, preview traffic and test accounts. Use signed-in Supabase IDs for unique people across devices. Segment client events by `platform`, `build` and `subscription_tier`. Allow an unknown tier while access resolves.
- Use `event_source = client` and foreground product activity for active users. Server jobs run even when nobody opens the app. Server events belong to the owner or recipient. A pick interaction belongs to the viewer. For platform adoption use client confirmations and interactions. A scheduled run has no originating client platform.
- Use the last 28 complete days, daily counts and weekly cohorts. Give every conversion window time to finish. Deduplicate by the stated identifier before calculating rates. When the Mixpanel UI cannot hold an identifier constant, compare distinct IDs with an export or warehouse join. A person-level funnel alone can't measure a rate per message, leg or run.
- Exclude unavailable features from the eligible population. Watchlist, widgets and push are native features. Web supports direct sportsbook links. A surface view measures entry to a feature. It cannot establish that each individual feed card was visible.

## Dashboard definitions

| Board | Reports |
| --- | --- |
| Product health | Count daily and weekly unique accounts with `Product Opened` and a signed-in product interaction. Show active accounts with `Pick Opened`, `Watchlist Added` or `Sportsbook Open Tapped` and each action separately. Break out those active on two or more days a week. |
| Feature adoption | Break down `Section Viewed` and `Agents Section Viewed` by section. Chart unique users of `Agent Profile Opened`, `Prop Opened`, `Trend Opened`, `Parlay Opened`, `Historical Trends Viewed`, `System Saved` and `System Opened`. Include game selection on web and game detail views on native. Compare native `WagerBot Message Sent` with `WagerBot Response Received`, and `Agent Message Sent` with `Agent Response Received`. Show `Widget Opened`, `Story Opened`, `AI Integration Connected` and dispatched `AI Tool Used` separately. |
| Onboarding | Use the attempt and step funnels below. Split by flow version, platform and build. Show acquisition source from the answered survey onward. Measure the share reaching a confirmed agent, a paywall, a signed-in product section and a first real pick independently. |
| Agents and picks | Compare `Agent Builder Started` → `Agent Creation Submitted` → `Agent Creation Confirmed` by source. Count stored agents with `Agent Created`. Show `Agent Followed`, `Agent Unfollowed`, `Agent Edited`, `Agent Auto Generate Changed` and `Agent Deleted`. Chart new picks and the share read using the run definition below. |
| Watchlist and books | Show users of `Watchlist Added`, `Watchlist Opened`, `Watchlist Selection Changed`, `Watchlist Removed`, `Watchlist Removal Undone` and `Watchlist Emptied`. Break down adds by source and sport. Compare direct and Watchlist handoffs using the matching rules below. |
| Notifications | Funnel `Push Permission Requested` → `Push Permission Result` → `Push Device Registered` where permission is needed. Track `Push Preference Changed` separately. Break down sends, observed receipts, taps and destinations by notification type and platform. |
| Monetization | Funnel `Feature Gate Hit` → `paywall_presented` → `paywall_checkout_started` → `paywall_converted` within 24 hours. Include `paywall_plan_selected`, dismissals, cancellations, failures and restores separately. Separate checkout-disabled web placements. For acquisition count verified `Trial Started`, `Paid Intro Started` and `Subscription Started` once. Follow trial cohorts to `Trial Converted`. Use `lifecycle_event` to distinguish renewals, cancellations, billing issues and expiration. |
| Retention | Cohort by first real pick open, first save or first handoff. Show next-day, day-seven and following-week returns to the same action and to any signed-in section. Group by signup week, first platform and tier. Report associations without attributing causality. |
| Reliability | Monitor failed profile syncs, final creation failures, generation failure and latency, lookup failures, rejected pushes, unmatched opens and failed handoffs. Check outbox age and retries alongside the dashboard. Do not interpret a telemetry outage as a drop in feature usage. |

### Onboarding drop-off

Use `flow_version = agents_v2` and group by account and `onboarding_run_id`. Compare first-time `Onboarding Started` with `Onboarding Completed` within 24 hours, then seven days. A restart on the same client may produce `Onboarding Resumed` with the same ID. Exclude attempts resolved by `Onboarding Reconciled` when an existing account was already complete. Report `Onboarding Profile Sync` with `success = false` separately from leaving the flow.

For each `step_name`, count unique attempts with `Onboarding Step Viewed` followed by `Onboarding Step Completed` for that step. Divide the difference by viewed attempts for drop-off. Then check completed attempts for the next applicable view. Use `Onboarding Back`, `Onboarding Slide Viewed` and median `time_on_step_ms` for diagnosis. Repeated visits and refreshes must not add starters. No exit event is required.

Use names across platforms and `step_position` within a platform. Web adds `agentValueProof`. Native retains a gap at historical step 12. Analyze iOS `attPriming` with `Onboarding Platform Step Completed` outside shared progress. The paywall is a separate conversion. `Agent Reveal Viewed` is a teaser even if `confirmed` is true. A failed network attempt may be retried, so use `Agent Creation Failed` for the final client outcome and `Agent Creation Attempt Failed` for retries.

### Agent output and use

Count distinct `run_id` on `Pick Generation Requested` and `Pick Generation Finished`. Sum `pick_count` on finished runs with `outcome = published`. Split by `trigger` and `scope`. Keep `empty`, `weak_slate`, `no_games`, `canceled` and `failed_terminal` separate. Dry runs and intermediate retries do not count. Inspect `attempts` and `latency_ms`. For owner read rate match a published run to a subsequent `Pick Opened` with the same run and owner and `relationship = own` within 24 hours. Report missing or unknown run IDs separately. Keep followed and public picks separate.

### Watchlist and books

Count a multi-leg tap once by `handoff_id`. Match `Sportsbook Open Tapped` to `Sportsbook Handoff Result` by this ID. Segment by book and source. Compare `matched_legs` to `requested_legs`. For saved-pick conversion require the same user and the saved `selection_id` in the handoff's `selection_ids` within 24 hours. The IDs are truncated hashes of the client selection key. A partial handoff credits only included picks. Inspect `Sportsbook Coverage` by source and check `failed_games` where available before counting zero-book lookups. An accepted URL or browser request cannot verify a loaded slip or a placed bet.

### Notifications

Use distinct `message_id` values per device send. Join campaign and run metadata from the server event. Report `Notification Accepted` and `Notification Rejected` separately. The former records provider acceptance. `Notification Received` records app-observed receipt through iOS foreground or Android message callbacks. The OS can display background notifications without either callback. Receipt coverage is incomplete and biased toward active users.

- Open rate per accepted send uses accepted IDs with a `Notification Opened` within 24 hours divided by accepted IDs.
- Open rate per observed receipt uses received IDs with a later open within 24 hours divided by received IDs. Also show the fraction of accepted IDs with an observed receipt. Do not extrapolate this to all deliveries.
- Destination rate uses opened IDs matched to `Notification Destination Viewed` within 60 seconds. For a useful open, also require a relevant action within ten minutes, such as a pick opened for the same run, a result viewed or a story opened. Report unknown destinations and missing joins separately.

## Release and verification

1. Confirm the WagerProof project token and ingestion region. The clients use their existing project configuration. The database sender and optional MCP worker use the US [Mixpanel Track Events API](https://docs.mixpanel.com/reference/track-event). Confirm the region before enabling either. Use a separate project for staging server traffic.
2. In the main Supabase project verify pg_cron, pg_net and Vault. Apply `20261231120000_product_analytics.sql`. Set Vault secret `wagerproof_mixpanel_token` to the matching project token. The sender runs every minute, stops sending without the secret and expires rows after four days. Configure promptly to avoid losing older events. It retries up to 20 times with the original event time and insert ID. Inspect HTTP errors and confirm ingestion in Mixpanel even after a successful batch response.
3. Release `send-agent-pick-ready-notification`, `send-agent-win-alerts`, `process-push-broadcast` and `revenuecat-webhook` with their shared modules. Set the MCP worker's optional `MIXPANEL_TOKEN` and release it to enable integration metrics. Publish the web and native builds through their usual release paths. Do not log tokens, notification content, chat messages, agent drafts or raw betting links.
4. In Mixpanel Events, test a new account, an existing account, backtracking, backgrounding, refresh, cold start and account switching. Verify only one first start per attempt, a distinct completion on the last step and a separate sync result. Confirm an unsuccessful create followed by a retry produces at most one stored agent for the successful insert. Compare real, empty, failed and retried runs against the database.
5. Test a save, repeated save, removal, undo and partial handoff. Verify unavailable links and fallback results. Send controlled production-path pushes to test devices with consent, including foreground, background and cold starts. Compare accepted, received and opened IDs with the destination. Admin preview sends are excluded. Check trial, paid introduction, renewal and restore separately. Sandbox billing events must stay out of acquisition metrics.
6. Reconcile a complete day of server counts by date and ID before using the boards for decisions. Monitor the queue from a privileged database session.

```sql
select event_name, count(*) as queued, min(happened_at) as oldest,
       max(attempts) as most_attempts, count(*) filter (where attempts >= 20) as exhausted
from public.product_analytics_outbox
group by event_name
order by oldest;
```
