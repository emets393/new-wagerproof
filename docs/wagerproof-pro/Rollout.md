# WagerProof Pro rollout record

STATUS on 2026-12-31: no customer sees WagerProof Pro yet. Update this table as each step is done.

| Step | State |
| --- | --- |
| Google products | Created and active. Prices, trial and 174 countries read back from Google Play |
| Web products, production and sandbox | Created. Prices and trial read back |
| Offering and access | `ofrngbed34c1472` created, not current. All eight products linked to `WagerProof Pro` |
| Apple products | **Not created.** App Store Connect rejects creation through RevenueCat's saved key. RevenueCat already holds matching records |
| Targeting | Not added. Needs the RevenueCat dashboard |
| Purchase tests | Not started |

## Products to packages to access

Every product unlocks the existing `WagerProof Pro` entitlement (`entl1acf95b090`). The offering is `wagerproof_pro_v1`.

| Store | `$rc_monthly` (`pkge34187e4645`) | `$rc_annual` (`pkge5fb7070782`) |
| --- | --- | --- |
| Apple (`app450d144c7c`) | `com.wagerproof.mobile.pro.monthly` (`prod33af18306e`), $29.99, 1 week free | `com.wagerproof.mobile.pro.yearly` (`prodbe0ddd8253`), $239.99 |
| Google (`app7ff48fcbb1`) | `wagerproof_pro:monthly` (`prod62452330eb`), $29.99, offer `free-trial-7d` | `wagerproof_pro:yearly` (`proddd9be9e396`), $239.99 |
| Web (`appff2fe0e0af`) | `wp_pro_monthly_web` (`prodcf118f3fe6`), $23.99, 1 week free | `wp_pro_yearly_web` (`prod7f625f9b66`), $191.99 |
| Web sandbox (`app94a5d45dff`) | `wp_pro_monthly_web` (`prodc8b93f2010`), same terms | `wp_pro_yearly_web` (`prod26e604826a`), same terms |

The IDs avoid the `tiers.` and `wp_tiers_` prefixes on purpose. Clients and the server use those prefixes to spot customers of the older plans, whose access is limited by tier.

Trials go to people who have never subscribed: by subscription group on Apple, by any subscription in the app on Google, and by any subscription on the web.

New products were created because no existing one fits. `rc_ios_pro_monthly` and `wagerproof_monthly:default` cost $29.99, but older app versions still sell them, and a trial added there would appear in those versions.

## Offering metadata

| Key | Effect |
| --- | --- |
| `pro_catalog_ready` | iOS and Android show the Pro paywall. Without it they show a retry message |
| `pro_web_ready` | Web checkout is enabled |
| `pro_hosted_web_ready`, `pro_hosted_web_url` | iOS shows "Pay with Stripe" to US customers. Leave off until checkout and return are tested in production |

## Targeting

Before, read on 2026-12-31. The current offering is `hardPaywall`.

| Rule | Audience | Placements |
| --- | --- | --- |
| `e-ClhzcQQy` | iOS 3.6.3 or later | `onboarding`, `generic_feature`, `tier_upgrade_premium`, `tier_upgrade_pro` → `wagerproof_tiers_v1`. Fallback `hardPaywall` |
| `gxnB9Oc2V3` | Both web apps | `tiered_web_checkout` → `wagerproof_tiers_v1`. Fallback `hardPaywall` |
| `zomkUbI3EY` | Everyone | `onboarding` → `hardPaywall` |

To add, above the existing rules:

| Rule | Audience | Placements |
| --- | --- | --- |
| Pro on iOS | iOS 3.7.0 or later | Everything → `wagerproof_pro_v1`, including the fallback |
| Pro on Android | Android 3.7.0 or later | Everything → `wagerproof_pro_v1`, including the fallback |
| `gxnB9Oc2V3` (edit) | Both web apps | Add `pro_web_checkout` → `wagerproof_pro_v1`. Keep `tiered_web_checkout` |

The fallback matters: screens also ask for `tier_upgrade_standard`, `home_filters` and `agent_feature`, which have no placement of their own. Older versions cannot draw the Pro paywall, so never point them at it.

## Rollback

Turn off the Pro rule for one platform. That platform returns to the rules under it, and the other platforms are unaffected. For the web, redeploy the previous Netlify build. Purchases and restores keep working because products and entitlements stay in place. Never delete a product or detach it from the entitlement.

## Existing members

About 24 people have an active Premium or Premium Plus plan (2026-12-31). They keep that plan, its name and its access. On Apple, moving to Pro replaces their plan. When another store bills them, the paywall asks them to cancel there first. Moving them to Pro is a separate decision.

Both new Apple products must sit at the top service level of the `default` subscription group, next to the other full-access products, or an upgrade would wait until the next renewal.
