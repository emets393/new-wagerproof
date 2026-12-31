import { useMemo, useState } from 'react';
import { cn } from '@/lib/utils';
import { SPORTS, type Sport } from '@/types/agent';
import { AgentMedals } from './AgentMedals';
import type { AgentHistoryItem } from './AgentPicksSection';
import { signedUnits, ticketView } from './ticketFormat';

type Span = 'week' | 'month' | 'all';
const SPANS: Array<{ value: Span; label: string; days: number }> = [
  { value: 'week', label: '7 days', days: 7 }, { value: 'month', label: '30 days', days: 30 }, { value: 'all', label: 'All time', days: Infinity },
];
const MARKETS: Array<[string, string]> = [['spread', 'Spread'], ['moneyline', 'Moneyline'], ['total', 'Total'], ['prop', 'Player prop'], ['parlay', 'Parlay']];

interface Settled { id: string; date: string; sport: string; market: string; result: string; net: number; units: number }

export function settledTickets(items: AgentHistoryItem[]): Settled[] {
  return items.flatMap((item) => {
    const view = ticketView(item);
    if (view.net === null) return [];
    const legs = item.kind === 'parlay' ? new Set(item.parlay.legs.map((leg) => leg.sport)) : null;
    return [{
      id: view.id, date: view.date, result: view.result, net: view.net, units: view.units, at: item.createdAt,
      // A parlay across leagues belongs to none of them.
      sport: item.kind === 'pick' ? item.pick.sport : legs!.size > 1 ? 'multi' : item.parlay.sport,
      market: item.kind === 'pick' ? item.pick.bet_type : 'parlay',
    }];
  }).sort((a, b) => a.date.localeCompare(b.date) || a.at.localeCompare(b.at) || a.id.localeCompare(b.id));
}

function tally(rows: Settled[]) {
  const count = (result: string) => rows.filter((row) => row.result === result).length;
  const [wins, losses, pushes] = [count('won'), count('lost'), count('push')];
  return {
    record: `${wins}–${losses}${pushes ? `–${pushes}` : ''}`,
    share: wins + losses ? wins / (wins + losses) : null,
    net: rows.reduce((sum, row) => sum + row.net, 0),
    risked: rows.reduce((sum, row) => sum + row.units, 0),
  };
}

const tone = (net: number) => (Math.abs(net) < 0.005 ? undefined : net > 0 ? 'wps-green' : 'wps-red');
const dayText = (date: string) => new Date(`${date}T12:00:00`).toLocaleDateString('en-US', { month: 'short', day: 'numeric' });

