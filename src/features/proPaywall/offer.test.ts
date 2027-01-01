import { describe, expect, it } from 'vitest';
import type { CustomerInfo, Offering, Package } from '@revenuecat/purchases-js';
import { isTieredCustomer, resolveSubscriptionTier } from '@/features/tieredPaywall/access';
import { billingLine, PRO_PLANS, PRO_SAVINGS, trialEligible, verifiedProPackage } from './offer';

interface Overrides { product?: string; amount?: number; currency?: string; ready?: boolean; offeringID?: string }
function offering({ product, amount, currency, ready, offeringID }: Overrides = {}) {
  return {
    identifier: offeringID ?? 'wagerproof_pro_v1',
    metadata: { pro_web_ready: ready ?? true },
    availablePackages: [{ identifier: '$rc_annual', webBillingProduct: {
      identifier: product ?? 'wp_pro_yearly_web',
      price: { currency: currency ?? 'USD', amountMicros: amount ?? 191_990_000 },
    } }],
  } as unknown as Offering;
}
const monthly = (periodDuration: string | null) => ({ webBillingProduct: {
  freeTrialPhase: periodDuration ? { periodDuration } : null } }) as unknown as Package;
const history = (products: string[]) => ({
  allPurchaseDatesByProduct: Object.fromEntries(products.map(id => [id, new Date()])) }) as unknown as CustomerInfo;

describe('Pro web checkout safety', () => {
  it('accepts only the exact product at the exact advertised price', () => {
    expect(verifiedProPackage(offering(), 'annual')?.identifier).toBe('$rc_annual');
  });
  it.each<Overrides>([
    { amount: 239_990_000 }, { amount: 16_000_000 }, { amount: 19199 }, { currency: 'EUR' },
    { product: 'wp_tiers_pro_yearly_web' }, { ready: false }, { offeringID: 'wagerproof_tiers_v1' }, { offeringID: 'hardPaywall' },
  ])('rejects a mismatched or unready catalog: %j', overrides => {
    expect(verifiedProPackage(offering(overrides), 'annual')).toBeUndefined();
  });
  it('never substitutes the other billing period', () => {
    expect(verifiedProPackage(offering(), 'monthly')).toBeUndefined();
    expect(verifiedProPackage(undefined, 'annual')).toBeUndefined();
  });
  it('gives buyers full Pro without enrolling them in the old tiers', () => {
    const products = Object.values(PRO_PLANS).map(plan => plan.productID);
    expect(resolveSubscriptionTier(['WagerProof Pro'])).toBe('pro');
    expect(isTieredCustomer(['WagerProof Pro'], products)).toBe(false);
  });
});

describe('Pro pricing', () => {
  it('matches the approved launch prices', () => {
    expect([PRO_PLANS.monthly.cents, PRO_PLANS.annual.cents]).toEqual([2399, 19199]);
    for (const plan of Object.values(PRO_PLANS)) expect(plan.cents).toBe(Math.round(plan.appCents * 0.8));
  });
  it('derives every advertised saving', () => {
    expect(PRO_SAVINGS).toEqual({
      appYear: 35988, annualVersusWebMonthly: 33, annualCut: 11989,
      stripeCut: { monthly: 600, annual: 4800 }, total: 47, stripePercent: 20, annualPerMonth: 1600,
    });
    expect(PRO_SAVINGS.appYear - PRO_SAVINGS.annualCut - PRO_SAVINGS.stripeCut.annual).toBe(PRO_PLANS.annual.cents);
  });
});

describe('free trial', () => {
  it('needs both a seven-day offer and no earlier subscription', () => {
    expect(trialEligible(monthly('P1W'), history([]))).toBe(true);
    expect(trialEligible(monthly('P7D'), history([]))).toBe(true);
    expect(trialEligible(monthly('P1W'), history(['rc_ios_pro_yearly']))).toBe(false);
    expect(trialEligible(monthly('P3D'), history([]))).toBe(false);
    expect(trialEligible(monthly(null), history([]))).toBe(false);
    expect(trialEligible(monthly('P1W'), null)).toBe(false);
    expect(trialEligible(undefined, history([]))).toBe(false);
  });
  it('never promises an unavailable trial', () => {
    expect(billingLine('monthly', true)).toBe('7 days free, then $23.99/mo');
    expect(billingLine('monthly', false)).toBe('Billed today at $23.99/mo');
    expect(billingLine('annual', true)).toBe('Billed today at $191.99/yr');
    expect(billingLine('monthly', true, false)).toContain('New members');
  });
});
