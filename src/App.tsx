import { HeroUIProvider } from "@heroui/react";
import { Toaster } from "@/components/ui/toaster";
import { Toaster as Sonner } from "@/components/ui/sonner";
import { TooltipProvider } from "@/components/ui/tooltip";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { BrowserRouter, Routes, Route, useLocation, useParams, Navigate } from "react-router-dom";
import { HelmetProvider } from "react-helmet-async";
import { lazy, Suspense, useEffect } from "react";
import { Loader2 } from "lucide-react";
import { toast } from "sonner";
import { trackEvent, logMixpanelStatus } from "@/lib/mixpanel";
import { DEFAULT_AUTHENTICATED_ROUTE } from "@/lib/routes";
import Landing from "./pages/NewLanding";
import { GameAnalysis, Account, Welcome, PressKit } from "./pages";
// The MLB tools are split views now; the old page files stay on disk
// but are no longer routed (see src/features/mlbTools/README.md).
import F5SplitsPage from "./features/mlbTools/f5Splits/F5SplitsPage";
import RegressionReportPage from "./features/mlbTools/regression/RegressionReportPage";
import { FootballRegressionPage } from "./features/footballRegression/FootballRegressionPage";
import { PropNarrativesPage } from "./features/footballRegression/PropNarrativesPage";
import { PlayerPropsReportPage } from "./features/mlbTools/playerPropsReport";
import PropBreakdownPage from "./features/propBreakdown/PropBreakdownPage";
import PropsPage from "./features/props/PropsPage";

const PropCardHarness = import.meta.env.DEV
  ? lazy(() =>
      import("./features/nflTools/propMatchups/card/library/PropWorkflow").then((module) => ({
        default: module.PropWorkflow,
      })),
    )
  : null;
import CompetitionPage from "./features/competition/CompetitionPage";
import HistoricalTrends from "./pages/HistoricalTrends";
import BetSlipGrader from "./pages/BetSlipGrader";
import LearnWagerProof from "./pages/LearnWagerProof";
import Admin from "./pages/Admin";
import PaywallTest from "./pages/PaywallTest";
import TieredPlansPage from "./features/tieredPaywall/TieredPlansPage";
// import EditorsPicks from "./pages/EditorsPicks";
import Discord from "./pages/Discord";
import FeatureRequests from "./pages/FeatureRequests";
import CommunityVoting from "./pages/CommunityVoting";
import AccessDenied from "./pages/AccessDenied";
import AISettings from "./pages/admin/AISettings";
import TodayInSportsAdmin from "./pages/admin/TodayInSportsAdmin";
import AdminDashboard from "./pages/admin/AdminDashboard";
import AdminUsers from "./pages/admin/AdminUsers";
import AdminSettings from "./pages/admin/AdminSettings";
import AdminAnnouncements from "./pages/admin/AdminAnnouncements";
import UserWinsAdmin from "./pages/admin/UserWinsAdmin";
import OnboardingPicksAdmin from "./pages/admin/OnboardingPicksAdmin";
import AdminPushBroadcasts from "./pages/admin/AdminPushBroadcasts";
import PrivacyPolicy from "./pages/PrivacyPolicy";
import TermsAndConditions from "./pages/TermsAndConditions";
import OnboardingPage from "./pages/OnboardingPage"; // Import the new page
import ShareWin from "./pages/ShareWin";
import ScoreBoard from "./pages/ScoreBoard";
import LiveScoreDiagnostics from "./pages/LiveScoreDiagnostics";
import PolymarketTest from "./pages/PolymarketTest";
import MobileApp from "./pages/MobileApp";
import TodayInSports from "./pages/TodayInSports";
import TipJar from "./pages/TipJar";
import FreePicks from "./pages/FreePicks";
import AgentLanding from "./pages/AgentLanding"; // New landing page for the Agent feature
import SupportCenter from "./pages/support/SupportCenter";
import SupportCollection from "./pages/support/SupportCollection";
import SupportArticle from "./pages/support/SupportArticle";
import Agents from "./pages/Agents";
import GamesPage from "./features/games/GamesPage";
import PicksPage from "./features/picks/PicksPage";
import SearchPage from "./features/search/SearchPage";
import WatchlistPage from "./features/watchlist/WatchlistPage";
import { useIsMobile } from "@/hooks/use-mobile";
import { PhoneTabBar } from "@/components/surface/PhoneTabBar";
import TrendsTodayPage from "./features/trendsToday/TrendsTodayPage";
import PublicBettingPage from "./features/publicBetting/PublicBettingPage";
import AgentCreate from "./pages/AgentCreate";
import AgentSettings from "./pages/AgentSettings";
import ConnectAI from "./pages/ConnectAI";
import McpTutorial from "./pages/McpTutorial";
import { AuthProvider, useAuth } from "@/contexts/AuthContext";
import { RevenueCatProvider } from "@/contexts/RevenueCatContext";
import { AdminModeProvider } from "@/contexts/AdminModeContext";
import { ProtectedRoute } from "./components/ProtectedRoute";
import { OnboardingGuard } from "./components/OnboardingGuard";
import { SidebarProvider, SidebarInset } from "@/components/ui/sidebar";
import { AppLayout } from "./components/AppLayout";
import { MinimalHeader } from "./components/MinimalHeader";
import { ThemeProvider } from "@/contexts/ThemeContext";
import { LiveScoreTicker } from "./components/LiveScoreTicker";
import { GlobalErrorBoundary } from "./components/GlobalErrorBoundary";

