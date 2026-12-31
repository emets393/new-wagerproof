import hawkSvg from './LineHawk.svg?raw';
import { livePose, headPaths } from './agentHeadGeometry';
import { expressions } from './agentExpressions';
import { parseOdds, formatMoney, formatAmerican } from '@/lib/parlay-math.js';
import { useCallback, useEffect, useLayoutEffect, useRef, useState, type CSSProperties } from 'react';
import { AgentHead } from './AgentHead';
import { FEED, FEED_STOPS, HAWK_LINES, LINE_HAWK } from './FeedData';
import { FeedRow } from './FeedRow';
import './Feed.css';

/** Seconds from one picked row to the next. */
const STEP = 2.45;
const CYCLE = FEED_STOPS.length;
/** Points within a step: the row arrives, is taken, leaves the feed, lands in the pile. */
const TAKE = 0.46,
  LEAVE = 0.62,
  LAND = 0.84;
const BUILD = STEP * CYCLE,
  LOOP = BUILD + 4.65;
const STAKE = 100;
// Settle the three legs individually before celebrating the whole ticket.
const WIN_TIMES = [0.24, 0.84, 1.42, 2.14];

const PICKS = FEED_STOPS.map((index) => FEED[index]);
const PERCHES = PICKS.slice(1).map((pick) => pick.agents![0]);
const PRICES = Array.from({ length: CYCLE + 1 }, (_, count) => {
  if (!count) return { price: '—', profit: '—' };
  const decimal = PICKS.slice(0, count).reduce(
    (total, leg) => total * parseOdds(leg.odds, 'american').decimal,
    1,
  );
  return { price: formatAmerican(decimal).replace('-', '−'), profit: formatMoney(STAKE * (decimal - 1)) };
});

/** Use the same face, projected glasses and celebration as the setup demo. */
function mountHawk(host: HTMLElement) {
  const root = host.shadowRoot ?? host.attachShadow({ mode: 'open' });
  root.innerHTML = '<style>svg{display:block;overflow:visible;width:100%;height:100%}</style>' + hawkSvg;
  const head = root.querySelector('#head')!;
  const eyes = root.querySelector('#eyes')!;
  const { study, celebrate } = expressions(root);
  return (t: number, celebrationAge: number) => {
    const pose = livePose('gaze', t + 1, 8);
    pose.yaw *= -0.84;
    pose.roll *= -1;
    pose.pitch += 7;
    pose.y += 1.7 * Math.sin(2.8 * t);
    const won = celebrationAge >= 0;
    celebrate(pose, won ? 18.01 + celebrationAge : 0, window.innerWidth <= 650);
    const face = headPaths(LINE_HAWK.spriteIndex, pose);
    head.setAttribute('d', face.body);
    eyes.setAttribute('d', face.eyes);
    study(pose, won ? 16.46 + celebrationAge : 10.7 + (t % 5.6));
  };
}

const mod = (value: number, size: number) => ((value % size) + size) % size;
const smooth = (value: number) => {
  const x = Math.min(1, Math.max(0, value));
  return x * x * (3 - 2 * x);
};
/** The feed never ends: rows count up forever and the fixtures repeat under them. */
const stopRow = (step: number) => Math.floor(step / CYCLE) * FEED.length + FEED_STOPS[mod(step, CYCLE)];
const agentAt = (step: number) => FEED[FEED_STOPS[mod(step, CYCLE)]].agents![0];

