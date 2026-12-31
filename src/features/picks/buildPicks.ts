import { hidesBetslipButton, marketFromBetType, selectionFromPick } from '@/features/betslip/match';
import { isLaunchBook, type BetslipLinkRow, type BetslipSelection } from '@/features/betslip/types';
import type { GameFeedItem, GamesSport } from '@/features/games/types';
import { teamAbbr } from '@/utils/teamAbbr';
import {
  betId, betTitle, etDate, formatLine, formatOdds, gameKey, hasStarted, marketName, normalizeName, type Bet,
} from '@/features/watchlist/bet';

export interface PickAgent {
  id: string;
  name: string;
  color: string | null;
  spriteIndex: number | null;
  owned: boolean;
  /** Graded history, when the source carries it. */
  wins?: number;
  losses?: number;
  pushes?: number;
  netUnits?: number;
  streak?: number;
  /** Place on the public leaderboard, for the crown. */
  rank?: number;
}

/** An agent's ticket, read from avatar_picks or a parlay leg. */
export interface AgentTicket {
  id: string;
  agent: PickAgent;
  sport: string;
  gameId: string;
  matchup: string;
  gameDate: string;
  betType: string;
  period: string | null;
  selection: string;
  odds: string | null;
  reasoning: string;
  confidence: number | null;
  player: string | null;
  playerMarket: string | null;
}

export interface AgentStance {
  agent: PickAgent;
  ticketId: string;
  selection: string;
  odds: string | null;
  reasoning: string;
  /** The agent's own 1–5 rating. */
  confidence: number | null;
}

export interface RecentForm {
  hits: number;
  games: number;
  /** Oldest first, already read from the picked side. */
  bars: boolean[];
}

export interface FeedPick extends Bet {
  id: string;
  kind: 'game' | 'prop' | 'agent';
  price: number | null;
  book: string | null;
  /** Only a number the model actually publishes for this market. */
  probability: number | null;
  /** Shown when the model publishes a number but not a probability. */
  gap: string | null;
  /** The model's number and what it means, for the row's one-line readout. */
  read: { lead: string; detail: string } | null;
  strength: number;
  form: RecentForm | null;
  reasons: string[];
  /** Agents on this exact line. */
  agents: AgentStance[];
  /** Agents on this side at a different number. Each also has its own row at the number it took. */
  moved: AgentStance[];
  /** On an agent's own row: where the board's line sits now. */
  boardLine: number | null;
  /** Active model signals behind this pick. */
  signals: number;
  /** False when the ticket can't be read as one exact full-game bet. */
  savable: boolean;
}

export interface PropCandidate {
  sport: GamesSport;
  gameId: string | null;
  /** Any code or name the source uses; matched against the slate. */
  teams: [string, string];
  gameDate: string;
  startsAt: string | null;
  player: string;
  playerId: string | null;
  headshot: string | null;
  playerTeam: string | null;
  market: string;
  marketLabel: string;
  line: number;
  side: 'over' | 'under' | null;
  overPrice: number | null;
  underPrice: number | null;
  /** Oldest first. */
  values: number[];
  reason: string | null;
}

/** Gap at which a market reads as full strength. Same scales as the iOS home feed. */
const SPREAD_SCALE: Partial<Record<GamesSport, number>> = { nfl: 4 };
const TOTAL_SCALE: Record<GamesSport, number> = { nfl: 7, cfb: 8, nba: 10, ncaab: 10, mlb: 1.5 };
const MONEYLINE_SCALE = 0.12;
const MIN_STRENGTH = 0.25;

const number = (value: unknown): number | null => {
  if (value === null || value === undefined || value === '') return null;
  const parsed = Number(value);
  return Number.isFinite(parsed) ? parsed : null;
};

export const impliedProbability = (price: number) =>
  price < 0 ? -price / (-price + 100) : 100 / (price + 100);

