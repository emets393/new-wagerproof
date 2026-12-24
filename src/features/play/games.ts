// Display metadata for the nine game types in the picker and the NFL team colors used on the formation board.
import type { GameType } from "./api";

// rules/scoring are shown on the how-to-play screen before the first round of each game type. They must match
// the server's scoring in research/michigan-trivia/play_schema.sql (play_submit / play_close / play_hint).
type GameInfo = { id: GameType; title: string; blurb: string; how: string; rules: string[]; scoring: string[] };
export const GAMES: GameInfo[] = [
  { id: "season_trivia", title: "Season Trivia", blurb: "Records, bowls, coaches", how: "Four choices. Faster = more points.",
    rules: ["A question about one Michigan season is on the TV.", "Tap one of the four answers on your phone. 20 seconds."],
    scoring: ["Right answer: 500 to 1,000 points. The faster you answer, the more you get.", "Hint: removes two wrong answers (−200)."] },
  // Photo Puzzle took Guess the Player's slot (owner call 2026-12-21: nobody was getting those). guess_player
  // still works on the server but is no longer offered.
  { id: "photo_puzzle", title: "Photo Puzzle", blurb: "The picture fills in piece by piece", how: "Name him before it's finished.",
    rules: ["An in-game photo of a Michigan player is on the TV, cut into 20 pieces. A new piece goes in every 2 seconds.",
            "Type his name on your phone and tap him from the list. 45 seconds. One guess."],
    scoring: ["Right: 400 to 1,000 points. The fewer pieces in when you lock, the more you get.", "Hints: his position and years, then his first name (−200 each)."] },
  { id: "guess_stat_line", title: "Stat Line", blurb: "One season's numbers", how: "Whose season was it?",
    rules: ["One player's season is on the TV: his stats, starts and honors.", "Quarterbacks, kickers and punters show a 5-year window instead of the exact year.",
            "Type his name and tap him from the list. 45 seconds. One guess."],
    scoring: ["Right: 400 to 1,000 points. Faster = more.", "Hints: his jersey number, then his first name (−200 each)."] },
  { id: "guess_season", title: "Name That Lineup", blurb: "Name the starters", how: "Name as many starters as you can.",
    rules: ["One season's starting offense and defense are on the TV. Each circle is a starter, colored by the NFL team that drafted him (N/A = undrafted).",
            "Type names on your phone. Right ones get a check on their circle. Wrong ones just don't count. 90 seconds."],
    scoring: ["100 points for every starter you name.", "Wrong guesses cost nothing.", "Hint: lights up a starter you haven't named and gives his first name. A new starter every press (−100)."] },
  { id: "the_game", title: "The Game", blurb: "Michigan vs Ohio State", how: "Read the box score. Name the year.",
    rules: ["The team box score from one Michigan vs Ohio State game is on the TV.", "Pick the year on your phone. Extra clues appear on the TV at 15 and 30 seconds. 45 seconds."],
    scoring: ["Exact year: up to 1,000. One year off: up to 600. Two off: up to 300. Faster = more.", "Hint: the next clue early (−200)."] },
  { id: "name_them_all", title: "Name Them All", blurb: "Everyone who wore the number", how: "100 each, double if nobody else got it.",
    rules: ["A jersey number is on the TV.", "Name every Michigan starter who wore it in the seasons in play. 60 seconds."],
    scoring: ["100 points per right name, 200 if nobody else named him.", "Wrong names cost nothing.", "Hint: someone you missed, with his first name, position and years. A new player every press (−200)."] },
  { id: "best_at_number", title: "Best at the Number", blurb: "The top five to wear it", how: "No. 1 is worth the most.",
    rules: ["A jersey number is on the TV with up to five empty slots: the best players to wear it.", "Name as many as you can. 60 seconds."],
    scoring: ["No. 1 = 400, No. 2 = 300, No. 3 = 250, No. 4 = 200, No. 5 = 150.", "Wrong names cost nothing.", "Hint: a player you're missing, best first, with his first name, position and years. A new player every press (−200)."] },
  { id: "top5", title: "Top 5", blurb: "Fill the record board", how: "No. 1 is worth the most.",
    rules: ["A Michigan record board is on the TV with the numbers showing and the names hidden.", "Name the players on it. 60 seconds."],
    scoring: ["No. 1 = 400, No. 2 = 300, No. 3 = 250, No. 4 = 200, No. 5 = 150.", "Wrong names cost nothing.", "Hint: a player you're missing, best first, with his first name, position and years. A new player every press (−200)."] },
  { id: "hear_the_call", title: "Hear the Call", blurb: "Name the game from the broadcast", how: "Listen, then pick the game.",
    rules: ["A famous Michigan broadcast call plays on the TV, up to 15 seconds. Names, teams and years that give it away are bleeped.",
            "Pick the game from four choices on your phone. The host can tap Play again to hear it as many times as you need. 50 seconds.",
            "The reveal plays the call again with nothing bleeped."],
    scoring: ["Right answer: 500 to 1,000 points. The faster you answer, the more you get.", "Hint: removes two wrong answers (−200)."] },
];
export const gameMeta = (g: string | null | undefined) => GAMES.find((x) => x.id === g) ?? GAMES[0];

