/**
 * Must stay the demo's first import. The Supabase clients pick up `fetch` and
 * `localStorage` when their modules load, so both are swapped before any app code.
 */
import { toast } from 'sonner';
import { storageKey } from '@/features/watchlist/watchlistStore';
import { createDemoBackend, demoSession, MAIN_HOST } from './backend';
import type { Tables } from './fakeSupabase';
import { DEMO_USER_ID, demoSlateDate, demoWatchlist } from './fixtures';

// Bump when the fixture shape changes, so an open tab doesn't keep old rows.
const STATE_KEY = 'wagerproof-app-demo:v4';
const PLAN_KEY = 'demo:plan';

interface DemoState { slate: string; storage: Record<string, string>; tables?: Tables }

const now = new Date();
const slate = demoSlateDate(now);

function fresh(plan = 'pro'): DemoState {
  return {
    slate,
    storage: {
      [PLAN_KEY]: plan,
      [storageKey(DEMO_USER_ID)]: demoWatchlist(now),
      [`sb-${MAIN_HOST.split('.')[0]}-auth-token`]: JSON.stringify(demoSession()),
      // Free accounts reach freemium pages only after passing the paywall once.
      wagerproof_paywall_bypassed: 'true',
    },
  };
}

function restore(): DemoState {
  try {
    const state = JSON.parse(window.sessionStorage.getItem(STATE_KEY) ?? 'null') as DemoState | null;
    // Yesterday's slate would open as a page of finished games.
    return state?.slate === slate ? state : fresh(state?.storage[PLAN_KEY]);
  } catch {
    return fresh();
  }
}

const state = restore();
const persist = () => window.sessionStorage.setItem(STATE_KEY, JSON.stringify(state));

export const demoPlan: 'pro' | 'free' = state.storage[PLAN_KEY] === 'free' ? 'free' : 'pro';

export function resetDemo(plan: 'pro' | 'free' = demoPlan) {
  window.sessionStorage.setItem(STATE_KEY, JSON.stringify(fresh(plan)));
  window.location.reload();
}

// The real app shares this origin. Its session and Watchlist must never be read or overwritten here.
const memoryStorage: Storage = {
  get length() { return Object.keys(state.storage).length; },
  key: (index) => Object.keys(state.storage)[index] ?? null,
  getItem: (key) => state.storage[key] ?? null,
  setItem: (key, value) => { state.storage[key] = String(value); persist(); },
  removeItem: (key) => { delete state.storage[key]; persist(); },
  clear: () => { state.storage = {}; persist(); },
};
Object.defineProperty(window, 'localStorage', { configurable: true, value: memoryStorage });

const backend = createDemoBackend({
  now, pro: demoPlan === 'pro', saved: state.tables, onChange: (tables) => { state.tables = tables; persist(); },
});
const realFetch = window.fetch.bind(window);
window.fetch = async (input, init) => {
  const url = new URL(input instanceof Request ? input.url : String(input), window.location.href);
  if (url.origin === window.location.origin) return realFetch(input, init);
  const reply = await backend(input, init);
  if (reply) return reply;
  throw new TypeError(`Fixture demo blocked a request to ${url.host}`);
};

const stopped = (target: string) => {
  toast('Demo stopped here', { description: `The live app would open ${new URL(target, window.location.href).host}.` });
};
window.open = (target) => {
  if (target) stopped(String(target));
  return null;
};
document.addEventListener('click', (event) => {
  const link = event.target instanceof Element ? event.target.closest('a[href]') : null;
  if (!(link instanceof HTMLAnchorElement) || link.origin === window.location.origin) return;
  event.preventDefault();
  stopped(link.href);
}, true);

persist();
// The app's "/" is the marketing page, so the demo opens on Picks instead.
if (!window.location.hash || window.location.hash === '#/') window.location.replace('#/picks');