// Feature access toggles: keep code in place while hiding features.
const ENABLE_COMMUNITY_PICKS = false;
const ENABLE_BET_SLIP_GRADER = false;

// Configure React Query with optimized caching
const queryClient = new QueryClient({
  defaultOptions: {
    queries: {
      staleTime: 5 * 60 * 1000, // Consider data fresh for 5 minutes
      gcTime: 10 * 60 * 1000, // Keep unused data in cache for 10 minutes (previously cacheTime)
      refetchOnWindowFocus: false, // Don't refetch on window focus (reduces unnecessary calls)
      retry: 1, // Only retry failed queries once
    },
  },
});

// Component to scroll to top on landing page
function ScrollToTop() {
  const { pathname } = useLocation();

  useEffect(() => {
    // Disable browser scroll restoration
    if ('scrollRestoration' in window.history) {
      window.history.scrollRestoration = 'manual';
    }

    // Only scroll to top for landing page
    if (pathname === '/' || pathname === '/home') {
      // Use a small delay to ensure it overrides any async scroll events
      const timeoutId = setTimeout(() => {
        window.scrollTo(0, 0);
      }, 0);
      
      return () => clearTimeout(timeoutId);
    }
  }, [pathname]);

  return null;
}

// Component to check Mixpanel initialization status
function MixpanelStatusCheck() {
  useEffect(() => {
    // Check immediately on mount
    logMixpanelStatus();

    // Also check after a delay to see if the real library loads
    const timeoutId = setTimeout(() => {
      logMixpanelStatus();
    }, 3000);

    return () => clearTimeout(timeoutId);
  }, []);

  return null;
}

function LandingEntry() {
  const { user, loading } = useAuth();

  if (loading) {
    return (
      <div className="grid min-h-svh place-items-center bg-background">
        <Loader2 className="h-8 w-8 animate-spin text-primary" />
      </div>
    );
  }

  if (user) {
    return <Navigate to={DEFAULT_AUTHENTICATED_ROUTE} replace />;
  }

  return <Landing />;
}

