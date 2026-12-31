// Linemate-style "Today's Outliers" dashboard (rebuild of OutliersTrendsSection).
// A vertical stack of titled bands: filter pills → Today's Matchups → (MLB)
// Parlay God + Props Cheats → per-market trend carousels. Defaults to "All
// Sports", fanning every band across every slate with a live trends source;
// the pills narrow from there. See specs/outliers_spec.md §1-§4.
import { useEffect, useLayoutEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import { useQueryClient } from '@tanstack/react-query';
import {
  ArrowDownRight,
  ArrowLeftRight,
  CircleDollarSign,
  CircleDot,
  Clock,
  Dribbble,
  Flag,
  Globe,
  Hand,
  History,
  LayoutGrid,
  LineChart,
  Lock,
  PersonStanding,
  Send,
  Shield,
  Sigma,
  Trophy,
  User,
  Users,
  Zap,
} from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Link, useNavigate } from 'react-router-dom';
import {
  GlassCard,
  SkeletonBlock,
} from '@/components/ios';
import { activeFirst, FeedControls, MenuPill, Pill } from '@/components/surface/FeedControls';
import { Sheet, SheetChoices, SheetToggles } from '@/components/surface/Sheet';
import { SurfaceHeader } from '@/components/surface/SurfaceHeader';
import { normalizeName } from '@/features/watchlist/bet';
import { OutliersTrendCard } from './OutliersTrendCard';
import { OutliersTrendCardSkeleton } from './OutliersTrendCardSkeleton';
import { HorizontalCardRail } from './HorizontalCardRail';
import { SectionHeader } from './SectionHeader';
import { TodaysMatchupsGrid } from './TodaysMatchupsGrid';
import { ParlayGodSection, PropsCheatsSection } from './ParlayRailSection';
import { TopAgentPicksRail } from './TopAgentPicksRail';
import { OutliersQuickNav, type OutliersQuickNavItem } from './OutliersQuickNav';
import { buildMarketSections, filterTrendCards, matchupIdsForSport, matchupKey } from '../filtering';
import { useOutliersTrendsMulti } from '../hooks/useOutliersTrends';
import { useDrawnCards } from '../hooks/useDrawnCards';
import { useHorizontalRail } from '../hooks/useHorizontalRail';
import { useParlayGod } from '@/features/parlayGod';
import {
  OUTLIERS_SPORTS,
  OUTLIERS_SPORT_LABELS,
  OUTLIERS_SUBJECT_LABELS,
  activeSportsFor,
  allowedSubjectsForSports,
  gameLabel,
} from '../types';
import type {
  OutliersSportedCard,
  OutliersTrendsGame,
  OutliersTrendsMarketSection,
  OutliersTrendsMatchupFilter,
  OutliersTrendsSport,
  OutliersTrendsSubject,
} from '../types';

const SORTS = [
  { value: 'strongest', label: 'Strongest trend' },
  { value: 'sample', label: 'Largest sample' },
];

// Filters and scroll survive opening a matchup and coming back.
const kept = { sports: [] as OutliersTrendsSport[], subject: 'all' as OutliersTrendsSubject, games: [] as OutliersTrendsMatchupFilter[], query: '', market: '', sort: 'strongest', top: 0 };

/** Lucide stand-ins for the iOS SF Symbols per bet-type section. */
function MarketIcon({ marketKey }: { marketKey: string }) {
  const cls = 'h-4 w-4';
  switch (marketKey) {
    case 'spread':
    case 'rl':
    case 'f5_rl':
      return <ArrowLeftRight className={cls} />;
    case 'moneyline':
    case 'ml':
    case 'f5_ml':
      return <CircleDollarSign className={cls} />;
    case 'total':
    case 'ou':
    case 'f5_ou':
      return <Sigma className={cls} />;
    case 'team_total':
      return <Users className={cls} />;
    case 'h1_spread':
      return <History className={cls} />;
    case 'h1_total':
      return <Clock className={cls} />;
    case 'player_anytime_td':
      return <Zap className={cls} />;
    case 'player_rush_yds':
      return <PersonStanding className={cls} />;
    case 'player_reception_yds':
      return <ArrowDownRight className={cls} />;
    case 'player_receptions':
      return <Hand className={cls} />;
    case 'player_pass_yds':
      return <Send className={cls} />;
    case 'player_pass_tds':
      return <Trophy className={cls} />;
    default:
      return <LineChart className={cls} />;
  }
}

