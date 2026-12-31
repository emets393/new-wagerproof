import type { Sport } from '@/types/agent';
import { etDate } from '@/features/watchlist/bet';

/**
 * Agent Swarm is WagerProof's own scheduled research: the model and signal boards
 * published for each sport. Counting rules are a port of the iOS AgentSwarm.swift.
 * A number that didn't load is null and shows as a dash, never as zero.
 */
export interface SwarmRow {
  game?: string | number | null;
  start?: string | null;
  season?: number | null;
  week?: number | null;
  /** Bet type for game boards, stat for prop boards. */
  market?: string | null;
  market_label?: string | null;
  player?: string | number | null;
  side?: string | null;
  tier?: string | null;
  rank?: number | null;
  recommendation?: string | null;
  has_play?: boolean | null;
  display_only?: boolean | null;
  flags?: string[] | null;
  status?: string | null;
  completed?: boolean | null;
  postponed?: boolean | null;
  updated?: string | null;
}

/** `failed`: the request broke. `notCovered`: there is no such board for the league. */
export type SwarmSource = SwarmRow[] | 'failed' | 'notCovered';
export interface SwarmLine { id: string; label: string; count: number; phrase: string }
export interface SwarmBoard {
  status: 'ready' | 'notPosted' | 'unavailable' | 'notCovered';
  screened: SwarmLine[];
  shortlisted: SwarmLine[];
  updatedAt: Date | null;
}
export interface SportReport {
  sport: Sport;
  period: string;
  /** Upcoming games by Eastern day. Null when the schedule didn't load. */
  games: SwarmLine[] | null;
  gameBoard: SwarmBoard;
  propBoard: SwarmBoard;
}
interface SlateGame { id: string; start: Date | null; closed: boolean }
export interface SwarmSlate { period: string; games: SlateGame[]; weeks: Array<{ season: number; week: number }> }

export const SWARM_SPORTS: Sport[] = ['nfl', 'cfb', 'nba', 'ncaab', 'mlb'];
export const SWARM_LABELS: Record<string, string> = { nfl: 'NFL', cfb: 'CFB', nba: 'NBA', ncaab: 'NCAAB', mlb: 'MLB' };

/** A time without a zone would be read in the viewer's own, so it isn't a start time. */
export function instant(text: string | null | undefined): Date | null {
  if (!text || !/T.*(Z|[+-]\d{2}:?\d{2})$/.test(text)) return null;
  const date = new Date(text);
  return Number.isNaN(date.getTime()) ? null : date;
}

const eastern = (date: Date, options: Intl.DateTimeFormatOptions) => date.toLocaleDateString('en-US', { timeZone: 'America/New_York', ...options });
const dayLabel = (date: Date) => eastern(date, { weekday: 'short', month: 'short', day: 'numeric' });
const shortDay = (date: Date) => eastern(date, { month: 'short', day: 'numeric' });

export function dateRange(first: Date | undefined, last: Date | undefined): string {
  if (!first || !last) return '';
  if (etDate(first) === etDate(last)) return shortDay(first);
  const sameMonth = eastern(first, { month: 'short' }) === eastern(last, { month: 'short' });
  return `${shortDay(first)}–${sameMonth ? eastern(last, { day: 'numeric' }) : shortDay(last)}`;
}

/** "Dec 23, 4:12 PM CT", in the viewer's time zone. */
export const stamp = (date: Date, timeZone?: string) =>
  `${date.toLocaleDateString('en-US', { timeZone, month: 'short', day: 'numeric' })}, ${date.toLocaleTimeString('en-US', { timeZone, hour: 'numeric', minute: '2-digit', timeZoneName: 'shortGeneric' })}`;

function uniqueGames(rows: SwarmRow[]): SlateGame[] {
  const games = new Map<string, SlateGame>();
  rows.forEach((row) => {
    const id = row.game == null ? '' : String(row.game);
    if (id && !games.has(id)) games.set(id, { id, start: instant(row.start), closed: row.completed === true || row.postponed === true });
  });
  return [...games.values()];
}

