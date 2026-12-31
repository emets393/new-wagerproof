import { describe, expect, it } from 'vitest';
import { gradeTickets, type GradeTicket } from './agentGrade';
import { weekForm } from './agentRecords';

const tickets = (wins: number, losses: number): GradeTicket[] => [
  ...Array.from({ length: wins }, () => ({ result: 'won', stake: 1, odds: '-110' })),
  ...Array.from({ length: losses }, () => ({ result: 'lost', stake: 1, odds: '-110' })),
];

describe('agent grade', () => {
  it('waits for twenty decided tickets', () => {
    expect(gradeTickets(tickets(19, 0))).toBeNull();
    expect(gradeTickets(tickets(12, 8))).not.toBeNull();
  });
  it('ranks a winning record above a losing one', () => {
    const good = gradeTickets(tickets(60, 40))!;
    const bad = gradeTickets(tickets(40, 60))!;
    expect(good.score).toBeGreaterThan(bad.score);
    expect(good.net).toBeGreaterThan(0);
    expect(bad.letter).toMatch(/^[DF]/);
  });
});

it('runs a week of results as a trend and ignores older ones', () => {
  expect(weekForm([
    { result: 'won', date: '2026-12-30' }, { result: 'lost', date: '2026-12-28' },
    { result: 'push', date: '2026-12-27' }, { result: 'won', date: '2026-12-01' },
  ], '2026-12-30')).toEqual([0, 0, 0, 0, 0, -1, -1, 0]);
});
