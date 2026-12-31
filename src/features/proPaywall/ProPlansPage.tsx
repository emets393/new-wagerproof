import { useEffect, useRef, useState, type FormEvent } from 'react';
import type { Offering } from '@revenuecat/purchases-js';
import { Helmet } from 'react-helmet-async';
import { Link, useNavigate, useSearchParams } from 'react-router-dom';
import { AgentHead } from '@/components/agents/AgentHead';
import { useAuth } from '@/contexts/AuthContext';
import { useRevenueCat } from '@/contexts/RevenueCatContext';
import { supabase } from '@/integrations/supabase/client';
import { trackEvent } from '@/lib/mixpanel';
import { getProCheckoutOffering, isUserCancelledPurchaseError } from '@/services/revenuecatWeb';
import { tierTitle } from '@/features/tieredPaywall/access';
import { checkoutOrigin } from '@/features/tieredPaywall/placements';
import { billingLine, PRO_PLANS, PRO_SAVINGS, trialEligible, usd, verifiedProPackage, type ProPeriod } from './offer';
import './pro-paywall.css';

/** US App Store listing, verified 2026-12-31. Refresh with each release. */
const RATING = 4.7;
const RATING_COUNT = 206;
const REVIEWS = [
  { quote: 'So much information to help you make better decisions.', author: 'EveeD525' },
  { quote: '…it takes complicated data and makes it easy to read…', author: 'SpaceGuy4' },
  { quote: '…tons of data for every game…', author: 'Esoler393' },
];
const APP_STORE_URL = 'https://apps.apple.com/us/app/id6757089957';

const STAR = 'M8 .6Q8.4.6 8.7 1.2l1.95 4.04 4.38.62q1.4.22.4 1.18l-3.18 3.1.75 4.45q.22 1.27-.95.67L8 13.14l-4.05 2.12q-1.17.6-.95-.67l.75-4.45L.57 7.04q-1-.96.4-1.18l4.38-.62L7.3 1.2Q7.6.6 8 .6Z';
const Stars = () => <svg aria-hidden="true" viewBox="0 0 88 16" fill="currentColor">
  {[0, 18, 36, 54, 72].map(x => <path key={x} transform={`translate(${x},0)`} d={STAR} />)}
</svg>;

interface ProPlansPageProps {
  origin?: string;
  onDismiss?: () => void;
  onPurchased?: () => void;
}