/** A timestamp without an offset would be read in the viewer's zone, so it is not a start time. */
export function gameStart(game: Pick<GameFeedItem, 'sport' | 'timeSortKey' | 'gameDate'>): string | null {
  const raw = game.timeSortKey?.trim() ?? '';
  if (/^\d{4}-\d{2}-\d{2}[T ].*(Z|[+-]\d{2}(:?\d{2})?)$/i.test(raw)) {
    const parsed = Date.parse(raw.replace(' ', 'T').replace(/([+-]\d{2})$/, '$1:00'));
    return Number.isFinite(parsed) ? new Date(parsed).toISOString() : null;
  }
  // Basketball can send a bare UTC clock. Pick the UTC day that lands on the game's ET date.
  const clock = /^(\d{1,2}):(\d{2})/.exec(raw);
  if (!clock || (game.sport !== 'nba' && game.sport !== 'ncaab') || !/^\d{4}-\d{2}-\d{2}/.test(game.gameDate)) return null;
  const [year, month, day] = game.gameDate.slice(0, 10).split('-').map(Number);
  for (const offset of [0, 1]) {
    const start = new Date(Date.UTC(year, month - 1, day + offset, Number(clock[1]), Number(clock[2])));
    if (etDate(start) === game.gameDate.slice(0, 10)) return start.toISOString();
  }
  return null;
}

type GameBase = Omit<Bet, 'market' | 'side' | 'line' | 'player' | 'playerId' | 'title' | 'marketLabel'>;

function baseFor(game: GameFeedItem): GameBase {
  return {
    sport: game.sport,
    gameId: game.id,
    awayTeam: game.awayTeam.name,
    homeTeam: game.homeTeam.name,
    awayAbbr: game.awayTeam.abbrev || teamAbbr(game.awayTeam.name, game.sport),
    homeAbbr: game.homeTeam.abbrev || teamAbbr(game.homeTeam.name, game.sport),
    gameDate: game.gameDate.slice(0, 10),
    startsAt: gameStart(game),
    timeLabel: game.gameTimeLabel || 'TBD',
    awayLogo: game.awayTeam.logoUrl || null,
    homeLogo: game.homeTeam.logoUrl || null,
  };
}

function makePick(
  base: GameBase,
  bet: { market: string; side: BetslipSelection; line: number | null; player?: string; playerId?: string | null; label?: string },
  extra: Partial<FeedPick>,
): FeedPick {
  const full: Bet = {
    ...base,
    market: bet.market,
    side: bet.side,
    line: bet.line,
    player: bet.player ?? null,
    playerId: bet.playerId ?? null,
    title: '',
    marketLabel: bet.label ?? marketName(bet.market),
  };
  full.title = betTitle(full);
  return {
    ...full,
    id: betId(full),
    kind: bet.player ? 'prop' : 'game',
    price: null,
    book: null,
    probability: null,
    gap: null,
    read: null,
    strength: 0,
    form: null,
    reasons: [],
    agents: [],
    moved: [],
    boardLine: null,
    signals: 0,
    savable: true,
    ...extra,
  };
}

const publishedSide = (value: unknown): BetslipSelection | null => {
  const text = String(value ?? '').toUpperCase();
  if (text.includes('UNDER')) return 'under';
  if (text.includes('OVER')) return 'over';
  if (text.includes('HOME')) return 'home';
  return text.includes('AWAY') ? 'away' : null;
};

const trim = (value: number) => String(Number(Math.abs(value).toFixed(1)));

/** One full-game bet at a given number and price. */
export function gameBet(game: GameFeedItem, market: string, side: BetslipSelection, line: number | null, price: number | null, book: string | null = null): FeedPick {
  return makePick(baseFor(game), { market, side, line: line === 0 ? 0 : line }, { price, book });
}

/** An agent's ticket or parlay leg as the exact bet it took, or null when it can't be read as one. */
export function ticketBet(ticket: AgentTicket, game: GameFeedItem | null = null): FeedPick | null {
  const { base, bet } = parseTicket(ticket, game);
  const price = number(String(ticket.odds ?? '').replace('−', '-'));
  return bet && makePick(base, bet, { price });
}

/** Both sides of every posted full-game market, for screens that let you save straight from the odds. */
export function gameBets(game: GameFeedItem): FeedPick[] {
  const { homeSpread, total, homeML, awayML } = game.lines;
  const spread = number(homeSpread);
  const points = number(total);
  const make = (market: string, side: BetslipSelection, line: number | null, price: number | null = null) =>
    gameBet(game, market, side, line, price);
  return [
    ...(spread === null ? [] : [make('spreads', 'away', -spread), make('spreads', 'home', spread)]),
    ...(number(awayML) ? [make('h2h', 'away', null, number(awayML))] : []),
    ...(number(homeML) ? [make('h2h', 'home', null, number(homeML))] : []),
    ...(points === null ? [] : [make('totals', 'over', points), make('totals', 'under', points)]),
  ];
}

