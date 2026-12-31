import { useEffect, useLayoutEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import { BarChart3, ChevronLeft, ChevronRight, Radar, Target, Users } from 'lucide-react';
import { Link, useLocation, useNavigate, useSearchParams } from 'react-router-dom';
import { AgentHead } from '@/components/agents/AgentHead';
import { AgentRosterRow } from '@/components/agents/split/AgentRosterRow';
import { useIsDesktopSplit } from '@/components/layout/SplitViewLayout';
import { FeedControls, Pill } from '@/components/surface/FeedControls';
import { Sheet } from '@/components/surface/Sheet';
import { SurfaceHeader } from '@/components/surface/SurfaceHeader';
import { formatMoneyline } from '@/features/games/api/shared';
import { GAMES_SPORTS, SPORT_LABELS, type GameFeedItem } from '@/features/games/types';
import { OutliersTrendCard } from '@/features/outliers/components/OutliersTrendCard';
import { OUTLIERS_SPORT_LABELS } from '@/features/outliers/types';
import { propBets } from '@/features/picks/buildPicks';
import { freeGameKeys, MatchupsList } from '@/features/picks/MatchupsList';
import { parsePickId } from '@/features/picks/pickId';
import { GameResearch, PlayerResearch } from '@/features/research/ResearchPane';
import { gameKey, normalizeName } from '@/features/watchlist/bet';
import { SaveCell } from '@/features/watchlist/SaveButton';
import { useAgentRecords } from '@/hooks/useAgentRecords';
import { useFreemiumAccess } from '@/hooks/useFreemiumAccess';
import { PAYWALL_ROUTE } from '@/lib/routes';
import { gameText, matches, searchLines, searchWords, type SearchLine } from './searchIndex';
import { useRecents } from './useRecents';
import { useSearchData } from './useSearchData';

const SCOPES = [
  { value: 'all', label: 'All' }, { value: 'matchup', label: 'Matchup' }, { value: 'props', label: 'Props' },
  { value: 'agents', label: 'Agents' }, { value: 'outliers', label: 'Outliers' },
] as const;
type Scope = typeof SCOPES[number]['value'];

const recordText = ({ wins, losses, pushes }: { wins: number; losses: number; pushes: number }) =>
  (wins + losses + pushes === 0 ? 'No record yet' : `${wins}–${losses}${pushes ? `–${pushes}` : ''}`);
const TREND_SPORTS = ['nfl', 'cfb', 'mlb'] as const;
const lineId = ({ prop }: SearchLine) => `${prop.sport}:${(prop.gameId ?? '').toLowerCase() || 'slate'}|prop|${normalizeName(prop.player)}|${prop.market}|over|${prop.line}`;

function useSettled<T>(value: T): T {
  const [settled, setSettled] = useState(value);
  useEffect(() => {
    const timer = window.setTimeout(() => setSettled(value), 350);
    return () => window.clearTimeout(timer);
  }, [value]);
  return settled;
}

let savedScroll = { key: '', top: 0 };

function LineRow({ line, games, active, onOpen }: { line: SearchLine; games: GameFeedItem[]; active: boolean; onOpen: () => void }) {
  const { prop } = line;
  const [noPhoto, setNoPhoto] = useState(false);
  const bets = useMemo(() => propBets(prop, games), [prop, games]);
  const [away, home] = bets ? [bets.over.awayAbbr, bets.over.homeAbbr] : prop.teams;
  return (
    <li className={`wps-found${active ? ' is-active' : ''}`}>
      <button type="button" className="wps-found-main" data-pick={lineId(line)} aria-current={active || undefined} onClick={onOpen}>
        <span className="wps-headshot">
          {prop.headshot && !noPhoto ? <img src={prop.headshot} alt="" loading="lazy" onError={() => setNoPhoto(true)} /> : prop.player.split(' ').map((part) => part[0]).slice(0, 2).join('')}
        </span>
        <span style={{ minWidth: 0 }}>
          <strong>{prop.player}</strong>
          <span className="wps-meta">{prop.marketLabel} · {away} {bets ? '@' : 'vs'} {home}{bets ? ` · ${bets.over.timeLabel}` : ''}</span>
        </span>
      </button>
      {bets && (
        <span className="wps-found-prices">
          {(['over', 'under'] as const).map((side) => (
            <SaveCell key={side} bet={bets[side]}><span>{side === 'over' ? 'O' : 'U'} {prop.line}</span><b>{formatMoneyline(bets[side].price)}</b></SaveCell>
          ))}
        </span>
      )}
    </li>
  );
}

function Section({ title, count, children }: { title: string; count: number; children: ReactNode }) {
  return <section><div className="wps-section"><h2 className="wps-h2">{title}</h2><span className="wps-dim">{count}</span></div>{children}</section>;
}

function LockedNote({ children }: { children: ReactNode }) {
  return <div className="wps-note"><span>{children}</span><Link className="wps-link" to={PAYWALL_ROUTE}>See plans</Link></div>;
}

/** One search over games, player lines, agents and outliers. The query, scope and open result live in the URL. */
export default function SearchPage() {
  const [params, setParams] = useSearchParams();
  const navigate = useNavigate();
  const location = useLocation();
  const isDesktop = useIsDesktopSplit();
  const { isFreemiumUser } = useFreemiumAccess();
  const { recents, commit, clear } = useRecents();
  const listRef = useRef<HTMLDivElement>(null);
  const detailRef = useRef<HTMLDivElement>(null);
  const [trendsOpen, setTrendsOpen] = useState(false);
  const [moreLines, setMoreLines] = useState(false);

  const query = params.get('q') ?? '';
  const browse = SCOPES.find((scope) => scope.value === params.get('browse') && scope.value !== 'all')?.value ?? null;
  const scope: Scope = browse ?? SCOPES.find((item) => item.value === params.get('scope'))?.value ?? 'all';
  const openId = params.get('open');
  const words = useMemo(() => searchWords(query), [query]);
  const searching = words.length > 0;
  const wants = (kind: Scope) => (searching ? scope === 'all' || scope === kind : browse === kind);
  const data = useSearchData({ games: wants('matchup'), props: wants('props'), agents: true, outliers: wants('outliers') });

  const change = (next: Record<string, string | null>, push = false) => setParams((previous) => {
    const updated = new URLSearchParams(previous);
    Object.entries(next).forEach(([key, value]) => (value ? updated.set(key, value) : updated.delete(key)));
    return updated;
  }, { replace: !push });
  const setQuery = (value: string) => { setMoreLines(false); change({ q: value, open: null }); };
  const startBrowse = (kind: Scope) => change({ browse: kind, q: null, scope: null, open: null }, true);
  const open = (id: string) => {
    commit(query);
    setParams((previous) => { const next = new URLSearchParams(previous); next.set('open', id); return next; }, isDesktop ? { replace: true } : { state: { fromList: true } });
  };
  const close = () => ((location.state as { fromList?: boolean } | null)?.fromList ? navigate(-1) : change({ open: null }));

  const games = useMemo(() => (searching ? data.games.filter((game) => matches(gameText(game), words)) : data.games), [data.games, searching, words]);
  const lines = useMemo(() => (searching ? searchLines(data.lines, words) : data.lines.slice(0, 24)), [data.lines, searching, words]);
  const agents = useMemo(() => (searching
    ? data.agents.filter((agent) => matches(normalizeName(`${agent.name} ${agent.sports.map((sport) => SPORT_LABELS[sport] ?? sport).join(' ')}`), words))
    : [...data.agents].filter((agent) => agent.rank).sort((a, b) => a.rank! - b.rank!)
  ).slice(0, searching && scope === 'all' ? 5 : 24), [data.agents, searching, words, scope]);
  const outliers = useMemo(() => data.trends.bySport.flatMap(({ sport, games: slate, cards }) => cards.map((card) => {
    const game = slate.find((item) => item.id === card.gameId);
    const text = normalizeName([card.subjectName, card.betTypeLabel, card.matchupLabel, card.teamAbbr, game?.awayTeam, game?.homeTeam, OUTLIERS_SPORT_LABELS[sport]].filter(Boolean).join(' '));
    return { sport, card, game, text };
  })).filter((item) => !searching || matches(item.text, words))
    .sort((a, b) => Math.abs(b.card.trendValue) - Math.abs(a.card.trendValue)).slice(0, 12), [data.trends.bySport, searching, words]);
  const shownAgents = useMemo(() => (wants('agents') ? agents.map((agent) => agent.id) : []), [agents, searching, scope, browse]); // eslint-disable-line react-hooks/exhaustive-deps
  const { data: records } = useAgentRecords(shownAgents);

  const free = useMemo(() => (isFreemiumUser ? freeGameKeys(data.games) : null), [isFreemiumUser, data.games]);
  // Explore, agents and outliers have nothing to show beside the list, so they use the full width.
  const full = isDesktop && !openId && !(searching ? ['all', 'matchup', 'props'].includes(scope) : browse === 'props');
  // On a desktop the best match opens beside the list, once typing pauses.
  const best = !isDesktop || openId || full ? null
    : wants('matchup') && games.length ? `${gameKey({ sport: games[0].sport, gameId: games[0].id })}|game` : wants('props') && lines.length ? lineId(lines[0]) : null;
  const settled = useSettled(best);
  const shownId = openId ?? (best && settled === best ? best : null);
  const target = shownId ? parsePickId(shownId) : null;
  // A shared link can open before any list has loaded, so wait for the slate before calling a game locked.
  const barred = target !== null && (target.player ? !data.canSeeProps : free !== null && data.games.length > 0 && !free.has(`${target.sport}:${target.gameId.toLowerCase()}`));
  const waiting = target !== null && !target.player && free !== null && data.games.length === 0;
  const showDetail = !isDesktop && Boolean(openId);

  const counts = {
    matchup: wants('matchup') ? games.length : 0, props: wants('props') ? lines.length : 0,
    agents: wants('agents') ? agents.length : 0, outliers: wants('outliers') ? outliers.length : 0,
  };
  const loading = (wants('matchup') && data.loading.games) || (wants('props') && data.canSeeProps && (data.loading.props || data.loading.games))
    || (wants('agents') && data.canSeeAgents && data.loading.agents) || (wants('outliers') && data.canSeeProps && data.loading.outliers);
  const total = counts.matchup + counts.props + counts.agents + counts.outliers;
  const shownLines = searching && scope === 'all' && !moreLines ? lines.slice(0, 3) : lines;

  const listKey = `${query}|${scope}|${browse}`;
  useLayoutEffect(() => {
    if (listRef.current) listRef.current.scrollTop = savedScroll.key === listKey ? savedScroll.top : 0;
  }, [listKey]);

  const lastOpened = useRef<string | null>(null);
  useEffect(() => {
    if (isDesktop) return;
    if (openId) {
      lastOpened.current = openId;
      detailRef.current?.querySelector('button')?.focus({ preventScroll: true });
    } else if (lastOpened.current) {
      const row = listRef.current?.querySelector(`[data-pick="${CSS.escape(lastOpened.current)}"]`);
      if (row instanceof HTMLElement) row.focus({ preventScroll: true });
      lastOpened.current = null;
    }
  }, [isDesktop, openId]);

  const openAgent = (id: string) => { commit(query); navigate(`/agents?selected=${id}`); };
  const tiles = [
    { key: 'props', title: 'Props', body: 'Player prop matchups', art: <span className="wps-art-lines"><i>Points</i><i>Rush yards</i><i>Rebounds</i></span>, press: () => startBrowse('props') },
    {
      key: 'agents', title: 'Agents', body: 'Top performing AI experts', press: () => startBrowse('agents'),
      art: <span className="wps-art-heads">{(data.agents.length ? [...data.agents].sort((a, b) => (a.rank ?? 99) - (b.rank ?? 99)).slice(0, 3) : [{ id: 'a', color: '#3b82f6', spriteIndex: 0 }, { id: 'b', color: '#ef4444', spriteIndex: 3 }, { id: 'c', color: '#a855f7', spriteIndex: 5 }]).map((agent) => <AgentHead key={agent.id} agentId={agent.id} spriteIndex={agent.spriteIndex} color={agent.color} size={42} />)}</span>,
    },
    { key: 'outliers', title: 'Outliers', body: 'Situational betting trends', art: <span className="wps-art-radar"><i /></span>, press: () => startBrowse('outliers') },
    { key: 'trends', title: 'Trends', body: 'Historical bet type hit rates', art: <span className="wps-art-bars">{[38, 62, 48, 80, 56, 70].map((height) => <i key={height} style={{ height: `${height}%` }} />)}</span>, press: () => setTrendsOpen(true) },
  ];

  return (
    <div className="wps">
      <div className={full ? 'wps-split is-full' : 'wps-split'} data-pane={showDetail ? 'detail' : 'list'}>
        <div className="wps-scroll wps-list" ref={listRef} onScroll={(event) => { savedScroll = { key: listKey, top: event.currentTarget.scrollTop }; }}>
          <SurfaceHeader title="Search" />
          <form onSubmit={(event) => { event.preventDefault(); commit(query); (document.activeElement as HTMLElement | null)?.blur(); }}>
            <FeedControls query={query} onQuery={setQuery} placeholder="Search teams, players, markets, agents…">
              {searching && !browse && SCOPES.map((item) => (
                <Pill key={item.value} all={item.value === 'all'} on={scope === item.value} onClick={() => change({ scope: item.value === 'all' ? null : item.value })}>{item.label}</Pill>
              ))}
            </FeedControls>
          </form>

          {!searching && !browse && (
            <>
              {recents.length > 0 && (
                <>
                  <div className="wps-section"><h2 className="wps-h2">Recent</h2><button type="button" onClick={clear}>Clear</button></div>
                  <div className="wps-pills">{recents.map((item) => <Pill key={item} on={false} onClick={() => setQuery(item)}>{item}</Pill>)}</div>
                </>
              )}
              <div className="wps-section"><h2 className="wps-h2">Explore</h2></div>
              <div className="wps-tiles">
                {tiles.map((tile) => (
                  <button key={tile.key} type="button" className="wps-tile" onClick={tile.press}>
                    <span className="wps-tile-art" aria-hidden>{tile.art}</span><strong>{tile.title}</strong><span>{tile.body}</span>
                  </button>
                ))}
              </div>
              <div className="wps-section"><h2 className="wps-h2">Suggestions</h2></div>
              <div className="wps-pills">{GAMES_SPORTS.map((sport) => <Pill key={sport} on={false} onClick={() => setQuery(SPORT_LABELS[sport])}>{SPORT_LABELS[sport]}</Pill>)}</div>
              <div className="wps-suggest">
                <button type="button" onClick={() => startBrowse('agents')}><Users size={18} aria-hidden /><span><strong>Trending agents</strong><small>Browse the leaderboard</small></span><ChevronRight size={18} aria-hidden /></button>
                <button type="button" onClick={() => startBrowse('outliers')}><Radar size={18} aria-hidden /><span><strong>Top outliers</strong><small>Situational betting trends</small></span><ChevronRight size={18} aria-hidden /></button>
              </div>
            </>
          )}

          {browse && !searching && <button type="button" className="wps-crumb" onClick={() => change({ browse: null, open: null })}><ChevronLeft size={16} aria-hidden />Back to Explore</button>}
          {(searching || browse) && data.failed.length > 0 && (
            <div className="wps-note" role="status"><span>Couldn&apos;t load {data.failed.join(', ')}.</span><button type="button" className="wps-link" onClick={data.refetch}>Try again</button></div>
          )}
          <p className="sr-only" role="status">{searching && !loading ? `${total} results` : ''}</p>

          {counts.matchup > 0 && <MatchupsList games={games} sport="all" query="" sort="time" selected={shownId} free={free} onOpen={open} />}

          {wants('props') && !data.canSeeProps && <LockedNote>Player lines are part of Premium.</LockedNote>}
          {counts.props > 0 && (
            <Section title="Player lines" count={lines.length}>
              <ul className="wps-rows">{shownLines.map((line) => <LineRow key={line.key} line={line} games={data.games} active={shownId === lineId(line)} onOpen={() => open(lineId(line))} />)}</ul>
              {shownLines.length < lines.length && <button type="button" className="wps-showmore" onClick={() => setMoreLines(true)}>More lines ({lines.length - shownLines.length})</button>}
              {browse === 'props' && <Link className="wps-showmore" to="/props">Open the full props board</Link>}
            </Section>
          )}

          {wants('agents') && !data.canSeeAgents && <LockedNote>Agents are part of Pro.</LockedNote>}
          {counts.agents > 0 && (
            <Section title="Agents" count={agents.length}>
              {agents.map((agent) => (
                <AgentRosterRow key={agent.id} agent={agent} selected={false} rank={agent.rank} record={recordText(agent)} records={records?.[agent.id]} onSelect={() => openAgent(agent.id)} />
              ))}
            </Section>
          )}

          {wants('outliers') && !data.canSeeProps && <LockedNote>Outliers are part of Premium.</LockedNote>}
          {counts.outliers > 0 && (
            <Section title="Outliers" count={outliers.length}>
              <div className={searching && scope === 'all' ? 'wps-rail' : 'wps-rail is-stack'}>
                {outliers.map(({ sport, card, game }) => <OutliersTrendCard key={`${sport}:${card.id}`} sport={sport} card={card} game={game} />)}
              </div>
              <Link className="wps-showmore" to="/today-in-sports">Open all outliers</Link>
            </Section>
          )}

          {loading && <div aria-hidden>{[0, 1, 2].map((row) => <div key={row} className="wps-skeleton" />)}</div>}
          {(searching || browse) && !loading && total === 0 && (
            <div className="wps-empty">
              <strong>{searching ? 'No matches' : 'Nothing on the board yet'}</strong>
              <p>{searching ? 'Try both teams with vs, or a player and market.' : 'Check back closer to game time.'}</p>
              {(scope !== 'all' && !browse) && <button type="button" className="wps-btn" onClick={() => change({ scope: null })}>Search everything</button>}
            </div>
          )}
        </div>

        {!full && <div className="wps-detail wps-research" ref={detailRef}>
          {!isDesktop && openId && <div className="wps-research-bar"><button type="button" className="wps-round wps-back" aria-label="Back to search" onClick={close}><ChevronLeft size={21} /></button></div>}
          <div className="wps-research-body">
            {barred ? (
              <div className="wps-empty" style={{ paddingTop: 120 }}>
                <strong>{target?.player ? 'Player props are part of Premium' : 'Unlock this matchup'}</strong>
                <p>Upgrade to open the full research.</p>
                <Link className="wps-btn is-green" to={PAYWALL_ROUTE}>See plans</Link>
              </div>
            ) : waiting ? <div className="wps-skeleton" aria-hidden />
              : target?.player ? <PlayerResearch target={{ ...target, player: target.player }} />
                : target ? <GameResearch sport={target.sport} gameId={target.gameId} />
                  : isDesktop && (
                    <div className="wps-empty" style={{ paddingTop: 160 }}>
                      <Target size={28} aria-hidden />
                      <strong>Research opens here</strong>
                      <p>Pick a matchup or a player line from the results.</p>
                    </div>
                  )}
          </div>
        </div>}
      </div>

      <Sheet open={trendsOpen} onOpenChange={setTrendsOpen} title="Historical trends">
        <div className="wps-inset" style={{ marginTop: 14 }}>
          {TREND_SPORTS.map((sport) => <Link key={sport} className="wps-option" to={`/historical-trends?sport=${sport}`}>{SPORT_LABELS[sport]}<BarChart3 size={17} aria-hidden /></Link>)}
        </div>
        <p className="wps-foot">Filter past seasons by situation to see how often each bet type hit.</p>
      </Sheet>
    </div>
  );
}
