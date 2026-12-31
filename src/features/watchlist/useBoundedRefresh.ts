import { useEffect, useRef } from 'react';

const RETRY_MS = 20_000;
/** After this many tries an old price is labelled old instead of polled forever. */
const MAX_RETRIES = 3;

/** Re-checks prices a few times while any shown price is stale, then stops. */
export function useBoundedRefresh(refetch: () => void, stale: boolean, resetKey: string) {
  const tries = useRef(0);
  const latest = useRef(refetch);
  latest.current = refetch;
  useEffect(() => { tries.current = 0; }, [resetKey]);
  useEffect(() => {
    if (!stale) return;
    const timer = window.setInterval(() => {
      if (tries.current >= MAX_RETRIES) {
        window.clearInterval(timer);
        return;
      }
      tries.current += 1;
      latest.current();
    }, RETRY_MS);
    return () => window.clearInterval(timer);
  }, [stale, resetKey]);
}
