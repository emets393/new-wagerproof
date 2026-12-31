import type { Sport } from '@/types/agent';
import { LINE_HAWK, PROP_DESK, PARLAY_PETE, type FeedAgent } from './FeedData';

interface SampleAgent extends FeedAgent {
  leagues: Sport[];
  /** Row indices in the same sample feed as the team demo. */
  picks: number[];
  /** Profit per graded pick in hundredths of a unit. Zero is a push. */
  results: number[];
}

const agents: SampleAgent[] = [
  {
    ...LINE_HAWK,
    leagues: ['nfl', 'nba', 'mlb'],
    picks: [1, 6, 2],
    results: [
      -100, 122, -100, -100, 91, -100, -100, 114, -100, 164, -100, 0, 91, 177, -100, 98, 112, -100, 93, -100, 139,
      100, -100, 112, 172, -100, 88, -100, 97, 0, 120, -100, -100, 120, 90, 152, -100, 96, 141, 91, 115, 145,
    ],
  },
  {
    ...PARLAY_PETE,
    leagues: ['mlb', 'nba'],
    picks: [6, 7, 8],
    results: [
      -100, 188, -100, -100, 141, 176, -100, -100, 254, -100, 141, -100, 273, 151, -100, -100, -100, 174, 142,
      -100, 215, 156, -100, 172, 265, -100, -100, -100, 136, 151, -100, -100, -100, 185,
    ],
  },
  {
    ...PROP_DESK,
    leagues: ['nba'],
    picks: [3, 5, 0],
    results: [
      108, -100, -100, 80, -100, 100, 146, -100, -100, -100, 80, -100, 156, 87, 99, 81, -100, 123, 89, -100, -100,
      98, 152, -100, -100, 78, -100, -100, 86, 105, 108, 81, -100, 100, -100, 145, 81, -100, -100, 156, 86,
    ],
  },
  {
    id: 'edge',
    name: 'Sharp Edge',
    color: '#23c9a1',
    spriteIndex: 6,
    leagues: ['nba', 'nfl'],
    picks: [1, 2, 7],
    results: [
      -100, 114, 85, -100, 107, -100, 153, -100, 86, 0, -100, 165, 92, -100, 105, 86, -100, 130, -100, 95, 104,
      -100, 160, -100, 83, -100, 91, 112, -100, 114, 0, -100, 86, -100, 106, 154, -100, 85, -100, 166, -100, 91,
    ],
  },
  {
    id: 'diamond',
    name: 'Diamond Bot',
    color: '#f075a7',
    spriteIndex: 4,
    leagues: ['mlb'],
    picks: [4, 6, 8],
    results: [
      108, -100, 80, -100, -100, 101, -100, 145, 81, -100, 156, 87, -100, -100, 99, -100, 82, 122, 90, 98, -100,
      152, 78, -100, -100, 86,
    ],
  },
  {
    id: 'chalk',
    name: 'Chalk King',
    color: '#ecb94b',
    spriteIndex: 3,
    leagues: ['nfl', 'nba'],
    picks: [2, 5, 0],
    results: [
      123, -100, 91, -100, -100, -100, 115, 165, -100, -100, 92, 178, 98, 113, -100, -100, 93, 139, -100, -100,
      -100, 102, 112, -100, 172, 89, -100, -100, -100,
    ],
  },
];

export const NEW_PICKS = 9;

function history(agent: SampleAgent) {
  const series = [{ wins: 0, losses: 0, pushes: 0, net: 0 }];
  for (const result of agent.results) {
    const previous = series[series.length - 1];
    series.push({
      wins: previous.wins + Number(result > 0),
      losses: previous.losses + Number(result < 0),
      pushes: previous.pushes + Number(result === 0),
      net: previous.net + result,
    });
  }
  return { ...agent, series };
}

const profiles = agents.map(history);

// The chart, recent results and rank share one snapshot per graded pick.
export function standings(graded: number) {
  const rows = profiles.map((agent) => {
    const pending = agent.id === LINE_HAWK.id ? NEW_PICKS - graded : 0;
    const count = agent.results.length - pending;
    const score = agent.series[count];
    const record = [score.wins, score.losses];
    if (score.pushes) record.push(score.pushes);
    return {
      ...agent,
      count,
      net: score.net,
      units: (score.net >= 0 ? '+' : '−') + (Math.abs(score.net) / 100).toFixed(2) + 'u',
      rate: ((score.wins * 100) / (score.wins + score.losses)).toFixed(1) + '%',
      record: record.join('–'),
    };
  });
  // Keep the same DOM nodes in place so CSS can move them between ranks.
  const sorted = [...rows].sort((a, b) => b.net - a.net);
  return rows.map((row) => ({ ...row, rank: sorted.indexOf(row) + 1 }));
}

export type RankedAgent = ReturnType<typeof standings>[number];