export default function Feed({ paused }: { paused: boolean }) {
  const stage = useRef<HTMLDivElement>(null);
  const river = useRef<HTMLDivElement>(null);
  const rows = useRef<HTMLDivElement>(null);
  const hawk = useRef<HTMLDivElement>(null);
  const drawHawk = useRef<ReturnType<typeof mountHawk>>();
  const tray = useRef<HTMLOListElement>(null);
  const perches = useRef<Array<HTMLDivElement | null>>([]);
  const time = useRef(paused ? BUILD : STEP * 0.87);
  const box = useRef({
    row: 84,
    eye: 300,
    docks: [] as Array<{ x: number; y: number }>,
    perches: [] as number[],
  });
  const [{ step, phase, count, wins, clearing }, setBeat] = useState({
    step: 0,
    phase: 2,
    count: 1,
    wins: 0,
    clearing: false,
  });

  // Per-frame motion goes straight to the DOM. React only renders when a row changes hands.
  const draw = useCallback(() => {
    const now = time.current / STEP,
      lap = Math.floor(time.current / LOOP),
      elapsed = time.current % LOOP;
    const cursor = Math.min(CYCLE - 1e-6, elapsed / STEP);
    const at = lap * CYCLE + Math.floor(cursor),
      u = cursor % 1;
    const next = u < TAKE ? 0 : u < LEAVE ? 1 : 2;
    const landed = Math.floor(cursor) + (u >= LAND ? 1 : 0);
    const seals = WIN_TIMES.filter((delay) => elapsed >= BUILD + delay).length;
    drawHawk.current?.(time.current, elapsed - BUILD - WIN_TIMES[CYCLE]);
    const reset = elapsed >= LOOP - 0.61;
    setBeat((old) =>
      old.step === at &&
      old.phase === next &&
      old.count === landed &&
      old.wins === seals &&
      old.clearing === reset
        ? old
        : { step: at, phase: next, count: landed, wins: seals, clearing: reset },
    );
    const { row, eye, docks } = box.current;
    const from = stopRow(at - 1),
      to = stopRow(at);
    // A little drift is left for the hold, so the feed never freezes.
    const top = eye - (from + (to - from) * (0.08 * u + 0.92 * smooth(u / TAKE)) + 0.5) * row;
    if (rows.current) rows.current.style.transform = `translate3d(0,${top}px,0)`;

    const stop = at % CYCLE;
    const owner = agentAt(at).id;
    const lean = smooth((u - TAKE + 0.14) / 0.14) - smooth((u - LAND) / 0.12);
    const carry = smooth((u - LEAVE) / (LAND - LEAVE));
    PICKS.forEach((_, index) => {
      const card = tray.current?.children[index]?.firstElementChild as HTMLElement | null;
      const dock = docks[index];
      if (!card || !dock) return;
      let opacity = 1,
        x = 0,
        y = 0,
        turn = 0;
      if (stop < index || (stop === index && u < LEAVE)) opacity = 0;
      else if (stop === index && u < LAND) {
        x = dock.x * (1 - carry);
        y = (top + (to + 0.5) * row - dock.y) * (1 - carry);
        turn = -3 * Math.sin(Math.PI * carry);
        opacity = smooth(carry / 0.15);
      }
      if (reset) {
        const out = smooth((elapsed - LOOP + 0.61 - index * 0.06) / 0.38);
        opacity = 1 - out;
        y = -10 * out;
        x = -18 * out;
      }
      card.style.opacity = `${opacity}`;
      card.style.transform = `translate3d(${x}px,${y}px,0) rotate(${turn}deg)`;
    });

    if (hawk.current) {
      const pull = owner === LINE_HAWK.id ? lean : 0;
      const look = owner === LINE_HAWK.id ? Math.sin(Math.PI * carry) : 0;
      hawk.current.style.transform = `translate3d(${10 * pull - 19 * look}px,${6 * look}px,0) rotate(${4 * pull - 8 * look}deg)`;
    }
    PERCHES.forEach((agent, index) => {
      const perch = perches.current[index];
      const home = box.current.perches[index];
      if (!perch || home === undefined) return;
      const bob = Math.sin(now * 6.8 + index * 2.8);
      const reach = agent.id === owner ? smooth((u - 0.12) / 0.3) - smooth((u - 0.86) / 0.14) : 0;
      perch.style.transform = `translate3d(${-3 * reach + 2 * bob}px,${(eye - home) * reach + (1 - reach) * bob * 7}px,0) rotate(${-7 * reach + 4 * bob}deg) scale(${1 + 0.09 * reach})`;
    });
  }, []);

  useLayoutEffect(() => {
    drawHawk.current = mountHawk(hawk.current!);
    const measure = () => {
      if (!river.current || !hawk.current || !tray.current || !rows.current) return;
      // Only untransformed boxes are measured, so this is safe mid-flight.
      const feed = river.current.getBoundingClientRect();
      const left = rows.current.parentElement!.getBoundingClientRect().left;
      const middle = (element: Element) => {
        const rect = element.getBoundingClientRect();
        return rect.top + rect.height / 2 - feed.top;
      };
      const docks = [...tray.current.children].map((dock) => dock.getBoundingClientRect());
      const hawkEye = middle(hawk.current.parentElement!);
      box.current = {
        row: rows.current.firstElementChild.getBoundingClientRect().height,
        // Beside the feed he reads it at his own eye level. On phones he sits above it.
        eye: hawkEye > 0 ? hawkEye : feed.height * 0.5,
        docks: docks.map((dock) => ({ x: left - dock.left, y: dock.top - feed.top + dock.height / 2 })),
        perches: perches.current.map((perch) => (perch ? middle(perch.parentElement!) : 0)),
      };
      draw();
    };
    measure();
    const watcher = new ResizeObserver(measure);
    if (stage.current) watcher.observe(stage.current);
    return () => watcher.disconnect();
  }, [draw]);

  useEffect(() => {
    if (paused || !stage.current) return;
    let frame = 0,
      last = 0;
    const tick = (now: number) => {
      // A returning tab picks up where it left off instead of jumping ahead.
      if (last) time.current += Math.min(0.05, (now - last) / 1000);
      last = now;
      draw();
      frame = requestAnimationFrame(tick);
    };
    const watcher = new IntersectionObserver(([entry]) => {
      cancelAnimationFrame(frame);
      last = 0;
      if (entry.isIntersecting) frame = requestAnimationFrame(tick);
    });
    watcher.observe(stage.current);
    return () => {
      watcher.disconnect();
      cancelAnimationFrame(frame);
    };
  }, [paused, draw]);

  const stop = step % CYCLE;
  const speaker = agentAt(step);
  const settled = wins === WIN_TIMES.length;
  const { price, profit } = PRICES[count];
  const summary = count === 0 ? 'Parlay' : count === 1 ? 'Single' : count + '-leg parlay';
  const line = settled ? 'All three hit!' : wins ? wins + ' of ' + CYCLE + ' picks won.' : HAWK_LINES[stop];
  const first = stopRow(step - 1) - 7;
  const visible = Array.from({ length: stopRow(step) + 9 - first }, (_, index) => first + index);

  return (
    <section
      id="picks"
      className="feed-section"
      data-still={paused}
      data-won={settled}
      data-clear={clearing}
      aria-labelledby="feed-heading"
    >
      <div className="feed-stage" ref={stage}>
        <div className="feed-own">
          <h2 id="feed-heading">
            Create a team
            <br />
            to find the winners.
          </h2>
          <div className="feed-hawk" aria-hidden>
            <div className="feed-hawk-body" ref={hawk}></div>
            <div key={step} className="feed-says">
              <b>Line Hawk</b>
              {line}
            </div>
          </div>
          <div className="feed-slip" data-count={count}>
            <div className="feed-ticket-meta">
              <svg viewBox="0 0 24 24" aria-hidden="true">
                <path d="M3 5Q3 4 4 4H20Q21 4 21 5V9a3 3 0 0 0 0 6V19Q21 20 20 20H4Q3 20 3 19V15a3 3 0 0 0 0-6Z" />
                <path strokeDasharray="2 3" d="M15 4v16" />
              </svg>
              <span>Bet slip</span>
              <span className="feed-kind">{summary}</span>
              <b key={price}>{price}</b>
            </div>
            <ol className="feed-tray" ref={tray} aria-label="Your team’s sample parlay">
              {PICKS.map((pick, index) => {
                const agent = pick.agents![0],
                  sealed = wins > index;
                return (
                  <li key={pick.title} data-leg={index + 1} data-sealed={sealed} aria-hidden={count <= index}>
                    <div className="feed-card" data-active={agent === speaker}>
                      <FeedRow pick={pick} picked lit animated={!paused} />
                      {sealed && (
                        <strong className="feed-stamp">
                          <svg viewBox="0 0 16 16">
                            <path d="m2 8 4 4 8-9" />
                          </svg>
                          WON
                        </strong>
                      )}
                    </div>
                    {index >= count && !(index === stop && phase === 2) && (
                      <span className="feed-waiting" aria-hidden>
                        <span />
                        <i />
                        <i />
                        <i />
                      </span>
                    )}
                  </li>
                );
              })}
            </ol>
            <div className="feed-ticket" data-count={count}>
              <div className="feed-payout">
                <div className="feed-stake">
                  <span>Wager</span>
                  <strong>${STAKE.toFixed(2)}</strong>
                </div>
                {settled && <strong className="feed-bigwon">WON</strong>}
                <div className="feed-profit">
                  <span>{settled ? 'Profit' : 'To win'}</span>
                  <b key={profit}>{profit}</b>
                </div>
              </div>
              {settled && !paused && (
                <div className="feed-burst" aria-hidden>
                  {Array.from({ length: 30 }, (_, i) => (
                    <i
                      key={i}
                      style={
                        {
                          '--x': Math.cos(i * 2.4) * (55 + i * 3) + 'px',
                          '--y': -120 - (i % 7) * 24 + 'px',
                          '--delay': (i % 5) * 45 + 'ms',
                          '--tilt': i * 51 + 'deg',
                          '--c': ['#ffe495', '#57ef93', '#80bcff', '#ffffff'][i % 4],
                        } as CSSProperties
                      }
                    />
                  ))}
                </div>
              )}
            </div>
          </div>
        </div>
        <div className="feed-river" ref={river} aria-hidden>
          <div className="feed-column">
            <div className="feed-rows" ref={rows}>
              {visible.map((row) => {
                const pick = FEED[mod(row, FEED.length)];
                const rowStop = FEED_STOPS.indexOf(mod(row, FEED.length));
                const rowStep = Math.floor(row / FEED.length) * CYCLE + rowStop;
                const current = rowStop >= 0 && rowStep === step;
                const picked = rowStop >= 0 && (rowStep < step || (current && phase > 0));

                const passed = !picked && row < stopRow(phase ? step : step - 1);
                return (
                  <div
                    key={row}
                    className={`feed-slot${passed ? ' is-passed' : ''}`}
                    style={{ '--row': row } as CSSProperties}
                  >
                    <FeedRow
                      pick={pick}
                      picked={picked}
                      lit={current && phase > 0 && !wins}
                      animated={!paused}
                    />
                  </div>
                );
              })}
            </div>
          </div>
        </div>

        {PERCHES.map((agent, index) => (
          <div key={agent.id} className={`feed-perch is-${index ? 'low' : 'high'}`} aria-hidden>
            <div
              ref={(node) => {
                perches.current[index] = node;
              }}
            >
              <AgentHead
                agentId={agent.id}
                spriteIndex={agent.spriteIndex}
                color={agent.color}
                size={104}
                pose="gaze"
                animated={!paused}
                reaction={Math.floor(step / CYCLE) * 3 + (settled ? 2 : count > index + 1 ? 1 : 0)}
              />
            </div>
          </div>
        ))}
      </div>
    </section>
  );
}
