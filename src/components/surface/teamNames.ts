import type { GamesSport } from '@/features/games/types';

const parse = (pairs: string) => Object.fromEntries(pairs.split('|').map((pair) => pair.split(':') as [string, string]));

const NICKNAMES: Partial<Record<GamesSport, Record<string, string>>> = {
  nba: parse('ATL:Hawks|BOS:Celtics|BKN:Nets|CHA:Hornets|CHI:Bulls|CLE:Cavaliers|DAL:Mavericks|DEN:Nuggets|DET:Pistons|GS:Warriors|GSW:Warriors|HOU:Rockets|IND:Pacers|LAC:Clippers|LAL:Lakers|MEM:Grizzlies|MIA:Heat|MIL:Bucks|MIN:Timberwolves|NO:Pelicans|NOP:Pelicans|NY:Knicks|NYK:Knicks|OKC:Thunder|ORL:Magic|PHI:76ers|PHX:Suns|POR:Trail Blazers|SAC:Kings|SA:Spurs|SAS:Spurs|TOR:Raptors|UTA:Jazz|WAS:Wizards|WSH:Wizards'),
  nfl: parse('ARI:Cardinals|ATL:Falcons|BAL:Ravens|BUF:Bills|CAR:Panthers|CHI:Bears|CIN:Bengals|CLE:Browns|DAL:Cowboys|DEN:Broncos|DET:Lions|GB:Packers|HOU:Texans|IND:Colts|JAX:Jaguars|KC:Chiefs|LA:Rams|LAR:Rams|LAC:Chargers|LV:Raiders|MIA:Dolphins|MIN:Vikings|NE:Patriots|NO:Saints|NYG:Giants|NYJ:Jets|PHI:Eagles|PIT:Steelers|SEA:Seahawks|SF:49ers|TB:Buccaneers|TEN:Titans|WAS:Commanders|WSH:Commanders'),
};

/** "Celtics", not "Boston": the native rows name pro teams by nickname. Schools keep their name. */
export function shortTeamName(name: string, abbr: string, sport: GamesSport): string {
  if (sport === 'mlb') return /(Red Sox|White Sox|Blue Jays)$/.exec(name)?.[0] ?? name.split(' ').pop() ?? name;
  return NICKNAMES[sport]?.[abbr.toUpperCase()] ?? name;
}