/** Over and under of one posted player line, or null when the slate has no such game. */
export function propBets(prop: PropCandidate, games: GameFeedItem[]): Record<'over' | 'under', FeedPick> | null {
  const game = resolveGame(prop, games);
  if (!game) return null;
  const make = (side: 'over' | 'under') => makePick(baseFor(game), {
    market: prop.market, side, line: prop.line, player: prop.player, playerId: prop.playerId, label: prop.marketLabel,
  }, {
    price: side === 'over' ? prop.overPrice : prop.underPrice, headshot: prop.headshot, playerSide: playerSide(prop.playerTeam, game),
  });
  return { over: make('over'), under: make('under') };
}

/** At most one side of each market. Mirrors HomeFeedBuilder in the iOS app. */
function gamePicks(game: GameFeedItem): FeedPick[] {
  const base = baseFor(game);
  const raw = (game.raw ?? {}) as Record<string, unknown>;
  const picks: FeedPick[] = [];
  const signals = game.signalCount ?? 0;

  const homeSpread = number(game.lines.homeSpread);
  const spreadGap = number(game.edges.spreadEdge);
  const coverProb = game.sport === 'nfl' || game.sport === 'cfb'
    // Only football publishes a cover probability. Basketball's is estimated from the gap.
    ? number(raw.home_away_spread_cover_prob ?? raw.fg_home_cover_prob)
    : null;
  if (homeSpread !== null) {
    const side = publishedSide(raw.fg_spread_pick)
      ?? (spreadGap ? (spreadGap > 0 ? 'home' : 'away') : coverProb !== null ? (coverProb >= 0.5 ? 'home' : 'away') : null);
    const strength = spreadGap !== null
      ? Math.abs(spreadGap) / (SPREAD_SCALE[game.sport] ?? 6)
      : coverProb !== null ? Math.abs(coverProb - 0.5) * 2 : 0;
    // A published side that disagrees with its own number can't be explained, so it is left out.
    const contradicts = side !== null && Boolean(spreadGap) && (spreadGap! > 0) !== (side === 'home');
    if (side && !contradicts && strength >= MIN_STRENGTH) {
      const line = side === 'home' ? homeSpread : -homeSpread;
      const chance = coverProb === null ? null : side === 'home' ? coverProb : 1 - coverProb;
      picks.push(makePick(base, { market: 'spreads', side, line: line === 0 ? 0 : line }, {
        // A cover chance under 50% would argue against its own pick.
        probability: chance !== null && chance > 0.5 ? chance : null,
        signals,
        gap: spreadGap ? `${trim(spreadGap)} pt gap` : null,
        read: spreadGap
          ? { lead: `Model ${formatLine(Number((line - Math.abs(spreadGap)).toFixed(1)))}`, detail: `${trim(spreadGap)} pt gap` }
          : chance !== null && chance > 0.5 ? { lead: `Model ${Math.round(chance * 100)}%`, detail: 'to cover' } : null,
        strength,
        reasons: spreadGap
          ? [`The model's fair line is ${formatLine(Number((line - Math.abs(spreadGap)).toFixed(1)))}. The posted line is ${formatLine(line)}.`]
          : [],
      }));
    }
  }

  const total = number(game.lines.total);
  const totalGap = number(game.edges.totalEdge);
  const warmup = String(raw.nba_total_tier ?? '').toLowerCase() === 'warmup';
  if (total !== null && totalGap && !warmup) {
    const side = publishedSide(raw.fg_total_pick) ?? (totalGap > 0 ? 'over' : 'under');
    const strength = Math.abs(totalGap) / TOTAL_SCALE[game.sport];
    if ((totalGap > 0) === (side === 'over') && strength >= MIN_STRENGTH) {
      const unit = game.sport === 'mlb' ? 'runs' : 'pts';
      picks.push(makePick(base, { market: 'totals', side, line: total }, {
        signals,
        gap: `${trim(totalGap)} ${unit === 'runs' ? 'run' : 'pt'} gap`,
        read: { lead: `Model ${trim(total + totalGap)}`, detail: `${trim(totalGap)} ${unit === 'runs' ? 'run' : 'pt'} gap` },
        strength,
        reasons: [`The model projects ${trim(total + totalGap)}, ${trim(totalGap)} ${unit} ${totalGap > 0 ? 'above' : 'below'} the posted total.`],
      }));
    }
  }

  const homeProb = number(game.edges.mlProb);
  if (homeProb !== null && homeProb > 0 && homeProb < 1) {
    const best = ([
      { side: 'home', price: number(game.lines.homeML), chance: homeProb },
      { side: 'away', price: number(game.lines.awayML), chance: 1 - homeProb },
    ] as const)
      .flatMap((row) => (row.price ? [{ ...row, price: row.price, edge: row.chance - impliedProbability(row.price) }] : []))
      .sort((a, b) => b.edge - a.edge)[0];
    if (best && best.edge / MONEYLINE_SCALE >= MIN_STRENGTH) {
      picks.push(makePick(base, { market: 'h2h', side: best.side, line: null }, {
        signals,
        price: best.price,
        probability: best.chance,
        read: { lead: `Model ${Math.round(best.chance * 100)}%`, detail: `Price implies ${Math.round(impliedProbability(best.price) * 100)}%` },
        strength: best.edge / MONEYLINE_SCALE,
        reasons: [`The model gives this side a ${Math.round(best.chance * 100)}% chance to win. A price of ${formatOdds(best.price)} implies ${Math.round(impliedProbability(best.price) * 100)}%.`],
      }));
    }
  }
  return picks;
}

