import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { identifyUser, trackEvent } from './mixpanel';
import { onboardingAnalytics } from './onboardingAnalytics';
import { openBetslip } from '@/features/betslip/openBetslip';

const track = vi.fn();
const identify = vi.fn();
const open = vi.fn();
const memory = new Map<string, string>();
let time = 0;
function fields(name: string) {
  return track.mock.calls.filter(([event]) => event === name).map(([, properties]) => properties);
}

describe('product analytics', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    memory.clear();
    vi.stubGlobal('localStorage', {
      getItem: (key: string) => memory.get(key) ?? null,
      setItem: (key: string, value: string) => memory.set(key, value),
      removeItem: (key: string) => memory.delete(key),
    });
    vi.stubGlobal('document', { hidden: false });
    vi.stubGlobal('window', { open, mixpanel: { __loaded: false, track, identify, people: { set: vi.fn() } } });
    time = 0;
    vi.spyOn(performance, 'now').mockImplementation(() => time);
  });
  afterEach(() => { vi.restoreAllMocks(); vi.unstubAllGlobals(); });

  it('queues identity and first exposure before the CDN is ready', () => {
    identifyUser('account');
    const run = onboardingAnalytics('account');
    run.view('terms', 0);
    run.view('terms', 0);
    expect(identify).toHaveBeenCalledWith('account');
    expect(fields('Onboarding Step Viewed')).toEqual([expect.objectContaining({
      step_name: 'terms', step_number: 1, step_position: 1, platform: 'web', event_source: 'client',
    })]);
    expect(fields('Onboarding Step Completed')).toHaveLength(0);
    expect(fields('Onboarding Started')).toHaveLength(1);
  });

  it('keeps account-scoped attempts across refreshes and drops hidden time', () => {
    const run = onboardingAnalytics('alice');
    run.view('terms', 0);
    time = 2400;
    Object.assign(document, { hidden: true });
    run.visibility();
    time += 80000;
    Object.assign(document, { hidden: false });
    run.visibility();
    time += 600;
    run.completeStep('terms', 1);
    const resumed = onboardingAnalytics('alice');
    const original = fields('Onboarding Started')[0].onboarding_run_id;
    expect(fields('Onboarding Step Completed')[0]).toMatchObject({ time_on_step_ms: 3000, onboarding_run_id: original });
    expect(fields('Onboarding Resumed')[0].onboarding_run_id).toBe(original);
    onboardingAnalytics('bob');
    expect(fields('Onboarding Started')[1].onboarding_run_id).not.toBe(original);
    resumed.finish();
    resumed.finish();
    expect(fields('Onboarding Completed')).toHaveLength(1);
    onboardingAnalytics('alice');
    expect(fields('Onboarding Started')[2].onboarding_run_id).not.toBe(original);
  });

  it('distinguishes pitch slides, the extra web step, and the paywall', () => {
    const run = onboardingAnalytics('alice');
    for (const page of [0, 1, 1, 2]) run.view('agentValueIntro', page);
    run.view('agentValueProof', 0);
    run.view('paywall', 0);
    expect(fields('Onboarding Slide Viewed').map(row => row.slide_index)).toEqual([0, 1, 2]);
    expect(fields('Onboarding Step Viewed').map(row => row.step_name)).toEqual(['agentValueIntro','agentValueProof']);
  });

  it('does not claim a loaded slip or include URLs when opening a fallback', () => {
    openBetslip('{invalid}', 'https://example.org/book?private=1', 'testbook', 3);
    expect(open).toHaveBeenCalledTimes(1);
    const tap = fields('Sportsbook Open Tapped')[0];
    expect(tap).toMatchObject({ book: 'testbook', requested_legs: 3, matched_legs: 0 });
    expect(fields('Sportsbook Handoff Result')[0]).toMatchObject({ result: 'browser_requested', handoff_id: tap.handoff_id });
    expect(JSON.stringify(track.mock.calls)).not.toContain('private');
  });

  it('does not block the product when analytics is unavailable', () => {
    vi.stubGlobal('window', { open });
    expect(() => trackEvent('Product Opened')).not.toThrow();
    openBetslip('https://example.org');
    expect(open).toHaveBeenCalledTimes(1);
  });
});
