import type { StoryTeam } from './renderStoryPage';

export const esc = (v: unknown): string =>
  String(v ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c] as string));

export const num = (v: unknown): number | null => (typeof v === 'number' && Number.isFinite(v) ? v : null);

// ESPN serves pro logos by a slug that mostly equals the abbreviation.
const ESPN_SLUG: Record<string, Record<string, string>> = {
  nba: { GSW: 'gs', NOP: 'no', NYK: 'ny', SAS: 'sa', UTA: 'utah', WAS: 'wsh', PHO: 'phx', BRK: 'bkn', CHO: 'cha' },
  nfl: { WAS: 'wsh', LA: 'lar', JAC: 'jax' },
};
export function logoUrl(sport: unknown, team: StoryTeam | null | undefined): string | null {
  const league = String(sport ?? '').toLowerCase();
  // College teams carry their own logo on the pick (there are 360+ of them and no
  // abbreviation rule). Only ESPN's image host is accepted: this goes into an <img>.
  if (team?.logo && /^https:\/\/a\.espncdn\.com\/[\w\-./]+\.png$/.test(team.logo)) return team.logo;
  const abbr = team?.abbr?.toUpperCase();
  if (!abbr || !/^[A-Z0-9]{2,5}$/.test(abbr) || (league !== 'nba' && league !== 'nfl')) return null;
  return `https://a.espncdn.com/i/teamlogos/${league}/500/${ESPN_SLUG[league][abbr] ?? abbr.toLowerCase()}.png`;
}

export const initials = (name: unknown) =>
  String(name ?? '').split(/\s+/).filter(Boolean).map((w) => w[0]).join('').slice(0, 3).toUpperCase();

/**
 * Pro teams go by nickname so a matchup fits one line. A school has no nickname
 * rule, so in a tight row (`compact`) it goes by its code ("WKU at KENN"); the
 * cover, which has the room, keeps the full name.
 */
export function shortName(sport: unknown, team: StoryTeam | null | undefined, compact = false): string {
  const name = team?.name ?? team?.abbr ?? '';
  const league = String(sport ?? '').toLowerCase();
  if (league === 'ncaab' || league === 'cfb') return compact && team?.abbr ? team.abbr : name;
  const words = name.split(' ');
  if (words.length < 2) return name;
  const lastTwo = words.slice(-2).join(' ');
  return ['Trail Blazers', 'Red Sox', 'White Sox', 'Blue Jays'].includes(lastTwo) ? lastTwo : words[words.length - 1];
}

export const MARKET_LABEL: Record<string, string> = { spread: 'Spread', moneyline: 'Moneyline', total: 'Total', prop: 'Player prop' };
