import { collegeFootballSupabase } from '@/integrations/supabase/college-football-client';
import { etDate } from '@/features/watchlist/bet';
import type { Sport } from '@/types/agent';
import { buildSportReport, footballSlate, todaySlate, unavailableSport, type SportReport, type SwarmRow, type SwarmSource } from './swarm';

const PAGE = 1000;
// These boards aren't in the generated types.
const db = collegeFootballSupabase as any;

async function rows(query: PromiseLike<{ data: unknown; error: unknown }>): Promise<SwarmRow[]> {
  const { data, error } = await query;
  if (error) throw error;
  return (data ?? []) as SwarmRow[];
}

/** A full NFL week sits right at the server's 1,000-row response limit. */
async function pages(query: () => any): Promise<SwarmRow[]> {
  const all: SwarmRow[] = [];
  for (;;) {
    const page = await rows(query().order('id', { ascending: true }).range(all.length, all.length + PAGE - 1));
    all.push(...page);
    if (page.length < PAGE) return all;
  }
}

/** One dead board must not take the others with it. */
const source = (load: () => Promise<SwarmRow[]>): Promise<SwarmSource> => load().catch(() => 'failed' as const);

async function football(sport: 'nfl' | 'cfb', now: Date): Promise<SportReport> {
  const slate = footballSlate(await rows(db.from(`${sport}_slate_feed`)
    .select('game:game_id,season,week,start:kickoff').gt('kickoff', now.toISOString()).order('kickoff', { ascending: true }).limit(300)), now);
  const weekly = (table: string, columns: string) => source(async () => (await Promise.all(slate.weeks.map((week) =>
    pages(() => db.from(table).select(columns).eq('season', week.season).eq('week', week.week))))).flat());
  const [picks, props] = await Promise.all([
    weekly(`${sport}_slate_picks`, 'game:game_id,market:bet_type,recommendation,has_play,display_only,updated:created_at'),
    sport === 'cfb' ? 'notCovered' as const : weekly('nfl_slate_props', 'game:game_id,player:player_id,market,tier:rank_tier,rank:rank_pos,updated:created_at'),
  ]);
  return buildSportReport({ sport, slate, picks, props, now });
}

async function nba(now: Date): Promise<SportReport> {
  const day = etDate(now);
  const [games, picks, props, defs] = await Promise.all([
    rows(db.from('nba_input_values_view').select('game:game_id,start:tipoff_time_et').eq('game_date', day)),
    source(() => rows(db.from('nba_slate_flags').select('game:game_id,market,side,tier,updated:updated_at').eq('game_date', day))),
    source(() => pages(() => db.from('nba_slate_props')
      .select('game:game_id,player:athlete_id,market,market_label,flags,status:report_status,start:commence_time,updated:updated_at').eq('game_date', day))),
    // Most signal names end in their side, so the props still count without this.
    db.from('nba_prop_defs').select('signal_key,bet_direction').then(({ data }: any) => data ?? [], () => []),
  ]);
  const sides = Object.fromEntries((defs as Array<{ signal_key: string; bet_direction: string | null }>).flatMap((row) => (row.bet_direction ? [[row.signal_key, row.bet_direction]] : [])));
  return buildSportReport({ sport: 'nba', slate: todaySlate(games, now), picks, props, sides, now });
}

async function ncaab(now: Date): Promise<SportReport> {
  const day = etDate(now);
  const [games, picks] = await Promise.all([
    rows(db.from('v_cbb_input_values').select('game:game_id,start:start_utc').eq('game_date_et', day)),
    source(() => rows(db.from('ncaab_slate_flags').select('game:game_id,market,side,tier,updated:updated_at').eq('game_date', day))),
  ]);
  return buildSportReport({ sport: 'ncaab', slate: todaySlate(games, now), picks, props: 'notCovered', now });
}

async function mlb(now: Date): Promise<SportReport> {
  const day = etDate(now);
  const [games, picks, props] = await Promise.all([
    rows(db.from('mlb_games_today').select('game:game_pk,start:game_time_et,completed:is_completed,postponed:is_postponed').eq('official_date', day)),
    source(async () => {
      const { data, error } = await db.from('mlb_regression_report').select('suggested_picks,generated_at').eq('report_date', day).limit(1);
      if (error) throw error;
      return (data ?? []).flatMap((report: any) => (report.suggested_picks ?? []).map((pick: any): SwarmRow => ({
        game: pick.game_pk, market: pick.bet_type, tier: pick.perfect_storm_tier, updated: report.generated_at,
      })));
    }),
    // The odds table is everything screened. The picks table is the shortlist.
    source(async () => (await Promise.all([
      pages(() => db.from('mlb_player_props').select('game:game_pk,player:player_id,market,updated:updated_at').eq('official_date', day)),
      rows(db.from('mlb_player_prop_picks').select('game:game_pk,player:player_id,market,market_label,tier,start:game_time,updated:last_updated_at').eq('report_date', day)),
    ])).flat()),
  ]);
  return buildSportReport({ sport: 'mlb', slate: todaySlate(games, now), picks, props, now });
}

/** Reads the published boards for one sport. It never starts research and never touches an agent. */
export async function fetchSportReport(sport: Sport, now = new Date()): Promise<SportReport> {
  try {
    if (sport === 'nfl' || sport === 'cfb') return await football(sport, now);
    return await (sport === 'nba' ? nba(now) : sport === 'ncaab' ? ncaab(now) : mlb(now));
  } catch {
    return unavailableSport(sport);
  }
}