export const todaySlate = (rows: SwarmRow[], now: Date): SwarmSlate => ({ period: shortDay(now), games: uniqueGames(rows), weeks: [] });

/** The earliest Tuesday-to-Monday Eastern week with games left, the same window the agent engine uses. */
export function footballSlate(rows: SwarmRow[], now: Date): SwarmSlate {
  const upcoming = rows
    .flatMap((row) => { const start = instant(row.start); return start && start > now ? [{ row, start, day: etDate(start) }] : []; })
    .sort((a, b) => a.start.getTime() - b.start.getTime());
  if (!upcoming.length) return { period: '', games: [], weeks: [] };
  const noon = new Date(`${upcoming[0].day}T12:00:00Z`);
  noon.setUTCDate(noon.getUTCDate() - ((noon.getUTCDay() + 5) % 7) + 7);
  const closes = noon.toISOString().slice(0, 10);
  const inWeek = upcoming.filter((item) => item.day < closes);
  const weeks = new Map<string, { season: number; week: number }>();
  inWeek.forEach(({ row }) => { if (row.season != null && row.week != null) weeks.set(`${row.season}|${row.week}`, { season: row.season, week: row.week }); });
  const list = [...weeks.values()].sort((a, b) => a.season - b.season || a.week - b.week);
  // Bowl season files several calendar weeks under one number, which would promise games this review can't reach.
  const spillsOver = upcoming.some(({ row, day }) => day >= closes && weeks.has(`${row.season}|${row.week}`));
  return {
    period: list.length === 1 && !spillsOver ? `Week ${list[0].week}` : dateRange(inWeek[0].start, inWeek[inWeek.length - 1].start),
    games: uniqueGames(inWeek.map((item) => item.row)),
    weeks: list,
  };
}

/** Which published game rows are real plays. Everything else is a lean, a display row or a signal on trial. */
export function isGamePick(row: SwarmRow, sport: Sport): boolean {
  if (sport === 'nfl' || sport === 'cfb') return row.has_play === true && row.display_only === false && row.recommendation?.trim().toLowerCase() !== 'no bet';
  if (sport === 'mlb') return row.tier !== 'watch';
  return row.tier === 'active';
}

function flagSide(flag: string, sides: Record<string, string>): 'over' | 'under' | null {
  const side = sides[flag]?.toLowerCase();
  if (side === 'over' || side === 'o') return 'over';
  if (side === 'under' || side === 'u') return 'under';
  return flag.endsWith('_over') ? 'over' : flag.endsWith('_under') ? 'under' : null;
}

export function isPropPick(row: SwarmRow, sport: Sport, sides: Record<string, string>): boolean {
  if (sport === 'nfl') return row.tier === 'A-validated' && row.rank != null;
  if (sport === 'mlb') return ['elite', 'strong', 'lean'].includes(row.tier ?? '');
  if (sport !== 'nba' || ['out', 'doubtful'].includes(row.status?.trim().toLowerCase() ?? '')) return false;
  // Signals that disagree on the side are not a play.
  return new Set((row.flags ?? []).map((flag) => flagSide(flag, sides)).filter(Boolean)).size === 1;
}

const GAME_MARKETS: Record<string, [string, string]> = {
  spread: ['spread', 'spreads'], total: ['total', 'totals'], full_ou: ['total', 'totals'], moneyline: ['moneyline', 'moneylines'], full_ml: ['moneyline', 'moneylines'],
  team_total: ['team total', 'team totals'], team_total_home: ['team total', 'team totals'], team_total_away: ['team total', 'team totals'],
  h1_spread: ['first-half spread', 'first-half spreads'], h1_total: ['first-half total', 'first-half totals'], h1_ml: ['first-half moneyline', 'first-half moneylines'],
  f5_ml: ['first-five moneyline', 'first-five moneylines'], f5_ou: ['first-five total', 'first-five totals'],
};
const PROP_MARKETS: Record<string, [string, string]> = {
  player_anytime_td: ['anytime touchdown', 'anytime touchdowns'], player_receptions: ['reception total', 'receptions'], player_reception_yds: ['receiving yards', 'receiving yards'],
  player_rush_yds: ['rushing yards', 'rushing yards'], player_rush_attempts: ['rushing attempts', 'rushing attempts'], player_pass_yds: ['passing yards', 'passing yards'],
  player_pass_tds: ['passing touchdown', 'passing touchdowns'], player_pass_completions: ['pass completions', 'pass completions'], player_pass_attempts: ['pass attempts', 'pass attempts'],
};
const same = (name: string): [string, string] => [name, name];
const upperFirst = (text: string) => text.charAt(0).toUpperCase() + text.slice(1);