export function resolveGame(prop: Pick<PropCandidate, 'sport' | 'gameId' | 'teams' | 'gameDate'>, games: GameFeedItem[]): GameFeedItem | null {
  if (prop.gameId) {
    const exact = games.find((game) => game.sport === prop.sport && game.id.toLowerCase() === prop.gameId!.toLowerCase());
    if (exact) return exact;
  }
  const wanted = prop.teams.map(normalizeName);
  const matches = games.filter((game) => {
    if (game.sport !== prop.sport || (prop.gameDate && game.gameDate.slice(0, 10) !== prop.gameDate)) return false;
    const names = (team: GameFeedItem['homeTeam']) => [normalizeName(team.abbrev), normalizeName(team.name)];
    const [home, away] = [names(game.homeTeam), names(game.awayTeam)];
    return (home.includes(wanted[0]) && away.includes(wanted[1])) || (home.includes(wanted[1]) && away.includes(wanted[0]));
  });
  // A doubleheader can't be told apart by team and date.
  return matches.length === 1 ? matches[0] : null;
}

function playerSide(team: string | null, game: GameFeedItem): 'away' | 'home' | null {
  const wanted = normalizeName(team ?? '');
  if (!wanted) return null;
  const plays = (side: GameFeedItem['homeTeam']) => [normalizeName(side.abbrev), normalizeName(side.name)].includes(wanted);
  return plays(game.homeTeam) ? 'home' : plays(game.awayTeam) ? 'away' : null;
}

function propPick(prop: PropCandidate, game: GameFeedItem): FeedPick | null {
  const values = prop.values.slice(-10);
  const overs = values.filter((value) => value > prop.line).length;
  const unders = values.filter((value) => value < prop.line).length;
  const side = prop.side ?? (overs >= unders ? 'over' : 'under');
  const hits = side === 'over' ? overs : unders;
  const enough = values.length >= 5;
  // Without a published signal, a prop needs a real trend to earn a row.
  if (!prop.side && (!enough || hits / values.length < 0.7)) return null;
  return makePick(baseFor(game), {
    market: prop.market, side, line: prop.line, player: prop.player, playerId: prop.playerId, label: prop.marketLabel,
  }, {
    signals: prop.side ? 1 : 0,
    price: side === 'over' ? prop.overPrice : prop.underPrice,
    headshot: prop.headshot,
    playerSide: playerSide(prop.playerTeam, game),
    read: enough ? { lead: `${hits}/${values.length} ${side}`, detail: `in the last ${values.length} games` } : null,
    form: enough
      ? { hits, games: values.length, bars: values.map((value) => (side === 'over' ? value > prop.line : value < prop.line)) }
      : null,
    strength: Math.max(prop.side ? 0.6 : 0, enough ? hits / values.length : 0),
    reasons: [
      ...(prop.reason ? [prop.reason] : []),
      ...(enough ? [`${prop.player} ${side === 'over' ? 'cleared' : 'stayed under'} ${prop.line} in ${hits} of the last ${values.length} games.`] : []),
    ],
  });
}

