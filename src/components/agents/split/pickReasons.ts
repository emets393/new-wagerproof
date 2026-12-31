import { teamAbbr } from '@/utils/teamAbbr';
import type { AgentHistoryItem } from './AgentPicksSection';

export interface PickReason {
  role: 'supports' | 'caution' | 'context';
  title: string;
  value: string | null;
  note: string | null;
  /** Shown when the row is opened. */
  detail: string | null;
}

const LABELS: Record<string, string> = {
  ats: 'ATS', ml: 'moneyline', epa: 'EPA', h2h: 'head to head', h1: 'first half', f5: 'first five', prob: 'probability', pred: 'projected', l3: 'last 3', l5: 'last 5', l10: 'last 10',
};
const wordsOf = (key: string) => key.replace(/([a-z])([A-Z])/g, '$1 $2').toLowerCase().split(/[^a-z0-9]+/).filter(Boolean);
const titleOf = (key: string) => {
  const text = wordsOf(key).map((word) => LABELS[word] ?? word).join(' ');
  return text.charAt(0).toUpperCase() + text.slice(1);
};
const numbersIn = (text: string) => text.match(/\d+(?:\.\d+)?/g) ?? [];

/**
 * Why the agent took a ticket, from the metrics saved with it.
 * The model writes the prose, so neither the metric's name nor its explanation is
 * trusted to say which way it points. Only a projection of the same total, compared
 * with the recorded line, can support or caution. Anything else is context.
 */
export function pickReasons(item: AgentHistoryItem): PickReason[] {
  const row = item.kind === 'pick' ? item.pick : item.parlay;
  const trace = (row as { ai_decision_trace?: { leaned_metrics?: Array<Record<string, unknown>> } | null }).ai_decision_trace;
  const text = (value: unknown) => (value === null || value === undefined ? '' : String(value).trim());
  const metrics = (trace?.leaned_metrics ?? []).map((metric) => ({ key: text(metric.metric_key), value: text(metric.metric_value), why: text(metric.why_it_mattered) }))
    // key_factor_1 is the server's copy of the key factors list.
    .filter((metric) => metric.key && (metric.value || metric.why) && !/^key_factor_\d+$/.test(metric.key));

  const bet = item.kind === 'pick' && item.pick.bet_type === 'total' ? /\b(over|under)\s+(\d+(?:\.\d+)?)/i.exec(item.pick.pick_selection) : null;
  const period = item.kind === 'pick' ? item.pick.period ?? 'full' : 'full';
  const reasons = metrics.map((metric): PickReason => {
    const words = new Set(wordsOf(metric.key));
    const has = (...any: string[]) => any.some((word) => words.has(word));
    const short = metric.value.length <= 16;
    const base = {
      title: titleOf(metric.key), value: short ? metric.value || null : null, note: short ? null : metric.value,
      detail: metric.why || null,
    };
    const projected = /^\d+(?:\.\d+)?$/.test(metric.value) ? Number(metric.value) : null;
    const samePeriod = (has('h1', 'half') ? 'h1' : has('f5') ? 'f5' : 'full') === period;
    if (bet && projected !== null && samePeriod && has('total') && has('pred', 'predicted', 'projection', 'projected', 'proj', 'fair', 'model')
      && !has('home', 'away', 'team', 'edge', 'prob', 'probability', 'delta', 'diff')) {
      const line = Number(bet[2]);
      if (projected !== line) {
        const leans = projected > line ? 'over' : 'under';
        const gap = Number(Math.abs(projected - line).toFixed(1));
        return { ...base, title: 'Model projection', role: leans === bet[1].toLowerCase() ? 'supports' : 'caution', note: `${gap} ${projected > line ? 'above' : 'below'} the line` };
      }
    }
    return { ...base, role: 'context' };
  });

  // Key factors usually repeat the metrics. Keep only those that add a number.
  const known = new Set(metrics.flatMap((metric) => numbersIn(metric.value)));
  (row.key_factors ?? []).map((factor) => factor.trim()).filter(Boolean).forEach((factor) => {
    const numbers = numbersIn(factor);
    if (metrics.length && (reasons.length >= 5 || !numbers.some((number) => !known.has(number)))) return;
    numbers.forEach((number) => known.add(number));
    reasons.push({ role: 'context', title: factor, value: null, note: null, detail: null });
  });
  return reasons;
}

/** Short enough for a share sheet: "Boston −3.5 −110 · BOS @ NYK". */
export function shareText(name: string, title: string, odds: string | null, item: AgentHistoryItem): string {
  const matchup = item.kind === 'pick'
    ? item.pick.matchup.split(/\s+@\s+/).map((team) => teamAbbr(team, item.pick.sport)).join(' @ ') : `${item.parlay.legs_count} legs`;
  return `${name}: ${title}${odds ? ` ${odds}` : ''} · ${matchup}`;
}