/**
 * `limited` is the public landing-page preview: no header or filters, capped rails.
 * `locked` keeps the header but blurs the board behind it for accounts without access.
 */
export function OutliersDashboard({ limited = false, locked }: { limited?: boolean; locked?: ReactNode }) {
  const start = limited || locked ? { ...kept, sports: [], subject: 'all' as const, games: [], query: '', market: '', sort: 'strongest', top: 0 } : kept;
  // Sport and matchup are multi-select; an empty array means "everything", so
  // the default (the whole board, unfiltered) needs no sentinel value.
  const [sportSelection, setSportSelection] = useState<OutliersTrendsSport[]>(start.sports);
  const [subject, setSubject] = useState<OutliersTrendsSubject>(start.subject);
  const [matchupSelection, setMatchupSelection] = useState<OutliersTrendsMatchupFilter[]>(start.games);
  const [query, setQuery] = useState(start.query);
  const [market, setMarket] = useState(start.market);
  const [sort, setSort] = useState(start.sort);
  const [sheet, setSheet] = useState<'sort' | 'games' | null>(null);
  const scrollRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (!limited && !locked) Object.assign(kept, { sports: sportSelection, subject, games: matchupSelection, query, market, sort });
  }, [limited, locked, sportSelection, subject, matchupSelection, query, market, sort]);

  const sports = useMemo(() => activeSportsFor(sportSelection), [sportSelection]);
  const { bySport, isLoading, isError, refetch } = useOutliersTrendsMulti(sports);

  const includesMlb = sports.includes('mlb');
  // The two premium rails are MLB-only; the hook is inert when MLB is out of scope.
  const parlay = useParlayGod(includesMlb);
  const queryClient = useQueryClient();
  // useParlayGod doesn't expose refetch — invalidate its bundle key to retry
  // (only the bundle can hard-error; props degrade to empty). Key mirrors
  // useParlayGod.ts's ['parlay-god-bundle'].
  const retryParlay = () => queryClient.invalidateQueries({ queryKey: ['parlay-god-bundle'] });

  // Mirrors OutliersTrendsStore.onSportChanged(): a narrower sport scope can
  // retire the active subject (MLB, NBA, and NCAAB are teams-only; NCAAF has no refs/players).
  // Matchup resets because its options are scoped to the sports on screen.
  const handleSportChange = (next: OutliersTrendsSport[]) => {
    setSportSelection(next);
    const allowed = allowedSubjectsForSports(activeSportsFor(next));
    if (allowed.length > 0 && !allowed.includes(subject)) {
      setSubject(allowed[0]);
    }
    setMatchupSelection([]);
    setMarket('');
  };

  // Filter each slate on its own terms (the line/subject rules are sport-specific),
  // then merge and re-sort so a market rail is best-first across every sport.
  const sections = useMemo(() => {
    const merged: OutliersSportedCard[] = bySport.flatMap((d) =>
      filterTrendCards(
        d.cards,
        d.games,
        d.sport,
        subject,
        matchupIdsForSport(matchupSelection, d.sport),
      ).map((card) => ({ ...card, sport: d.sport })),
    );
    const words = normalizeName(query).split(' ').filter(Boolean);
    const found = words.length ? merged.filter((card) => {
      const game = bySport.find((d) => d.sport === card.sport)?.games.find((item) => item.id === card.gameId);
      const text = normalizeName([card.subjectName, card.teamAbbr, card.matchupLabel, card.betTypeLabel, game?.awayTeam, game?.homeTeam].filter(Boolean).join(' '));
      return words.every((word) => text.includes(word));
    }) : merged;
    found.sort((a, b) => (sort === 'sample'
      ? b.trendSampleN - a.trendSampleN || b.trendValue - a.trendValue
      : b.trendValue - a.trendValue || b.trendSampleN - a.trendSampleN));
    return buildMarketSections(found, undefined, limited);
  }, [bySport, subject, matchupSelection, limited, query, sort]);

  // Keyed by sport-qualified id — raw game ids aren't unique across merged slates.
  const gamesById = useMemo(() => {
    const map = new Map<string, OutliersTrendsGame>();
    for (const d of bySport) {
      for (const g of d.games) map.set(matchupKey(d.sport, g.id), g);
    }
    return map;
  }, [bySport]);

  const gamesBySport = useMemo(() => {
    const out: Partial<Record<OutliersTrendsSport, OutliersTrendsGame[]>> = {};
    for (const d of bySport) out[d.sport] = d.games;
    return out;
  }, [bySport]);

  const hasData = sports.length > 0;
  const multiSport = sports.length > 1;
  const previewSections = useMemo(() => {
    if (!limited) return sections;
    const gameTotalIndex = sections.findIndex((section) => section.marketKey === 'total');
    return gameTotalIndex >= 0 ? sections.slice(0, gameTotalIndex + 1) : sections.slice(0, 3);
  }, [limited, sections]);
  const subjects = allowedSubjectsForSports(sports);
  const openMarket = sections.some((section) => section.marketKey === market) ? market : '';
  const shownSections = openMarket ? sections.filter((section) => section.marketKey === openMarket) : previewSections;
  // Narrowing the board is a question about trends, so the slate-wide bands step aside.
  const narrowed = !limited && Boolean(query.trim() || openMarket || matchupSelection.length || (subject !== 'all' && subject !== subjects[0]));

  const matchupOptions = useMemo(
    () =>
      bySport.flatMap((d) =>
        d.games.map((g) => ({
          value: matchupKey(d.sport, g.id),
          label: multiSport
            ? `${OUTLIERS_SPORT_LABELS[d.sport]} · ${gameLabel(g)}`
            : gameLabel(g),
        })),
      ),
    [bySport, multiSport],
  );

  const quickNavItems = useMemo<OutliersQuickNavItem[]>(() => {
    if (narrowed) return shownSections.map((section) => ({ id: `outliers-market-${section.marketKey}`, label: section.title }));
    const items: OutliersQuickNavItem[] = [
      { id: 'outliers-matchups', label: "Today's Matchups" },
      { id: 'outliers-top-agent-picks', label: 'Top Agent Picks' },
    ];
    if (includesMlb && (parlay.slateLoading || parlay.isError || parlay.slateTickets.length > 0)) items.push({ id: 'outliers-parlay-god', label: 'Parlay God' });
    if (includesMlb) items.push({ id: 'outliers-props-cheats', label: 'Props Cheats' });
    items.push(...sections.map((section) => ({ id: `outliers-market-${section.marketKey}`, label: section.title })));
    return items;
  }, [includesMlb, parlay.slateLoading, parlay.isError, parlay.slateTickets.length, sections, narrowed, shownSections]);

  const ready = !isLoading;
  useLayoutEffect(() => {
    if (ready && !limited && scrollRef.current) scrollRef.current.scrollTop = kept.top;
  }, [ready, limited]);

  const reset = () => {
    setSubject(sports.length ? allowedSubjectsForSports(sports)[0] : 'all');
    setMatchupSelection([]);
    setMarket('');
  };
  const plain = !narrowed || (!openMarket && !matchupSelection.length && (subject === 'all' || subject === subjects[0]));
  const flipMarket = (key: string) => setMarket(openMarket === key ? '' : key);
  const pills = activeFirst([
    ...subjects.slice(1).map((value) => ({ key: value as string, label: OUTLIERS_SUBJECT_LABELS[value], on: subject === value, press: () => setSubject(subject === value ? subjects[0] : value) })),
    { key: 'games', label: matchupSelection.length === 1 ? matchupOptions.find((option) => option.value === matchupSelection[0])?.label ?? '1 game' : matchupSelection.length ? `${matchupSelection.length} games` : 'Matchup', on: matchupSelection.length > 0, press: () => setSheet('games') },
    ...sections.map((section) => ({ key: section.marketKey, label: section.title, on: openMarket === section.marketKey, press: () => flipMarket(section.marketKey) })),
  ]);

  const board = (
    <div className={limited ? 'min-w-0' : 'wps-board'}>
      {!limited && <OutliersQuickNav items={quickNavItems} />}
      <div className="flex min-w-0 flex-col gap-6">
      {!hasData ? (
        <ComingSoonCard
          label={sportSelection.map((s) => OUTLIERS_SPORT_LABELS[s]).join(' and ')}
        />
      ) : (
        <>
          {/* Always the first band — the slate is the page's anchor. */}
          {!narrowed && <TodaysMatchupsGrid
            sports={sports}
            gamesBySport={gamesBySport}
            slateLoading={isLoading}
            landingPreview={limited}
            sectionId={limited ? undefined : 'outliers-matchups'}
          />}

          {!narrowed && <TopAgentPicksRail maxItems={limited ? 3 : undefined} sectionId={limited ? undefined : 'outliers-top-agent-picks'} />}

          {/* MLB-only premium bands — hidden entirely when MLB is out of scope (no data). */}
          {includesMlb && !narrowed && (
            <ParlayGodSection
              tickets={limited ? parlay.slateTickets.slice(0, 3) : parlay.slateTickets}
              isLoading={parlay.slateLoading}
              isError={parlay.isError}
              onRetry={retryParlay}
              sectionId={limited ? undefined : 'outliers-parlay-god'}
            />
          )}
          {includesMlb && !narrowed && (
            <PropsCheatsSection
              tickets={limited ? parlay.propsTickets.slice(0, 3) : parlay.propsTickets}
              isLoading={parlay.propsLoading}
              sectionId={limited ? undefined : 'outliers-props-cheats'}
            />
          )}

          {/* Per-market trend carousels. */}
          {isLoading ? (
            <LoadingSections />
          ) : isError ? (
            <ErrorCard onRetry={refetch} />
          ) : sections.length === 0 ? (
            <EmptyCard onReset={narrowed ? () => { setQuery(''); reset(); } : undefined} />
          ) : (
            shownSections.map((section) => (
              <MarketSection key={section.marketKey} section={section} gamesById={gamesById} maxCards={limited ? 6 : undefined} landingPreview={limited} sectionId={limited ? undefined : `outliers-market-${section.marketKey}`} />
            ))
          )}

          {limited && (
            <div className="relative overflow-hidden rounded-[24px] border border-border/60 bg-background/55 px-5 py-5 shadow-sm backdrop-blur-xl">
              <div aria-hidden className="absolute inset-x-0 -top-12 h-20 bg-gradient-to-b from-primary/20 to-transparent blur-xl" />
              <div className="relative flex flex-col items-start gap-3 sm:flex-row sm:items-center">
                <div className="min-w-0 flex-1">
                  <p className="text-[11px] font-black uppercase tracking-[0.08em] text-primary">More categories inside</p>
                  <h3 className="mt-1 text-base font-black text-foreground">Keep exploring every market and trend.</h3>
                  <p className="mt-1 text-xs leading-relaxed text-muted-foreground">Open the app for team totals, first-half markets, props, and the complete outlier board.</p>
                </div>
                <Button asChild className="shrink-0 rounded-full bg-[#00C968] font-bold text-black hover:bg-[#00B95F]">
                  <Link to="/account">See all categories in the app</Link>
                </Button>
              </div>
            </div>
          )}
        </>
      )}
      </div>
    </div>
  );
  if (limited) return board;

  const sportLabel = sportSelection.length === 0 ? 'All sports' : sportSelection.length === 1 ? OUTLIERS_SPORT_LABELS[sportSelection[0]] : `${sportSelection.length} sports`;
  const sportOptions = OUTLIERS_SPORTS.map((value) => ({ value, label: OUTLIERS_SPORT_LABELS[value] }));
  return (
    <div className="wps">
      <div ref={scrollRef} className="wps-scroll wps-wide h-full" onScroll={(event) => { if (!locked) kept.top = event.currentTarget.scrollTop; }}>
        <SurfaceHeader title="Outliers" />
        {locked ? (
          <div className="relative min-h-[520px] overflow-hidden">
            <div {...{ inert: '' }} aria-hidden className="select-none opacity-45 blur-[6px]">{board}</div>
            <div className="absolute inset-0 z-20 px-4 pt-20">{locked}</div>
          </div>
        ) : (
          <>
            <FeedControls query={query} onQuery={setQuery} placeholder="Search teams, players…" onSort={() => setSheet('sort')} sorted={sort !== 'strongest' || Boolean(openMarket)}>
              <MenuPill label={sportLabel} value={sportSelection.length === 1 ? sportSelection[0] : ''} options={[{ value: '', label: 'All sports' }, ...sportOptions]} onChange={(value) => handleSportChange(value ? [value as OutliersTrendsSport] : [])} />
              <Pill all on={plain} onClick={reset}>All</Pill>
              {pills.map((pill) => <Pill key={pill.key} on={pill.on} onClick={pill.press}>{pill.label}</Pill>)}
            </FeedControls>
            {board}
          </>
        )}
      </div>
      <Sheet menu open={sheet === 'sort'} onOpenChange={(open) => setSheet(open ? 'sort' : null)} title="Sort and filter">
        <SheetChoices label="Sort" options={SORTS} value={sort} onChange={setSort} />
        <SheetToggles label="Leagues" options={sportOptions} values={sportSelection} onChange={(values) => handleSportChange(values as OutliersTrendsSport[])} foot="Leave all of them off to see every league." />
        {sections.length > 0 && <SheetChoices label="Pick types" options={[{ value: '', label: 'All types' }, ...sections.map((section) => ({ value: section.marketKey, label: section.title }))]} value={openMarket} onChange={setMarket} />}
        <button type="button" className="wps-btn is-wide" style={{ marginTop: 20 }} onClick={() => { handleSportChange([]); reset(); setQuery(''); setSort('strongest'); }}>Reset filters</button>
      </Sheet>
      <Sheet menu open={sheet === 'games'} onOpenChange={(open) => setSheet(open ? 'games' : null)} title="Matchups">
        {matchupOptions.length === 0 && <p className="wps-empty">No games on the board.</p>}
        {bySport.filter((slate) => slate.games.length).map((slate) => (
          <SheetToggles
            key={slate.sport}
            label={OUTLIERS_SPORT_LABELS[slate.sport]}
            options={slate.games.map((game) => ({ value: matchupKey(slate.sport, game.id), label: gameLabel(game) }))}
            values={matchupSelection}
            onChange={setMatchupSelection}
          />
        ))}
      </Sheet>
    </div>
  );
}

