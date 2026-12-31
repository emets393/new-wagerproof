import { shortTeamName } from '@/components/surface/teamNames';
import { betTitle, etDate, formatLine, type Bet } from '@/features/watchlist/bet';
import type { FeedPick } from './buildPicks';

/** "Today 7:15 PM", "Fri, Jan 2 8:00 PM". Always Eastern, like the rest of the site. */
export function whenLabel(bet: Pick<Bet, 'startsAt' | 'gameDate' | 'timeLabel'>, now = new Date()): string {
  const clock = bet.startsAt
    ? new Date(bet.startsAt).toLocaleTimeString('en-US', { timeZone: 'America/New_York', hour: 'numeric', minute: '2-digit' })
    : bet.timeLabel.replace(/\s+[A-Z]{2,4}$/, '');
  if (!bet.gameDate) return clock || 'Time TBD';
  const day = bet.gameDate === etDate(now)
    ? 'Today'
    : bet.gameDate === etDate(new Date(now.getTime() + 86_400_000))
      ? 'Tomorrow'
      : new Date(`${bet.gameDate}T12:00:00Z`).toLocaleDateString('en-US', { timeZone: 'UTC', weekday: 'short', month: 'short', day: 'numeric' });
  return [day, clock && (bet.startsAt ? `${clock} ET` : clock)].filter(Boolean).join(' ');
}

/** Row title in the native wording: "Celtics −3.5", "Brunson Over 25.5 points". */
export function shortTitle(bet: Pick<Bet, 'sport' | 'market' | 'side' | 'line' | 'player' | 'title' | 'marketLabel' | 'awayTeam' | 'homeTeam' | 'awayAbbr' | 'homeAbbr'>): string {
  if (bet.player) {
    const [, ...last] = bet.player.split(' ');
    return `${last.join(' ') || bet.player} ${bet.side === 'under' ? 'Under' : 'Over'} ${bet.line ?? ''} ${bet.marketLabel.toLowerCase()}`;
  }
  if (bet.market !== 'spreads' && bet.market !== 'h2h') return bet.title;
  const home = bet.side === 'home';
  const name = shortTeamName(home ? bet.homeTeam : bet.awayTeam, home ? bet.homeAbbr : bet.awayAbbr, bet.sport);
  return betTitle({ ...bet, homeTeam: name, awayTeam: name });
}

export const boardLineText = (pick: Pick<FeedPick, 'boardLine' | 'market'>) =>
  (pick.market === 'spreads' ? formatLine(pick.boardLine!) : String(pick.boardLine));

export interface Readout { lead: string; detail: string; moved?: boolean }

/** Everything the row's one-line readout cycles through: the model first, then each agent. */
export function readouts(pick: FeedPick): Readout[] {
  return [
    ...(pick.read ? [pick.read] : []),
    ...pick.agents.map((row) => ({
      lead: row.agent.name,
      detail: row.confidence ? `${row.confidence}/5 confidence` : 'On this line',
    })),
    ...(pick.boardLine === null ? [] : [{ lead: 'Line moved', moved: true, detail: `Now ${boardLineText(pick)}` }]),
    ...(pick.signals ? [{ lead: `${pick.signals} model signal${pick.signals === 1 ? '' : 's'}`, detail: pick.player ? 'on this player' : 'in this game' }] : []),
  ].slice(0, 4);
}
