import { useEffect, useRef, useState } from 'react';
import type { FeedPick } from './buildPicks';
import { remarkFor, type Remark } from './commentary';

const SETTLE = 750;
const SHOWN_FOR = 3200;
const APART = 9000;

/** At most one bubble per settled viewport, like the native feed, and never two within nine seconds. */
export function useRemarks(list: React.RefObject<HTMLElement>, picks: FeedPick[], enabled: boolean): (Remark & { pickId: string }) | null {
  const [remark, setRemark] = useState<(Remark & { pickId: string }) | null>(null);
  const lastAt = useRef(0);
  const said = useRef(new Set<string>());
  useEffect(() => {
    const node = list.current;
    if (!node || !enabled) return;
    let settle = 0;
    let hide = 0;
    const speak = () => {
      const wait = lastAt.current + APART - Date.now();
      if (wait > 0) { settle = window.setTimeout(speak, wait); return; }
      const frame = node.getBoundingClientRect();
      for (const row of node.querySelectorAll<HTMLElement>('[data-pick]')) {
        const box = row.getBoundingClientRect();
        const pick = picks.find((item) => item.id === row.dataset.pick);
        if (!pick || said.current.has(pick.id) || box.top < frame.top + 130 || box.bottom > Math.min(frame.bottom, window.innerHeight) - 90) continue;
        const next = remarkFor(pick, picks);
        if (!next) continue;
        said.current.add(pick.id);
        lastAt.current = Date.now();
        setRemark({ ...next, pickId: pick.id });
        hide = window.setTimeout(() => setRemark(null), SHOWN_FOR);
        settle = window.setTimeout(speak, APART);
        return;
      }
    };
    const onScroll = () => {
      window.clearTimeout(settle);
      settle = window.setTimeout(speak, SETTLE);
    };
    onScroll();
    node.addEventListener('scroll', onScroll, { passive: true });
    return () => { node.removeEventListener('scroll', onScroll); window.clearTimeout(settle); window.clearTimeout(hide); setRemark(null); };
  }, [list, picks, enabled]);
  return remark;
}
