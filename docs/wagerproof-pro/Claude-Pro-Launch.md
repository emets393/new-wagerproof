# Launch WagerProof Pro

This plan covers billing configuration, app and backend integration, testing, store submission and rollout. Follow the release owner’s instructions for which steps to execute. Publishing this plan grants no production permissions. Continue independent work if one platform is blocked. Coordinate with anyone already working on billing or UI to avoid duplicate changes.

## Start with the live state

Work from the root of the local `emets393/new-wagerproof` checkout. For a new machine, start with [CLI setup](CLI-Setup.md). Read repo instructions. Fetch and confirm the shipping base, deployed versions, open work, release triggers, store accounts and current catalog before writing. Work in a clean worktree. Keep unrelated changes out. Treat `docs/paywall-tiers/` as historical evidence. Save a redacted snapshot of product mappings, prices, targeting, placements, experiments and current deployments for rollback.

The shipping apps are SwiftUI in `wagerproof-ios-native/` and Kotlin/Compose in `wagerproof-android-native/`, both `com.wagerproof.mobile`. Verify Apple app `6757089957` and RevenueCat project `proj9c91e695` against live accounts. Leave the deprecated Expo app alone. Use only the approved iPhone simulator UDID in [AGENTS.md](../../AGENTS.md). If unavailable, flag the simulator test as pending and continue the independent store and CI work. Never create or clone simulators, install runtimes, target by name, or switch Xcode.

## The approved offer

Offer Free and one paid membership, **WagerProof Pro**. Monthly and annual grant identical full access. Default to monthly. Use Pro across paywalls, onboarding, locked features, account and upgrade screens, accessibility labels, localizations, web checkout, store subscription names and new billing communications. Keep the app name WagerProof.

| US checkout | Monthly | Annual |
| --- | --- | --- |
| Apple IAP and Google Play | 7 days free if eligible, then $29.99/month | $239.99 today and each year |
| RevenueCat Web Billing via Stripe | 7 days free if eligible, then $23.99/month | $191.99 today and each year |

Monthly renews monthly. No paid intro, annual trial or automatic switch to annual. Ineligible monthly customers pay the stated monthly rate today. Resolve eligibility per checkout before promising a trial. Remove trial badges and trial language when ineligible. Never let a promised free trial silently become an immediate charge. Use localized store pricing in supported markets, validate US amounts in cents, and flag unavailable price points or conflicting territory plans before substituting anything.

**Use the existing full-access RevenueCat entitlement `WagerProof Pro`** (expected `entl1acf95b090`). Confirm it live. The old `WagerProof Premium` and `WagerProof Standard` entitlements have less access. An old $29.99 product can grant the wrong tier. Preserve all existing billing IDs, renewal terms, lifetime and promotional access, restores, subscription management, and legacy client routing. Never relabel a lower-tier account as Pro or bulk-migrate it. If any exist, protect their rights, prevent double subscriptions and surface the migration decision separately.

## Configure and read back every product