// Routes that manage their own full-height layout (no page padding, content
// scrolls internally instead of the main scroller). /historical-trends is here
// so its bottom chat dock can pin to the viewport instead of scrolling with content.
const SPLIT_VIEW_ROUTES = [
  '/picks',
  '/watchlist',
  '/games',
  '/agents',
  '/agents/create',
  '/historical-trends',
  '/todays-trends',
  '/public-betting',
  '/props',
  '/search',
  '/today-in-sports',
  '/mlb/f5-splits',
  '/mlb/pitcher-matchups',
  '/mlb/daily-regression-report',
  '/nfl/props',
  '/competition',
];

// Screens that draw the native app's own header (wordmark, toolbar, title), so the
// breadcrumb bar would only repeat it.
const OWN_HEADER_ROUTES = ['/picks', '/agents', '/watchlist', '/agents/create', '/games', '/props', '/search', '/today-in-sports'];

// Legacy /agents/:id and /agents/public/:id deep links land in the split view.
function LegacyAgentRedirect() {
  const { id } = useParams<{ id: string }>();
  return <Navigate to={`/agents?selected=${encodeURIComponent(id ?? '')}`} replace />;
}

// Legacy per-sport list pages collapsed into the unified /games split view.
function LegacySportRedirect({ sport }: { sport: string }) {
  return <Navigate to={`/games?sport=${sport}`} replace />;
}

// Legacy per-sport analytics pages collapsed into the unified /historical-trends page.
function LegacyTrendsRedirect({ sport }: { sport: string }) {
  return <Navigate to={`/historical-trends?sport=${sport}`} replace />;
}

// Legacy per-sport "Today's Betting Trends" pages collapsed into /todays-trends.
// The old page files stay on disk; only the routes point at the unified tool.
function LegacyTodaysTrendsRedirect({ sport }: { sport: string }) {
  return <Navigate to={`/todays-trends?sport=${sport}`} replace />;
}

// Sportsbook choice moved into the Watchlist; `?book=` still selects one.
function BooksRedirect() {
  const { search } = useLocation();
  return <Navigate to={`/watchlist${search}`} replace />;
}

// Sport-specific prop tools now share one Analysis workspace. Keep the selected
// game in old bookmarks while moving the sport axis onto the unified route.
function LegacyPropsRedirect({ sport }: { sport: 'mlb' | 'nfl' }) {
  const { search } = useLocation();
  const params = new URLSearchParams(search);
  params.set('sport', sport);
  return <Navigate to={`/props?${params.toString()}`} replace />;
}

// Supabase's Site URL still points at /wagerbot-chat, so this is where GoTrue
// dumps the browser when an OAuth handshake fails. Carry the query through —
// a bare <Navigate to="/account"> drops the ?error=/&error_description= that
// /account needs to tell the user why the sign-in didn't take.
function WagerBotChatRedirect() {
  const { search } = useLocation();
  return <Navigate to={`/account${search}`} replace />;
}

