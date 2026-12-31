import type { CustomerInfo, Offering, Package } from '@revenuecat/purchases-js';

/** The single paid membership. Monthly and annual unlock the same full access. */
export const PRO_OFFERING_ID = 'wagerproof_pro_v1';
/** Separate from the tiered placement, so an older deployed site keeps its own plans. */
export const PRO_WEB_PLACEMENT = 'pro_web_checkout';
export const PRO_TRIAL_DAYS = 7;

export type ProPeriod = 'monthly' | 'annual';

export const PRO_PLANS = {
  monthly: { packageID: '$rc_monthly', productID: 'wp_pro_monthly_web', cents: 2399, appCents: 2999 },
  annual: { packageID: '$rc_annual', productID: 'wp_pro_yearly_web', cents: 19199, appCents: 23999 },
} as const satisfies Record<ProPeriod, { packageID: string; productID: string; cents: number; appCents: number }>;

export const usd = (cents: number) =>
  new Intl.NumberFormat('en-US', { style: 'currency', currency: 'USD' }).format(cents / 100);

const percentOff = (price: number, reference: number) => Math.round((1 - price / reference) * 100);

/** Every saving on the page is derived from the prices, never typed in. */
export const PRO_SAVINGS = (() => {
  const { monthly, annual } = PRO_PLANS;
  const appYear = monthly.appCents * 12;
  return {
    appYear,
    /** Annual against twelve web payments, the comparison on the plan card. */
    annualVersusWebMonthly: percentOff(annual.cents, monthly.cents * 12),
    annualCut: appYear - annual.appCents,
    stripeCut: { monthly: monthly.appCents - monthly.cents, annual: annual.appCents - annual.cents },
    total: percentOff(annual.cents, appYear),
    stripePercent: percentOff(monthly.cents, monthly.appCents),
    /** Shown as an equivalent only. The customer is always billed the full year. */
    annualPerMonth: Math.round(annual.cents / 12),
  };
})();

/** The exact package at the exact advertised USD price, or nothing. */
export function verifiedProPackage(offering: Offering | null | undefined, period: ProPeriod): Package | undefined {
  if (offering?.identifier !== PRO_OFFERING_ID || offering.metadata?.pro_web_ready !== true) return undefined;
  const plan = PRO_PLANS[period];
  return offering.availablePackages.find(pkg =>
    pkg.identifier === plan.packageID &&
    pkg.webBillingProduct.identifier === plan.productID &&
    pkg.webBillingProduct.price.currency === 'USD' &&
    pkg.webBillingProduct.price.amountMicros === plan.cents * 10_000,
  );
}

/**
 * RevenueCat returns only offers this customer can use. Also require a clean
 * history, so someone who subscribed in an app is never promised a second trial.
 */
export function trialEligible(monthly: Package | undefined, info: CustomerInfo | null): boolean {
  const duration = monthly?.webBillingProduct.freeTrialPhase?.periodDuration;
  return (duration === 'P1W' || duration === 'P7D') && !!info && Object.keys(info.allPurchaseDatesByProduct).length === 0;
}

export function billingLine(period: ProPeriod, trial: boolean, signedIn = true): string {
  const price = usd(PRO_PLANS[period].cents);
  if (period === 'annual') return `Billed today at ${price}/yr`;
  // Eligibility is unknown until there is an account, so say who it is for.
  if (!signedIn) return `New members get ${PRO_TRIAL_DAYS} days free, then ${price}/mo`;
  return trial ? `${PRO_TRIAL_DAYS} days free, then ${price}/mo` : `Billed today at ${price}/mo`;
}
