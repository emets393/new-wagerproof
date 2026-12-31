/** Port of the native AgentGrade.swift. Same constants, so a web stamp matches the phone. */
export interface GradeTicket {
  result: string;
  stake: number;
  odds: string | null;
  /** A won parlay's settled decimal price, after pushed legs drop out. */
  settledDecimal?: number | null;
  parlay?: boolean;
}

export interface AgentGrade {
  letter: string;
  score: number;
  decided: number;
  net: number;
  roi: number;
  winRate: number;
  breakEven: number;
}

const STANDARD_PAYOUT = 100 / 110;
const MINIMUM_DECIDED = 20;
const MINIMUM_PRICED_SHARE = 0.9;
const LETTERS: Array<[number, string]> = [
  [97, 'A+'], [93, 'A'], [90, 'A−'], [87, 'B+'], [83, 'B'], [80, 'B−'], [77, 'C+'], [73, 'C'], [70, 'C−'], [67, 'D+'], [63, 'D'], [60, 'D−'], [0, 'F'],
];
/** Points for a return in percent. At -110, winning 55% returns +5%. */
const CURVE = [[-25, 0], [-10, 50], [-4.5, 65], [0, 75], [5, 90], [12, 100]];

function points(value: number): number {
  if (value <= CURVE[0][0]) return CURVE[0][1];
  for (let i = 1; i < CURVE.length; i += 1) {
    const [x0, y0] = CURVE[i - 1];
    const [x1, y1] = CURVE[i];
    if (value <= x1) return y0 + ((value - x0) / (x1 - x0)) * (y1 - y0);
  }
  return 100;
}

function price(ticket: GradeTicket): { payout: number; priced: boolean } {
  if (ticket.result === 'won' && ticket.settledDecimal && ticket.settledDecimal > 1) return { payout: ticket.settledDecimal - 1, priced: true };
  const odds = Number(ticket.odds);
  // American odds are never between -100 and +100.
  if (!ticket.odds || !Number.isFinite(odds) || Math.abs(odds) < 100) return { payout: ticket.parlay ? 1 : STANDARD_PAYOUT, priced: false };
  return { payout: odds > 0 ? odds / 100 : 100 / -odds, priced: true };
}

/** Null until an agent has 20 decided tickets with real prices. Describes past results only. */
export function gradeTickets(tickets: GradeTicket[]): AgentGrade | null {
  const rows = tickets.filter((ticket) => ticket.result === 'won' || ticket.result === 'lost').map((ticket) => {
    const { payout, priced } = price(ticket);
    const won = ticket.result === 'won';
    const stake = Number(ticket.stake) > 0 ? Number(ticket.stake) : 0;
    return { won, stake, payout, priced: priced && stake > 0, profit: won ? stake * payout : -stake };
  });
  const decided = rows.length;
  const priced = rows.filter((row) => row.priced);
  if (decided < MINIMUM_DECIDED || priced.length / decided < MINIMUM_PRICED_SHARE) return null;

  const sum = (list: number[]) => list.reduce((total, value) => total + value, 0);
  const net = sum(rows.map((row) => row.profit));
  const roi = net / sum(rows.map((row) => row.stake));
  const breakEven = sum(priced.map((row) => 1 / (1 + row.payout))) / priced.length;
  const adjusted = priced.filter((row) => row.won).length / priced.length - breakEven + 110 / 210;
  const stake = sum(priced.map((row) => row.stake));
  // Uneven stakes and long odds carry less evidence than the same count of even -110 bets.
  const sample = stake ** 2 / sum(priced.map((row) => row.stake ** 2 * Math.max(1, row.payout / STANDARD_PAYOUT)));

  let score = 0.45 * points(roi * 100) + 0.25 * points(net) + 0.3 * points((adjusted * (1 + STANDARD_PAYOUT) - 1) * 100);
  score = 70 + (score - 70) * Math.min(1, Math.sqrt(sample / 100));
  if (net < 0) score = Math.min(score, 72);
  else if (net - Math.max(...rows.map((row) => row.profit)) <= 0) score = Math.min(score, 79);
  const rounded = Math.round(Math.min(100, Math.max(0, score)));
  return {
    score: rounded, letter: LETTERS.find(([floor]) => rounded >= floor)![1], decided, net, roi, breakEven,
    winRate: rows.filter((row) => row.won).length / decided,
  };
}