/** Running units with a finger or mouse scrub. */
function UnitsCurve({ rows, title }: { rows: Settled[]; title: string }) {
  const [cursor, setCursor] = useState<number | null>(null);
  const values = useMemo(() => rows.reduce<number[]>((sums, row) => [...sums, sums[sums.length - 1] + row.net], [0]), [rows]);
  const total = tally(rows);
  const last = values.length - 1;
  const x = Math.min(cursor ?? last, last);
  const [low, high] = [Math.min(...values), Math.max(...values)];
  const room = Math.max((high - low) * 0.08, 0.5);
  const at = (index: number) => [(index / last) * 100, ((high + room - values[index]) / (high - low + 2 * room)) * 100];
  const line = values.map((_, index) => `${index ? 'L' : 'M'}${at(index).map((n) => n.toFixed(2)).join(' ')}`).join('');
  const zero = ((high + room) / (high - low + 2 * room)) * 100;
  const color = Math.abs(total.net) < 0.005 ? 'var(--wps-dim)' : total.net > 0 ? 'var(--wps-green)' : 'var(--wps-red)';
  const scrub = (event: React.PointerEvent<HTMLDivElement>) => {
    const box = event.currentTarget.getBoundingClientRect();
    setCursor(Math.round(Math.min(1, Math.max(0, (event.clientX - box.left) / box.width)) * last));
  };
  const [dotX, dotY] = at(x);
  return (
    <div>
      <p className="wps-dim wps-small">{cursor === null ? title : x === 0 ? 'Start' : `${dayText(rows[x - 1].date)} · ${x} of ${last}`}</p>
      <div className="wps-line" style={{ alignItems: 'baseline' }}>
        <strong className={cn('wps-num', tone(values[x]))} style={{ fontSize: 28, fontWeight: 600 }}>{signedUnits(values[x])}</strong>
        <span className="wps-num wps-small" style={{ fontWeight: 500 }}>{total.record}{total.share !== null && ` · ${(total.share * 100).toFixed(1)}% wins`}</span>
      </div>
      <div
        className="wps-curve" role="img" aria-label={`${title}: ${signedUnits(total.net)} over ${last} graded picks`}
        onPointerMove={scrub} onPointerDown={scrub} onPointerLeave={() => setCursor(null)} onPointerUp={(event) => { if (event.pointerType !== 'mouse') setCursor(null); }}
      >
        <svg viewBox="0 0 100 100" preserveAspectRatio="none" aria-hidden>
          <path d={`${line}L100 ${zero}L0 ${zero}Z`} fill={color} opacity={0.14} />
          <line x1="0" x2="100" y1={zero} y2={zero} stroke="var(--wps-dim)" strokeDasharray="3 4" opacity={0.5} vectorEffect="non-scaling-stroke" />
          <path d={line} fill="none" stroke={color} strokeWidth={2.3} strokeLinejoin="round" vectorEffect="non-scaling-stroke" />
        </svg>
        {cursor !== null && <i className="wps-curve-rule" style={{ left: `${dotX}%` }} />}
        <i className="wps-curve-dot" style={{ left: `${dotX}%`, top: `${dotY}%`, background: color }} />
      </div>
      <p className="wps-line wps-dim wps-num" style={{ fontSize: 12 }}><span>{dayText(rows[0].date)}</span><span>{last} graded</span><span>{dayText(rows[rows.length - 1].date)}</span></p>
    </div>
  );
}

function Measure({ title, rows }: { title: string; rows: Settled[] }) {
  const total = tally(rows);
  return (
    <>
      <span>{title}</span>
      <i aria-hidden className={total.share === null ? 'is-empty' : undefined}><b style={{ width: `${(total.share ?? 0) * 100}%` }} /></i>
      <span className="wps-dim">{total.record}</span>
      <span className={tone(total.net)}>{signedUnits(total.net)}</span>
    </>
  );
}

/** The best winning streak and the best seven days in the record. */
export function bestRuns(rows: Settled[]) {
  let streak: Settled[] = [];
  let bestStreak: Settled[] = [];
  let bestWeek: Settled[] = [];
  let weekNet = 0;
  rows.forEach((row, index) => {
    if (row.result === 'won') streak = [...streak, row];
    else if (row.result === 'lost') streak = [];
    if (streak.length > bestStreak.length) bestStreak = streak;
    const start = new Date(Date.parse(`${row.date}T12:00:00Z`) - 6 * 86_400_000).toISOString().slice(0, 10);
    const week = rows.slice(0, index + 1).filter((other) => other.date >= start);
    const net = tally(week).net;
    if (net > weekNet) { weekNet = net; bestWeek = week; }
  });
  return { streak: bestStreak.length >= 3 ? bestStreak : [], week: bestWeek.length >= 3 ? bestWeek : [] };
}

