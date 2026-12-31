import { collegeFootballSupabase } from '@/integrations/supabase/college-football-client';
import type { GamesSport } from '@/features/games/types';
import type { SavedPick } from './bet';
import { gameKey } from './bet';
import type { FinalStat, GameFinal } from './grade';

const NFL_STAT: Record<string, string> = {
  player_pass_yds: 'pass_yds',
  player_pass_tds: 'pass_tds',
  player_rush_yds: 'rush_yds',
  player_reception_yds: 'rec_yds',
  player_receptions: 'receptions',
};

interface Score { game_id: string; home_score: number | null; away_score: number | null }

/**
 * Reads the same final-score tables the agent grader uses. Mirrors the native
 * WatchlistResultsService, minus halves: web never saves a first-half pick.
 */
async function fetchScores(sport: GamesSport, ids: string[]): Promise<Score[]> {
  if (sport === 'mlb') {
    const { data, error } = await collegeFootballSupabase
      .from('mlb_training_snapshots')
      .select('game_pk,runs_scored,runs_allowed')
      .eq('home_away', 'home')
      .not('result_filled_at', 'is', null)
      .in('game_pk', ids.map(Number).filter(Number.isFinite));
    if (error) throw error;
    return (data ?? []).map((row) => ({
      game_id: String(row.game_pk), home_score: row.runs_scored, away_score: row.runs_allowed,
    }));
  }
  const football = sport === 'nfl' || sport === 'cfb';
  const { data, error } = await collegeFootballSupabase
    .from(football ? 'football_game_results' : 'all_game_results')
    .select('game_id,home_score,away_score')
    .eq('league', sport.toUpperCase())
    .in('game_id', ids.map((id) => id.toUpperCase()));
  if (error) throw error;
  return (data ?? []).map((row) => ({ ...row, game_id: String(row.game_id) })) as Score[];
}

async function fetchStats(sport: GamesSport, gameId: string): Promise<FinalStat[]> {
  if (sport === 'nba') {
    const { data, error } = await collegeFootballSupabase
      .from('nba_slate_props')
      .select('athlete_id,player_name,market,actual_value,result')
      .eq('game_id', gameId);
    if (error) throw error;
    return (data ?? []).filter((row) => row.result != null).map((row) => ({
      playerId: String(row.athlete_id),
      name: row.player_name ?? '',
      market: row.market ?? '',
      value: row.actual_value == null ? null : Number(row.actual_value),
      voided: row.result === 'void',
    }));
  }
  if (sport !== 'nfl') return [];
  const { data: slate, error } = await collegeFootballSupabase
    .from('nfl_slate_props')
    .select('season,week,player_id,player_name,market')
    .eq('game_id', gameId.toUpperCase());
  if (error) throw error;
  const players = (slate ?? []).filter((row) => row.player_id);
  if (!players.length) return [];
  const { data: logs, error: logsError } = await collegeFootballSupabase
    .from('nfl_player_game_logs')
    .select('player_id,pass_yds,pass_tds,rush_yds,rec_yds,receptions')
    .eq('season', players[0].season)
    .eq('week', players[0].week)
    .in('player_id', [...new Set(players.map((row) => String(row.player_id)))]);
  if (logsError) throw logsError;
  const byPlayer = new Map((logs ?? []).map((row) => [String(row.player_id), row as Record<string, unknown>]));
  return players.flatMap((row) => {
    const value = byPlayer.get(String(row.player_id))?.[NFL_STAT[row.market] ?? ''];
    if (value == null) return [];
    return [{ playerId: String(row.player_id), name: row.player_name ?? '', market: row.market, value: Number(value), voided: false }];
  });
}

export async function fetchFinals(picks: SavedPick[]): Promise<Record<string, GameFinal>> {
  const bySport = new Map<GamesSport, SavedPick[]>();
  picks.forEach((pick) => bySport.set(pick.sport, [...(bySport.get(pick.sport) ?? []), pick]));
  const finals: Record<string, GameFinal> = {};
  const outcomes = await Promise.allSettled([...bySport].map(async ([sport, list]) => {
    const scores = await fetchScores(sport, [...new Set(list.map((pick) => pick.gameId))]);
    await Promise.all(scores.map(async (score) => {
      if (score.home_score == null || score.away_score == null) return;
      const gameId = score.game_id;
      const hasProp = list.some((pick) => (pick.player || pick.ticket?.legs.some((leg) => leg.player)) && pick.gameId.toLowerCase() === gameId.toLowerCase());
      // Box scores can lag the final. Leave props pending rather than hide the team result.
      const stats = hasProp ? await fetchStats(sport, gameId).catch(() => []) : [];
      finals[gameKey({ sport, gameId })] = { home: score.home_score, away: score.away_score, stats };
    }));
  }));
  if (outcomes.length > 0 && outcomes.every((outcome) => outcome.status === 'rejected')) {
    throw (outcomes[0] as PromiseRejectedResult).reason;
  }
  return finals;
}
