import { useLayoutEffect, useRef, type ReactNode } from 'react';
import {
  ArrowDownUp,
  ArrowUpRight,
  ChartNoAxesCombined,
  Check,
  ChevronDown,
  ChevronLeft,
  ChevronRight,
  SlidersHorizontal,
  ArrowLeftRight,
  Shield,
  Crosshair,
  MoreHorizontal,
  Share,
  History,
  RotateCw,
  Plus,
  Search,
  Settings,
  Signal,
  Trophy,
  Wifi,
  Zap,
} from 'lucide-react';
import { TicketSportIcon } from '@/components/agents/TicketSportIcon';
import { AgentHead } from './story/AgentHead';
import { FEED, LINE_HAWK, type FeedAgent } from './story/FeedData';
import { NEW_PICKS, standings } from './story/LeaderboardData';
import { FeedRow } from './story/FeedRow';
import {
  bookList,
  legs,
  money,
  parlayQuotes,
  price,
  sportsbookLogo,
  stops,
  type ParlayView,
} from './story/ParlayScript';
import './story/Feed.css';
import './PhoneScreens.css';

// Native captures use 414 × 900 points. Scale the entire screen together,
// including the fixed-size logos, agent faces and market symbols in FeedRow.
export function Phone({ children }: { children: ReactNode }) {
  const frame = useRef<HTMLDivElement>(null);
  useLayoutEffect(() => {
    const node = frame.current!;
    const scale = (width: number) => node.style.setProperty('--phone-scale', String(width / 414));
    const observer = new ResizeObserver(([entry]) => scale(entry.contentRect.width));
    scale(node.offsetWidth);
    observer.observe(node);
    return () => observer.disconnect();
  }, []);
  return (
    <div className="phone-display" ref={frame} aria-hidden>
      <div className="phone-ui">
        <div className="phone-status">
          <b>9:41</b>
          <i />
          <span>
            <Signal size={21} strokeWidth={3} />
            <Wifi size={19} strokeWidth={3} />
            <i />
          </span>
        </div>
        {children}
      </div>
    </div>
  );
}

function AppHeader({ agents = false, count = 0 }: { agents?: boolean; count?: number }) {
  return (
    <>
      <div className="phone-toolbar">
        <b>
          Wager<span>Proof</span>
        </b>
        <div>
          <span data-on={count > 0}>
            <Zap size={23} fill="currentColor" />
            {count || null}
          </span>
          <Settings size={23} />
          {agents && <Plus size={25} />}
        </div>
      </div>
      <b className="phone-heading">{agents ? 'Agents' : 'Picks'}</b>
      <div className="phone-search">
        <Search size={17} />
        {agents ? 'Search agents, sports…' : 'Search teams, players…'}
        <ArrowDownUp size={18} />
      </div>
      <div className="phone-filters">
        <span>
          {agents ? 'My Agents' : 'Picks'}
          <ChevronDown size={13} />
        </span>
        <span className="selected">All</span>
        {(agents ? ['Active', 'Paused', 'Following'] : ['Games', 'Props', 'My agents']).map((text) => (
          <span key={text}>{text}</span>
        ))}
      </div>
    </>
  );
}

function AppTabs({ agents = false }: { agents?: boolean }) {
  return (
    <div className="phone-tabs">
      <div>
        <span data-on={!agents}>
          <Trophy size={24} fill="currentColor" />
          Home
        </span>
        <span data-on={agents}>
          <AgentHead
            agentId="tab"
            spriteIndex={7}
            animated={false}
            size={29}
            color={agents ? '#25e887' : '#fff'}
          />
          Agents
        </span>
        <span>
          <ChartNoAxesCombined size={24} />
          Outliers
        </span>
      </div>
      <div>
        <Search size={26} />
      </div>
    </div>
  );
}
const roster = standings(NEW_PICKS);
const pinned = legs.map((pick) => roster.find((agent) => agent.id === pick.agents![0].id)!);
const otherAgents = [
  {
    id: 'court',
    name: 'Court Vision',
    color: '#1dcba1',
    spriteIndex: 6,
    sport: 'nba',
    record: '28–19',
    week: 'WLWWLWWW',
  },
  {
    id: 'sunday',
    name: 'Sunday Blitz',
    color: '#ff5767',
    spriteIndex: 4,
    sport: 'nfl',
    record: '17–13–1',
    week: 'LLWWLWL',
  },
  {
    id: 'southpaw',
    name: 'Southpaw',
    color: '#f6b430',
    spriteIndex: 3,
    sport: 'mlb',
    record: '21–16',
    week: 'LWWLWLWW',
  },
  {
    id: 'buzzer',
    name: 'Buzzer Beater',
    color: '#20bddd',
    spriteIndex: 5,
    sport: 'nba',
    record: '32–24',
    week: 'WWLWLW',
  },
] as const;

