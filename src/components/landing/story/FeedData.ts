/** Sample rows for the landing feed. Wording follows the app's Picks page (features/picks/format.ts). */
export type FeedMarket = 'spread' | 'moneyline' | 'over' | 'under' | 'other';

export interface FeedAgent {
  id: string;
  name: string;
  spriteIndex: number;
  color: string;
}

export interface FeedTeam {
  abbr: string;
  logo: string;
  color: string;
}

export interface FeedPick {
  title: string;
  market: FeedMarket;
  meta: string;
  odds: string;
  /** The model or recent-games line under the title. */
  read: [lead: string, detail: string];
  teams: [FeedTeam, FeedTeam];
  player?: { initials: string; photo: string; side: 0 | 1 };
  /** Agents who take this row when it reaches them. The first one does the picking. */
  agents?: FeedAgent[];
  confidence?: number;
}

export const LINE_HAWK: FeedAgent = { id: 'line-hawk', name: 'Line Hawk', spriteIndex: 7, color: '#3b82f6' };
export const PROP_DESK: FeedAgent = { id: 'prop-desk', name: 'Prop Desk', spriteIndex: 1, color: '#ff8247' };
export const PARLAY_PETE: FeedAgent = {
  id: 'parlay-pete',
  name: 'Parlay Pete',
  spriteIndex: 2,
  color: '#a16dff',
};

const team = (league: 'nba' | 'nfl' | 'mlb', abbr: string, color: string): FeedTeam => ({
  abbr,
  color,
  logo: `/agent-tour/teams/${league}-${abbr.toLowerCase()}.png`,
});
const bos = team('nba', 'BOS', '#007a33'),
  mia = team('nba', 'MIA', '#98002e');
const lad = team('mlb', 'LAD', '#e7edf3'),
  sd = team('mlb', 'SD', '#e7edf3');
const kc = team('nfl', 'KC', '#e31837'),
  okc = team('nba', 'OKC', '#007ac1');
const lal = team('nba', 'LAL', '#552583'),
  gs = team('nba', 'GS', '#1d428a');

export const FEED: FeedPick[] = [
  {
    title: 'Over 221.5',
    market: 'over',
    meta: 'CHI @ IND · NBA · 7:00 PM ET',
    odds: '−109',
    read: ['Model 226', '4.5 pt gap'],
    teams: [team('nba', 'CHI', '#ce1141'), team('nba', 'IND', '#002d62')],
  },
  {
    title: 'Celtics −3.5',
    market: 'spread',
    meta: 'BOS @ MIA · NBA · 7:30 PM ET',
    odds: '−110',
    read: ['Model −6.4', '2.9 pt gap'],
    teams: [bos, mia],
    agents: [LINE_HAWK],
    confidence: 4,
  },
  {
    title: 'Chiefs −3',
    market: 'spread',
    meta: 'KC @ DEN · NFL · 8:15 PM ET',
    odds: '−115',
    read: ['Model 54%', 'to cover'],
    teams: [kc, team('nfl', 'DEN', '#fb4f14')],
  },
  {
    title: 'Brunson O27.5 pts',
    market: 'over',
    meta: 'NY @ PHI · NBA · 7:30 PM ET',
    odds: '−114',
    read: ['8/10 over', 'in the last 10 games'],
    teams: [team('nba', 'NY', '#006bb6'), team('nba', 'PHI', '#006bb6')],
    player: { initials: 'JB', photo: '/agent-tour/teams/brunson.png', side: 0 },
    agents: [PROP_DESK],
    confidence: 4,
  },
  {
    title: 'Under 8.5',
    market: 'under',
    meta: 'ATL @ NYM · MLB · 7:10 PM ET',
    odds: '−112',
    read: ['Model 8.1', '0.4 run gap'],
    teams: [team('mlb', 'ATL', '#13274f'), team('mlb', 'NYM', '#002d72')],
  },
  {
    title: 'Lakers +4.5',
    market: 'spread',
    meta: 'LAL @ GS · NBA · 10:00 PM ET',
    odds: '−108',
    read: ['Model +3.8', '0.7 pt gap'],
    teams: [lal, gs],
  },
  {
    title: 'Dodgers ML',
    market: 'moneyline',
    meta: 'LAD @ SD · MLB · 9:40 PM ET',
    odds: '+115',
    read: ['Model 52%', 'Price implies 47%'],
    teams: [lad, sd],
    agents: [PARLAY_PETE],
    confidence: 4,
  },
  {
    title: 'Thunder −6',
    market: 'spread',
    meta: 'OKC @ DAL · NBA · 8:30 PM ET',
    odds: '−110',
    read: ['Model 53%', 'to cover'],
    teams: [okc, team('nba', 'DAL', '#00538c')],
  },
  {
    title: 'Yankees ML',
    market: 'moneyline',
    meta: 'NYY @ BOS · MLB · 7:10 PM ET',
    odds: '−130',
    read: ['Model 57%', 'Price implies 57%'],
    teams: [team('mlb', 'NYY', '#0c2340'), team('mlb', 'BOS', '#bd3039')],
  },
];

export const FEED_STOPS = FEED.flatMap((pick, index) => (pick.agents?.length ? [index] : []));
export const HAWK_LINES = [
  'The model has Boston by 6.4. I’ll take −3.5.',
  'Brunson cleared 27.5 in 8 of his last 10 games.',
  'Pete’s adding the Dodgers at +115.',
];
