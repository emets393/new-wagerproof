import { supabase } from '@/integrations/supabase/client';
import { collegeFootballSupabase } from '@/integrations/supabase/college-football-client';
import type { BetslipLinkRow } from '@/features/betslip/types';
import { resolveNflPropPagesWeek } from '@/features/games/api/footballSlate';
import type { GamesSport } from '@/features/games/types';
import {
  fetchNbaSlateProps, flagKeys, isOut, num, pickSide, signalSentence,
  type NbaPropDef, type NbaSlateProp,
} from '@/features/nbaProps/nbaPropsApi';
import { etDate, gameKey } from '@/features/watchlist/bet';
import type { AgentTicket, PickAgent, PropCandidate } from './buildPicks';

export type PricedRow = BetslipLinkRow & { game: string };

/** One posted NBA line in the shape Picks, Search and the prop page all save from. */
export function nbaCandidate(row: NbaSlateProp, defs: Record<string, NbaPropDef>): PropCandidate | null {
  const line = num(row.line);
  if (line === null || !row.player_name || !row.market || isOut(row.report_status)) return null;
  const [signal] = flagKeys(row.flags);
  const values = [...(row.recent_games ?? [])]
    .sort((a, b) => String(a.date ?? '').localeCompare(String(b.date ?? '')))
    .flatMap((game) => {
      const value = num(game.value);
      return value === null ? [] : [value];
    });
  return {
    sport: 'nba',
    gameId: row.game_id ? String(row.game_id) : null,
    teams: [row.home_abbr ?? '', row.away_abbr ?? ''],
    gameDate: row.game_date ?? '',
    startsAt: row.commence_time,
    player: row.player_name,
    playerId: row.athlete_id == null ? null : String(row.athlete_id),
    headshot: row.headshot_url ?? null,
    playerTeam: row.team ?? null,
    market: row.market,
    marketLabel: row.market_label || row.market.replace(/^player_/, '').replace(/_/g, ' '),
    line,
    side: pickSide(row, defs),
    overPrice: num(row.over_price),
    underPrice: num(row.under_price),
    values,
    reason: signal ? signalSentence(signal, row.flag_detail) ?? defs[signal]?.one_liner ?? null : null,
  };
}

/** Same cache entry as the NBA props board, so opening a player never waits on a second download. */
export const nbaSlateQuery = { queryKey: ['nba-slate-props'], queryFn: fetchNbaSlateProps, staleTime: 5 * 60_000 };

export async function fetchNflProps(): Promise<PropCandidate[]> {
  const { season, week } = await resolveNflPropPagesWeek();
  const { data, error } = await collegeFootballSupabase
    .from('nfl_prop_spotlight')
    .select('player_id,player_name,team,opponent,market,market_label,side,line,narrative,result,kickoff')
    .eq('season', season)
    .eq('week', week)
    .order('board_rank', { ascending: true });
  if (error) throw error;
  return (data ?? []).flatMap((row): PropCandidate[] => {
    const line = num(row.line);
    const side = String(row.side ?? '').toLowerCase();
    if (line === null || row.result || (side !== 'over' && side !== 'under')) return [];
    return [{
      sport: 'nfl',
      gameId: null,
      teams: [row.team ?? '', row.opponent ?? ''],
      gameDate: row.kickoff ? etDate(new Date(row.kickoff)) : '',
      startsAt: row.kickoff ?? null,
      player: row.player_name,
      playerId: row.player_id ? String(row.player_id) : null,
      headshot: null,
      playerTeam: row.team ?? null,
      market: row.market,
      marketLabel: row.market_label || row.market,
      line,
      side,
      overPrice: null,
      underPrice: null,
      values: [],
      reason: row.narrative ?? null,
    }];
  });
}

/** Open tickets from the viewer's own and followed agents, today onward. */
export async function fetchAgentTickets(agents: PickAgent[]): Promise<AgentTicket[]> {
  if (!agents.length) return [];
  const byId = new Map(agents.map((agent) => [agent.id, agent]));
  const ids = [...byId.keys()];
  const today = etDate();
  const [straight, parlays] = await Promise.all([
    (supabase as any)
      .from('avatar_picks')
      .select('id,avatar_id,game_id,sport,matchup,game_date,bet_type,period,pick_selection,odds,confidence,reasoning_text,prop_player,prop_market')
      .in('avatar_id', ids)
      .eq('result', 'pending')
      .gte('game_date', today)
      .order('created_at', { ascending: false }),
    (supabase as any)
      .from('avatar_parlays')
      .select('id,avatar_id,confidence,reasoning_text,legs:avatar_parlay_legs(*)')
      .in('avatar_id', ids)
      .eq('result', 'pending')
      .order('created_at', { ascending: false }),
  ]);
  if (straight.error) throw straight.error;
  if (parlays.error) throw parlays.error;

  const toTicket = (row: any, parent: { avatar_id: string; confidence: number | null; reasoning_text: string | null }): AgentTicket[] => {
    const agent = byId.get(parent.avatar_id);
    if (!agent || !row.pick_selection) return [];
    return [{
      id: String(row.id),
      agent,
      sport: String(row.sport).toLowerCase(),
      gameId: String(row.game_id),
      matchup: row.matchup ?? '',
      gameDate: row.game_date ?? '',
      betType: row.bet_type,
      period: row.period ?? null,
      selection: row.pick_selection,
      odds: row.odds ?? null,
      reasoning: parent.reasoning_text ?? '',
      confidence: num(parent.confidence),
      player: row.prop_player ?? null,
      playerMarket: row.prop_market ?? null,
    }];
  };
  return [
    ...(straight.data ?? []).flatMap((row: any) => toTicket(row, row)),
    ...(parlays.data ?? []).flatMap((parlay: any) =>
      (parlay.legs ?? [])
        .filter((leg: any) => leg.leg_result === 'pending' && (leg.game_date ?? '') >= today)
        .flatMap((leg: any) => toTicket(leg, parlay))),
  ];
}

const SELECT = 'game_id, bookmaker_key, bookmaker_title, market, selection, player, point, price, link, sid, event_link, updated_at';
const PAGE = 1000;

/** Book rows for several games at once. Pages through, because one busy slate passes the 1,000-row cap. */
export async function fetchBookRows(sport: GamesSport, gameIds: string[], markets: string[]): Promise<PricedRow[]> {
  const rows: PricedRow[] = [];
  for (let start = 0; start < gameIds.length; start += 40) {
    const ids = gameIds.slice(start, start + 40);
    for (let page = 0; page < 5; page += 1) {
      const { data, error } = await collegeFootballSupabase
        .from('betslip_links_live')
        .select(SELECT)
        .eq('sport', sport)
        // The two sources disagree on case for football ids.
        .in('game_id', [...new Set(ids.flatMap((id) => [id, id.toUpperCase(), id.toLowerCase()]))])
        .in('market', markets)
        .order('game_id', { ascending: true })
        .order('bookmaker_key', { ascending: true })
        .order('market', { ascending: true })
        .order('selection', { ascending: true })
        .order('player', { ascending: true })
        .range(page * PAGE, page * PAGE + PAGE - 1);
      if (error) throw error;
      (data ?? []).forEach((row) => rows.push({
        ...(row as BetslipLinkRow), player: row.player || '', game: gameKey({ sport, gameId: String(row.game_id) }),
      }));
      if ((data ?? []).length < PAGE) break;
    }
  }
  return rows;
}