function MarketSection({
  section,
  gamesById,
  maxCards,
  landingPreview = false,
  sectionId,
}: {
  section: OutliersTrendsMarketSection<OutliersSportedCard>;
  gamesById: Map<string, OutliersTrendsGame>;
  maxCards?: number;
  landingPreview?: boolean;
  sectionId?: string;
}) {
  const navigate = useNavigate();
  // Controls live in the header, so the rail owns no chrome of its own.
  const cards = maxCards ? section.cards.slice(0, maxCards) : section.cards;
  const rail = useHorizontalRail(cards.length);
  const drawn = useDrawnCards(rail.ref, cards.length);

  return (
    <section id={sectionId} className="group scroll-mt-24 flex min-w-0 flex-col gap-2.5">
      <SectionHeader
        title={section.title}
        icon={<MarketIcon marketKey={section.marketKey} />}
        action={landingPreview && section.cards.length > 3
          ? { kind: 'link', label: 'Show more', onClick: () => navigate('/account') }
          : rail.hasOverflow
            ? {
                kind: 'chevrons',
                onPrev: rail.scrollPrev,
                onNext: rail.scrollNext,
                canPrev: rail.canScrollLeft,
                canNext: rail.canScrollRight,
                revealOnHover: true,
              }
            : undefined
        }
      />
      <HorizontalCardRail rail={rail} className="scrollbar-transparent">
        {cards.map((card, index) => (
          <div key={`${card.sport}:${card.id}`} className="relative h-[240px] w-[300px] shrink-0 snap-start overflow-hidden rounded-[22px]">
            {/* Every slot keeps its size, so scrolling, arrows and section links work before a card is drawn. */}
            {index < drawn && <div className={landingPreview && index >= 3 ? 'pointer-events-none select-none blur-[4px] brightness-75' : undefined} aria-hidden={landingPreview && index >= 3 ? true : undefined}>
              <OutliersTrendCard
                card={card}
                sport={card.sport}
                game={gamesById.get(matchupKey(card.sport, card.gameId))}
              />
            </div>}
            {landingPreview && index >= 3 && (
              <Link to="/account" aria-label={`Sign in to unlock more ${section.title} outliers`} className="absolute inset-0 z-10 grid place-items-center bg-background/15 backdrop-blur-[1px] focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-inset focus-visible:ring-primary">
                <span className="grid size-10 place-items-center rounded-full border border-white/20 bg-black/70 text-white shadow-lg"><Lock className="size-4" /></span>
              </Link>
            )}
          </div>
        ))}
      </HorizontalCardRail>
    </section>
  );
}