1. **App Store Connect** — Create or reuse two exact-match auto-renewables at the full-access service level in the existing group, expected `default`. Configure a [one-week free introductory offer](https://developer.apple.com/help/app-store-connect/manage-subscriptions/set-up-introductory-offers-for-auto-renewable-subscriptions/) on monthly only. Verify group eligibility, price schedules, availability, subscription changes, localized names, descriptions and review metadata. Check existing products before reserving permanent IDs.
2. **Google Play** — Configure a [Pro subscription with monthly and annual auto-renewing base plans](https://support.google.com/googleplay/android-developer/answer/140504?hl=en). Attach a seven-day free acquisition offer only to monthly. Verify the app uses the eligible offer token for the selected base plan and the regular token otherwise. Check regional prices, availability, benefits and activation. Activate only the intended plans and offer when ready. Leave the old three-tier drafts untouched.
3. **Web Billing** — Use the existing RevenueCat Web Billing integration with Stripe. Set recurring prices to 2399 and 19199 USD cents in sandbox and production. Configure and test the eligible monthly trial. The recurring 20% is already included. Avoid a second coupon, full-price renewal or duplicate direct Stripe subscriptions. Verify the amount, currency, interval, first charge date and renewal on the actual checkout.
4. **RevenueCat** — Add a versioned offering such as `wagerproof_pro_v1` with just monthly and annual packages. Attach each platform’s corresponding product, including both web environments, to the right package and [full-access entitlement](https://www.revenuecat.com/docs/getting-started/entitlements). Verify receipts, credentials, notifications, webhooks and access in both environments. Record every real ID. Protect `hardPaywall`, `wagerproof_tiers_v1` and old versions. Use [placement targeting](https://www.revenuecat.com/docs/tools/targeting/placements) scoped to compatible clients. Check onboarding, generic and agent gates, old upgrade entry points, web and rule priority. Start with QA, then enable reviewed versions independently. Verify reviewers can actually see the submitted products.

## Integrate the approved designs

Use the [iPhone and web references](README.md#design-references) in this directory. Port the customer UI into the real apps where missing. Keep preview controls, mock purchase dialogs and the simulator wrapper out of releases. Use [the hero artwork](Assets/hero.png) and the white Wager and green Proof wordmark with Pro directly below, no subtitle. Keep the top-right X to dismiss into free access, including onboarding. Preserve the free experience and current Pro quotas. Show these benefits in order.

- **Build your own agents** with the animated agent and tap reactions.
- **Get daily picks on autopilot** with [the picks artwork](Assets/daily-picks.png).
- **Copy top winning agents globally** with [the winning agents artwork](Assets/winning-agents.png).

Use side-by-side billing cards, a “7 days free” tag when eligible, compact pinned mobile checkout, scrollable verified reviews, single-line buttons, one accurate billing line, Terms, Privacy and Restore. No duplicate Stripe price under card prices. Keep required renewal disclosures visible.

- **iOS** — Apple IAP primary. Show “Pay with Stripe” only on eligible US storefronts where [current App Review rules](https://developer.apple.com/app-store/review/guidelines/) and account configuration allow it. Hide it if uncertain. Monthly tag “Save 20%”, annual “Save 47%” with no “vs monthly” suffix. When both trials apply, use “7 days free, then $29.99/mo or $23.99/mo via Stripe”. Annual reads “Billed today at $239.99/yr or $191.99/yr via Stripe”. Adapt to the actual choices and eligibility.
- **Android** — Google Play Billing only. Remove Stripe links, discounts and browser purchase routes from every Android paywall, including fallbacks.
- **Web** — Stripe only. Compare $23.99/mo with $16.00/mo equivalent, showing “$191.99 billed yearly” and the full amount due today. The card saves 33% against twelve web payments. Show stacked annual savings separately. Twelve standard monthly payments cost $359.88. Annual saves $119.89, Stripe saves another $48, for $167.89 total or 47%. Calculate with actual prices. Never bill the rounded monthly equivalent.

Audit `PaywallPlacementRoute.swift`, `HostedTierCheckout.swift`, `TieredPaywallCatalog.kt`, `CustomPaywallView.kt`, `src/features/tieredPaywall/`, and RevenueCat services. Replace stale six-product checks and 30% copy for the new flow. Revalidate account, package, placement, price and eligibility before purchase. Use [identified checkout with the selected package](https://www.revenuecat.com/docs/web/web-billing/web-purchase-links) via `package_id` or the corresponding SDK flow. Never silently substitute another offering. On return, refresh RevenueCat and verified server access.

Preserve the signed-in Supabase UUID and historical aliases. Check product-prefix logic, native/web access stores, `supabase/functions/shared/`, webhook, entitlement resolution and sync, and `agents-v3/`. Keep server access authoritative. Test duplicate and delayed webhooks, environment isolation and identity changes. Never grant access from a redirect alone.

## Verify, ship and report

- Deploy compatible backend changes first. Test eligible and returning monthly customers, annual billing, trial conversion, renewal, cancellation, expiry, refunds, restore, failed or pending payments, account switching, cross-device access, legacy subscribers, free dismissal, offline errors and locked features. Prove a purchase unlocks real agent creation, picks and copying. Use Apple sandbox/TestFlight, Play license testers on Internal and Stripe test mode. Record evidence and flag untested paths. Avoid real charges.
- Run builds, tests and CI. Capture real app and web screenshots, including both plan selections. Open a focused PR and merge after required checks. Verify release versions and unique build numbers against all relevant tracks. Do not submit a preview app.
- **iOS** — Use the existing Xcode Cloud release workflow, verify the TestFlight build, [submit the new subscriptions for review](https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-an-in-app-purchase/) with the tested app version as applicable, include current review screenshots, working reviewer access and notes, and release through the normal process after approval.
- **Android** — Use `.github/workflows/android-release.yml` for a signed Internal AAB. Verify release configuration, signing, version code, mapping and install. Promote the exact tested bundle to production through the normal review and rollout process. Avoid duplicate uploads.
- **Web** — Check the production hold in `netlify.toml`. If still awaiting site approval, deliver a deploy preview and ask specifically about that hold. Keep unrelated site changes unpublished. Continue mobile work. Enable Stripe entry points only after the complete production checkout and return path are verified.
- Confirm storefront availability, correct offers, access sync, purchase failures and crashes after rollout. Keep a tested per-platform rollback to known-safe routing that preserves purchases and restores. Never delete products or revoke entitlements as rollback.

Keep secrets out of logs and commits. Do not accept legal agreements, change banking or tax settings, bypass approval gates or expand distribution without confirmed authorization. If blocked, state the precise action or permission needed and finish everything independent.

Return the live product-to-package-to-entitlement map, before/after targeting, PR and commit, test evidence, screenshots, release links and build numbers, backend and web deployment status, active rollout percentages, rollback steps and any remaining blockers. Distinguish configured, tested, uploaded, submitted, approved and live for each platform.