type Names = [one: string, many: string];
interface Entry { key: string; names: Names; shortlisted: boolean }

function linesOf(names: Names[]): SwarmLine[] {
  const groups = new Map<string, { names: Names; count: number }>();
  names.forEach((item) => { const group = groups.get(item[1]) ?? { names: item, count: 0 }; group.count += 1; groups.set(item[1], group); });
  return [...groups.values()]
    .map(({ names: [one, many], count }) => ({ id: many, label: upperFirst(many), count, phrase: `${count} ${count === 1 ? one : many}` }))
    .sort((a, b) => b.count - a.count || a.id.localeCompare(b.id));
}

function board(source: SwarmSource, games: Set<string>, now: Date, entry: (row: SwarmRow) => Entry | null): SwarmBoard {
  if (source === 'failed' || source === 'notCovered') return { status: source === 'failed' ? 'unavailable' : 'notCovered', screened: [], shortlisted: [], updatedAt: null };
  const screened = new Map<string, Names>();
  const picked = new Set<string>();
  let updated: string | null = null;
  source.forEach((row) => {
    const item = row.game != null && games.has(String(row.game)) ? entry(row) : null;
    const start = instant(row.start);
    if (!item || (start && start <= now)) return;
    const key = `${row.game}|${item.key}`;
    screened.set(key, item.names);
    // Several signals can back the same bet.
    if (item.shortlisted) picked.add(key);
    if (row.updated && row.updated > (updated ?? '')) updated = row.updated;
  });
  return {
    status: screened.size ? 'ready' : 'notPosted', screened: linesOf([...screened.values()]),
    shortlisted: linesOf([...picked].map((key) => screened.get(key)!)), updatedAt: instant(updated),
  };
}

const UNAVAILABLE: SwarmBoard = { status: 'unavailable', screened: [], shortlisted: [], updatedAt: null };
/** Without the schedule nothing can be scoped, so nothing is counted. */
export const unavailableSport = (sport: Sport): SportReport => ({ sport, period: '', games: null, gameBoard: UNAVAILABLE, propBoard: UNAVAILABLE });

/** Counts what can still be bet. A started, final or postponed game takes its picks and props with it. */
export function buildSportReport({ sport, slate, picks, props, sides = {}, now }: {
  sport: Sport; slate: SwarmSlate; picks: SwarmSource; props: SwarmSource; sides?: Record<string, string>; now: Date;
}): SportReport {
  const open = slate.games.filter((game) => !game.closed && (!game.start || game.start > now));
  const ids = new Set(open.map((game) => game.id));
  const days = new Map<string, SwarmLine>();
  open.forEach((game) => {
    const id = game.start ? etDate(game.start) : '~';
    const label = game.start ? dayLabel(game.start) : slate.period;
    const count = (days.get(id)?.count ?? 0) + 1;
    days.set(id, { id, label, count, phrase: `${count} on ${label}` });
  });
  return {
    sport,
    period: slate.period,
    games: [...days.values()].sort((a, b) => (a.id < b.id ? -1 : 1)),
    gameBoard: board(picks, ids, now, (row) => (row.market ? {
      // A game can carry a team total for each side.
      key: row.market === 'team_total' ? `${row.market}|${row.side ?? ''}` : row.market,
      names: GAME_MARKETS[row.market] ?? same(row.market.replace(/_/g, ' ')), shortlisted: isGamePick(row, sport),
    } : null)),
    propBoard: board(props, ids, now, (row) => (row.market && row.player != null ? {
      key: `${row.player}|${row.market}`,
      names: PROP_MARKETS[row.market] ?? same(row.market_label || row.market.replace('player_', '').replace(/_/g, ' ')), shortlisted: isPropPick(row, sport, sides),
    } : null)),
  };
}