export default function ProPlansPage({ origin: entryOrigin, onDismiss, onPurchased }: ProPlansPageProps = {}) {
  const [params, setParams] = useSearchParams();
  const navigate = useNavigate();
  const { user, signIn } = useAuth();
  const { loading: accountLoading, customerInfo, hasProAccess, subscriptionTier, purchase, refreshCustomerInfo } = useRevenueCat();
  // Older links say `period=yearly`. Monthly is the default everywhere.
  const period: ProPeriod = ['yearly', 'annual'].includes(params.get('period') ?? '') ? 'annual' : 'monthly';
  const annual = period === 'annual';
  const origin = checkoutOrigin(entryOrigin ?? params.get('origin'));

  const [resolved, setResolved] = useState<{ userID: string; offering: Offering | null; failed?: boolean } | null>(null);
  const [retry, setRetry] = useState(0);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState('');
  const [showLogin, setShowLogin] = useState(false);
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [reaction, setReaction] = useState(0);
  const [review, setReview] = useState(0);
  const [showItems, setShowItems] = useState(false);
  const [dock, setDock] = useState(250);
  const checkoutRef = useRef<HTMLElement>(null);

  const current = resolved?.userID === user?.id ? resolved : null;
  const offering = current?.offering;
  const pkg = verifiedProPackage(offering, period);
  // Signed-out visitors see the standard offer. Eligibility is confirmed for
  // the account before checkout, and the page updates if it does not apply.
  const trial = user ? trialEligible(verifiedProPackage(offering, 'monthly'), customerInfo) : true;
  const lowerTier = !hasProAccess ? subscriptionTier : null;
  const checking = !!user && (accountLoading || (!current && !hasProAccess && !lowerTier));
  const showsTrial = !annual && trial;

  useEffect(() => {
    let cancelled = false;
    setResolved(null);
    if (!user || accountLoading || hasProAccess || lowerTier) return;
    getProCheckoutOffering(user.id, origin).then(
      offering => { if (!cancelled) setResolved({ userID: user.id, offering }); },
      () => { if (!cancelled) setResolved({ userID: user.id, offering: null, failed: true }); },
    );
    return () => { cancelled = true; };
  }, [user?.id, origin, accountLoading, hasProAccess, lowerTier, retry]);

  useEffect(() => { trackEvent('paywall_presented', { source: origin, variant: 'pro_v1' }); }, [origin]);

  useEffect(() => {
    const node = checkoutRef.current;
    if (!node || typeof ResizeObserver === 'undefined') return;
    const observer = new ResizeObserver(() => { if (node.offsetHeight) setDock(node.offsetHeight); });
    observer.observe(node);
    return () => observer.disconnect();
  }, []);

  const payment = { source: origin, plan: 'pro', yearly: annual, trial: showsTrial, variant: 'pro_v1' };

  function select(next: ProPeriod) {
    trackEvent('paywall_plan_selected', { ...payment, yearly: next === 'annual' });
    setMessage('');
    setParams({ period: next === 'annual' ? 'yearly' : 'monthly', origin }, { replace: true });
  }

  function dismiss() {
    trackEvent('paywall_dismissed', payment);
    if (onDismiss) onDismiss();
    else navigate('/');
  }

  async function checkout() {
    if (!user) { setShowLogin(true); return; }
    if (busy || !pkg || hasProAccess || lowerTier) return;
    setBusy(true);
    setMessage('');
    try {
      // Resolve again for this account, including any rule, price or trial
      // change since the page loaded. Never charge on terms that moved.
      const latest = await getProCheckoutOffering(user.id, origin);
      const latestPackage = verifiedProPackage(latest, period);
      const latestTrial = trialEligible(verifiedProPackage(latest, 'monthly'), customerInfo);
      if (!latestPackage || (!annual && latestTrial !== trial)) {
        setResolved({ userID: user.id, offering: latest });
        setMessage(latestPackage ? 'Your offer changed. Please review the updated price before you continue.' : 'This plan is no longer available. Please try again.');
        return;
      }
      trackEvent('paywall_checkout_started', payment);
      const result = await purchase(latestPackage);
      if (result.hasProEntitlement) {
        trackEvent('paywall_converted', payment);
        await refreshCustomerInfo();
        setMessage('WagerProof Pro is active.');
        onPurchased?.();
      } else {
        setMessage('Your payment is processing. Refresh your access before trying again.');
      }
    } catch (error) {
      const cancelled = isUserCancelledPurchaseError(error);
      trackEvent(cancelled ? 'paywall_purchase_cancelled' : 'paywall_purchase_failed', payment);
      if (!cancelled) setMessage(error instanceof Error ? error.message : 'Checkout could not be completed.');
    } finally {
      setBusy(false);
    }
  }

  async function restore() {
    if (!user) { setShowLogin(true); return; }
    setBusy(true);
    try {
      setMessage(await refreshCustomerInfo() ? 'Your subscription access is up to date.' : 'No active subscription was found for this account.');
    } catch {
      setMessage('Your subscription could not be checked. Please try again.');
    } finally {
      setBusy(false);
    }
  }

  async function signInWithProvider(provider: 'google' | 'apple') {
    setBusy(true);
    setMessage('');
    try {
      const { error } = await supabase.auth.signInWithOAuth({
        provider, options: { redirectTo: `${window.location.origin}/plans/tiers${window.location.search}` },
      });
      if (error) setMessage(error.message);
    } catch (error) {
      setMessage(error instanceof Error ? error.message : 'Sign-in could not be started. Please try again.');
    } finally {
      setBusy(false);
    }
  }

  async function submitLogin(event: FormEvent) {
    event.preventDefault();
    setBusy(true);
    setMessage('');
    try {
      const result = await signIn(email, password);
      if (result.error) setMessage(result.error.message);
      else setShowLogin(false);
    } finally {
      setBusy(false);
    }
  }

  const unavailable = !!user && !checking && !hasProAccess && !lowerTier && !pkg;
  const plan = PRO_PLANS[period];
  const line = billingLine(period, trial, !!user);
  const payLabel = !user ? 'Sign in to continue' : busy ? 'Processing…' : checking ? 'Checking your account…' : showsTrial ? 'Start free trial with' : 'Pay with';
  const showsLogo = !!user && !busy && !checking;

  return <main className="pro-stage">
    <Helmet><title>WagerProof Pro</title><meta name="robots" content="noindex,nofollow" /></Helmet>
    <section className="pro-paywall" aria-label="WagerProof Pro" style={{ '--dock': `${dock}px` } as React.CSSProperties}>
      <button type="button" className="pro-dismiss" aria-label="Close and continue with free access" onClick={dismiss} disabled={busy}>
        <svg viewBox="0 0 20 20" fill="none" stroke="currentColor" strokeWidth="2.3" strokeLinecap="round" aria-hidden="true"><path d="m4 4 12 12M16 4 4 16" /></svg>
      </button>

      <div className="pro-story" tabIndex={0} role="region" aria-label="Pro benefits and reviews">
        <header className="hero">
          <img className="hero-bg" alt="" src="/paywall/pro/hero.png" />
          <h1 className="brand"><span>Wager<em>Proof</em></span><span className="tier">Pro</span></h1>
        </header>
        <div className="benefits">
          <div className="benefit">
            <button type="button" className="mascot" aria-label="Make the agent react" onClick={() => setReaction(value => value + 1)}>
              <AgentHead agentId="pro-paywall" spriteIndex={7} color="#8981ff" size={57} reaction={reaction} />
            </button>
            <div><b>Build your own agents</b><small>Set their sports, markets and strategy.</small></div>
          </div>
          <div className="benefit"><img src="/paywall/pro/daily-picks.png" alt="" /><div><b>Get daily picks on autopilot</b><small>See the reasoning behind each pick.</small></div></div>
          <div className="benefit"><img src="/paywall/pro/winning-agents.png" alt="" /><div><b>Copy top winning agents globally</b><small>Use their setup or customize it.</small></div></div>
        </div>
        <section className="pro-reviews" aria-label="App Store reviews">
          <div className="reviewHead">
            <a className="pro-rating" href={APP_STORE_URL} target="_blank" rel="noopener noreferrer" aria-label={`${RATING} out of 5 from ${RATING_COUNT} App Store ratings`}>
              <strong>{RATING}</strong><span className="stars"><Stars /><Stars /></span><span className="count">{RATING_COUNT} App Store ratings</span>
            </a>
            <div className="pro-dots" role="group" aria-label="Choose a review">
              {REVIEWS.map((item, index) => <button type="button" key={item.author} aria-label={`Review ${index + 1}`} aria-pressed={index === review} onClick={() => setReview(index)} />)}
            </div>
          </div>
          <div className="pro-quotes">
            {REVIEWS.map((item, index) => <figure key={item.author} className={`quote${index === review ? ' current' : ''}`}>
              <blockquote>“{item.quote}”</blockquote><figcaption><strong>{item.author}</strong>App Store</figcaption>
            </figure>)}
          </div>
        </section>
      </div>

      <section className="pro-checkout" ref={checkoutRef} aria-label="Payment details">
        <h2>Choose your plan</h2>
        <div className="pro-choices" role="group" aria-label="Billing frequency">
          <button type="button" className="choice" aria-pressed={!annual} disabled={busy} onClick={() => select('monthly')}>
            {trial && !checking && <span className="off">7 days free</span>}
            <span className="pname">Monthly <i /></span>
            <span className="price"><b>{usd(PRO_PLANS.monthly.cents)}</b>/mo</span>
            <span className="frequency">Billed monthly</span>
          </button>
          <button type="button" className="choice" aria-pressed={annual} disabled={busy} onClick={() => select('annual')}
            aria-label={`Annual, ${usd(PRO_PLANS.annual.cents)} billed today and yearly, equivalent to ${usd(PRO_SAVINGS.annualPerMonth)} per month. Save ${PRO_SAVINGS.annualVersusWebMonthly}% compared with monthly web billing.`}>
            <span className="off">Save {PRO_SAVINGS.annualVersusWebMonthly}%</span>
            <span className="pname">Annual <i /></span>
            <span className="price"><b>{usd(PRO_SAVINGS.annualPerMonth)}</b>/mo</span>
            <span className="frequency">{usd(PRO_PLANS.annual.cents)} billed yearly</span>
          </button>
        </div>

        <div className="pro-bill">
          <button type="button" className="pro-show-savings" aria-controls="pro-items" aria-expanded={showItems} onClick={() => setShowItems(value => !value)}>
            {annual ? `${PRO_SAVINGS.stripePercent}% off with Stripe · Save ${PRO_SAVINGS.total}% total` : `${PRO_SAVINGS.stripePercent}% Stripe discount applied`}
            <svg className="chev" width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="m3 6 5 5 5-5" /></svg>
          </button>
          <div className="pro-items" id="pro-items">
            <div className="line"><span>{annual ? `12 months at ${usd(PRO_PLANS.monthly.appCents)}` : 'Standard monthly price'}</span><span>{usd(annual ? PRO_SAVINGS.appYear : PRO_PLANS.monthly.appCents)}</span></div>
            {annual && <div className="line discount"><span>Annual savings</span><span>−{usd(PRO_SAVINGS.annualCut)}</span></div>}
            <div className="line discount"><span>Stripe discount <b>{PRO_SAVINGS.stripePercent}% off</b></span><span>−{usd(PRO_SAVINGS.stripeCut[period])}</span></div>
            {showsTrial && <div className="line"><span>First payment</span><span>In 7 days</span></div>}
            <div className="total"><span className="dueLabel">Due today {annual && <span className="totalSavings">Save {PRO_SAVINGS.total}% total</span>}</span><strong>{usd(showsTrial ? 0 : plan.cents)}</strong></div>
          </div>
        </div>

        {hasProAccess ? <p className="pro-note" role="status">You already have full WagerProof access. <Link to="/account">View your account</Link></p>
          : lowerTier ? <p className="pro-note" role="status">
            You have an active WagerProof {tierTitle(lowerTier)} plan. To avoid being charged twice, cancel it where you subscribed before starting Pro.{' '}
            {customerInfo?.managementURL && <a href={customerInfo.managementURL} target="_blank" rel="noopener noreferrer">Manage your plan</a>}
          </p>
          : unavailable ? <p className="pro-note" role="status">
            {current?.failed ? 'Subscription options could not be loaded.' : 'This plan is not available for your account right now.'}{' '}
            <button type="button" onClick={() => setRetry(value => value + 1)}>Try again</button>
          </p>
          : <>
            <button type="button" className="pro-stripe" onClick={checkout} disabled={busy || checking} aria-label={`${payLabel}${showsLogo ? ' Stripe' : ''}. ${line}`}>
              <span>{payLabel}</span>{showsLogo && <img src="/paywall/pro/stripe.svg" alt="" />}
            </button>
            <div className="pro-renewals" role="status">{line}</div>
            <p className="pro-disclosure">Renews automatically until canceled. Taxes may apply at checkout.</p>
          </>}
        {message && !showLogin && <p className="pro-note" role="status">{message}</p>}
        <div className="legal">
          <Link to="/terms-and-conditions">Terms</Link><Link to="/privacy-policy">Privacy</Link>
          <button type="button" onClick={restore} disabled={busy}>Restore purchases</button>
        </div>
      </section>
    </section>

    {showLogin && <div className="pro-login" role="dialog" aria-modal="true" aria-labelledby="pro-login-title">
      <form onSubmit={submitLogin}>
        <h2 id="pro-login-title">Sign in to WagerProof</h2>
        <p>Use the same account as your mobile app.</p>
        <button type="button" disabled={busy} onClick={() => void signInWithProvider('google')}>Continue with Google</button>
        <button type="button" disabled={busy} onClick={() => void signInWithProvider('apple')}>Continue with Apple</button>
        <label>Email<input type="email" autoComplete="email" required value={email} onChange={event => setEmail(event.target.value)} /></label>
        <label>Password<input type="password" autoComplete="current-password" required value={password} onChange={event => setPassword(event.target.value)} /></label>
        {message && <p role="alert">{message}</p>}
        <button type="submit" disabled={busy}>Sign in</button>
        <button type="button" onClick={() => { setShowLogin(false); setMessage(''); }}>Cancel</button>
      </form>
    </div>}
  </main>;
}
