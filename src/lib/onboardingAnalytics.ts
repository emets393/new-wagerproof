import { analyticsId, trackEvent, trackOnboardingStarted, trackOnboardingStepCompleted, trackOnboardingCompleted } from './mixpanel';
import { analyticsStepNumber, ANALYTICS_ONBOARDING_STEPS, type OnboardingStepId } from '@/components/onboarding/flow';

export function onboardingAnalytics(userId: string) {
  const key = 'analytics.onboarding.v2.' + userId;
  let previous: string | null = null;
  try { previous = localStorage.getItem(key); } catch { /* Private browser */ }
  const run = previous || analyticsId();
  try { localStorage.setItem(key, run); } catch { /* Memory only */ }
  const fields = { flow_version: 'agents_v2', onboarding_run_id: run };
  const startedAt = Date.now();
  if (previous) trackEvent('Onboarding Resumed', fields);
  else trackOnboardingStarted(fields);
  let current: OnboardingStepId | undefined;
  let slide = -1;
  let elapsed = 0;
  let since: number | null = null;
  let finished = false;
  function visibility() {
    const now = performance.now();
    if (since !== null) elapsed += now - since;
    since = document.hidden ? null : now;
  }
  return {
    userId, visibility,
    view(step: OnboardingStepId, page: number) {
      const position = analyticsStepNumber(step);
      if (!position || finished || document.hidden) return;
      if (current !== step) {
        current = step;
        slide = -1;
        elapsed = 0;
        since = performance.now();
        trackEvent('Onboarding Step Viewed', { ...fields, step_name: step, step_number: position,
          step_position: position, step_count: ANALYTICS_ONBOARDING_STEPS.length });
        if (step === 'builderSports') trackEvent('Agent Builder Started', { ...fields, source: 'onboarding' });
      }
      if (step === 'agentValueIntro' && slide !== page) {
        slide = page;
        trackEvent('Onboarding Slide Viewed', { ...fields, step_name: step, slide_index: page });
      }
    },
    back(step: string) { trackEvent('Onboarding Back', { ...fields, step_name: step }); },
    completeStep(step: OnboardingStepId, position: number, acquisition = 'unknown') {
      visibility();
      trackOnboardingStepCompleted(position, step, Math.round(elapsed), {
        ...fields, acquisition_source: acquisition, step_position: position, time_on_step_ms: Math.round(elapsed),
      });
    },
    finish(acquisition = 'unknown') {
      if (finished) return;
      finished = true;
      trackOnboardingCompleted(Date.now() - startedAt, { ...fields, acquisition_source: acquisition });
      try { localStorage.removeItem(key); } catch { /* Storage unavailable */ }
    },
  };
}