// Layout wrapper for authenticated pages
function AuthenticatedLayout({ children }: { children: React.ReactNode }) {
  const location = useLocation();
  const { user } = useAuth();
  const isMobile = useIsMobile();
  const isAgentSettings = /^\/agents\/[^/]+\/settings$/.test(location.pathname);
  const isSplitView = isAgentSettings || SPLIT_VIEW_ROUTES.includes(location.pathname);
  const ownsHeader = isAgentSettings || OWN_HEADER_ROUTES.includes(location.pathname);
  useEffect(() => {
    if (!user) return;
    // Only report signed-in product sections. Never send URLs, IDs in paths or query strings.
    const path = location.pathname;
    const sections: Record<string, string> = {
      '/games': 'feed', '/agents': 'agents', '/props': 'props', '/scoreboard': 'scoreboard',
      '/todays-trends': 'trends', '/historical-trends': 'historical_trends', '/public-betting': 'public_betting',
      '/competition': 'competition', '/account': 'settings', '/agents/create': 'agent_builder',
    };
    if (sections[path]) trackEvent('Section Viewed', { section: sections[path] });
    if (path === '/agents/create') trackEvent('Agent Builder Started', { source: 'agents' });
    if (path === '/historical-trends') trackEvent('Historical Trends Viewed');
    if (path.endsWith('/regression-report')) trackEvent('Football Regression Report Viewed');
  }, [location.pathname, user?.id]);

  useEffect(() => {
    if (!user || localStorage.getItem('wagerproof_show_welcome') !== 'true') return;

    // Consume before showing so React Strict Mode and route transitions cannot
    // display the same welcome more than once.
    localStorage.removeItem('wagerproof_show_welcome');

    const fullName =
      user.user_metadata?.full_name ??
      user.user_metadata?.display_name ??
      user.user_metadata?.name;
    const firstName = typeof fullName === 'string' ? fullName.trim().split(/\s+/)[0] : '';

    toast.success(firstName ? `Welcome back, ${firstName}` : 'Welcome back', {
      description: "Today's Outliers are ready.",
    });
  }, [user]);

  return (
    <SidebarProvider defaultOpen={true} className="h-svh overflow-hidden">
      <AppLayout />
      {/* min-h-0 + overflow-hidden: SidebarInset defaults to min-h-svh and flex
          min-height:auto, which lets content grow past the h-svh provider and get
          clipped (no nested scroll). Split-view pages like /historical-trends need
          the inset locked to the viewport so their own overflow-y-auto can reach the end. */}
      <SidebarInset className="min-h-0 overflow-hidden dark:bg-black">
        {/* h-full only resolves against a genuinely fixed-height ancestor — that's
            why SidebarProvider above is pinned to h-svh + overflow-hidden instead of
            its default min-h-svh (which lets the whole page grow with content). With
            a real fixed height, this card scrolls internally in <main> below instead
            of the whole page growing, so the recessed margin/rounding stays in view. */}
        <div className="flex h-full min-h-0 flex-col overflow-x-hidden">
          {!(ownsHeader && isMobile) && <LiveScoreTicker />}
          {!ownsHeader && <MinimalHeader />}
          <main
            id={isSplitView ? undefined : "app-scroll-container"}
            className={isSplitView ? "flex min-h-0 flex-1 flex-col" : "flex min-h-0 flex-1 flex-col overflow-auto"}
          >
            {isSplitView ? (
              children
            ) : (
              <div className="w-full px-4 py-6 md:px-8 md:py-8">
                {children}
              </div>
            )}
          </main>
          <PhoneTabBar />
        </div>
      </SidebarInset>
    </SidebarProvider>
  );
}

// Layout wrapper for public pages (no sidebar/header)
function PublicLayout({ children }: { children: React.ReactNode }) {
  return <>{children}</>;
}

// Michigan trivia party game: its own full-screen pages, outside every layout and guard. Lazy, so none of
// it (maps, QR, game code) loads for regular site visitors. See src/features/play/PlayApp.tsx.
const PlayApp = lazy(() => import("./features/play/PlayApp"));