function Face({
  agent,
  size,
  animated,
  reaction = 0,
}: {
  agent: FeedAgent;
  size: number;
  animated: boolean;
  reaction?: number;
}) {
  return (
    <AgentHead
      agentId={agent.id}
      color={agent.color}
      spriteIndex={agent.spriteIndex}
      size={size}
      animated={animated}
      reaction={reaction}
    />
  );
}

function Trend({ week }: { week: string }) {
  const results = week.split('');
  const streak = week.match(/(W+|L+)$/)![0];
  const rate = results.filter((d) => d === 'W').length / results.length;
  let value = 0;
  const points = [0, ...results.map((d) => (value += d === 'W' ? 1 : -1))];
  const peak = Math.max(...points),
    span = peak - Math.min(...points);
  return (
    <div className="phone-trend" data-loss={rate < 0.5}>
      <strong data-loss={streak[0] === 'L'}>
        {streak[0]}
        {streak.length}
      </strong>
      <span>L7D {Math.round(rate * 100)}%</span>
      <svg width="73" height="20" viewBox="-2 -2 76 20">
        <polyline
          points={points.map((v, i) => [(i * 72) / results.length, (16 * (peak - v)) / span].join(',')).join(' ')}
          fill="none"
          stroke="currentColor"
          strokeWidth={2.3}
          strokeLinecap="round"
          strokeLinejoin="round"
        />
      </svg>
    </div>
  );
}

export function RosterScreen({ animated, saved }: { animated: boolean; saved: boolean[] }) {
  return (
    <>
      <AppHeader agents />
      <div className="phone-pins">
        {pinned.map((agent, i) => (
          <div key={agent.id}>
            <div className="phone-avatar">
              <Face agent={agent} size={78} animated={animated} reaction={saved[i] ? 3 : 0} />
              <i>{['B+', 'B', 'B+'][i]}</i>
            </div>
            <b>{agent.name}</b>
            <span>{agent.record}</span>
            <strong>{agent.units}</strong>
          </div>
        ))}
      </div>
      <div className="phone-list-label">
        My Agents <span>{otherAgents.length}</span>
        <ChevronDown size={18} />
      </div>
      {otherAgents.map((a) => (
        <div className="phone-agent" key={a.id}>
          <div className="phone-avatar">
            <Face agent={a} size={54} animated={animated} />
          </div>
          <div>
            <b>{a.name}</b>
            <span>
              <TicketSportIcon sport={a.sport} className={'phone-' + a.sport} />
              {a.record}
            </span>
          </div>
          <Trend week={a.week} />
        </div>
      ))}
      <AppTabs agents />
    </>
  );
}

const forYou = [legs[0], legs[1], FEED[4], legs[2], FEED[2]];
export function FeedScreen({ animated, saved }: { animated: boolean; saved: boolean[] }) {
  const count = saved.filter(Boolean).length;
  return (
    <>
      <AppHeader count={count} />
      <div className="phone-list-label">
        For you
        {count > 0 && (
          <strong>
            <Zap size={14} fill="currentColor" />
            {count} saved
          </strong>
        )}
      </div>
      {forYou.map((pick) => (
        <div key={pick.title} className="phone-pick" data-saved={!!saved[legs.indexOf(pick)]}>
          <FeedRow pick={pick} picked animated={animated} />
        </div>
      ))}
      <AppTabs />
    </>
  );
}

export type PhoneFrame =
  | { screen: 'style'; selected?: boolean; press?: boolean }
  | { screen: 'agent'; swipe?: boolean }
  | { screen: 'research'; ready?: boolean }
  | { screen: 'watchlist'; view: ParlayView };

const styles = [
  [SlidersHorizontal, 'Custom', 'Start with balanced settings.'],
  [ArrowLeftRight, 'The Contrarian', 'Looks for value against the crowd.'],
  [Shield, 'Chalk Grinder', 'Favors teams expected to win.'],
  [Crosshair, 'Plus Money Hunter', 'Looks for underdogs and plus odds.'],
] as const;

function StyleScreen({ selected, press, animated }: { selected?: boolean; press?: boolean; animated: boolean }) {
  return (
    <div className="flow-style">
      <div className="flow-round">
        <ChevronLeft />
      </div>
      <Face agent={LINE_HAWK} size={136} animated={animated} reaction={selected ? 3 : 0} />
      <b>Pick a style</b>
      <span>Choose how your agent evaluates bets.</span>
      <div className="flow-choices">
        {styles.map(([Icon, title, detail], i) => (
          <div key={title} data-active={i === 0 && !!selected}>
            <Icon size={21} />
            <div>
              <b>{title}</b>
              <span>{detail}</span>
            </div>
            <i>{i === 0 && selected && <Check size={15} strokeWidth={3.5} />}</i>
          </div>
        ))}
      </div>
      <div className="flow-continue" data-active={!!selected} data-press={!!press}>
        Continue
      </div>
    </div>
  );
}

