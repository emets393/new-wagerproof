import { useEffect, useRef, useState } from 'react';
import { ChevronRight, Lock, Zap, ZapOff } from 'lucide-react';
import { animate, motion, useMotionValue } from 'framer-motion';
import { Link } from 'react-router-dom';
import { AgentHead } from '@/components/agents/AgentHead';
import { MarketMark, marketKind } from '@/components/surface/MarketMark';
import { TeamPair } from '@/components/surface/TeamPair';
import { SPORT_LABELS } from '@/features/games/types';
import { formatOdds, matchupLabel } from '@/features/watchlist/bet';
import type { Watchlist } from '@/features/watchlist/useWatchlist';
import { PAYWALL_ROUTE } from '@/lib/routes';
import { cn } from '@/lib/utils';
import { AgentsPopover } from '@/components/surface/AgentsPopover';
import type { FeedPick } from './buildPicks';
import type { Remark } from './commentary';
import { readouts, shortTitle, whenLabel, type Readout } from './format';

const SWIPE_WIDTH = 90;

/** Rotates like the native row. Every line stays in the page, so nothing is missed by a screen reader. */
function Readouts({ items, seed }: { items: Readout[]; seed: number }) {
  const [shown, setShown] = useState(0);
  useEffect(() => {
    if (items.length < 2 || window.matchMedia('(prefers-reduced-motion: reduce)').matches) return;
    let repeat = 0;
    // Rows change a beat apart instead of all at once.
    const start = window.setTimeout(() => {
      setShown((index) => index + 1);
      repeat = window.setInterval(() => setShown((index) => index + 1), 4500);
    }, 3600 + (seed % 9) * 450);
    return () => { window.clearTimeout(start); window.clearInterval(repeat); };
  }, [items.length, seed]);
  if (!items.length) return null;
  return (
    <span className="wps-reads">
      {items.map((item, index) => (
        <span key={`${item.lead}-${index}`} className={shown % items.length === index ? 'is-shown' : undefined}>
          <b className={item.moved ? 'wps-amber' : undefined}>{item.lead}</b> {item.detail}
        </span>
      ))}
    </span>
  );
}

export function AgentHeads({ pick, size = 34, remark }: { pick: FeedPick; size?: number; remark?: Remark | null }) {
  const agents = pick.agents.map((row) => row.agent);
  return (
    <span className="wps-heads">
      {remark && <span className="wps-remark" role="status">{remark.text}</span>}
      {agents.slice(0, 3).map((agent, index) => (
        <span key={agent.id} className="wps-head-in" style={{ '--step': index } as React.CSSProperties}>
          <AgentHead agentId={agent.id} spriteIndex={agent.spriteIndex} color={agent.color} size={size} pose="gaze" crown={agent.rank} reaction={remark?.agentId === agent.id ? 1 : 0} />
        </span>
      ))}
      {agents.length > 3 && <span className="wps-num">+{agents.length - 3}</span>}
    </span>
  );
}

/** Rows a free account can't open. The real pick never reaches the page. */
export function LockedRows({ picks, now }: { picks: FeedPick[]; now: Date }) {
  return (
    <div className="wps-locked">
      <ul className="wps-rows" aria-hidden>
        {picks.slice(0, 4).map((pick) => (
          <li key={pick.id} className="wps-row">
            <span className="wps-row-main">
              <TeamPair teams={{ ...pick, player: null }} />
              <span style={{ minWidth: 0 }}>
                <span className="wps-title wps-lock"><span>Upgrade to view</span></span>
                <span className="wps-meta">{matchupLabel(pick)} · {SPORT_LABELS[pick.sport] ?? pick.sport} · {whenLabel(pick, now)}</span>
              </span>
              <Lock size={17} className="wps-dim" />
            </span>
          </li>
        ))}
      </ul>
      <Link className="wps-btn is-green" to={PAYWALL_ROUTE}><Lock size={15} aria-hidden /> {picks.length === 1 ? 'Unlock 1 more pick' : `Unlock all ${picks.length} picks`}</Link>
    </div>
  );
}

export function PickRow({ pick, active, watchlist, now, remark, onOpen }: {
  pick: FeedPick;
  active: boolean;
  watchlist: Watchlist;
  now: Date;
  remark: Remark | null;
  onOpen: () => void;
}) {
  const x = useMotionValue(0);
  const dragged = useRef(false);
  const saved = watchlist.ids.has(pick.id);
  const meta = `${matchupLabel(pick)} · ${SPORT_LABELS[pick.sport] ?? pick.sport} · ${whenLabel(pick, now)}`;
  const toggle = () => (saved ? watchlist.remove(pick) : watchlist.save(pick));
  const title = shortTitle(pick);
  const names = pick.agents.map((row) => row.agent.name).join(', ');
  return (
    <li className={cn('wps-row', pick.agents.length > 0 && 'has-faces', active && 'is-active')}>
      {pick.savable && <span className="wps-reveal" aria-hidden>{saved ? <ZapOff size={22} /> : <Zap size={22} fill="currentColor" />}</span>}
      <motion.div
        className="wps-swipe"
        style={{ x }}
        drag={pick.savable ? 'x' : false}
        dragDirectionLock
        dragConstraints={{ left: -SWIPE_WIDTH, right: 0 }}
        dragElastic={{ left: 0.25, right: 0 }}
        onDragStart={() => { dragged.current = true; }}
        onDragEnd={(_, info) => {
          if (info.offset.x < -SWIPE_WIDTH * 0.75) toggle();
          void animate(x, 0, { type: 'spring', stiffness: 420, damping: 38 });
          // The click that ends a swipe must not also open the pick.
          window.setTimeout(() => { dragged.current = false; }, 0);
        }}
      >
        <button
          type="button"
          className="wps-row-main"
          data-pick={pick.id}
          aria-current={active || undefined}
          onClick={() => { if (!dragged.current) onOpen(); }}
        >
          <TeamPair teams={pick} />
          <span style={{ minWidth: 0 }}>
            <span className="wps-title">
              <MarketMark kind={marketKind(pick.market === 'agent' ? pick.marketLabel : pick.market, pick.side)} />
              <span>{title}</span>
              {saved && <Zap size={13} fill="currentColor" strokeWidth={0} className="wps-green shrink-0" aria-label="On your Watchlist" />}
            </span>
            <span className="wps-meta">{meta}</span>
            <Readouts items={readouts(pick)} seed={pick.id.length + pick.title.length} />
          </span>
          <span className="wps-side">
            <span className="wps-odds">{formatOdds(pick.price) ?? ''}</span>
            {pick.agents.length
              // Holds the space the faces button sits over, so long titles never run under it.
              ? <span aria-hidden style={{ width: 26 * Math.min(3, pick.agents.length) + 8 + (pick.agents.length > 3 ? 22 : 0), height: 34 }} />
              : <ChevronRight size={17} className="wps-dim" style={{ marginBottom: 14 }} aria-hidden />}
          </span>
        </button>
        {pick.agents.length > 0 && (
          <AgentsPopover pick={pick} label={`${names} on ${title}. See why`}><AgentHeads pick={pick} remark={remark} /></AgentsPopover>
        )}
      </motion.div>
      {pick.savable && (
        <button type="button" className="wps-round wps-save" aria-pressed={saved} aria-label={`${saved ? 'Remove' : 'Save'} ${title}`} onClick={toggle}>
          {saved ? <ZapOff size={18} /> : <Zap size={18} />}
        </button>
      )}
    </li>
  );
}
