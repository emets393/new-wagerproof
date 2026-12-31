import { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { Check, ChevronLeft, ChevronRight } from 'lucide-react';
import { Link, useNavigate } from 'react-router-dom';
import { AgentsPopover } from '@/components/surface/AgentsPopover';
import { activeFirst, FeedControls, MenuPill, Pill } from '@/components/surface/FeedControls';
import { Sheet, SheetChoices } from '@/components/surface/Sheet';
import { SurfaceHeader } from '@/components/surface/SurfaceHeader';
import { useIsDesktopSplit } from '@/components/layout/SplitViewLayout';
import { isSportInSeason, sportSeasonStartsLabel } from '@/features/games/sportSeasons';
import { GAMES_SPORTS, SPORT_LABELS, type GamesSport } from '@/features/games/types';
import { GameResearch, PlayerResearch } from '@/features/research/ResearchPane';
import { SaveButton } from '@/features/watchlist/SaveButton';
import { useWatchlist } from '@/features/watchlist/useWatchlist';
import { useFreemiumAccess } from '@/hooks/useFreemiumAccess';
import { PAYWALL_ROUTE } from '@/lib/routes';
import type { FeedPick } from './buildPicks';
import { DEFAULT_FILTERS, filterPicks, freePickIds, GAME_MARKETS, propMarketOptions, type PicksFilters, type PicksSort, type PicksTab } from './filterPicks';
import { boardLineText } from './format';
import { arrangeMatchups, freeGameKeys, MATCHUP_SORTS, MatchupsList } from './MatchupsList';
import { AgentHeads, LockedRows, PickRow } from './PickRow';
import { parsePickId } from './pickId';
import { usePicksFeed } from './usePicksFeed';
import { usePicksUrl } from './usePicksUrl';
import { useRemarks } from './useRemarks';

const MODES = [{ value: 'picks', label: 'Picks' }, { value: 'matchups', label: 'Matchups' }];
const SORTS: Array<{ value: PicksSort; label: string }> = [
  { value: 'foryou', label: 'For you' },
  { value: 'agents', label: 'Most agents first' },
  { value: 'time', label: 'Starting soon' },
];
const GAME_MARKET_LABELS: Record<string, string> = { spreads: 'Spread', totals: 'Game total', h2h: 'Moneyline' };
const TYPES: Array<{ value: PicksTab; label: string }> = [
  { value: 'all', label: 'All picks' },
  { value: 'games', label: 'Games' },
  { value: 'props', label: 'Props' },
  { value: 'agents', label: 'My agents' },
];

// Survives a trip to an agent or Watchlist and back. Keyed by filters so a
// different list always starts at the top.
const savedScroll = { key: '', top: 0 };

export default function PicksPage() {
  const isDesktop = useIsDesktopSplit();
  const navigate = useNavigate();
  const { filters, selectedId, matchups, matchupSort, setMatchups, setMatchupSort, setFilters, open, close } = usePicksUrl();
  const feed = usePicksFeed();
  const watchlist = useWatchlist();
  const { isPaidUser } = useFreemiumAccess();
  const [sorting, setSorting] = useState(false);
  const listRef = useRef<HTMLDivElement>(null);
  const detailRef = useRef<HTMLDivElement>(null);

  const free = useMemo(
    () => (isPaidUser ? null : freePickIds(feed.picks, feed.now.getTime())),
    [isPaidUser, feed.picks, feed.now],
  );
  const { visible, locked } = useMemo(() => {
    const rows = filterPicks(feed.picks, filters, feed.now.getTime());
    return free
      ? { visible: rows.filter((row) => free.has(row.id)), locked: rows.filter((row) => !free.has(row.id)) }
      : { visible: rows, locked: [] as FeedPick[] };
  }, [feed.picks, feed.now, filters, free]);

  // What the right side shows. The id alone names the game or player, so a
  // shared link still opens after the line behind it has moved.
  const requested = selectedId ? parsePickId(selectedId) : null;
  const firstGame = matchups
    ? GAMES_SPORTS.flatMap((sport) => (filters.sport === 'all' || filters.sport === sport ? arrangeMatchups(feed.games.filter((game) => game.sport === sport), filters.query, matchupSort) : []))[0]
    : undefined;
  const fallback = isDesktop && !selectedId
    ? matchups ? (firstGame ? `${firstGame.sport}:${firstGame.id.toLowerCase()}|game` : null) : visible[0]?.id ?? null
    : null;
  const shownId = selectedId ?? fallback;
  const pick = shownId ? feed.picks.find((row) => row.id === shownId) ?? null : null;
  const target = pick
    ? { sport: pick.sport, gameId: pick.gameId, player: pick.player, playerId: pick.playerId, market: pick.market, line: pick.line }
    : requested ?? (fallback ? parsePickId(fallback) : null);
  const openGames = useMemo(() => (free ? freeGameKeys(feed.games) : null), [free, feed.games]);
  const barred = free !== null && target !== null && !free.has(shownId!)
    && !(shownId!.endsWith('|game') && openGames!.has(shownId!.slice(0, -5)));
  const needsPremium = Boolean(target?.player) && !feed.canSeeProps;
  const showDetail = !isDesktop && Boolean(selectedId);

  const listKey = JSON.stringify({ filters, matchups, matchupSort });
  const ready = !feed.loading;
  useLayoutEffect(() => {
    if (ready && listRef.current) listRef.current.scrollTop = savedScroll.key === listKey ? savedScroll.top : 0;
  }, [listKey, ready]);

  // On a phone, move focus with the view and return it to the row that was opened.
  const lastOpened = useRef<string | null>(null);
  useEffect(() => {
    if (isDesktop) return;
    if (selectedId) {
      lastOpened.current = selectedId;
      detailRef.current?.querySelector('button')?.focus({ preventScroll: true });
    } else if (lastOpened.current) {
      const row = listRef.current?.querySelector(`[data-pick="${CSS.escape(lastOpened.current)}"]`);
      if (row instanceof HTMLElement) row.focus({ preventScroll: true });
      lastOpened.current = null;
    }
  }, [isDesktop, selectedId]);

  const remark = useRemarks(listRef, visible, feed.canSeeAgents && !matchups && !showDetail);
  const reset = () => setFilters(DEFAULT_FILTERS);
  const unfiltered = JSON.stringify({ ...filters, query: '', sort: '' }) === JSON.stringify({ ...DEFAULT_FILTERS, sort: '' });
  const flip = (key: 'sport' | 'agree' | 'signals', value: string) =>
    // A matchup belongs to one sport, so switching sports clears it.
    setFilters({ [key]: filters[key] === value ? DEFAULT_FILTERS[key] : value, ...(key === 'sport' ? { game: '' } : {}) });
  const pickMarket = (market: string) => {
    if (filters.market === market) setFilters({ market: '' });
    else setFilters({ market, tab: GAME_MARKETS.includes(market) ? 'games' : 'props' });
  };
  const pickTab = (tab: PicksTab) => setFilters({ tab: filters.tab === tab ? 'all' : tab, market: '' });

  const propMarkets = useMemo(() => propMarketOptions(feed.picks), [feed.picks]);
  const markets = [
    ...(filters.tab === 'props' ? propMarkets : []),
    ...GAME_MARKETS.map((value) => ({ value, label: GAME_MARKET_LABELS[value] })),
    ...(filters.tab === 'props' ? [] : propMarkets),
  ];
  const seasonSports = GAMES_SPORTS.filter((sport) => isSportInSeason(sport) || filters.sport === sport);
  const sportPills = seasonSports.map((sport) => ({ key: sport as string, label: SPORT_LABELS[sport], on: filters.sport === sport, press: () => flip('sport', sport) }));
  const pills = activeFirst(matchups ? sportPills : [
    ...TYPES.slice(1, 3).map((tab) => ({ key: tab.value as string, label: tab.label, on: filters.tab === tab.value, press: () => pickTab(tab.value) })),
    { key: 'signals', label: 'Signals', on: filters.signals === '1', press: () => flip('signals', '1') },
    { key: 'mine', label: 'My agents', on: filters.tab === 'agents', press: () => pickTab('agents') },
    ...sportPills,
    { key: 'agree', label: '2+ agree', on: filters.agree === '1', press: () => flip('agree', '1') },
    ...markets.map((market) => ({ key: market.value, label: market.label, on: filters.market === market.value, press: () => pickMarket(market.value) })),
  ]);

  const title = filters.sort === 'agents' ? 'Most agents first'
    : filters.sort === 'time' ? 'Starting soon'
      : filters.tab === 'props' ? 'Player props'
        : unfiltered && !filters.query ? 'For you' : `${visible.length + locked.length} pick${visible.length + locked.length === 1 ? '' : 's'}`;
  const { done, total } = feed.checked;

  return (
    <div className="wps">
      <div className="wps-split" data-pane={showDetail ? 'detail' : 'list'}>
        <div
          className="wps-scroll wps-list"
          ref={listRef}
          onScroll={(event) => { savedScroll.key = listKey; savedScroll.top = event.currentTarget.scrollTop; }}
        >
          <SurfaceHeader title={matchups ? 'Matchups' : 'Picks'} />
          <FeedControls
            query={filters.query}
            onQuery={(query) => setFilters({ query })}
            placeholder={matchups ? 'Search teams' : 'Search teams, players…'}
            onSort={() => setSorting(true)}
            sorted={matchups ? matchupSort !== 'time' : filters.sort !== DEFAULT_FILTERS.sort}
          >
            <MenuPill label={matchups ? 'Matchups' : 'Picks'} value={matchups ? 'matchups' : 'picks'} options={MODES} onChange={(mode) => setMatchups(mode === 'matchups')} />
            <Pill all on={unfiltered} onClick={() => setFilters({ ...DEFAULT_FILTERS, query: filters.query, sort: filters.sort })}>All</Pill>
            {pills.map((pill) => <Pill key={pill.key} on={pill.on} onClick={pill.press}>{pill.label}</Pill>)}
          </FeedControls>
          {feed.failed.length > 0 && !feed.allFailed && (
            <div className="wps-note" role="status">
              <span>Couldn&apos;t load {feed.failed.join(', ')}.</span>
              <button type="button" className="wps-link" onClick={feed.refetch}>Try again</button>
            </div>
          )}
          {feed.loading ? (
            <div aria-hidden>{[0, 1, 2, 3, 4].map((row) => <div key={row} className="wps-skeleton" />)}</div>
          ) : feed.allFailed ? (
            <div className="wps-empty">
              <strong>Picks couldn&apos;t load</strong>
              <p>Check your connection and try again.</p>
              <button type="button" className="wps-btn" onClick={feed.refetch}>Try again</button>
            </div>
          ) : matchups ? (
            <MatchupsList games={feed.games} sport={filters.sport} query={filters.query} sort={matchupSort} selected={shownId} free={openGames} onOpen={(id) => open(id, isDesktop)} />
          ) : (
            <>
              <div className="wps-section">
                <h2 className="wps-h2" aria-live="polite">{title}</h2>
                {total > 0 && (
                  <Link to="/agents" className="wps-checked" aria-label={`${done} of ${total} agents checked today`}>
                    {done > 0 && <Check size={14} aria-hidden />}{done === total ? `All ${total} checked` : `${done} of ${total} checked`}<ChevronRight size={14} aria-hidden />
                  </Link>
                )}
              </div>
              {visible.length + locked.length === 0
                ? <NoPicks filters={filters} unfiltered={unfiltered && !filters.query} pending={feed.pending} canSeeAgents={feed.canSeeAgents} canSeeProps={feed.canSeeProps} onReset={reset} onMatchups={() => setMatchups(true)} />
                : (
                  <ul className="wps-rows" aria-label="Picks">
                    {visible.map((row) => (
                      <PickRow
                        key={row.id}
                        pick={row}
                        active={isDesktop && shownId === row.id}
                        watchlist={watchlist}
                        now={feed.now}
                        remark={remark?.pickId === row.id ? remark : null}
                        onOpen={() => open(row.id, isDesktop)}
                      />
                    ))}
                  </ul>
                )}
              {locked.length > 0 && <LockedRows picks={locked} now={feed.now} />}
              {feed.pending && <div className="wps-skeleton" aria-hidden />}
            </>
          )}
        </div>

        <div className="wps-detail wps-research" ref={detailRef}>
          {(showDetail || pick) && (
            <div className="wps-research-bar">
              <button type="button" className="wps-round wps-back" aria-label="Back to the list" onClick={close}><ChevronLeft size={21} /></button>
              {pick && !barred && (
                <>
                  {pick.boardLine !== null && <span className="wps-amber wps-small">Line moved to {boardLineText(pick)}</span>}
                  <span className="wps-research-actions">
                    {(pick.agents.length > 0 || pick.moved.length > 0) && (
                      <AgentsPopover pick={pick} label="See what your agents think">
                        {pick.agents.length ? <AgentHeads pick={pick} size={30} /> : <span className="wps-small">{pick.moved.length} at another number</span>}
                      </AgentsPopover>
                    )}
                    {pick.savable && <SaveButton bet={pick} />}
                  </span>
                </>
              )}
            </div>
          )}
          <div className="wps-research-body">
            {target && (barred || needsPremium) ? (
              <div className="wps-empty" style={{ paddingTop: 120 }}>
                <strong>{needsPremium ? 'Player props are part of Premium' : 'Unlock this pick'}</strong>
                <p>Upgrade to open the full research.</p>
                <button type="button" className="wps-btn is-green" onClick={() => navigate(PAYWALL_ROUTE)}>See plans</button>
              </div>
            ) : target?.player ? (
              <PlayerResearch target={{ ...target, player: target.player }} />
            ) : target ? (
              <GameResearch sport={target.sport} gameId={target.gameId} />
            ) : selectedId ? (
              <div className="wps-empty"><strong>This pick is no longer listed</strong><button type="button" className="wps-link" onClick={close}>See current picks</button></div>
            ) : null}
          </div>
        </div>
      </div>

      <Sheet menu open={sorting} onOpenChange={setSorting} title="Sort and filter">
        {matchups
          ? <SheetChoices label="Sort" options={MATCHUP_SORTS} value={matchupSort} onChange={setMatchupSort} />
          : (
            <>
              <SheetChoices
                label="Sort" options={SORTS} value={filters.sort} onChange={(sort) => setFilters({ sort: sort as PicksSort })}
                foot="For you puts picks your agents made first, then picks furthest from the market, then games starting soon. Extra picks from one game move down the list."
              />
              <SheetChoices label="Pick types" options={TYPES} value={filters.tab} onChange={(tab) => setFilters({ tab: tab as PicksTab, market: '' })} />
              <SheetChoices label="Markets" options={[{ value: '', label: 'All markets' }, ...markets]} value={filters.market} onChange={(market) => (market ? pickMarket(market) : setFilters({ market: '' }))} />
            </>
          )}
        <SheetChoices label="League" options={[{ value: 'all', label: 'All leagues' }, ...seasonSports.map((sport) => ({ value: sport, label: SPORT_LABELS[sport] }))]} value={filters.sport} onChange={(sport) => setFilters({ sport: sport as GamesSport | 'all', game: '' })} />
        <button type="button" className="wps-btn is-wide" style={{ marginTop: 20 }} onClick={() => { reset(); setMatchupSort('time'); }}>Reset filters</button>
      </Sheet>
    </div>
  );
}

function NoPicks({ filters, unfiltered, pending, canSeeAgents, canSeeProps, onReset, onMatchups }: {
  filters: PicksFilters; unfiltered: boolean; pending: boolean; canSeeAgents: boolean; canSeeProps: boolean; onReset: () => void; onMatchups: () => void;
}) {
  if (pending) return null;
  const { sport, tab } = filters;
  const locked = (tab === 'agents' && !canSeeAgents) || (tab === 'props' && !canSeeProps);
  const copy = sport !== 'all' && !isSportInSeason(sport) ? `${SPORT_LABELS[sport]} is out of season. ${sportSeasonStartsLabel(sport)}.`
    : locked ? (tab === 'agents' ? 'Agent picks are part of Pro.' : 'Player props are part of Premium.')
      : tab === 'agents' && !filters.query && !filters.market ? 'Your agents have no picks on the upcoming slate yet.'
        : unfiltered ? 'Nothing on the board stands out from the market right now.' : 'No picks match these filters.';
  return (
    <div className="wps-empty">
      <p>{copy}</p>
      <span className="wps-actions">
        {locked && <Link className="wps-btn is-green" to={PAYWALL_ROUTE}>See plans</Link>}
        {tab === 'agents' && canSeeAgents && <Link className="wps-btn" to="/agents">View agents</Link>}
        {unfiltered
          ? <button type="button" className="wps-btn" onClick={onMatchups}>Browse matchups</button>
          : <button type="button" className="wps-btn" onClick={onReset}>Clear filters</button>}
      </span>
    </div>
  );
}
