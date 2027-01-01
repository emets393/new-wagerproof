# Payments & Billing (RevenueCat)

> Last verified: December 2024, except the WagerProof Pro section (2026-12-31)

## WagerProof Pro

New app and web versions sell one full-access membership, billed monthly or annually, from the RevenueCat offering `wagerproof_pro_v1`. Product IDs, targeting, rollback and live status are in `docs/wagerproof-pro/Rollout.md`.

| Platform | Screen | Rules, tested |
|---|---|---|
| Web | `src/features/proPaywall/ProPlansPage.tsx` (`/plans/tiers`, onboarding) | `offer.ts`, `offer.test.ts` |
| iOS | `Features/Paywall/ProPaywallView.swift` | `WagerproofModels/ProOffer.swift` |
| Android | `features/paywall/ProPaywallScreen.kt` | `core/models/ProOffer.kt` |

- A trial shows only when the store confirms eligibility, and it is checked again before purchase. If it is gone, the customer sees the new terms and decides again.
- A customer whose plan is billed by another store is stopped before a second subscription starts.
- Android sells through Google Play only. No screen or offering metadata may open browser checkout.
- Web resolves `pro_web_checkout`. The older `tiered_web_checkout` placement serves the previously deployed site.
- Locked features lead to Pro. Premium and Premium Plus members keep their plan names and access, which still come from `SubscriptionTier`.

Older offerings (`hardPaywall`, `wagerproof_tiers_v1`) still work for older app versions. The rest of this page describes them.

## Overview

WagerProof uses RevenueCat for subscription management across both web and mobile platforms. The implementation differs significantly between platforms.

---

## Architecture Comparison

| Feature | Web | Mobile |
|---------|-----|--------|
| **Package** | `@revenuecat/purchases-js` ^1.18.0 | `react-native-purchases` ^9.6.9 |
| **UI Package** | Custom components | `react-native-purchases-ui` ^9.6.9 |
| **Paywall** | Custom-built | RN: RevenueCat Paywalls V2 · iOS native: custom SwiftUI (`CustomPaywallView`, RC dashboard paywall as remote fallback) |
| **Checkout** | RevenueCat Web → Stripe | Native IAP (App Store/Play) |
| **API Keys** | Hardcoded in code | Platform-specific |
| **Sandbox Toggle** | Admin DB setting | Test accounts only |
| **Customer Center** | Email-based | Native UI component |

---

## Subscription Products

| Identifier | Type | Description |
|------------|------|-------------|
| `$rc_monthly` / `monthly` | Monthly | Monthly subscription |
| `$rc_annual` / `yearly` | Yearly | Annual subscription |
| `$rc_lifetime` / `lifetime` | One-time | Lifetime access |
| `$rc_monthly_discount` | Monthly | 50% off monthly (sale) |
| `$rc_yearly_discount` | Yearly | 50% off yearly (sale) |

**Entitlement ID**: `WagerProof Pro`

**RC app-user-id = the LOWERCASE Supabase user uuid on every platform.** RevenueCat ids are case-sensitive: iOS native passing Swift's uppercase `UUID.uuidString` created a second, entitlement-less RC customer per user (launch paywall + locked pages for paying subscribers, incident 2026-07-09). `RevenueCatService.logIn`/`bootstrap` (iOS) now lowercase defensively; web/RN/Android/backend already pass the lowercase id. Never pass an uppercased uuid to any RC API.

**Server-side resolver probes all three identities** (`shared/entitlements.ts getVerifiedEntitlementState`): stored mirror id → lowercase uuid → UPPERCASE twin, taking the first ACTIVE one. The uppercase probe exists because store purchases made on iOS ≤3.5.6 attached to the uppercase customer, so the server otherwise classified those paying users as free (403s on agent creation, autopilot force-disabled). Safe to drop the uppercase candidate once iOS 3.5.7 is fully adopted and receipts have re-synced to lowercase.

---

## Web Implementation

### Files
```
src/
├── services/revenuecatWeb.ts        # Service layer
├── contexts/RevenueCatContext.tsx    # React context
├── hooks/useRevenueCatWeb.ts        # Custom hook
├── hooks/useAccessControl.ts        # 3-tier access checking
├── hooks/useSaleMode.ts             # Sale mode toggle
├── hooks/useSandboxMode.ts          # Sandbox toggle
├── components/paywall/
│   ├── CustomPaywall.tsx             # RevenueCat plans, checkout, and swipeable shell
│   ├── CustomPaywallFeaturePages.tsx # Seven-page feature sequence
│   └── CustomPaywallHeroes.tsx       # iOS-parity product heroes and motion
└── utils/syncRevenueCatToSupabase.ts # Subscription sync
```

