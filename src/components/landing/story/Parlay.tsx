import { useEffect, useRef, useState, type CSSProperties, type PointerEvent } from 'react';
import {
  ArrowUpRight,
  ArrowLeft,
  Check,
  ChevronDown,
  Pause,
  Play,
  RotateCcw,
  Zap,
  ZapOff,
  Star,
} from 'lucide-react';
import { AgentHead } from './AgentHead';
import { FeedRow } from './FeedRow';
import { LINE_HAWK, PARLAY_PETE, type FeedPick, type FeedAgent } from './FeedData';
import {
  legs,
  bookList,
  money,
  price,
  decimals,
  top,
  stops,
  full,
  timeline,
  sportsbookLogo,
  parlayQuotes,
  type Book,
  type ParlayView,
} from './ParlayScript';
import './Parlay.css';
function theme(b: Book) {
  return { '--tint': b.tint, '--base': b.base, '--ink': b.ink, '--accent': b.accent } as CSSProperties;
}
function Logo({ book }: { book: Book }) {
  return <img className="logomark" alt="" src={sportsbookLogo(book)} draggable={false} />;
}
function Mascot({
  agent,
  enabled,
  bounce = 0,
  crown = false,
}: {
  agent: FeedAgent;
  enabled: boolean;
  bounce?: number;
  crown?: boolean;
}) {
  return (
    <AgentHead
      agentId={agent.id}
      spriteIndex={agent.spriteIndex}
      color={agent.color}
      size={110}
      pose="gaze"
      crown={crown ? 1 : null}
      animated={enabled}
      reaction={bounce}
    />
  );
}
function SwipeRow({
  i,
  pick,
  enabled,
  add,
  edit,
  active,
  saved,
  slide,
}: {
  i: number;
  pick: FeedPick;
  enabled: boolean;
  add: (i: number) => void;
  edit: (view: Partial<ParlayView>) => void;
  active: boolean;
  saved: boolean;
  slide: boolean;
}) {
  const drag = useRef<{ id: number; x: number; y: number; moved: boolean } | null>(null),
    cancelClick = useRef(false);
  function startDrag(e: PointerEvent<HTMLButtonElement>) {
    if (!e.isPrimary || e.button !== 0) return;
    cancelClick.current = false;
    drag.current = { id: e.pointerId, x: e.clientX, y: e.clientY, moved: false };
    e.currentTarget.setPointerCapture(e.pointerId);
  }
  function move(e: PointerEvent<HTMLButtonElement>) {
    const d = drag.current;
    if (!d || d.id !== e.pointerId) return;
    const x = e.clientX - d.x,
      y = e.clientY - d.y;
    if (!d.moved && Math.abs(x) < Math.max(6, Math.abs(y))) return;
    if (!d.moved) edit({});
    d.moved = true;
    cancelClick.current = true;
    const el = e.currentTarget;
    el.dataset.dragging = 'true';
    el.style.setProperty('--pull', Math.max(-el.clientWidth * 0.65, Math.min(0, x)) + 'px');
  }
  function release(e: PointerEvent<HTMLButtonElement>) {
    const d = drag.current;
    if (!d || d.id !== e.pointerId) return;
    const el = e.currentTarget;
    el.style.removeProperty('--pull');
    delete el.dataset.dragging;
    drag.current = null;
    if (d.moved && e.type === 'pointerup' && d.x - e.clientX > Math.min(50, el.clientWidth * 0.22)) add(i);
  }
  return (
    <button
      type="button"
      className="swipe"
      aria-pressed={saved}
      aria-label={(saved ? 'Remove ' : 'Save ') + pick.title + (saved ? ' from' : ' to') + ' Watchlist'}
      data-saved={saved}
      data-aim={active}
      data-pull={slide}
      onPointerDown={startDrag}
      onPointerMove={move}
      onPointerUp={release}
      onPointerCancel={release}
      onKeyDown={(e) => {
        if (['ArrowLeft', 'ArrowRight'].includes(e.key)) {
          e.preventDefault();
          if ((e.key === 'ArrowLeft') !== saved) add(i);
        }
      }}
      onClick={(e) => {
        if (!cancelClick.current || e.detail === 0) add(i);
        cancelClick.current = false;
      }}
    >
      <span className="reveal">
        {saved ? <ZapOff /> : <Zap fill="currentColor" />}
        {saved ? 'Unsave' : 'Save'}
      </span>
      <div className="surface">
        <FeedRow pick={pick} picked animated={enabled} />
        <span className="save-check">
          <Check strokeWidth={3.5} />
        </span>
        {active && <i className="touch" />}
      </div>
    </button>
  );
}
export default function Parlay({ paused }: { paused: boolean }) {
  const [step, change] = useState(paused ? timeline.findIndex((t) => t.stop === full.stop && !t.adjust) : 0),
    [manual, setManual] = useState<ParlayView | null>(null);
  const [pause, setPause] = useState(false),
    [menu, setMenu] = useState(false),
    [visible, show] = useState(false);
  const stage = useRef<HTMLElement>(null),
    mainButton = useRef<HTMLButtonElement>(null),
    back = useRef<HTMLButtonElement>(null),
    popup = useRef<HTMLDivElement>(null);
  const view = manual || timeline[step];
  const { saved, stop, book, open, target, adjust, slide, press, exit } = view;
  const chosen = bookList[book],
    amount = stops[stop];
  const count = saved.filter(Boolean).length;
  const quotes = parlayQuotes(saved);
  const best = Math.max(...quotes),
    active = quotes[book],
    profit = money((active - 1) * amount);
  const enabled = !paused && !pause && visible;
  const edit = (next: Partial<ParlayView>) =>
    setManual((prev) => ({
      ...(prev ?? timeline[step]),
      adjust: false,
      target: null,
      slide: false,
      press: false,
      exit: false,
      ...next,
    }));
  function save(i: number) {
    setMenu(false);
    edit({ saved: saved.map((x, j) => (j === i ? !x : x)) });
  }
  function choose(i: number) {
    edit({ book: i, ...(!count && !manual ? { saved: full.saved } : {}) });
    setMenu(false);
  }
  function replay() {
    setMenu(false);
    setManual(null);
    change(0);
    setPause(false);
  }
  function openPreview() {
    if (!count) return;
    setMenu(false);
    edit({ open: true });
    requestAnimationFrame(() => back.current?.focus({ preventScroll: true }));
  }
  function goBack() {
    edit({ open: false });
    requestAnimationFrame(() => mainButton.current?.focus({ preventScroll: true }));
  }
  useEffect(() => {
    const io = new IntersectionObserver(([entry]) => show(entry.intersectionRatio >= 0.2), { threshold: 0.2 });
    if (stage.current) io.observe(stage.current);
    return () => io.disconnect();
  }, []);
  useEffect(() => {
    if (!enabled || manual) return;
    const timer = setTimeout(() => change((step + 1) % timeline.length), timeline[step].ms);
    return () => clearTimeout(timer);
  }, [step, manual, enabled]);
  useEffect(() => {
    if (!menu) return;
    const close = (e: globalThis.PointerEvent) => {
      if (!popup.current?.contains(e.target as Node)) setMenu(false);
    };
    document.addEventListener('pointerdown', close);
    return () => document.removeEventListener('pointerdown', close);
  }, [menu]);
  const leader = quotes.indexOf(best);
  const rival = active !== best ? book : quotes.indexOf([...quotes].sort((a, b) => b - a)[1]);
  const delta = money(amount * (best - quotes[rival]));
  const title = count > 1 ? count + '-leg parlay' : count ? 'Single pick' : 'Watchlist';

  return (
    <section
      id="watchlist"
      aria-labelledby="watchlist-heading"
      className="wp-watch"
      ref={stage}
      style={theme(chosen)}
      data-still={!enabled}
      data-view={open ? 'book' : 'wp'}
      data-end={enabled && !!exit}
      onKeyDown={(e) => {
        if (e.key === 'Escape') {
          if (open) goBack();
          else if (menu) setMenu(false);
        }
      }}
    >
      <div className="banner">
        <div className="friend left">
          <Mascot agent={LINE_HAWK} enabled={enabled} bounce={saved[0] ? 3 : 0} crown />
        </div>
        <h2 id="watchlist-heading">Find the best lines.</h2>
        <p>Place your bet in your favorite sportsbook app.</p>
        <div className="friend right">
          <Mascot agent={PARLAY_PETE} enabled={enabled} bounce={saved[2] ? 3 : 0} />
        </div>
      </div>
      <div className="stage">
        <div
          className="wp"
          aria-hidden={open}
          {...(open ? { inert: '' } : {})}
          onFocus={(e) => {
            if (!manual && !e.target.matches('.control') && e.target.matches(':focus-visible')) edit({});
          }}
        >
          <header>
            <div className="list-heading">
              <Zap size={20} fill="currentColor" />
              Watchlist<span key={count}>{count}</span>
            </div>
            <div className="key">
              <i />
              Best line
            </div>
            {!paused && (
              <button
                className="control"
                aria-label={manual ? 'Replay demo' : pause ? 'Play demo' : 'Pause demo'}
                onClick={() => (manual ? replay() : setPause(!pause))}
              >
                {manual ? <RotateCcw /> : pause ? <Play /> : <Pause />}
              </button>
            )}
          </header>
          <div className="board">
            <div className="comparison labels">
              <div className="guide">
                {count === 3 ? (
                  <>
                    <Check />3 picks saved
                  </>
                ) : (
                  <>
                    <ArrowLeft />
                    Swipe left to save
                  </>
                )}
              </div>
              {bookList.map((b, i) => (
                <button
                  className="book-tab"
                  key={b.id}
                  aria-pressed={book === i}
                  aria-label={'Choose ' + b.name + (i === 0 ? ', favorite' : '')}
                  onClick={() => choose(i)}
                  style={theme(b)}
                >
                  <Logo book={b} />
                  <span>{b.name}</span>
                  {!i && <Star className="favorite" fill="#ffcd64" />}
                </button>
              ))}
            </div>
            {legs.map((pick, i) => (
              <div className="comparison game" key={pick.title} data-saved={!!saved[i]}>
                <SwipeRow
                  i={i}
                  pick={pick}
                  enabled={enabled}
                  add={save}
                  edit={edit}
                  active={target === i}
                  slide={target === i && slide}
                  saved={saved[i]}
                />
                {bookList.map((b, j) => (
                  <button
                    key={b.id}
                    className="quote"
                    onClick={() => choose(j)}
                    data-book={j === book}
                    data-best={decimals[j][i] === top[i]}
                    aria-label={
                      b.name +
                      ' ' +
                      pick.title +
                      ' ' +
                      price(decimals[j][i]) +
                      (decimals[j][i] === top[i] ? ', best line' : '')
                    }
                  >
                    <b>{price(decimals[j][i])}</b>
                  </button>
                ))}
              </div>
            ))}
            <div className="comparison total">
              <div className="summary">
                <strong>{title}</strong>
                <small>{count > 1 ? 'Est. combined odds' : count ? 'Estimated odds' : 'Select your picks'}</small>
              </div>
              {bookList.map((b, j) => (
                <button
                  key={b.id}
                  className="quote"
                  data-book={j === book}
                  onClick={() => choose(j)}
                  data-best={!!count && quotes[j] === best}
                  aria-label={b.name + (count ? ' ' + price(quotes[j]) : '')}
                >
                  {count ? (
                    <>
                      <b key={quotes[j]}>{price(quotes[j])}</b>
                      {quotes[j] === best && <small>Best</small>}
                    </>
                  ) : (
                    <span>—</span>
                  )}
                </button>
              ))}
            </div>
          </div>
          <div className="tools">
            <div className="stake">
              <div className="labels2">
                <label htmlFor="watch-wager">Wager</label>
                <span>Est. to win</span>
              </div>
              <div className="totals">
                <strong>{money(amount)}</strong>
                <b>{count ? profit : '—'}</b>
              </div>
              <div
                className="slider"
                data-adjust={!!adjust}
                style={{ '--pos': (100 * stop) / (stops.length - 1) + '%' } as CSSProperties}
              >
                <div className="track">
                  <span />
                  <i />
                </div>
                <input
                  type="range"
                  min={0}
                  max={stops.length - 1}
                  step="1"
                  id="watch-wager"
                  value={stop}
                  aria-valuetext={money(amount)}
                  onPointerDown={() => edit({})}
                  onChange={(e) => edit({ stop: Number(e.target.value) })}
                />
              </div>
            </div>
            <div className="books" ref={popup}>
              <div className="action" data-press={!!press}>
                <button
                  className="open"
                  ref={mainButton}
                  onClick={openPreview}
                  aria-disabled={!count}
                  aria-label={'Preview opening ' + chosen.name}
                >
                  <Logo book={chosen} />
                  <span>
                    <strong>Open in {chosen.name}</strong>
                    <small>
                      {count
                        ? count + ' of ' + count + (count === 1 ? ' pick' : ' picks') + ' available'
                        : 'Save a pick to start'}
                    </small>
                  </span>
                  <ArrowUpRight />
                  {press && <i className="touch" />}
                </button>
                <button
                  className="choose"
                  aria-label="Change sportsbook"
                  aria-expanded={menu}
                  onClick={() => {
                    edit({});
                    setMenu(!menu);
                  }}
                >
                  <ChevronDown />
                </button>
              </div>
              {menu && (
                <div className="menu">
                  {bookList.map((b, j) => (
                    <button
                      key={j}
                      onClick={() => {
                        choose(j);
                        mainButton.current.focus({ preventScroll: true });
                      }}
                      aria-pressed={book === j}
                    >
                      <Logo book={b} />
                      {b.name}
                      <span>{count ? price(quotes[j]) : ''}</span>
                      {book === j && <Check />}
                    </button>
                  ))}
                </div>
              )}
            </div>
          </div>
          <div className="hint">
            {count === 3 ? (
              <>
                <Logo book={bookList[leader]} />
                <span>
                  <b>{bookList[leader].name}</b> pays <b>{delta} more</b> than {bookList[rival].name} on this
                  parlay.
                </span>
              </>
            ) : (
              <>Tap a sportsbook to see what it pays.</>
            )}
          </div>
        </div>
        {open && (
          <div className="handoff">
            <div className="handoff-copy">
              <div className="pass">
                <div className="pass-head">
                  <Mascot agent={LINE_HAWK} enabled={enabled} crown />
                </div>
                <div className="rail">
                  {[0, 1, 2].map((i) => (
                    <i key={i} />
                  ))}
                </div>
                <Logo book={chosen} />
              </div>
              <h3>Place your bet in the {chosen.name} app.</h3>
              <p>Your picks are in the bet slip. Enter your wager and review the final odds before you confirm.</p>
            </div>
            <div className="slip">
              <div className="slip-head">
                <Logo book={chosen} />
                <b>{chosen.name}</b>
                <span>Bet slip</span>
              </div>
              <div className="slip-top">
                <strong>{title}</strong>
                <b>{price(active)}</b>
              </div>
              {legs.map(
                (pick, i) =>
                  saved[i] && (
                    <div className="leg" key={i} style={{ '--n': i } as CSSProperties}>
                      <FeedRow
                        picked={false}
                        animated={false}
                        pick={{ ...pick, odds: price(decimals[book][i]) }}
                      />
                    </div>
                  ),
              )}
              <div className="slip-footer">
                <span>
                  <small>Sample wager</small>
                  <b>{money(amount)}</b>
                </span>
                <span>
                  <small>Est. to win</small>
                  <b>{profit}</b>
                </span>
              </div>
            </div>
            <button className="back" ref={back} onClick={goBack}>
              <ArrowLeft />
              Back to Watchlist
            </button>
          </div>
        )}
      </div>
    </section>
  );
}
