export const RECORD_WINDOWS = [7, 30, 90] as const;
export type RecordWindow = (typeof RECORD_WINDOWS)[number];
export interface WindowRecord { wins: number; losses: number; pushes: number }
export type AgentWindows = Record<RecordWindow, WindowRecord>;
export interface GradedRow { agentId: string; result: string; date: string }

/** Rolling windows ending today (YYYY-MM-DD, ET). A 7 day window is today and the six days before it. */
export function tallyRecords(agentIds: string[], rows: GradedRow[], today: string): Record<string, AgentWindows> {
  const empty = (): WindowRecord => ({ wins: 0, losses: 0, pushes: 0 });
  const out: Record<string, AgentWindows> = Object.fromEntries(agentIds.map((id) => [id, { 7: empty(), 30: empty(), 90: empty() }]));
  const end = Date.parse(`${today}T00:00:00Z`);
  rows.forEach((row) => {
    const age = (end - Date.parse(`${row.date.slice(0, 10)}T00:00:00Z`)) / 86_400_000;
    const windows = out[row.agentId];
    const key = row.result === 'won' ? 'wins' : row.result === 'lost' ? 'losses' : row.result === 'push' ? 'pushes' : null;
    if (!windows || !key || !(age >= 0)) return;
    RECORD_WINDOWS.forEach((days) => { if (age < days) windows[days][key] += 1; });
  });
  return out;
}

export const recordText = (record: WindowRecord) =>
  `${record.wins}–${record.losses}${record.pushes ? `–${record.pushes}` : ''}`;

/** Pushes don't count for or against the win rate. */
export function recordWinRate(record: WindowRecord): number | null {
  const decided = record.wins + record.losses;
  return decided ? record.wins / decided : null;
}

/** Running wins minus losses across the last seven days, for the row's small trend line. */
export function weekForm(rows: Array<Pick<GradedRow, 'result' | 'date'>>, today: string): number[] {
  const end = Date.parse(`${today}T00:00:00Z`);
  const days = Array.from({ length: 7 }, () => 0);
  rows.forEach((row) => {
    const age = (end - Date.parse(`${row.date.slice(0, 10)}T00:00:00Z`)) / 86_400_000;
    if (age >= 0 && age < 7) days[6 - age] += row.result === 'won' ? 1 : row.result === 'lost' ? -1 : 0;
  });
  let total = 0;
  return [0, ...days.map((day) => (total += day))];
}