The web custom paywall mirrors the native iOS feature sequence: personalized
before/after value, reviews, live Agent HQ, leaderboard, reasoned picks,
Outliers, and community/AI connectors. It supports touch/trackpad swiping,
mouse dragging, keyboard arrows, page controls, and initial auto-advance
(disabled after interaction and when reduced motion is requested).

Every carousel slide is laid out at a fixed design height (`FEATURE_PAGE_HEIGHT`
in `CustomPaywallHeroes.tsx`) inside the `FitToHeight` wrapper, which uniformly
scales it down when the carousel slot is shorter — short laptop windows — and
centers it when the slot is taller. Size slides against that design height, not
the viewport: the paywall runs both full-screen (onboarding) and inside the
height-capped `/paywall-test` admin modal.

### API Keys (Currently Hardcoded)
```typescript
// src/services/revenuecatWeb.ts
const PRODUCTION_API_KEY = 'rcb_FimpgqhaUgXMNBUtlduWndNxaHLz';
const SANDBOX_API_KEY = 'rcb_TXEVSXWeblisvQJwlYTinPYQhbQH';
```

**Note**: Keys should be moved to environment variables.

### Context Provider
```typescript
// RevenueCatContext.tsx
interface RevenueCatContextValue {
  customerInfo: CustomerInfo | null;
  offerings: Offerings | null;
  hasProAccess: boolean;
  isLoading: boolean;
  purchase: (pkg: Package) => Promise<void>;
  syncPurchasesManually: () => Promise<void>;
}
```

### Access Control (cascade — negative Web SDK is not authoritative)
```typescript
// useAccessControl.ts
// Priority order:
1. Admin role → grant
2. RevenueCat Web Billing entitlement (grant only if true)
3. Supabase profiles.subscription_active mirror
4. Edge `resolve-my-entitlement` (same multi-id probe as server: stored id → lowercase → UPPERCASE twin; heals mirror)
5. Legacy RPC `user_has_access`
// Web sync must NEVER write subscription_active=false from a negative Web Billing lookup
```

### Sandbox Mode Toggle
```typescript
// useSandboxMode.ts
// Admin can switch between production and sandbox
await supabase.rpc('update_sandbox_mode', { enabled: true });
// Requires page reload to take effect
```

---

## Mobile Implementation

### Files
```
wagerproof-mobile/
├── services/revenuecat.ts           # Service layer
├── contexts/RevenueCatContext.tsx   # React context
├── hooks/useProAccess.ts            # Pro access hook
├── components/RevenueCatPaywall.tsx # Paywall component
└── components/ProFeatureGate.tsx    # Feature gating
```

### API Keys (Platform-Specific)
```typescript
// services/revenuecat.ts
const IOS_API_KEY = 'test_WwRgjLydsPjgngueRMOVfVgWZzg';
const ANDROID_API_KEY = 'goog_cilRlGISDEjNmpNebMglZPXnPLb';
```

### RevenueCat Paywalls V2 (Mobile Only)
```typescript
import { PaywallComponent } from 'react-native-purchases-ui';

// Present paywall
await Purchases.presentPaywall();

// Present if needed (checks entitlements first)
await Purchases.presentPaywallIfNeeded({ requiredEntitlementIdentifier: 'WagerProof Pro' });
```

### Customer Center (Mobile Only)
```typescript
import { CustomerInfoView } from 'react-native-purchases-ui';

// Present native subscription management
await Purchases.presentCustomerCenter();
```

### Context Provider (Mobile)
```typescript
interface RevenueCatContextValue {
  isPro: boolean;
  subscriptionType: string | null;
  packages: Package[];
  purchase: (pkg: Package) => Promise<void>;
  restore: () => Promise<void>;
  checkEntitlement: () => Promise<boolean>;
  openCustomerCenter: () => Promise<void>;
}
```

---

## Sale Mode

