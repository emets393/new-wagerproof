import { normalizeName, type SavedPick } from './bet';
import { ticketLegs } from './ticket';

export type PickGrade = 'won' | 'lost' | 'push' | 'void' | 'pending';

export interface FinalStat {
  playerId: string;
  name: string;
  market: string;
  value: number | null;
  voided: boolean;
}

export interface GameFinal {
  home: number;
  away: number;
  stats: FinalStat[];
}

const settle = (margin: number): PickGrade => (margin > 0 ? 'won' : margin < 0 ? 'lost' : 'push');

/** Grades the line that was saved. A missing score or stat stays pending; it is never a loss. */
export function gradePick(pick: SavedPick, final: GameFinal | undefined): PickGrade {
  if (!final) return 'pending';
  if (pick.ticket) {
    // One lost leg settles it. Otherwise every leg has to be known first.
    const legs = ticketLegs(pick).map((leg) => gradePick(leg, final));
    return (['lost', 'pending', 'won', 'push'] as const).find((grade) => legs.includes(grade)) ?? 'void';
  }
  if (pick.player) {
    const stat = final.stats.find((row) => row.market === pick.market
      && (pick.playerId ? row.playerId === pick.playerId : normalizeName(row.name) === normalizeName(pick.player!)));
    if (!stat) return 'pending';
    if (stat.voided) return 'void';
    // Books post a touchdown as yes or no, so it has no line to compare with.
    const line = pick.line ?? (pick.market === 'player_anytime_td' ? 0.5 : null);
    if (stat.value == null || line == null) return 'pending';
    return settle(pick.side === 'over' ? stat.value - line : line - stat.value);
  }
  if (pick.market === 'totals') {
    if (pick.line == null) return 'pending';
    const total = final.home + final.away;
    return settle(pick.side === 'over' ? total - pick.line : pick.line - total);
  }
  const margin = pick.side === 'home' ? final.home - final.away : final.away - final.home;
  if (pick.market === 'h2h') return settle(margin);
  return pick.line == null ? 'pending' : settle(margin + pick.line);
}

export function gradeText(grade: PickGrade, final: GameFinal | undefined, pick: SavedPick): string {
  if (grade === 'pending' || !final) return 'Awaiting result';
  const label = { won: 'Won', lost: 'Lost', push: 'Push', void: 'Void' }[grade];
  return `${label} · Final ${pick.awayAbbr} ${final.away}–${final.home} ${pick.homeAbbr}`;
}