/** The Performance tab: units over time, medals, best runs, then splits by league and market. */
export function AgentResults({ agentId, items, preferredSports }: { agentId: string; items: AgentHistoryItem[]; preferredSports: Sport[] }) {
  const [chosen, setChosen] = useState<Span | null>(null);
  const [sport, setSport] = useState<string | null>(null);
  const settled = useMemo(() => settledTickets(items), [items]);
  const inSpan = (days: number) => {
    if (days === Infinity) return settled;
    const start = new Intl.DateTimeFormat('en-CA', { timeZone: 'America/New_York' }).format(new Date(Date.now() - (days - 1) * 86_400_000));
    return settled.filter((row) => row.date >= start);
  };
  const ofSport = sport ? settled.filter((row) => row.sport === sport) : settled;
  const runs = useMemo(() => bestRuns(ofSport), [settled, sport]); // eslint-disable-line react-hooks/exhaustive-deps
  if (!settled.length) {
    return (
      <>
        <div className="wps-empty"><strong>No results yet</strong><p>This chart starts with the first graded pick.</p></div>
        <AgentMedals agentId={agentId} />
      </>
    );
  }
  // Open on the shortest range that has something to show.
  const span = SPANS.find((option) => option.value === chosen) ?? SPANS.find((option) => inSpan(option.days).length) ?? SPANS[2];
  const ranged = inSpan(span.days);
  const leagues = [...preferredSports, ...SPORTS.filter((value) => !preferredSports.includes(value)), 'multi'].filter((value) => ranged.some((row) => row.sport === value));
  const selected = sport && leagues.includes(sport as Sport) ? sport : null;
  const shown = selected ? ranged.filter((row) => row.sport === selected) : ranged;
  const scope = selected ? ` · ${selected.toUpperCase()}` : '';
  const total = tally(shown);
  const roi = total.risked ? (total.net / total.risked) * 100 : null;
  return (
    <>
      <div className="wps-segment" role="group" aria-label="Range" style={{ margin: '16px 0 18px' }}>
        {SPANS.map((option) => <button key={option.value} type="button" aria-pressed={span.value === option.value} onClick={() => setChosen(option.value)}>{option.label}</button>)}
      </div>
      {!ranged.length ? <p className="wps-dim" style={{ padding: '56px 0', textAlign: 'center' }}>No results in the last {span.label}</p>
        : <UnitsCurve key={`${span.value}${scope}`} rows={shown} title={`Net units${scope}`} />}
      <AgentMedals agentId={agentId} />
      {(runs.streak.length > 0 || runs.week.length > 0) && (
        <section className="wps-block">
          <h3 className="wps-h2">Best runs</h3>
          <p className="wps-dim wps-small" style={{ marginTop: 3 }}>Graded history · {selected ? selected.toUpperCase() : 'All sports'}</p>
          {[{ rows: runs.week, title: 'Best 7 days' }, { rows: runs.streak, title: `${runs.streak.filter((row) => row.result === 'won').length} wins in a row` }].filter((run) => run.rows.length).map((run) => {
            const result = tally(run.rows);
            return (
              <div key={run.title} className="wps-line wps-splitrow">
                <span><strong>{run.title}</strong><br /><small className="wps-dim">{dayText(run.rows[0].date)} – {dayText(run.rows[run.rows.length - 1].date)}</small></span>
                <span className="wps-num" style={{ textAlign: 'right' }}><span className={tone(result.net)}>{signedUnits(result.net)}</span><br /><small className="wps-dim">{result.record}</small></span>
              </div>
            );
          })}
        </section>
      )}
      {ranged.length > 0 && (
        <>
          <section className="wps-block">
            <div className="wps-line"><h3 className="wps-h2">By sport</h3><span className="wps-dim wps-small">Record · Net</span></div>
            {leagues.map((league) => (
              <button key={league} type="button" className={cn('wps-measure', selected === league && 'is-on')} aria-pressed={selected === league} disabled={league === 'multi'} onClick={() => setSport(selected === league ? null : league)}>
                <Measure title={league === 'multi' ? 'Multi-sport' : league.toUpperCase()} rows={ranged.filter((row) => row.sport === league)} />
              </button>
            ))}
          </section>
          <section className="wps-block">
            <h3 className="wps-h2">By market{scope}</h3>
            {MARKETS.filter(([market]) => shown.some((row) => row.market === market)).map(([market, label]) => (
              <div key={market} className="wps-measure"><Measure title={label} rows={shown.filter((row) => row.market === market)} /></div>
            ))}
          </section>
          <section className="wps-block">
            <h3 className="wps-h2">Returns{scope}</h3>
            <p className="wps-line"><span className="wps-dim">Return on investment</span><strong className={cn('wps-num', tone(total.net))}>{roi === null ? '—' : `${roi < 0 ? '−' : '+'}${Math.abs(roi).toFixed(1)}%`}</strong></p>
            <p className="wps-line"><span className="wps-dim">Units risked</span><strong className="wps-num">{total.risked.toFixed(2)}u</strong></p>
          </section>
        </>
      )}
    </>
  );
}
