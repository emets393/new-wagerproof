import { useEffect, useId, useRef, useState, type CSSProperties } from 'react';
import { ChevronLeft, ChevronRight, Pause, Play, RotateCcw } from 'lucide-react';
import { TicketSportIcon } from '@/components/agents/TicketSportIcon';
import { FEED, LINE_HAWK } from './FeedData';
import { FeedRow } from './FeedRow';
import { LeaderboardFace } from './LeaderboardFace';
import { NEW_PICKS, standings, type RankedAgent } from './LeaderboardData';
import './Leaderboard.css';

// Nine grades, a short wait for the rows to settle, the celebration, then a reset.
const DELAYS = [...Array<number>(NEW_PICKS).fill(560), 360, 2240, 360];
const CROWN = NEW_PICKS + 1;
const snapshots = Array.from({ length: NEW_PICKS + 1 }, (_, graded) => standings(graded));

/** Smooth the line without introducing peaks between actual results. */
function curve(values: number[], low: number, high: number) {
  const y = values.map((value) => (100 * (high - value)) / (high - low));
  const dx = 100 / (y.length - 1);
  const slopes = y.map((v, i) => {
    if (i === 0) return y[1] - v;
    if (i === y.length - 1) return v - y[i - 1];
    const before = v - y[i - 1],
      after = y[i + 1] - v;
    return before * after > 0 ? (2 * before * after) / (before + after) : 0;
  });
  let path = 'M0 ' + y[0];
  for (let i = 1; i < y.length; i++) {
    const x = i * dx;
    path += ` C${x - (2 * dx) / 3} ${y[i - 1] + slopes[i - 1] / 3} ${x - dx / 3} ${y[i] - slopes[i] / 3} ${x} ${y[i]}`;
  }
  return path;
}

function Sparkline({ agent }: { agent: RankedAgent }) {
  const units = agent.series.slice(0, agent.count + 1).map((score) => score.net);
  return (
    <svg viewBox="0 0 100 100" preserveAspectRatio="none" className="lbs-spark" aria-hidden>
      <path
        d={curve(units, Math.min(...units) - 100, Math.max(...units) + 100)}
        stroke={agent.color}
        fill="none"
        vectorEffect="non-scaling-stroke"
        strokeWidth="1.9"
        strokeLinecap="round"
      />
    </svg>
  );
}

function Performance({ agent }: { agent: RankedAgent }) {
  const fill = useId();
  const values = agent.series.map((score) => score.net);
  const x = (agent.count * 100) / agent.results.length;
  const low = Math.min(-400, Math.min(...values) - 100),
    high = Math.max(1400, Math.max(...values) + 100);
  const y = (value: number) => (100 * (high - value)) / (high - low);
  const path = curve(values, low, high);
  return (
    <div className="lbs-performance">
      <div className="lbs-stats">
        <div>
          <b>{agent.record}</b>
          <small>Record</small>
        </div>
        <div>
          <b key={agent.net} className="lbs-net">
            {agent.units}
          </b>
          <small>Net units</small>
        </div>
        <div>
          <b>{agent.rate}</b>
          <small>Win rate</small>
        </div>
      </div>
      <div
        className="lbs-chart"
        role="img"
        aria-label={`${agent.name}, last 30 days. ${agent.units} across ${agent.count} graded picks.`}
      >
        <div className="lbs-graph">
          {[0, 5, 10].map((n) => (
            <div className="lbs-guide" key={n} data-zero={n === 0} style={{ top: y(n * 100) + '%' }}>
              <span>{n ? '+' + n + 'u' : '0u'}</span>
            </div>
          ))}
          <div className="lbs-mask" style={{ clipPath: `inset(-8% ${100 - x - 0.3}% -5% -1%)` }}>
            <svg viewBox="0 0 100 100" preserveAspectRatio="none" aria-hidden>
              <defs>
                <linearGradient id={fill} x1="0" x2="0" y1="0" y2="1">
                  <stop stopColor="#42efa0" stopOpacity=".32" />
                  <stop offset=".72" stopColor="#35e590" stopOpacity=".095" />
                  <stop offset="1" stopColor="#31d888" stopOpacity="0" />
                </linearGradient>
              </defs>
              <path d={path + ' L100 100H0Z'} fill={`url(#${fill})`} />
              <path
                d={path}
                fill="none"
                stroke="#54ee9e"
                vectorEffect="non-scaling-stroke"
                strokeWidth="2.55"
                strokeLinecap="round"
                strokeLinejoin="round"
              />
            </svg>
          </div>
          <i className="lbs-plot-point" style={{ top: y(agent.net) + '%', left: x + '%' }} />
        </div>
        <div className="lbs-axis">
          <span>30 days ago</span>
          <span>{agent.count} graded picks</span>
          <span>Today</span>
        </div>
      </div>
      <div className="lbs-form">
        <div className="lbs-form-label">Last 10 picks</div>
        <div className="lbs-recent">
          {agent.results.slice(agent.count - 10, agent.count).map((result, i) => {
            const label = result > 0 ? 'Win' : result < 0 ? 'Loss' : 'Push';
            return (
              <span key={agent.count + i} data-result={label} title={label}>
                {label[0]}
              </span>
            );
          })}
        </div>
      </div>
    </div>
  );
}