const cleanMinus = (text: string) => text.replace(/[−–]/g, '-');

function ticketLine(selection: string, market: string): number | null {
  const text = cleanMinus(selection);
  if (market === 'spreads') {
    if (/\b(pk|pick'?em)\b/i.test(text)) return 0;
    const signed = text.match(/(?:^|\s)([+-]\d+(?:\.\d+)?)(?=\s|$|\()/g);
    return signed ? Number(signed[0]) : null;
  }
  const after = /\b(?:over|under|o|u)\s*(\d+(?:\.\d+)?)/i.exec(text);
  return after ? Number(after[1]) : null;
}

export function parseTicket(ticket: AgentTicket, game: GameFeedItem | null): { base: GameBase; bet: Parameters<typeof makePick>[1] | null } {
  const [away = '', home = ''] = ticket.matchup.split(/\s+(?:@|at|vs\.?)\s+/i).map((part) => part.trim());
  const base: GameBase = game ? baseFor(game) : {
    sport: ticket.sport as GamesSport,
    gameId: ticket.gameId,
    awayTeam: away, homeTeam: home,
    // Agents write "Boston @ New York". Off the slate there is no feed code to use instead.
    awayAbbr: teamAbbr(away, ticket.sport as GamesSport), homeAbbr: teamAbbr(home, ticket.sport as GamesSport),
    gameDate: ticket.gameDate.slice(0, 10), startsAt: null, timeLabel: '',
  };
  if (hidesBetslipButton({ betType: ticket.betType, period: ticket.period, selection: ticket.selection })) return { base, bet: null };

  if (ticket.betType === 'prop') {
    const side = selectionFromPick({ betType: 'prop', selection: cleanMinus(ticket.selection) });
    const line = ticketLine(ticket.selection, 'prop');
    if (!ticket.player || !ticket.playerMarket || (side !== 'over' && side !== 'under') || line === null) return { base, bet: null };
    const market = ticket.playerMarket.startsWith('player_') ? ticket.playerMarket : `player_${ticket.playerMarket}`;
    return { base, bet: { market, side, line, player: ticket.player } };
  }

  const market = marketFromBetType(ticket.betType);
  if (!market) return { base, bet: null };
  const names = [
    { homeTeam: home, awayTeam: away },
    { homeTeam: base.homeTeam, awayTeam: base.awayTeam },
  ];
  let side: BetslipSelection | null = null;
  for (const teams of names) {
    side ??= selectionFromPick({ betType: ticket.betType, selection: ticket.selection, ...teams });
  }
  if (!side && market !== 'totals') {
    // Codes need whole-word matching: "NO" is also inside "Notre Dame".
    const words = new Set(ticket.selection.toUpperCase().split(/[^A-Z0-9]+/));
    const isHome = words.has(base.homeAbbr.toUpperCase());
    const isAway = words.has(base.awayAbbr.toUpperCase());
    if (isHome !== isAway) side = isHome ? 'home' : 'away';
  }
  if (!side) return { base, bet: null };
  if (market === 'h2h') return { base, bet: { market, side, line: null } };
  const line = ticketLine(ticket.selection, market);
  return { base, bet: line === null ? null : { market, side, line } };
}

const parseOdds = (odds: string | null): number | null => {
  const value = number(cleanMinus(odds ?? '').replace('+', '').trim());
  return value !== null && Math.abs(value) >= 100 ? value : null;
};

function stance(ticket: AgentTicket): AgentStance {
  return { agent: ticket.agent, ticketId: ticket.id, selection: ticket.selection, odds: ticket.odds, reasoning: ticket.reasoning, confidence: ticket.confidence };
}

const addStance = (list: AgentStance[], next: AgentStance) => {
  if (!list.some((row) => row.agent.id === next.agent.id)) list.push(next);
};

function attachAgents(picks: Map<string, FeedPick>, tickets: AgentTicket[], games: GameFeedItem[], now: Date): void {
  const slate = new Map(games.map((game) => [gameKey({ sport: game.sport, gameId: game.id }), game]));
  const board = [...picks.values()];
  for (const ticket of tickets) {
    const game = slate.get(gameKey({ sport: ticket.sport as GamesSport, gameId: ticket.gameId })) ?? null;
    if (game?.status === 'postponed') continue;
    const { base, bet } = parseTicket(ticket, game);
    if (hasStarted(base, now)) continue;
    const row = stance(ticket);
    if (!bet) {
      // Halves, team totals and unreadable tickets keep the agent's own words.
      const id = `agent|${ticket.agent.id}|${ticket.id}`;
      picks.set(id, {
        ...makePick(base, { market: 'agent', side: 'home', line: null }, {}),
        id, kind: 'agent', title: ticket.selection, marketLabel: ticket.betType.replace(/_/g, ' '),
        price: parseOdds(ticket.odds), strength: (ticket.confidence ?? 0) / 5, agents: [row], savable: false,
      });
      continue;
    }
    const candidate = makePick(base, bet, {
      kind: bet.player ? 'prop' : 'agent',
      price: parseOdds(ticket.odds),
      strength: (ticket.confidence ?? 0) / 5,
      agents: [row],
    });
    const exact = picks.get(candidate.id);
    if (exact) {
      addStance(exact.agents, row);
      continue;
    }
    const sameSide = board.find((pick) =>
      gameKey(pick) === gameKey(candidate) && pick.market === candidate.market
      && pick.side === candidate.side && normalizeName(pick.player ?? '') === normalizeName(candidate.player ?? ''));
    if (sameSide) {
      addStance(sameSide.moved, row);
      candidate.boardLine = sameSide.line;
      candidate.headshot = sameSide.headshot;
      candidate.playerId = sameSide.playerId;
      candidate.playerSide = sameSide.playerSide;
    }
    picks.set(candidate.id, candidate);
  }
}

/** Best live price on the exact line. A better-looking price on another number is a different bet. */
export function withPrices(picks: FeedPick[], rows: (BetslipLinkRow & { game: string })[]): FeedPick[] {
  const byGame = new Map<string, BetslipLinkRow[]>();
  rows.forEach((row) => byGame.set(row.game, [...(byGame.get(row.game) ?? []), row]));
  return picks.map((pick) => {
    if (!pick.savable) return pick;
    const best = (byGame.get(gameKey(pick)) ?? [])
      .filter((row) => isLaunchBook(row.bookmaker_key) && row.price != null && row.market === pick.market
        && row.selection === pick.side && normalizeName(row.player || '') === normalizeName(pick.player ?? '')
        && (pick.market === 'h2h' || Number(row.point) === pick.line))
      .sort((a, b) => Number(b.price) - Number(a.price))[0];
    return best ? { ...pick, price: Number(best.price), book: best.bookmaker_key } : pick;
  });
}

export function buildPicks(input: { games: GameFeedItem[]; props: PropCandidate[]; tickets: AgentTicket[]; now: Date }): FeedPick[] {
  const { now } = input;
  const open = input.games.filter((game) => game.status !== 'postponed'
    && !hasStarted({ startsAt: gameStart(game), gameDate: game.gameDate.slice(0, 10) }, now));
  const picks = new Map<string, FeedPick>();
  const add = (pick: FeedPick) => {
    const existing = picks.get(pick.id);
    // The same bet from two sources stays one row, keeping the better-documented copy.
    if (!existing || pick.reasons.length > existing.reasons.length) picks.set(pick.id, pick);
  };
  open.flatMap(gamePicks).forEach(add);
  for (const prop of input.props) {
    const game = resolveGame(prop, open);
    const pick = game ? propPick(prop, game) : null;
    if (pick) add(pick);
  }
  attachAgents(picks, input.tickets, input.games, now);
  return [...picks.values()];
}
