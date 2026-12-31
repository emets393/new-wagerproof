import { useEffect, useState, type RefObject } from 'react';

/** One rail card (300px) plus the 12px gap. */
export const CARD_STEP_PX = 312;
const OVERSCAN = 2;
/** Rails this far above or below the screen are drawn before they arrive. */
const MARGIN = '700px 0px';

/** How many cards from the left are needed at this scroll position, plus a couple more. */
export const cardsNeeded = (scrollLeft: number, width: number, count: number) =>
  Math.min(count, Math.ceil((Math.max(0, scrollLeft) + width) / CARD_STEP_PX) + OVERSCAN);

/**
 * How many of a rail's cards to draw. A live board is 18 rails of up to 24 cards,
 * about 21,000 elements, and most are never looked at. It only grows: taking cards
 * away again and rebuilding them on the way back cost more than keeping them.
 */
export function useDrawnCards(ref: RefObject<HTMLElement>, count: number): number {
  const [near, setNear] = useState(typeof IntersectionObserver === 'undefined');
  const [drawn, setDrawn] = useState(0);

  useEffect(() => {
    const el = ref.current;
    if (!el || near) return;
    const watcher = new IntersectionObserver((entries) => {
      if (entries.some((entry) => entry.isIntersecting)) setNear(true);
      // The margin only counts against the page's own scroller, not the window.
    }, { root: el.closest('.wps-scroll'), rootMargin: MARGIN });
    watcher.observe(el);
    return () => watcher.disconnect();
  }, [ref, near]);

  useEffect(() => {
    const el = ref.current;
    if (!el || !near) return;
    const measure = () => setDrawn((current) => Math.max(current, cardsNeeded(el.scrollLeft, el.clientWidth, count)));
    measure();
    const resize = typeof ResizeObserver === 'undefined' ? null : new ResizeObserver(measure);
    resize?.observe(el);
    el.addEventListener('scroll', measure, { passive: true });
    return () => {
      resize?.disconnect();
      el.removeEventListener('scroll', measure);
    };
  }, [ref, count, near]);

  return drawn;
}