export const PLAYER_COLORS = ["#ffcb05", "#4ea1ff", "#ff6b6b", "#3ddc97", "#c084fc", "#ff9f43", "#f472b6", "#94e2ff"];

// round intros, in rotation (round 1 plays the first)
export const VIDEOS = ["/play/videos/moore-sideline.mp4", "/play/videos/michigan-best-moments.mp4", "/play/videos/harbaugh-sideline.mp4",
  "/play/videos/shea-patterson-worst-plays.mp4", "/play/videos/the-team.mp4"];

// name fragment -> [abbreviation, primary, secondary]. Era names included (Oakland Raiders, Washington Redskins...).
const NFL: [string, string, string, string][] = [
  ["Cardinals", "ARI", "#97233F", "#FFB612"], ["Falcons", "ATL", "#A71930", "#000000"], ["Ravens", "BAL", "#241773", "#9E7C0C"],
  ["Bills", "BUF", "#00338D", "#C60C30"], ["Panthers", "CAR", "#0085CA", "#101820"], ["Bears", "CHI", "#0B162A", "#C83803"],
  ["Bengals", "CIN", "#FB4F14", "#000000"], ["Browns", "CLE", "#311D00", "#FF3C00"], ["Cowboys", "DAL", "#003594", "#869397"],
  ["Broncos", "DEN", "#FB4F14", "#002244"], ["Lions", "DET", "#0076B6", "#B0B7BC"], ["Packers", "GB", "#203731", "#FFB612"],
  ["Texans", "HOU", "#03202F", "#A71930"], ["Oilers", "HOU", "#4B92DB", "#C8102E"], ["Colts", "IND", "#002C5F", "#A2AAAD"],
  ["Jaguars", "JAX", "#006778", "#D7A22A"], ["Chiefs", "KC", "#E31837", "#FFB81C"], ["Raiders", "LV", "#000000", "#A5ACAF"],
  ["Chargers", "LAC", "#0080C6", "#FFC20E"], ["Rams", "LAR", "#003594", "#FFA300"], ["Dolphins", "MIA", "#008E97", "#FC4C02"],
  ["Vikings", "MIN", "#4F2683", "#FFC62F"], ["Patriots", "NE", "#002244", "#C60C30"], ["Saints", "NO", "#D3BC8D", "#101820"],
  ["Giants", "NYG", "#0B2265", "#A71930"], ["Jets", "NYJ", "#125740", "#FFFFFF"], ["Eagles", "PHI", "#004C54", "#A5ACAD"],
  ["Steelers", "PIT", "#FFB612", "#101820"], ["49ers", "SF", "#AA0000", "#B3995D"], ["Seahawks", "SEA", "#002244", "#69BE28"],
  ["Buccaneers", "TB", "#D50A0A", "#34302B"], ["Titans", "TEN", "#0C2340", "#4B92DB"], ["Commanders", "WAS", "#5A1414", "#FFB612"],
  ["Redskins", "WAS", "#5A1414", "#FFB612"], ["Washington", "WAS", "#5A1414", "#FFB612"],
];
// ESPN's logo CDN, same source the rest of the site uses (src/features/analysis/components/adapters/nfl.tsx).
// Old names show the franchise's current logo: Oilers -> Titans, Redskins -> Commanders, Oakland -> Las Vegas.
const ESPN_LOGO: Record<string, string> = { WAS: "wsh", LV: "lv", LAR: "lar", LAC: "lac", JAX: "jax" };
const logoUrl = (abbr: string) => `https://a.espncdn.com/i/teamlogos/nfl/500/${(ESPN_LOGO[abbr] || abbr).toLowerCase()}.png`;

export function nflTeam(name: string | null | undefined) {
  if (!name || name === "N/A") return null;
  const hit = NFL.find(([frag]) => name.includes(frag));
  if (!hit) return { abbr: name.slice(0, 3).toUpperCase(), primary: "#334155", secondary: "#e2e8f0", name, logo: null as string | null };
  const logo = logoUrl(hit[0] === "Oilers" ? "TEN" : hit[1]);
  return { abbr: hit[1], primary: hit[2], secondary: hit[3], name, logo };
}
