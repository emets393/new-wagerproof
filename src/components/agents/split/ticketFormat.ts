import type { GamesSport } from '@/features/games/types';
import { marketKind, type MarketKind } from '@/components/surface/MarketMark';
import type { PairTeams } from '@/components/surface/TeamPair';
import { shortTeamName } from '@/components/surface/teamNames';
import { calculateUnits } from '@/utils/unitsCalculation';
import { teamAbbr } from '@/utils/teamAbbr';
import { parseMatchup } from '../AgentPickCard';
import type { AgentHistoryItem } from './AgentPicksSection';

export interface TicketView {
  id: string;
  /** Null for a parlay, which shows a stack instead of two teams. */
  teams: PairTeams | null;
  title: string;
  mark: MarketKind | null;
  detail: string;
  odds: string | null;
  units: number;
  confidence: number | null;
  reasoning: string;
  result: string;
  actual: string | null;
  /** Units won or lost, null while the ticket is open. */
  net: number | null;
  date: string;
}

export function ticketTeams(sport: string, matchup: string): PairTeams {
  const { away, home } = parseMatchup(matchup);
  const league = sport as GamesSport;
  return { sport: league, awayTeam: away, homeTeam: home, awayAbbr: teamAbbr(away, league), homeAbbr: teamAbbr(home, league) };
}

/** "Boston -3.5" reads "Celtics −3.5", as the native rows write it. */
export function ticketTitle(selection: string, teams: PairTeams, player?: string | null): string {
  let title = selection;
  if (player && title.startsWith(player)) {
    title = title.replace(player, player.split(' ').slice(1).join(' ') || player).replace(/[A-Z][a-z]+$/, (word) => word.toLowerCase());
  } else {
    [[teams.awayTeam, teams.awayAbbr], [teams.homeTeam, teams.homeAbbr]].forEach(([name, abbr]) => {
      if (name && title.startsWith(`${name} `)) title = shortTeamName(name, abbr, teams.sport) + title.slice(name.length);
    });
  }
  return title.replace(/ -(?=\d)/g, ' −');
}

export const ticketMark = (betType: string, selection: string): MarketKind =>
  marketKind(betType, /\bunder\b/i.test(selection) ? 'under' : /\bover\b/i.test(selection) ? 'over' : undefined);

export const oddsText = (odds: string | null) => (odds ? odds.replace('-', '−') : null);
export const unitsText = (units: number) => `${Number(units.toFixed(2))}u`;
export const signedUnits = (units: number) => `${units < 0 ? '−' : '+'}${Math.abs(units).toFixed(2)}u`;

export function ticketView(item: AgentHistoryItem): TicketView {
  if (item.kind === 'parlay') {
    const { parlay } = item;
    const settled = parlay.result !== 'pending';
    // The engine prices unreadable parlay odds at even money, so do the same here.
    const odds = Number(parlay.combined_odds) ? parlay.combined_odds : '+100';
    return {
      id: parlay.id, teams: null, title: `${parlay.legs_count}-leg parlay`, mark: null,
      detail: parlay.legs.map((leg) => ticketTitle(leg.pick_selection, ticketTeams(leg.sport, leg.matchup), leg.prop_player)).join(', '),
      odds: parlay.combined_odds, units: parlay.units, confidence: parlay.confidence, reasoning: parlay.reasoning_text ?? '',
      result: parlay.result, actual: parlay.actual_result, net: settled ? calculateUnits(parlay.result, odds, parlay.units).netUnits : null, date: item.date,
    };
  }
  const { pick } = item;
  const teams = ticketTeams(pick.sport, pick.matchup);
  return {
    id: pick.id, teams, title: ticketTitle(pick.pick_selection, teams, (pick as { prop_player?: string | null }).prop_player),
    mark: ticketMark(pick.bet_type, pick.pick_selection),
    detail: `${teams.awayAbbr} @ ${teams.homeAbbr} · ${pick.sport.toUpperCase()}`,
    odds: pick.odds, units: pick.units, confidence: pick.confidence, reasoning: pick.reasoning_text ?? '',
    result: pick.result, actual: pick.actual_result,
    net: pick.result === 'pending' ? null : calculateUnits(pick.result, pick.odds, pick.units).netUnits, date: item.date,
  };
}