function LoadingSections() {
  return (
    <>
      {[0, 1, 2].map((s) => (
        <div key={s} className="flex flex-col gap-2.5">
          <div className="flex items-center gap-1.5">
            <SkeletonBlock width={18} height={18} radius={5} />
            <SkeletonBlock width={130} height={18} />
          </div>
          <HorizontalCardRail className="scrollbar-transparent">
            {[0, 1, 2].map((c) => (
              <div key={c} className="shrink-0">
                <OutliersTrendCardSkeleton />
              </div>
            ))}
          </HorizontalCardRail>
        </div>
      ))}
    </>
  );
}

function ComingSoonCard({ label }: { label: string }) {
  return (
    <GlassCard className="flex flex-col items-center gap-2 px-6 py-10 text-center">
      <LineChart className="h-8 w-8 text-muted-foreground" />
      <p className="text-base font-semibold text-foreground">Trends coming soon</p>
      <p className="max-w-sm text-[13px] text-muted-foreground">
        {label || 'That sport'} doesn't have situational betting trends yet.
      </p>
    </GlassCard>
  );
}

function EmptyCard({ onReset }: { onReset?: () => void }) {
  return (
    <div className="wps-empty">
      <strong>No trends match</strong>
      <p>{onReset ? 'No trend fits that search and those filters.' : 'Check back when the slate fills in.'}</p>
      {onReset && <button type="button" className="wps-btn" onClick={onReset}>Clear filters</button>}
    </div>
  );
}

function ErrorCard({ onRetry }: { onRetry: () => void }) {
  return (
    <GlassCard className="flex flex-col items-center gap-3 px-6 py-10 text-center">
      <p className="text-base font-semibold text-foreground">Couldn't load trends</p>
      <p className="max-w-sm text-[13px] text-muted-foreground">
        Something went wrong fetching this slate's trends.
      </p>
      <Button variant="outline" size="sm" onClick={onRetry}>
        Retry
      </Button>
    </GlassCard>
  );
}
