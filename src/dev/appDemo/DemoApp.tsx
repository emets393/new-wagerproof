import { useMemo, useState, type ReactNode } from 'react';
import { HeroUIProvider } from '@heroui/react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import type { Session } from '@supabase/supabase-js';
import { HelmetProvider } from 'react-helmet-async';
import { HashRouter } from 'react-router-dom';
import { AppRoutes } from '@/App';
import { Toaster } from '@/components/ui/toaster';
import { Toaster as Sonner } from '@/components/ui/sonner';
import { TooltipProvider } from '@/components/ui/tooltip';
import { AdminModeContext } from '@/contexts/AdminModeContext';
import { AuthContext } from '@/contexts/AuthContext';
import { RevenueCatContext } from '@/contexts/RevenueCatContext';
import { ThemeProvider } from '@/contexts/ThemeContext';
import { demoSession } from './backend';
import { demoPlan, resetDemo } from './installBackend';

const queryClient = new QueryClient({
  defaultOptions: { queries: { staleTime: 5 * 60_000, refetchOnWindowFocus: false, retry: false } },
});
const session = demoSession() as unknown as Session;
const isPro = demoPlan === 'pro';
const notInDemo = async () => { throw new Error('Purchases are off in the fixture demo'); };

function DemoProviders({ children, signedIn, setSignedIn }: { children: ReactNode; signedIn: boolean; setSignedIn: (value: boolean) => void }) {
  const auth = useMemo(() => {
    const signIn = async () => { setSignedIn(true); return { error: null }; };
    return {
      user: signedIn ? session.user : null,
      session: signedIn ? session : null,
      loading: false,
      signingOut: false,
      signUp: signIn,
      signIn,
      signInWithProvider: signIn,
      sendPasswordReset: async () => ({ error: null }),
      updatePassword: async () => ({ error: null }),
      signOut: async () => { queryClient.clear(); setSignedIn(false); },
    };
  }, [signedIn, setSignedIn]);
  const revenueCat = useMemo(() => ({
    customerInfo: null,
    offerings: null,
    hasProAccess: isPro,
    subscriptionTier: isPro ? 'pro' as const : null,
    isTieredCustomer: false,
    hasSubscription: isPro,
    loading: false,
    offeringsLoading: false,
    error: null,
    refreshCustomerInfo: async () => isPro,
    refreshOfferings: async () => undefined,
    purchase: notInDemo,
    syncPurchasesManually: async () => isPro,
  }), []);
  const adminMode = useMemo(() => ({ adminModeEnabled: false, toggleAdminMode: () => undefined, canEnableAdminMode: false }), []);
  return (
    <AuthContext.Provider value={auth}>
      <RevenueCatContext.Provider value={revenueCat}>
        <AdminModeContext.Provider value={adminMode}>{children}</AdminModeContext.Provider>
      </RevenueCatContext.Provider>
    </AuthContext.Provider>
  );
}

const control = 'min-h-9 rounded-md bg-black/10 px-3 text-left font-semibold hover:bg-black/20';

function DemoControls({ signedIn, setSignedIn }: { signedIn: boolean; setSignedIn: (value: boolean) => void }) {
  return (
    <details className="fixed left-1/2 top-0 z-[200] max-w-[230px] -translate-x-1/2 rounded-b-lg bg-amber-300 text-[10px] text-black shadow-lg md:bottom-1 md:left-auto md:right-1 md:top-auto md:translate-x-0 md:rounded-lg md:text-xs">
      <summary className="cursor-pointer px-2.5 py-0.5 font-bold md:py-1.5">Fixture data · {isPro ? 'Pro' : 'Free'}</summary>
      <div className="grid gap-1.5 px-2.5 pb-2.5">
        <p>Invented games, prices and records. Nothing reaches a live service.</p>
        <button type="button" className={control} onClick={() => resetDemo(isPro ? 'free' : 'pro')}>Switch to {isPro ? 'Free' : 'Pro'} account</button>
        <button type="button" className={control} onClick={() => { queryClient.clear(); setSignedIn(!signedIn); }}>{signedIn ? 'Sign out' : 'Sign back in'}</button>
        <button type="button" className={control} onClick={() => resetDemo()}>Reset demo data</button>
      </div>
    </details>
  );
}

/** The real routes and components from App.tsx, with stand-in auth and plan. */
export function DemoApp() {
  const [signedIn, setSignedIn] = useState(true);
  return (
    <HelmetProvider>
      <QueryClientProvider client={queryClient}>
        <ThemeProvider>
          <HeroUIProvider>
            <TooltipProvider>
              <Toaster />
              <Sonner />
              <HashRouter>
                <DemoProviders signedIn={signedIn} setSignedIn={setSignedIn}>
                  <AppRoutes />
                </DemoProviders>
              </HashRouter>
              <DemoControls signedIn={signedIn} setSignedIn={setSignedIn} />
            </TooltipProvider>
          </HeroUIProvider>
        </ThemeProvider>
      </QueryClientProvider>
    </HelmetProvider>
  );
}
