import type { ReactElement } from 'react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { renderToString } from 'react-dom/server';
import { MemoryRouter } from 'react-router-dom';
import { afterAll, beforeAll, describe, expect, it, vi } from 'vitest';
import type { Bet, SavedPick } from '@/features/watchlist/bet';
import { createDemoBackend, demoSession } from './backend';
import { demoWatchlist } from './fixtures';

// No DOM library in this repo, so these are server renders: they prove the real
// pages show the fixture data, not that clicks or layout work.
const NOW = new Date('2026-12-30T17:00:00Z');

// Server renders always get the empty Watchlist snapshot, so feed the seeded picks in directly.
vi.mock('@/features/watchlist/useWatchlist', async () => {
  const { conflictBetween, hasStarted } = await import('@/features/watchlist/bet');
  const picks = JSON.parse(demoWatchlist(NOW)) as SavedPick[];
  const upcoming = picks.filter((pick) => !hasStarted(pick, NOW));
  const noop = () => undefined;
  return {
    useWatchlist: () => ({
      upcoming, started: picks.filter((pick) => hasStarted(pick, NOW)), ids: new Set(picks.map((pick) => pick.id)),
      undoState: null, undo: noop, save: noop, remove: noop, removeMany: noop, setExcluded: noop,
      conflictFor: (bet: Bet) => {
        const saved = upcoming.find((pick) => conflictBetween(pick, bet));
        return saved ? { kind: conflictBetween(saved, bet), saved } : null;
      },
    }),
  };
});

let Providers: (props: { children: ReactElement; pro: boolean }) => ReactElement;

/** Server renders never fetch, so run whatever each pass asked for and render again. */
async function renderPage(page: ReactElement, path: string, pro = true): Promise<string> {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false, staleTime: Infinity } } });
  let html = '';
  for (let pass = 0; pass < 6; pass += 1) {
    html = renderToString(
      <QueryClientProvider client={client}>
        <Providers pro={pro}><MemoryRouter initialEntries={[path]}>{page}</MemoryRouter></Providers>
      </QueryClientProvider>,
    );
    const waiting = client.getQueryCache().getAll().filter((query) =>
      query.state.status === 'pending' && (query.options as { enabled?: boolean }).enabled !== false);
    if (!waiting.length) break;
    await Promise.allSettled(waiting.map((query) => query.fetch()));
  }
  // React separates text nodes with comments; drop tags to compare what a reader sees.
  return html.replace(/<!-- -->/g, '').replace(/<style[\s\S]*?<\/style>/g, '').replace(/<[^>]+>/g, ' ').replace(/&#x27;/g, "'").replace(/\s+/g, ' ');
}

beforeAll(async () => {
  vi.useFakeTimers({ toFake: ['Date'], now: NOW });
  // React warns on every layout effect it skips in a server render.
  vi.spyOn(console, 'error').mockImplementation(() => undefined);
  const storage: Record<string, string> = { wagerproof_paywall_bypassed: 'true' };
  const localStorage = {
    getItem: (key: string) => storage[key] ?? null, setItem: (key: string, value: string) => { storage[key] = value; }, removeItem: (key: string) => { delete storage[key]; },
  };
  const matchMedia = () => ({ matches: true, addEventListener: () => undefined, removeEventListener: () => undefined, addListener: () => undefined, removeListener: () => undefined });
  vi.stubGlobal('localStorage', localStorage);
  vi.stubGlobal('window', {
    localStorage, matchMedia, innerWidth: 1440, innerHeight: 900, location: { href: 'http://localhost/', pathname: '/', search: '', hash: '' },
    addEventListener: () => undefined, removeEventListener: () => undefined, setInterval, clearInterval, setTimeout, clearTimeout,
  });
  const backends = { pro: createDemoBackend({ now: NOW, pro: true }), free: createDemoBackend({ now: NOW, pro: false }) };
  let plan: 'pro' | 'free' = 'pro';
  vi.stubGlobal('fetch', async (input: RequestInfo | URL, init?: RequestInit) => {
    const reply = await backends[plan](input, init);
    if (!reply) throw new Error(`Unexpected live request: ${String(input)}`);
    return reply;
  });
  const [{ AuthContext }, { RevenueCatContext }, { AdminModeContext }, { ThemeProvider }, { TooltipProvider }, { SidebarProvider }] = await Promise.all([
    import('@/contexts/AuthContext'), import('@/contexts/RevenueCatContext'), import('@/contexts/AdminModeContext'), import('@/contexts/ThemeContext'),
    import('@/components/ui/tooltip'), import('@/components/ui/sidebar'),
  ]);
  Providers = ({ children, pro }) => {
    plan = pro ? 'pro' : 'free';
    return (
      <AuthContext.Provider value={{ user: demoSession().user, loading: false, signingOut: false } as never}>
        <RevenueCatContext.Provider value={{ hasProAccess: pro, subscriptionTier: pro ? 'pro' : null, isTieredCustomer: false, hasSubscription: pro, loading: false } as never}>
          <AdminModeContext.Provider value={{ adminModeEnabled: false, toggleAdminMode: () => undefined, canEnableAdminMode: false }}>
            <ThemeProvider><TooltipProvider><SidebarProvider>{children}</SidebarProvider></TooltipProvider></ThemeProvider>
          </AdminModeContext.Provider>
        </RevenueCatContext.Provider>
      </AuthContext.Provider>
    );
  };
}, 60_000);

