import type { PropCandidate } from '@/features/picks/buildPicks';
import type { MatchupGame } from '@/types/mlb-matchups';
import type { MlbPlayerPropRow } from '@/types/mlb-player-props';
import { defaultLine, lineEntry, marketLabel } from '@/utils/mlbPlayerProps';
import { mlbHeadshotUrl } from '@/utils/mlbPitcherMatchups';

/** One posted MLB line as a Watchlist candidate. Null when the ladder is empty. */
export function mlbCandidate(row: MlbPlayerPropRow, game: MatchupGame, line = defaultLine(row.lines)): PropCandidate | null {
  const entry = line === null ? null : lineEntry(row.lines, line);
  if (!entry) return null;
  return {
    sport: 'mlb', gameId: String(game.game_pk), teams: [game.away_abbr, game.home_abbr],
    gameDate: game.official_date, startsAt: game.game_time ?? null,
    player: row.player_name, playerId: String(row.player_id), headshot: mlbHeadshotUrl(row.player_id, 213), playerTeam: null,
    market: row.market, marketLabel: marketLabel(row.market), line: entry.line, side: null,
    overPrice: entry.over, underPrice: entry.under, values: [], reason: null,
  };
}