// Exported for the DEV-only fixture demo (src/dev/appDemo), which mounts these
// same routes under stand-in auth.
export function AppRoutes() {
  const location = useLocation();
  if (location.pathname === "/play" || location.pathname.startsWith("/play/")) {
    return (
      <Suspense fallback={<div className="min-h-svh bg-[#00172e]" />}>
        <PlayApp />
      </Suspense>
    );
  }
  
  // Determine if current route should use authenticated layout
  const isPublicRoute = [
    '/',
    '/landing-page',
    '/welcome',
    '/home',
    '/privacy-policy',
    '/terms-and-conditions',
    '/press-kit',
    '/onboarding', // Add onboarding to public routes to avoid nested layouts
    '/paywall-test', // Add paywall test to public routes
    '/plans/tiers',
    '/access-denied', // Legacy upgrade links redirect before the onboarding guard.
    '/free-picks', // Free picks landing page - public access
    '/ai-agents', // New separate landing page for the AI Agent feature
    '/mcp', // Public WagerProof MCP connector tutorial
    ...(import.meta.env.DEV ? ['/props-card'] : []),
  ].includes(location.pathname) || location.pathname.startsWith('/support');

  // Pages that should not have the layout (landing, welcome)
  if (isPublicRoute) {
    return (
      <PublicLayout>
        <Routes>
          <Route path="/" element={<LandingEntry />} />
          <Route path="/home" element={<LandingEntry />} />
          <Route path="/landing-page" element={<Landing />} />
          <Route path="/welcome" element={<Welcome />} />
          <Route path="/privacy-policy" element={<PrivacyPolicy />} />
          <Route path="/terms-and-conditions" element={<TermsAndConditions />} />
          <Route path="/press-kit" element={<PressKit />} />
          <Route path="/onboarding" element={<OnboardingPage />} />
          <Route
            path="/paywall-test"
            element={
              import.meta.env.DEV ? (
                // Local QA must be able to reach the authenticated-only paywall
                // without already owning Pro. TieredPlansPage still refuses
                // to render plans until a real Supabase user is present.
                <PaywallTest />
              ) : (
                <ProtectedRoute><PaywallTest /></ProtectedRoute>
              )
            }
          />
          <Route path="/plans/tiers" element={<TieredPlansPage />} />
          <Route path="/access-denied" element={<AccessDenied />} />
          <Route path="/free-picks" element={<FreePicks />} />
          <Route path="/ai-agents" element={<AgentLanding />} />
          <Route path="/mcp" element={<McpTutorial />} />
          {PropCardHarness ? (
            <Route
              path="/props-card"
              element={
                <Suspense fallback={null}>
                  <PropCardHarness />
                </Suspense>
              }
            />
          ) : null}
          <Route path="/support" element={<SupportCenter />} />
          <Route path="/support/:collectionSlug" element={<SupportCollection />} />
          <Route path="/support/:collectionSlug/:articleSlug" element={<SupportArticle />} />
        </Routes>
      </PublicLayout>
    );
  }

  // All other routes get the authenticated layout with onboarding guard
  return (
    <OnboardingGuard>
      <AuthenticatedLayout>
        <Routes>
          <Route path="/account" element={<Account />} />
          <Route path="/game-analysis/:gameId" element={<ProtectedRoute><GameAnalysis /></ProtectedRoute>} />
          <Route path="/picks" element={<ProtectedRoute allowFreemium={true}><PicksPage /></ProtectedRoute>} />
          <Route path="/search" element={<ProtectedRoute allowFreemium={true}><SearchPage /></ProtectedRoute>} />
          <Route path="/watchlist" element={<ProtectedRoute allowFreemium={true}><WatchlistPage /></ProtectedRoute>} />
          <Route path="/books" element={<BooksRedirect />} />
          <Route path="/games" element={<ProtectedRoute allowFreemium={true}><GamesPage /></ProtectedRoute>} />
          <Route path="/todays-trends" element={<ProtectedRoute allowFreemium={true} minimumTier="premium"><TrendsTodayPage /></ProtectedRoute>} />
          <Route path="/public-betting" element={<ProtectedRoute allowFreemium={true}><PublicBettingPage /></ProtectedRoute>} />
          <Route path="/props" element={<ProtectedRoute allowFreemium={true} minimumTier="premium"><PropsPage /></ProtectedRoute>} />
          <Route path="/college-football" element={<LegacySportRedirect sport="cfb" />} />
          <Route path="/nfl" element={<LegacySportRedirect sport="nfl" />} />
          <Route path="/nfl/props" element={<LegacyPropsRedirect sport="nfl" />} />
          <Route path="/nfl/player/:playerId" element={<ProtectedRoute allowFreemium={true} minimumTier="premium"><PropBreakdownPage /></ProtectedRoute>} />
          <Route path="/nba" element={<LegacySportRedirect sport="nba" />} />
          <Route path="/nba/todays-betting-trends" element={<LegacyTodaysTrendsRedirect sport="nba" />} />
          <Route path="/nba/halftime-trends" element={<LegacySportRedirect sport="nba" />} />
          <Route path="/nba/todays-predictions" element={<LegacySportRedirect sport="nba" />} />
          <Route path="/ncaab" element={<LegacySportRedirect sport="ncaab" />} />
          <Route path="/mlb" element={<LegacySportRedirect sport="mlb" />} />
          <Route path="/mlb/todays-betting-trends" element={<LegacyTodaysTrendsRedirect sport="mlb" />} />
          <Route path="/mlb/daily-regression-report" element={<ProtectedRoute minimumTier="premium"><RegressionReportPage /></ProtectedRoute>} />
          <Route path="/nfl/regression-report" element={<ProtectedRoute minimumTier="premium"><FootballRegressionPage sport="nfl" /></ProtectedRoute>} />
          <Route path="/nfl/regression-report/props" element={<ProtectedRoute minimumTier="premium"><PropNarrativesPage /></ProtectedRoute>} />
          <Route path="/cfb/regression-report" element={<ProtectedRoute minimumTier="premium"><FootballRegressionPage sport="cfb" /></ProtectedRoute>} />
          <Route path="/mlb/f5-splits" element={<ProtectedRoute allowFreemium={true} minimumTier="premium"><F5SplitsPage /></ProtectedRoute>} />
          <Route path="/mlb/pitcher-matchups" element={<LegacyPropsRedirect sport="mlb" />} />
          <Route path="/mlb/picks-report" element={<ProtectedRoute allowFreemium={true} minimumTier="premium"><PlayerPropsReportPage /></ProtectedRoute>} />
          <Route path="/mlb/picks-performance" element={<Navigate to="/mlb/picks-report?tab=performance" replace />} />
          <Route path="/ncaab/todays-betting-trends" element={<LegacyTodaysTrendsRedirect sport="ncaab" />} />
          <Route path="/ncaab/halftime-trends" element={<LegacySportRedirect sport="ncaab" />} />
          <Route path="/ncaab/todays-predictions" element={<LegacySportRedirect sport="ncaab" />} />
          <Route path="/ncaab/signals" element={<LegacySportRedirect sport="ncaab" />} />
          <Route path="/historical-trends" element={<ProtectedRoute minimumTier="premium"><HistoricalTrends /></ProtectedRoute>} />
          <Route path="/competition" element={<ProtectedRoute authOnly={true}><CompetitionPage /></ProtectedRoute>} />
          <Route path="/nfl-analytics" element={<LegacyTrendsRedirect sport="nfl" />} />
          <Route path="/cfb-analytics" element={<LegacyTrendsRedirect sport="cfb" />} />
          <Route path="/mlb-analytics" element={<LegacyTrendsRedirect sport="mlb" />} />
          <Route path="/wagerbot-chat" element={<WagerBotChatRedirect />} />
          <Route path="/scoreboard" element={<ProtectedRoute><ScoreBoard /></ProtectedRoute>} />
          <Route path="/connect-ai" element={<ProtectedRoute allowFreemium={true} minimumTier="pro"><ConnectAI /></ProtectedRoute>} />
          <Route path="/scoreboard/diagnostics" element={<ProtectedRoute><LiveScoreDiagnostics /></ProtectedRoute>} />
          <Route path="/today-in-sports" element={<ProtectedRoute allowFreemium={true} minimumTier="premium"><TodayInSports /></ProtectedRoute>} />
          <Route
            path="/bet-slip-grader"
            element={
              <ProtectedRoute>
                {ENABLE_BET_SLIP_GRADER ? <BetSlipGrader /> : <AccessDenied />}
              </ProtectedRoute>
            }
          />
          <Route path="/share-win" element={<ProtectedRoute><ShareWin /></ProtectedRoute>} />
          <Route path="/tip-jar" element={<ProtectedRoute><TipJar /></ProtectedRoute>} />
          <Route path="/learn" element={<ProtectedRoute><LearnWagerProof /></ProtectedRoute>} />
          <Route path="/agents" element={<ProtectedRoute minimumTier="pro"><Agents /></ProtectedRoute>} />
          <Route path="/agents/create" element={<ProtectedRoute minimumTier="pro"><AgentCreate /></ProtectedRoute>} />
          <Route path="/agents/public/:id" element={<LegacyAgentRedirect />} />
          <Route path="/agents/:id" element={<LegacyAgentRedirect />} />
          <Route path="/agents/:id/settings" element={<ProtectedRoute minimumTier="pro"><AgentSettings /></ProtectedRoute>} />
          {/* <Route path="/editors-picks" element={<ProtectedRoute><EditorsPicks /></ProtectedRoute>} /> */}
          <Route
            path="/community-voting"
            element={
              <ProtectedRoute>
                {ENABLE_COMMUNITY_PICKS ? <CommunityVoting /> : <AccessDenied />}
              </ProtectedRoute>
            }
          />
          <Route path="/discord" element={<ProtectedRoute><Discord /></ProtectedRoute>} />
          <Route path="/feature-requests" element={<ProtectedRoute><FeatureRequests /></ProtectedRoute>} />
          <Route path="/mobile-app" element={<MobileApp />} />
          <Route path="/admin" element={<ProtectedRoute><Admin /></ProtectedRoute>} />
          <Route path="/admin/dashboard" element={<ProtectedRoute><AdminDashboard /></ProtectedRoute>} />
          <Route path="/admin/users" element={<ProtectedRoute><AdminUsers /></ProtectedRoute>} />
          <Route path="/admin/settings" element={<ProtectedRoute><AdminSettings /></ProtectedRoute>} />
          <Route path="/admin/user-wins" element={<ProtectedRoute><UserWinsAdmin /></ProtectedRoute>} />
          <Route path="/admin/announcements" element={<ProtectedRoute><AdminAnnouncements /></ProtectedRoute>} />
          <Route path="/admin/push-notifications" element={<ProtectedRoute><AdminPushBroadcasts /></ProtectedRoute>} />
          <Route path="/admin/ai-settings" element={<ProtectedRoute><AISettings /></ProtectedRoute>} />
          <Route path="/admin/today-in-sports" element={<ProtectedRoute><TodayInSportsAdmin /></ProtectedRoute>} />
          <Route path="/admin/onboarding-picks" element={<ProtectedRoute><OnboardingPicksAdmin /></ProtectedRoute>} />
          <Route path="/polymarket-test" element={<PolymarketTest />} />
        </Routes>
      </AuthenticatedLayout>
    </OnboardingGuard>
  );
}

const App = () => (
  <GlobalErrorBoundary>
    <HelmetProvider>
      <QueryClientProvider client={queryClient}>
        <ThemeProvider>
          {/* HeroUI components read their theme through this context. Placed
              inside ThemeProvider so it inherits the same `dark` class on <html>
              that the rest of the app themes off — HeroUI uses the same
              class-based dark mode, so no separate theme wiring is needed. */}
          <HeroUIProvider>
          <TooltipProvider>
            <Toaster />
            <Sonner />
            <BrowserRouter>
              <ScrollToTop />
              <MixpanelStatusCheck />
              <AuthProvider>
                <RevenueCatProvider>
                  <AdminModeProvider>
                    <AppRoutes />
                  </AdminModeProvider>
                </RevenueCatProvider>
              </AuthProvider>
            </BrowserRouter>
          </TooltipProvider>
          </HeroUIProvider>
        </ThemeProvider>
      </QueryClientProvider>
    </HelmetProvider>
  </GlobalErrorBoundary>
);

export default App;