### Database Tables
```sql
-- sale_mode table
CREATE TABLE sale_mode (
  id INTEGER PRIMARY KEY DEFAULT 1,
  enabled BOOLEAN DEFAULT false,
  updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- Functions
get_sale_mode() -> boolean
update_sale_mode(enabled: boolean) -> void
```

### Implementation
```typescript
// useSaleMode.ts
const { saleEnabled, toggleSaleMode } = useSaleMode();

// Paywall.tsx - Sale mode features:
// 1. "🔥 LIMITED TIME SALE - 50% OFF! 🔥" banner
// 2. Strikethrough original pricing
// 3. Dynamic discount calculation from actual package prices
// 4. Switches to discount products when enabled
```

### Admin Toggle
```typescript
// SaleModeToggle.tsx
<Switch
  checked={saleEnabled}
  onCheckedChange={toggleSaleMode}
/>
```

---

## Billing Management

### Web Approach
- Uses RevenueCat's built-in email customer portal
- No Supabase Edge Functions required
- Settings → Billing Tab shows subscription info

### Mobile Approach
- Native `CustomerCenter` UI component
- Direct integration with App Store/Play Store
- In-app subscription management

### Support Flow
1. User clicks "Manage Subscription"
2. Web: Instructions to email `admin@wagerproof.bet`
3. Mobile: Opens native customer center

---

## Database Integration

### Profiles Table
```sql
-- Subscription-related columns
ALTER TABLE profiles ADD COLUMN
  subscription_active BOOLEAN DEFAULT false,
  subscription_tier TEXT,
  subscription_expires_at TIMESTAMPTZ,
  revenuecat_customer_id TEXT,
  last_purchase_date TIMESTAMPTZ;
```

### Sync to Supabase
```typescript
// syncRevenueCatToSupabase.ts
async function syncSubscriptionStatus(userId: string, customerInfo: CustomerInfo) {
  await supabase.from('profiles').update({
    subscription_active: hasProAccess(customerInfo),
    subscription_tier: getSubscriptionTier(customerInfo),
    subscription_expires_at: getExpirationDate(customerInfo)
  }).eq('id', userId);
}
```

---

## Key Implementation Details

### Web Paywall (`Paywall.tsx`)
```typescript
// Dynamic pricing display
const actualDiscount = Math.round(
  (1 - (discountPrice / regularPrice)) * 100
);
// Shows "Save {actualDiscount}%!" instead of hardcoded 50%

// Sale banner (lines 520-536)
{saleEnabled && (
  <div className="sale-banner">
    🔥 LIMITED TIME SALE - 50% OFF! 🔥
  </div>
)}

// Strikethrough pricing (lines 595-609)
{saleEnabled && (
  <span className="line-through">${regularPrice}</span>
)}
```

### Mobile Paywall
- Uses RevenueCat V2 Paywalls
- Configured in RevenueCat dashboard
- Attached to offerings
- Customizable without code changes

### iOS Native Paywall (`CustomPaywallView`)
- Fully custom SwiftUI checkout; RevenueCat stays the data layer (offerings,
  prices, trial eligibility, purchase, entitlement). Two offering-metadata
  switches: `custom_paywall_enabled` (kill switch back to the RC template) and
  `paywall_close_enabled` (defaults FALSE — the onboarding gate ships hard)
- Carries a **3-hour picks-expiry countdown pill**, and starts a Lock Screen
  Live Activity when the user leaves without subscribing — see
  `.claude/docs/19_picks_expiry_hold.md`
