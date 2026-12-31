import type { GamesSport } from '@/features/games/types';
import { gameKey, matchupLabel, normalizeName } from '@/features/watchlist/bet';
import type { FeedPick } from './buildPicks';

export type PicksTab = 'all' | 'games' | 'props' | 'agents';
export type PicksSort = 'foryou' | 'agents' | 'time' | 'probability';

export interface PicksFilters {
  tab: PicksTab;
  sport: GamesSport | 'all';
  game: string;
  /** One market, game or player, or "" for all of them. */
  market: string;
  /** "1" keeps picks that two or more agents share. */
  agree: string;
  /** "1" keeps picks with an active model signal. */
  signals: string;
  query: string;
  sort: PicksSort;
}

export const DEFAULT_FILTERS: PicksFilters = { tab: 'all', sport: 'all', game: '', market: '', agree: '', signals: '', query: '', sort: 'foryou' };

const TABS: PicksTab[] = ['all', 'games', 'props', 'agents'];
const SORTS: PicksSort[] = ['foryou', 'agents', 'time', 'probability'];
export const GAME_MARKETS = ['spreads', 'h2h', 'totals'];
const isMarket = (value: string) => GAME_MARKETS.includes(value) || /^player_[a-z_]+$/.test(value);

export function filtersFromParams(params: URLSearchParams): PicksFilters {
  const tab = params.get('tab') as PicksTab;
  const sort = params.get('sort') as PicksSort;
  const sport = params.get('sport') as GamesSport;
  return {
    tab: TABS.includes(tab) ? tab : 'all',
    sport: ['nfl', 'cfb', 'nba', 'ncaab', 'mlb'].includes(sport) ? sport : 'all',
    game: params.get('game') ?? '',
    market: isMarket(params.get('market') ?? '') ? params.get('market')! : '',
    agree: params.get('agree') === '1' ? '1' : '',
    signals: params.get('signals') === '1' ? '1' : '',
    query: params.get('q') ?? '',
    sort: SORTS.includes(sort) ? sort : 'foryou',
  };
}

/** The viewer's own agents on this exact line. */
export const ownedStances = (pick: FeedPick) => pick.agents.filter((row) => row.agent.owned);

function startValue(pick: FeedPick): number {
  const parsed = Date.parse(pick.startsAt ?? `${pick.gameDate}T23:59:59Z`);
  return Number.isFinite(parsed) ? parsed : Number.MAX_SAFE_INTEGER;
}

function score(pick: FeedPick, now: number): number {
  const hours = Math.max(0, startValue(pick) - now) / 3_600_000;
  return Math.min(ownedStances(pick).length * 15, 45)
    + Math.min(pick.strength, 1) * 40
    + (hours <= 6 ? 20 : hours <= 24 ? 14 : hours <= 48 ? 7 : 0);
}

/** "For you": the viewer's agents, then strength, then the soonest start, spread across games. */
export function rankForYou(picks: FeedPick[], now = Date.now()): FeedPick[] {
  const scored = picks
    .map((pick) => ({ pick, score: score(pick, now) }))
    .sort((a, b) => b.score - a.score || a.pick.id.localeCompare(b.pick.id));
  const seen = new Map<string, number>();
  return scored
    .map((row) => {
      const key = gameKey(row.pick);
      const earlier = seen.get(key) ?? 0;
      seen.set(key, earlier + 1);
      return { ...row, score: row.score - earlier * 12 };
    })
    .sort((a, b) => b.score - a.score || a.pick.id.localeCompare(b.pick.id))
    .map((row) => row.pick);
}

function inTab(pick: FeedPick, tab: PicksTab): boolean {
  if (tab === 'agents') return ownedStances(pick).length > 0;
  if (tab === 'props') return pick.player !== null;
  if (tab === 'games') return pick.player === null;
  return true;
}

export function filterPicks(picks: FeedPick[], filters: PicksFilters, now = Date.now()): FeedPick[] {
  const words = normalizeName(filters.query).split(' ').filter(Boolean);
  const matching = picks.filter((pick) => {
    if (!inTab(pick, filters.tab)) return false;
    if (filters.sport !== 'all' && pick.sport !== filters.sport) return false;
    if (filters.game && gameKey(pick) !== filters.game) return false;
    if (filters.market && pick.market !== filters.market) return false;
    if (filters.signals && !pick.signals) return false;
    if (filters.agree && pick.agents.length < 2) return false;
    if (!words.length) return true;
    const text = normalizeName([pick.title, pick.player, pick.awayTeam, pick.homeTeam, pick.awayAbbr, pick.homeAbbr, pick.marketLabel].join(' '));
    return words.every((word) => text.includes(word));
  });
  if (filters.sort === 'agents') {
    return matching.sort((a, b) => b.agents.length - a.agents.length || startValue(a) - startValue(b) || a.id.localeCompare(b.id));
  }
  if (filters.sort === 'time') {
    return matching.sort((a, b) => startValue(a) - startValue(b) || b.strength - a.strength || a.id.localeCompare(b.id));
  }
  if (filters.sort === 'probability') {
    // Picks without a published probability follow the ones that have it.
    return matching.sort((a, b) => (b.probability ?? -1) - (a.probability ?? -1) || b.strength - a.strength || a.id.localeCompare(b.id));
  }
  return rankForYou(matching, now);
}

export interface MarketOption { value: string; label: string }

/** Player markets that have at least one pick, most common first. */
export function propMarketOptions(picks: FeedPick[]): MarketOption[] {
  const counts = new Map<string, { label: string; count: number }>();
  picks.forEach((pick) => {
    if (!pick.player) return;
    const row = counts.get(pick.market) ?? { label: pick.marketLabel, count: 0 };
    counts.set(pick.market, { ...row, count: row.count + 1 });
  });
  return [...counts].sort((a, b) => b[1].count - a[1].count || a[1].label.localeCompare(b[1].label)).map(([value, row]) => ({ value, label: row.label }));
}

export interface MatchupOption { key: string; label: string; start: number }

export function matchupOptions(picks: FeedPick[], sport: GamesSport | 'all'): MatchupOption[] {
  const options = new Map<string, MatchupOption>();
  picks.forEach((pick) => {
    if (sport !== 'all' && pick.sport !== sport) return;
    const key = gameKey(pick);
    if (!options.has(key)) options.set(key, { key, label: matchupLabel(pick), start: startValue(pick) });
  });
  return [...options.values()].sort((a, b) => a.start - b.start || a.label.localeCompare(b.label));
}

/** Free accounts read the same two game picks however the list is filtered or sorted. */
export function freePickIds(picks: FeedPick[], now = Date.now()): Set<string> {
  return new Set(rankForYou(picks.filter((pick) => pick.kind === 'game'), now).slice(0, 2).map((pick) => pick.id));
}
