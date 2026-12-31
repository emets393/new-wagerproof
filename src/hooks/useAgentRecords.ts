import { useQuery } from '@tanstack/react-query';
import { supabase } from '@/integrations/supabase/client';
import { etDate } from '@/features/watchlist/bet';
import { gradeTickets, type AgentGrade } from '@/utils/agentGrade';
import { tallyRecords, weekForm, type AgentWindows } from '@/utils/agentRecords';

const PAGE = 1000;
const GRADED = ['won', 'lost', 'push'];

async function fetchAll(build: () => any): Promise<any[]> {
  const rows: any[] = [];
  // Supabase caps a response at 1,000 rows; an unpaged read would quietly undercount busy agents.
  for (let page = 0; page < 20; page += 1) {
    const { data, error } = await build().range(page * PAGE, page * PAGE + PAGE - 1);
    if (error) throw error;
    rows.push(...(data ?? []));
    if ((data ?? []).length < PAGE) break;
  }
  return rows;
}

export interface AgentRecordSet extends AgentWindows {
  form: number[];
  grade: AgentGrade | null;
}

async function fetchRecords(agentIds: string[]): Promise<Record<string, AgentRecordSet>> {
  // All time, not 90 days: the grade needs every settled ticket.
  const [picks, parlays] = await Promise.all([
    fetchAll(() => (supabase as any)
      .from('avatar_picks')
      .select('id,avatar_id,result,game_date,odds,units')
      .in('avatar_id', agentIds)
      .in('result', GRADED)
      .order('id', { ascending: true })),
    fetchAll(() => (supabase as any)
      .from('avatar_parlays')
      .select('id,avatar_id,result,target_date,created_at,combined_odds,units')
      .in('avatar_id', agentIds)
      .in('result', GRADED)
      .order('id', { ascending: true })),
  ]);
  const rows = [
    ...picks.map((row) => ({ agentId: row.avatar_id, result: row.result, date: String(row.game_date).slice(0, 10), stake: row.units, odds: row.odds, parlay: false })),
    // One parlay ticket is one result, matching avatar_performance_cache.
    ...parlays.map((row) => ({
      agentId: row.avatar_id, result: row.result, date: row.target_date ?? etDate(new Date(row.created_at)), stake: row.units, odds: row.combined_odds, parlay: true,
    })),
  ];
  const today = etDate();
  const windows = tallyRecords(agentIds, rows, today);
  return Object.fromEntries(agentIds.map((id) => {
    const own = rows.filter((row) => row.agentId === id);
    return [id, { ...windows[id], form: weekForm(own, today), grade: gradeTickets(own) }];
  }));
}

/** Real 7, 30 and 90 day records, the week's trend and the all-time grade, from graded tickets. */
export function useAgentRecords(agentIds: string[], enabled = true) {
  const ids = [...new Set(agentIds)].sort();
  return useQuery({
    queryKey: ['agents', 'records', ids.join(','), etDate()],
    queryFn: () => fetchRecords(ids),
    enabled: enabled && ids.length > 0,
    staleTime: 5 * 60_000,
  });
}
