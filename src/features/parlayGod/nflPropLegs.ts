import type { NflPropPlayerPage, NflPropPlayerTrends, TrendGameLogEntry } from '@/features/propBreakdown/types';
import { makeLeg, MIN_SAMPLE, oddsOk } from './engine';
import type { ParlayGodCategory, ParlayLeg } from './types';

type Player = Pick<NflPropPlayerPage, 'player_id' | 'player_name' | 'team' | 'opponent' | 'is_home' | 'kickoff' | 'headshot_url' | 'markets'>;

/**
 * Over or under at the line that game was posted at, or null for a push or an
 * unknown. Never graded at today's line: that turned dropped lines into fake streaks.
 */
function grade(game: TrendGameLogEntry, market: string): boolean | null {
  const [actual, line] = [game.actuals?.[market], game.lines?.[market]];
  if (typeof actual === 'number' && typeof line === 'number') return actual === line ? null : actual > line;
  const letter = String(game.markets?.[market] ?? '').toUpperCase();
  return letter === 'O' || letter === 'Y' ? true : letter === 'U' || letter === 'N' ? false : null;
}

/** " — 2025 wks 6-12", so an old streak can't read as recent form. */
function span(games: TrendGameLogEntry[]): string {
  const sorted = [...games].sort((a, b) => a.season - b.season || a.week - b.week);
  const [first, last] = [sorted[0], sorted[sorted.length - 1]];
  if (!first) return '';
  if (first.season !== last.season) return ` — ${first.season} wk${first.week} to ${last.season} wk${last.week}`;
  return first.week === last.week ? ` — ${first.season} wk${first.week}` : ` — ${first.season} wks ${first.week}-${last.week}`;
}

const shortName = (name: string) => name.replace(/^(\S)\S*\s+/, '$1. ');

/** Port of ParlayGodEngine.nflPropLegs. Every leg is a perfect run at the lines those games had. */
export function nflPropLegs(players: Player[], trends: Record<string, NflPropPlayerTrends>, gameKey: string): ParlayLeg[] {
  return players.flatMap((player) => {
    const { team, opponent } = player;
    if (!team || !opponent) return [];
    const log = [...(trends[player.player_id]?.recent_game_log ?? [])].sort((a, b) => a.season - b.season || a.week - b.week);
    return player.markets.flatMap((market) => {
      const { line } = market;
      if (line === null || line === undefined) return [];
      const played = log.filter((game) => typeof game.actuals?.[market.key] === 'number' || game.markets?.[market.key]);
      const leg = (category: ParlayGodCategory, over: boolean, evidence: string, n: number): ParlayLeg[] => {
        const odds = over ? market.over_price : market.under_price;
        if (!oddsOk(odds)) return [];
        return [makeLeg({
          kind: 'prop', category, gameKey, matchupLabel: player.is_home ? `${opponent} @ ${team}` : `${team} @ ${opponent}`,
          gameTimeEt: player.kickoff ?? null, subject: shortName(player.player_name), teamAbbr: team, playerId: null, headshotUrl: player.headshot_url,
          betText: `${over ? 'Over' : 'Under'} ${line} ${market.label}`, odds: odds!, evidence, streakN: n, marketKey: market.key,
          prop: { player: player.player_name, playerId: player.player_id, line, over, label: market.label },
        })];
      };
      const recent = played.slice(-10);
      const grades = recent.map((game) => grade(game, market.key));
      const versus = played.filter((game) => game.opp?.toUpperCase() === opponent.toUpperCase());
      const versusGrades = versus.map((game) => grade(game, market.key)).filter((result) => result !== null);
      return [
        // A push or an ungraded game in the window breaks the run instead of extending it.
        ...(grades.length < MIN_SAMPLE ? []
          : grades.every((result) => result === true) ? leg('recentForm', true, `Hit in ${grades.length} straight${span(recent)}`, grades.length)
            : grades.every((result) => result === false) ? leg('recentForm', false, `Stayed under in ${grades.length} straight${span(recent)}`, grades.length) : []),
        ...(versusGrades.length >= MIN_SAMPLE && versusGrades.every(Boolean)
          ? leg('versusOpponent', true, `Hit in all ${versusGrades.length} vs ${opponent.toUpperCase()}${span(versus)}`, versusGrades.length) : []),
      ];
    });
  });
}