afterAll(() => {
  vi.restoreAllMocks();
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe('demo pages', () => {
  it('lists every pick and opens research for the first game', async () => {
    const { default: PicksPage } = await import('@/features/picks/PicksPage');
    const text = await renderPage(<PicksPage />, '/picks');
    ['Celtics −3.5', 'Brunson Over 25.5 points', 'Under 47.5', 'Jokić Over 11.5 rebounds', 'North Carolina ML', 'Line moved Now 47.5', 'Agent Consensus', 'Team Stats']
      .forEach((copy) => expect(text).toContain(copy));
  }, 60_000);

  it('hides all but two picks from a free account', async () => {
    const { default: PicksPage } = await import('@/features/picks/PicksPage');
    const text = await renderPage(<PicksPage />, '/picks', false);
    expect(text).toContain('Upgrade to view');
    expect(text).not.toContain('Brunson');
  }, 60_000);

  it('shows the Watchlist and its graded result', async () => {
    const { default: WatchlistPage } = await import('@/features/watchlist/WatchlistPage');
    const upcoming = await renderPage(<WatchlistPage />, '/watchlist');
    ['Celtics −3.5', 'Brunson Over 25.5 points', 'Under 47.5'].forEach((copy) => expect(upcoming).toContain(copy));
    expect(await renderPage(<WatchlistPage />, '/watchlist?view=results')).toContain('Won · Final BOS 112–106 PHI');
  }, 60_000);

  it('shows what changed and what is missing at the chosen sportsbook', async () => {
    const { default: WatchlistPage } = await import('@/features/watchlist/WatchlistPage');
    const text = await renderPage(<WatchlistPage />, '/watchlist?book=draftkings');
    ['Open in DraftKings', '2 of 3 picks will open', 'Now −4.5', 'No link at DraftKings']
      .forEach((copy) => expect(text).toContain(copy));
  }, 60_000);

  it('shows owned agents with status, and a profile with its record', async () => {
    const { default: Agents } = await import('@/pages/Agents');
    const text = await renderPage(<Agents />, '/agents?selected=00000000-0000-4000-9000-000000000001');
    ['Atlas', 'Vega', 'Scout', '2 picks · 1 moved', '48–35', 'Today’s picks', 'Agent Swarm shortlisted 6 picks', 'Performance', 'Autopilot']
      .forEach((copy) => expect(text).toContain(copy));
  }, 60_000);

  it('opens a ticket from its link', async () => {
    const { default: Agents } = await import('@/pages/Agents');
    const text = await renderPage(<Agents />, '/agents?selected=00000000-0000-4000-9000-000000000001&ticket=missing');
    expect(text).toContain('That ticket is no longer available.');
  }, 60_000);

  it('starts Create on sports, and a copy on its style', async () => {
    const { default: AgentCreate } = await import('@/pages/AgentCreate');
    const fresh = await renderPage(<AgentCreate />, '/agents/create');
    ['Choose your sports', 'College Basketball', 'Continue'].forEach((copy) => expect(fresh).toContain(copy));
    expect(await renderPage(<AgentCreate />, '/agents/create?copy=00000000-0000-4000-9000-000000000001')).toContain("Copy this build Start with Atlas’s strategy.");
  }, 60_000);
});