function AgentScreen({ swipe, animated }: { swipe?: boolean; animated: boolean }) {
  return (
    <div className="flow-profile">
      <div className="flow-round">
        <Settings />
      </div>
      <Face agent={LINE_HAWK} size={123} animated={animated} />
      <b>{LINE_HAWK.name}</b>
      <span>{pinned[0].leagues.join('  ·  ').toUpperCase()}</span>
      <div className="flow-tabs">
        <b>Picks</b>
        <span>Performance</span>
        <span>Activity</span>
      </div>
      <div className="flow-slide" data-swipe={!!swipe}>
        <i>
          <ChevronRight />
        </i>
        <span>Swipe to get picks</span>
      </div>
      <span>3 runs left today</span>
      <div className="flow-auto">
        <RotateCw size={17} /> Autopilot
      </div>
      <div className="flow-stats">
        {['Record', 'Net units', 'Win rate', 'Streak'].map((label, i) => (
          <div key={label}>
            <b>{['0–0', '0.00u', '—', '—'][i]}</b>
            <span>{label}</span>
          </div>
        ))}
      </div>
      <div className="flow-history">
        <History size={19} /> Pick history <span>0</span>
        <ChevronRight size={15} />
      </div>
    </div>
  );
}

function ResearchScreen({ ready, animated }: { ready?: boolean; animated: boolean }) {
  return (
    <div className="flow-research" data-ready={!!ready}>
      <div className="flow-orbit">
        <Face agent={LINE_HAWK} size={140} animated={animated} reaction={ready ? 3 : 0} />
        <i />
        <i />
        <i />
      </div>
      <b>{ready ? '3 picks ready' : 'Checking the lines…'}</b>
      <strong>Show picks</strong>
    </div>
  );
}

function Watchlist({ view }: { view: ParlayView }) {
  const book = bookList[view.book];
  const count = view.saved.filter(Boolean).length;
  const quote = parlayQuotes(view.saved)[view.book];
  const wager = stops[view.stop];
  return (
    <div className="flow-sheet" data-handoff={view.open}>
      <div className="flow-toolbar">
        {view.open ? (
          <img src={sportsbookLogo(book)} alt="" />
        ) : (
          <div className="flow-round">
            <MoreHorizontal />
          </div>
        )}
        <b>{view.open ? book.name + ' bet slip' : 'Watchlist'}</b>
        <span>{!view.open && <Share size={17} />}Done</span>
      </div>
      <div className="flow-label">
        {view.open ? '3-leg parlay' : 'Upcoming'}
        <span>{view.open ? price(quote) : count + ' selected'}</span>
      </div>
      <div className="flow-legs">
        {legs.map((p, i) => (
          <div key={p.title} data-saved={view.saved[i]}>
            <i>{view.saved[i] && <Check size={14} strokeWidth={3.6} />}</i>
            <FeedRow pick={p} picked={false} animated={false} />
          </div>
        ))}
      </div>
      <div className="flow-label">
        Estimate{' '}
        <span>
          {count} {count === 1 ? 'pick' : 'picks'}
        </span>
      </div>
      <div className="flow-estimate">
        <div>
          <span>{count > 1 ? 'If all ' + count + ' win' : count ? 'If your pick wins' : 'Select your picks'}</span>
          <span>{count > 1 ? 'Combined odds' : 'Odds'}</span>
        </div>
        <div>
          <b>
            {money(wager)} to win {count ? money((quote - 1) * wager) : '—'}
          </b>
          <strong>{count ? price(quote) : '—'}</strong>
        </div>
        {!view.open && (
          <>
            <div className="flow-caption">
              <span>Wager</span>
              <span>{count ? Math.round(100 / quote) + '% implied chance' : ''}</span>
            </div>
            <div className="flow-track">
              <i style={{ width: (view.stop * 100) / (stops.length - 1) + '%' }} />
            </div>
            <div className="flow-book" data-press={!!view.press} data-empty={!count}>
              <img src={sportsbookLogo(book)} alt="" />
              <div>
                <b>Open in {book.name}</b>
                <span>
                  {count
                    ? count + ' of ' + count + (count === 1 ? ' pick' : ' picks') + ' available'
                    : 'Select a pick to start'}
                </span>
              </div>
              <ArrowUpRight size={19} />
              <ChevronDown size={19} />
            </div>
            <p>Check the final odds in {book.name} before you place your bet.</p>
          </>
        )}
      </div>
      {view.open && (
        <div className="flow-finish">
          <b>Place your bet in the {book.name} app.</b>
          <span>Enter your wager and confirm the final odds.</span>
        </div>
      )}
    </div>
  );
}

export function FlowScreen({ frame, animated }: { frame: PhoneFrame; animated: boolean }) {
  switch (frame.screen) {
    case 'style':
      return <StyleScreen {...frame} animated={animated} />;
    case 'agent':
      return <AgentScreen {...frame} animated={animated} />;
    case 'research':
      return <ResearchScreen {...frame} animated={animated} />;
    case 'watchlist':
      return <Watchlist view={frame.view} key={String(frame.view.open)} />;
  }
}