function Picks({ agent, animated }: { agent: RankedAgent; animated: boolean }) {
  return (
    <div className="lbs-picks">
      {agent.picks.map((id, i) => {
        const pick = FEED[id];
        return (
          <div key={id} className="lbs-pick" style={{ animationDelay: i * 80 + 'ms' }}>
            <FeedRow
              pick={{ ...pick, agents: [agent], confidence: pick.confidence ?? (i === 1 ? 5 : 4) }}
              picked
              animated={animated}
            />
          </div>
        );
      })}
    </div>
  );
}

export default function Leaderboard({ paused }: { paused: boolean }) {
  const [step, setStep] = useState(paused ? CROWN : 0);
  const [selected, select] = useState(LINE_HAWK.id);
  const [picks, setPicks] = useState(false);
  const [mode, setMode] = useState<'auto' | 'paused' | 'manual'>('auto');
  const section = useRef<HTMLElement>(null);
  const [visible, setVisible] = useState(false);

  useEffect(() => {
    const observer = new IntersectionObserver(
      ([entry]) => {
        setVisible(entry.isIntersecting);
      },
      { rootMargin: '-10% 0px' },
    );
    observer.observe(section.current!);
    return () => observer.disconnect();
  }, []);

  const running = !paused && mode === 'auto' && visible;
  useEffect(() => {
    if (!running) return;
    const timer = window.setTimeout(() => setStep((current) => (current + 1) % DELAYS.length), DELAYS[step]);
    return () => window.clearTimeout(timer);
  }, [running, step]);

  const manual = mode === 'manual';
  const animated = visible && !paused && mode !== 'paused';
  const agents = snapshots[Math.min(step, NEW_PICKS)];
  const active = agents.find((agent) => agent.id === selected)!;
  const crowned = active.rank === 1 && (active.id !== LINE_HAWK.id || step >= CROWN || manual);

  function choose(id: string) {
    setMode('manual');
    select(id);
    setPicks(false);
  }

  function togglePlayback() {
    if (manual) {
      select(LINE_HAWK.id);
      setPicks(false);
      setStep(0);
      setMode('auto');
    } else {
      setMode(mode === 'paused' ? 'auto' : 'paused');
    }
  }

  return (
    <section
      id="discover"
      className="lbs"
      aria-labelledby="lbs-heading"
      ref={section}
      style={{ '--hue': active.color } as CSSProperties}
      data-reset={running && step === DELAYS.length - 1}
      data-still={!animated}
    >
      <h2 id="lbs-heading">Follow and copy top winning agents globally.</h2>
      <div className="lbs-split">
        <div className="lbs-board">
          <header>
            <h3>Leaderboard</h3>
            <span>Last 30 days</span>
            {!paused && (
              <button
                type="button"
                className="lbs-play"
                aria-label={
                  manual ? 'Replay leaderboard' : mode === 'paused' ? 'Play leaderboard' : 'Pause leaderboard'
                }
                onClick={togglePlayback}
              >
                {manual ? <RotateCcw /> : mode === 'paused' ? <Play /> : <Pause />}
              </button>
            )}
          </header>
          <div className="lbs-results" role="group" aria-label="Sample agents ranked by net units">
            {agents.map((agent) => {
              const isTop = agent.rank === 1;
              return (
                <button
                  key={agent.id}
                  type="button"
                  className="lbs-row"
                  aria-pressed={agent === active}
                  onClick={() => choose(agent.id)}
                  style={{ '--place': agent.rank - 1, '--tint': agent.color } as CSSProperties}
                >
                  <LeaderboardFace agent={agent} animated={animated} crowned={isTop} />
                  <div className="lbs-who">
                    <b>
                      <em data-place={agent.rank}>#{agent.rank}</em>
                      {agent.name}
                    </b>
                    <span>
                      <span className="lbs-balls" role="img" aria-label={agent.leagues.join(', ').toUpperCase()}>
                        {agent.leagues.map((sport) => (
                          <i key={sport} className={'lbs-' + sport}>
                            <TicketSportIcon sport={sport} />
                          </i>
                        ))}
                      </span>
                      {agent.record}
                    </span>
                  </div>
                  <div className="lbs-numbers">
                    <b>{agent.rate}</b>
                    <span>{agent.units}</span>
                    <Sparkline agent={agent} />
                  </div>
                </button>
              );
            })}
          </div>
        </div>
        <article className="lbs-profile" key={active.id}>
          <div className="lbs-hero">
            <div className="lbs-spot">
              <LeaderboardFace agent={active} crowned={crowned} large animated={animated} />
            </div>
            <div className="lbs-identity">
              <h3>{active.name}</h3>
              <button
                type="button"
                className="lbs-details"
                onClick={() => {
                  setMode('manual');
                  setPicks(!picks);
                }}
              >
                {picks ? (
                  <>
                    <ChevronLeft /> Performance
                  </>
                ) : (
                  <>
                    Today’s picks <ChevronRight />
                  </>
                )}
              </button>
            </div>
          </div>
          {picks ? <Picks agent={active} animated={animated} /> : <Performance agent={active} />}
        </article>
      </div>
    </section>
  );
}