// The whole report, across an agent's sports.

const total = (lines: SwarmLine[]) => lines.reduce((sum, line) => sum + line.count, 0);
const sum = (values: Array<number | null>) => {
  const known = values.filter((value): value is number => value !== null);
  return known.length ? known.reduce((a, b) => a + b, 0) : null;
};
export const plural = (count: number, noun: string) => `${count.toLocaleString('en-US')} ${noun}${count === 1 ? '' : 's'}`;
export const boardCount = (item: SwarmBoard, kind: 'screened' | 'shortlisted') => (item.status === 'ready' ? total(item[kind]) : null);
export const sportScope = (report: SportReport) => (report.period ? `${SWARM_LABELS[report.sport]} · ${report.period}` : SWARM_LABELS[report.sport]);

export type SwarmMetric = 'games' | 'props' | 'shortlist';
export const METRICS: Array<{ id: SwarmMetric; title: string }> = [
  { id: 'games', title: 'Games covered' }, { id: 'props', title: 'Player props screened' }, { id: 'shortlist', title: 'Picks shortlisted' },
];

export interface SwarmReport {
  sports: SportReport[];
  counts: Record<SwarmMetric, number | null>;
  unavailable: boolean;
  /** At least one source failed, so the counts leave something out. */
  partial: boolean;
  /** The oldest board behind these counts. A newer board must not make an older one look fresh. */
  asOf: Date | null;
  headline: string;
  summary: (agent: string) => string;
}

export function swarmReport(sports: SportReport[]): SwarmReport {
  const boards = sports.flatMap((sport) => [sport.gameBoard, sport.propBoard]);
  const games = sum(sports.map((sport) => (sport.games ? total(sport.games) : null)));
  const gamePicks = sum(sports.map((sport) => boardCount(sport.gameBoard, 'shortlisted')));
  const propPicks = sum(sports.map((sport) => boardCount(sport.propBoard, 'shortlisted')));
  const shortlist = sum([gamePicks, propPicks]);
  const unavailable = sports.every((sport) => !sport.games);
  const times = boards.flatMap((item) => (item.status === 'ready' && item.updatedAt ? [item.updatedAt.getTime()] : []));
  return {
    sports,
    counts: { games, props: sum(sports.map((sport) => boardCount(sport.propBoard, 'screened'))), shortlist },
    unavailable,
    partial: sports.some((sport) => !sport.games) || boards.some((item) => item.status === 'unavailable'),
    asOf: times.length ? new Date(Math.min(...times)) : null,
    headline: unavailable ? 'Agent Swarm research is unavailable'
      : shortlist === null ? (games === 0 ? 'No upcoming games to research' : 'Agent Swarm research isn’t posted yet')
        : shortlist === 0 ? 'Agent Swarm has nothing shortlisted' : `Agent Swarm shortlisted ${plural(shortlist, 'pick')}`,
    summary: (agent) => {
      if (unavailable) return `${agent} can still check today’s games and prices.`;
      if (shortlist === null) return games === 0 ? `There are no upcoming games in ${agent}’s sports right now.` : `${agent} can still check the games and prices that are available.`;
      if (shortlist === 0) return `WagerProof’s models flagged no plays on the remaining games. ${agent} can still look for one.`;
      const parts = [gamePicks ? plural(gamePicks, 'game pick') : '', propPicks ? plural(propPicks, 'player prop') : ''].filter(Boolean);
      return `WagerProof’s models flagged ${parts.join(' and ')} for ${agent} to review.`;
    },
  };
}
