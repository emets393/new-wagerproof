import { collegeFootballSupabase } from '@/integrations/supabase/college-football-client';
import type { BetslipLinkRow } from './types';

const SELECT =
  'bookmaker_key, bookmaker_title, market, selection, player, point, price, link, sid, event_link, updated_at';

export async function fetchBetslipLinks(sport: string, gameId: string): Promise<BetslipLinkRow[]> {
  const { data, error } = await collegeFootballSupabase
    .from('betslip_links_live')
    .select(SELECT)
    .eq('sport', sport)
    .ilike('game_id', String(gameId));
  if (error) throw error;
  return ((data || []) as BetslipLinkRow[]).map((row) => ({
    ...row,
    player: row.player || '',
    event_link: row.event_link || null,
  }));
}

/** NFL prop pages do not carry our game id. Resolve it from a live prop row. */
export async function resolveGameIdByPlayer(sport: string, player: string): Promise<string | null> {
  const name = player.trim();
  if (!name) return null;
  const { data, error } = await collegeFootballSupabase
    .from('betslip_links_live')
    .select('game_id')
    .eq('sport', sport)
    .ilike('player', name)
    .limit(1);
  if (error) throw error;
  return data?.[0]?.game_id ? String(data[0].game_id) : null;
}