- **Web-checkout link-out** under the Continue button ("Or save 30% with web
  checkout"), also rendered on the plans-unavailable fallback where the web is
  the only checkout left. **Shipped on iOS AND Android** — same copy, same URL
  shapes, same return-trip handling. Two offering-metadata keys drive it so
  repricing the web offer never needs an app release:
  | Key | Type | Default | Meaning |
  |---|---|---|---|
  | `web_checkout_url` | string | `https://pay.rev.cat/ynvjwxbzxgwjjgok/` | Destination, compiled in on both platforms. |
  | `web_checkout_savings_percent` | int | `30` | The number in the button copy. |
  The button hides itself only when the resolved value isn't a usable http(s)
  URL. **Set the metadata key on the offering the post-onboarding gate actually
  loads** — `PostOnboardingPaywall` prefers the `onboarding` PLACEMENT offering
  (currently `hardPaywall`), not simply the current offering. A key set on the
  wrong offering is indistinguishable from an unset one; iOS DEBUG logs the
  resolved offering and URL as `[paywall] offering=… resolved=…` to tell them
  apart.

  ⚠️ **The advertised 30% is NOT true for the preselected annual plan.** As of
  2026-08-19 the web offering prices Pro Yearly at **$99.00/yr** against
  **$69.99/yr** in-app — 41% MORE expensive — while Pro Monthly ($20.00) really
  is ~33% under the in-app $29.99. Yearly is the default selection, so most taps
  hit the false claim. Reprice the web annual below the store price or change the
  copy before leaning on this button.

  The URL is built to RevenueCat's two documented app-to-web shapes, picked by
  host. Without the app user id the web purchase lands on a DIFFERENT RevenueCat
  customer and the entitlement never reaches the device:
  - **`pay.rev.cat` (Web Purchase Link)** — app user id is a trailing PATH
    segment, `https://pay.rev.cat/<token>/<appUserId>`, plus `package_id` to
    preselect the plan. Get the token from the RevenueCat dashboard:
    **Funnels → Purchase Links → Share URL**.
    ([docs](https://www.revenuecat.com/docs/web/web-billing/web-purchase-links))
  - **Any other host (own checkout page)** — query params `rc_app_user_id`,
    `rc_package`, `rc_env`, the same names RevenueCat's stock Web Purchase
    Button sends to a "Custom" checkout URL, so a page written against their
    docs works with either button.
    ([docs](https://www.revenuecat.com/docs/tools/paywalls/creating-paywalls/web-purchase-button))

  **Returning from the browser** — iOS `settleWebCheckoutReturn()` on
  `scenePhase → .active`, Android a `Lifecycle.Event.ON_RESUME` observer. A web
  purchase happens on RevenueCat's servers with nothing pushing it to the device,
  and the SDK caches `CustomerInfo` for ~5 minutes, so both invalidate the cache,
  refetch, and finalize if the entitlement landed. RevenueCat's own paywall
  button does this internally; a custom button must do it by hand or the buyer
  returns to the paywall they just paid to remove. Passing a null
  `StoreTransaction` to `onPurchaseFinalized` is correct — Meta's
  Subscribe/StartTrial is sent server-side by RevenueCat.

  Fires `paywall_web_checkout_tapped`, then `paywall_web_checkout_completed` if
  the entitlement is present on return. Opens in the SYSTEM BROWSER — both
  stores require the alternative payment flow to complete outside the app, so
  this must never become an in-app web view / WebView. Link-outs are
  US-storefront only (App Store May 2025+, Play Store October 2025+).

  **Where the code lives.** iOS keeps URL building inline in
  `CustomPaywallView.swift`; Android puts it in `PaywallPlanResolver`
  (`webCheckoutUrl` / `webCheckoutSavingsPercent`) so it is unit-tested —
  see `PaywallPlanResolverTest`, which pins the path-vs-query split, the
  no-double-append rule, and the non-http rejection. Android also exposes
  `RevenueCatService.appUserId` / `invalidateCustomerInfoCache()` for this flow.

---

## Troubleshooting

### Web: Purchase Not Working
1. Check if sandbox mode is enabled (admin setting)
2. Verify API keys in revenuecatWeb.ts
3. Check browser console for errors
4. Verify Stripe integration in RevenueCat dashboard

### Mobile: IAP Issues
1. Check platform-specific API key
2. Verify app signing (production vs debug)
3. Check RevenueCat dashboard for errors
4. Test with sandbox/test accounts

### Subscription Not Recognized
1. Check Supabase profiles table
2. Verify sync ran after purchase
3. Check entitlement name matches ("WagerProof Pro")
4. Try manual sync via context

### Sale Mode Not Working
1. Check database sale_mode.enabled value
2. Verify admin permission for toggle
3. Check discount products exist in RevenueCat
4. Verify package identifiers match

---

## Migration Notes

### From Stripe-Only to RevenueCat
1. RevenueCat handles Stripe integration for web
2. Mobile uses native IAP directly
3. Legacy subscription_active flag as fallback
4. Admin role always bypasses checks

### Future Considerations
1. Move API keys to environment variables
2. Consider unified paywall design
3. Add analytics for conversion tracking
4. Implement promotional offers
