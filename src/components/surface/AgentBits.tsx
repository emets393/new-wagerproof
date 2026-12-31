import { TicketSportIcon } from '@/components/agents/AgentTicketShell';
import { Popover, PopoverContent, PopoverTrigger } from '@/components/ui/popover';
import type { Sport } from '@/types/agent';
import type { AgentGrade } from '@/utils/agentGrade';

const SPORT_TINTS: Record<Sport, string> = { nfl: '#B57A54', cfb: '#D54F61', nba: '#E88832', ncaab: '#7774DB', mlb: '#508FEC' };

/** Overlapping league badges, tinted the way the native roster tints them. */
export function SportCircles({ sports, size = 22 }: { sports: Sport[]; size?: number }) {
  return (
    <span className="wps-sports" role="img" aria-label={sports.map((sport) => sport.toUpperCase()).join(', ')}>
      {sports.map((sport) => (
        <span key={sport} style={{ width: size, height: size, color: SPORT_TINTS[sport] }}><TicketSportIcon sport={sport} className="h-[58%] w-[58%]" /></span>
      ))}
    </span>
  );
}

const INK: Record<string, string> = { A: 'var(--wps-grade-a)', B: 'var(--wps-grade-b)', C: 'var(--wps-grade-c)', D: 'var(--wps-grade-d)', F: 'var(--wps-grade-f)' };

/** The tilted report-card stamp. Nothing shows until there is a grade. */
export function GradeStamp({ grade, size = 24 }: { grade: AgentGrade | null | undefined; size?: number }) {
  if (!grade) return null;
  return (
    <span className="wps-stamp" role="img" aria-label={`Grade ${grade.letter}`} style={{ '--ink': INK[grade.letter[0]], fontSize: size * 0.6, width: size * 1.24, height: size } as React.CSSProperties}>
      {grade.letter}
    </span>
  );
}

const percent = (value: number) => `${(value * 100).toFixed(1)}%`;

/** The stamp on a profile, which explains its score when pressed. */
export function GradeButton({ grade }: { grade: AgentGrade | null | undefined }) {
  if (!grade) return null;
  const lines = [
    ['Return on units risked', `${grade.roi >= 0 ? '+' : ''}${percent(grade.roi)}`],
    ['Net units', `${grade.net >= 0 ? '+' : ''}${grade.net.toFixed(2)}u`],
    ['Win rate', percent(grade.winRate)],
    ['Needed at its odds', percent(grade.breakEven)],
    ['Wins and losses', String(grade.decided)],
  ];
  return (
    <Popover>
      <PopoverTrigger asChild>
        <button type="button" className="wps-stamp-button" aria-label={`Grade ${grade.letter}. Explain the score`}><GradeStamp grade={grade} size={32} /></button>
      </PopoverTrigger>
      <PopoverContent className="wps-menu" style={{ width: 300, padding: 18 }}>
        <strong className="wps-h3">{grade.score} out of 100</strong>
        <dl style={{ display: 'grid', gridTemplateColumns: '1fr auto', gap: 8, margin: '12px 0' }}>
          {lines.map(([label, value]) => [<dt key={label} className="wps-dim">{label}</dt>, <dd key={value + label} className="wps-num" style={{ fontWeight: 600 }}>{value}</dd>])}
        </dl>
        <p className="wps-dim wps-small">Winning 55% of 100 equal picks at −110 scores about 90. Pushes and pending picks don&apos;t count. Past results don&apos;t predict future ones.</p>
      </PopoverContent>
    </Popover>
  );
}

/** Last seven days of wins minus losses. */
export function Sparkline({ values, wins, losses }: { values: number[]; wins: number; losses: number }) {
  const [low, high] = [Math.min(...values), Math.max(...values)];
  const step = 60 / (values.length - 1);
  const at = (index: number) => [1 + index * step, 1 + 19 * (high === low ? 0.5 : (high - values[index]) / (high - low))];
  const path = values.slice(1).reduce((line, _, index) => {
    const [ax, ay] = at(index);
    const [bx, by] = at(index + 1);
    return `${line} C${ax + 0.4 * step} ${ay} ${bx - 0.4 * step} ${by} ${bx} ${by}`;
  }, `M${at(0).join(' ')}`);
  return (
    <svg width="62" height="21" role="img" aria-label={`Last 7 days, ${wins} wins, ${losses} losses`} style={{ overflow: 'visible' }}>
      <path d={path} fill="none" strokeWidth="1.8" strokeLinecap="round" stroke={wins === losses ? 'var(--wps-dim)' : wins > losses ? 'var(--wps-green)' : 'var(--wps-red)'} />
    </svg>
  );
}
