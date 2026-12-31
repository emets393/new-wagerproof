import { analyticsId, trackEvent } from '@/lib/mixpanel';
export function openBetslip(link: string, eventLink?: string | null, book = 'unknown', legs = 1): void {
  const target = link && !link.includes('{') ? link : eventLink && !eventLink.includes('{') ? eventLink : null;
  const fields = { book, source: 'game', handoff_id: analyticsId(), requested_legs: legs,
    matched_legs: target === link ? legs : 0, link_type: target === link ? 'exact' : 'fallback' };
  trackEvent('Sportsbook Open Tapped', fields);
  let result = 'unavailable';
  if (target) {
    try {
      // noopener may return null for a successful request too.
      window.open(target, '_blank', 'noopener,noreferrer');
      result = 'browser_requested';
    } catch { result = 'failed'; }
  }
  trackEvent('Sportsbook Handoff Result', { ...fields, result });
}
