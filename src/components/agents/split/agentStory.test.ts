import { describe, expect, it } from 'vitest';
import type { AgentHistoryItem } from './AgentPicksSection';
import { buildActivity, type AgentRunRow } from './agentActivity';
import { agentMessage } from './agentStatus';

const TODAY = '2026-12-31';
const pick = (id: string, change: object = {}) => ({ id, result: 'pending', game_date: TODAY, created_at: '2026-12-31T15:00:00Z', bet_type: 'spread', ...change });
const item = (id: string, change: object = {}) => {
  const row = pick(id, change);
  return { kind: 'pick', date: row.game_date, createdAt: row.created_at, pick: row } as unknown as AgentHistoryItem;
};
type Said = Parameters<typeof agentMessage>[0];
const say = (agent: object, change: Partial<Said> = {}) => agentMessage({
  agent: { is_active: true, performance: null, preferred_sports: ['nba'], personality_params: {}, ...agent } as unknown as Said['agent'],
  picks: [pick('a')] as unknown as Said['picks'], today: TODAY, ran: true, ...change,
}).update;

describe('agentMessage', () => {
  it('says the most current true thing first', () => {
    expect(say({ is_active: false, performance: { current_streak: 5 } })).toBe('I’m paused.');
    expect(say({ performance: { current_streak: 3 } })).toBe('I’ve won 3 straight.');
    expect(say({}, { picks: [], ran: false })).toBe('Ready to check the board.');
  });
});

describe('buildActivity', () => {
  const agent = { created_at: '2026-12-01T12:00:00Z', preferred_sports: ['nba'] };
  const now = Date.parse('2026-12-31T20:00:00Z');
  it('groups tickets published together and ends with the agent being created', () => {
    const events = buildActivity({ items: [item('a'), item('b', { bet_type: 'total', created_at: '2026-12-31T15:00:20Z' })], runs: [] as AgentRunRow[], agent, now });
    expect(events[0]).toMatchObject({ title: '2 picks published', detail: '1 spread, 1 total' });
    expect(events.at(-1)?.icon).toBe('created');
    expect(events).toHaveLength(2);
  });
});
