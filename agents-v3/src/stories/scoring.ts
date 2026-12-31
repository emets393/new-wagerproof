// Edge Stories — priority scoring.
//
// Every candidate subject gets a 0-100 priority: the trigger's own strength
// (base) plus or minus what ELSE on the slate points the same way — the model,
// other signals, sharp money, agent consensus, the top agents, a flag on the
// same player. The reasons are kept as plain sentences (`confluence`) because
// they serve two readers: the owner deciding what to ship, and the story writer
// deciding what to mention.
//
// Deterministic on purpose. The LLM never ranks or scores anything; it only
// receives the result. See .claude/docs/36_edge_stories.md.

import { nameScore, nameTokens } from "../shared/publicSplits";
import type { Detection } from "./runDetectors";

export interface TeamDirectoryRow {
  sport: string;
  abbr: string;
  name: string;
}

export interface ConfluenceItem {
  kind: string;
  agrees: boolean | null; // null = related context, neither for nor against
  points: number;
  text: string;
}

export interface ScoredDetection extends Detection {
  priority: number;
  confluence: ConfluenceItem[];
}

type Family = "side" | "total" | "prop";

/** One bet-shaped claim a detection makes. A detection can make several
 *  (a hot agent has one per pick) or none with a side (a birthday). */
interface Ref {
  sport: string;
  teams: string[]; // canonical, 0 or 2
  player?: string;
  family?: Family;
  market?: string; // normalised prop stat
  side?: string; // 'over' | 'under' | canonical team
}

// ---------------------------------------------------------------------------
// Normalisation
// ---------------------------------------------------------------------------

const PRO = new Set(["nba", "nfl"]);

export class TeamResolver {
  private byAbbr = new Map<string, string>();
  private rows: TeamDirectoryRow[];

  constructor(rows: TeamDirectoryRow[]) {
    this.rows = rows;
    for (const r of rows) this.byAbbr.set(`${r.sport}:${r.abbr.toLowerCase()}`, r.abbr);
  }

  /** Pro leagues resolve to the abbreviation; college names have no directory
   *  and stay as normalised tokens, compared fuzzily by sameTeam(). */
  canon(sport: string, raw: unknown): string {
    const text = String(raw ?? "").trim();
    if (!text) return "";
    if (!PRO.has(sport)) return nameTokens(text).join(" ");

    const abbr = this.byAbbr.get(`${sport}:${text.toLowerCase()}`);
    if (abbr) return abbr;

    const league = this.rows.filter((r) => r.sport === sport);
    const exact = league.find((r) => r.name.toLowerCase() === text.toLowerCase());
    if (exact) return exact.abbr;

    // "Heat" → Miami Heat, "Brooklyn" → Brooklyn Nets. Only when unambiguous:
    // "New York" must not silently become the Giants.
    const hits = league.filter((r) => nameScore(text, r.name) === 1);
    if (hits.length === 1) return hits[0].abbr;
    // "LA Clippers" vs a directory "Los Angeles Clippers": fall back to nickname.
    const last = nameTokens(text).pop() ?? "";
    const byNick = league.filter((r) => nameTokens(r.name).pop() === last);
    if (byNick.length === 1) return byNick[0].abbr;
    return nameTokens(text).join(" ");
  }
}

function sameTeam(sport: string, a: string, b: string): boolean {
  if (!a || !b) return false;
  if (a === b) return true;
  if (PRO.has(sport)) return false;
  // College: Action's "W. Kentucky" vs our "Western Kentucky".
  return nameScore(a, b) === 1 || nameScore(b, a) === 1;
}

function sameGame(a: Ref, b: Ref): boolean {
  if (a.sport !== b.sport || a.teams.length !== 2 || b.teams.length !== 2) return false;
  const [a1, a2] = a.teams;
  const [b1, b2] = b.teams;
  return (
    (sameTeam(a.sport, a1, b1) && sameTeam(a.sport, a2, b2)) ||
    (sameTeam(a.sport, a1, b2) && sameTeam(a.sport, a2, b1))
  );
}

export function normPlayer(name: unknown): string {
  return String(name ?? "")
    .toLowerCase()
    .normalize("NFD")
    .replace(/[̀-ͯ]/g, "")
    .replace(/[^a-z\s]/g, "")
    .replace(/\b(jr|sr|ii|iii|iv)\b/g, "")
    .replace(/\s+/g, " ")
    .trim();
}

const STAT_ALIASES: Record<string, string> = {
  pts: "points", point: "points", reb: "rebounds", rebs: "rebounds", ast: "assists", asts: "assists",
  "3": "threes", pointers: "", made: "", three: "threes", "3pt": "threes",
  rushing: "rush", receiving: "rec", reception: "rec", passing: "pass", yards: "yds",
  touchdowns: "tds", attempts: "att", attempt: "att", completions: "cmp",
};

/** "player_points_rebounds_assists", "Pts + Reb + Ast" and "Points + Rebounds +
 *  Assists" all describe one market; reduce each to the same sorted token key. */
export function propKey(market: unknown): string {
  const toks = String(market ?? "")
    .toLowerCase()
    .replace(/^player_/, "")
    .replace(/3-pointers?/g, "threes")
    .split(/[^a-z0-9]+/)
    .filter(Boolean)
    .map((t) => (t in STAT_ALIASES ? STAT_ALIASES[t] : t))
    .filter(Boolean);
  return [...new Set(toks)].sort().join("+");
}

function familyOfMarket(market: unknown): Family | undefined {
  const m = String(market ?? "").toLowerCase();
  // A team total is its own bet: agreeing with it is not agreeing with the game total.
  if (m.includes("team_total") || m === "tt") return undefined;
  if (m.includes("total")) return "total";
  if (m.includes("spread") || m === "ml" || m.includes("moneyline")) return "side";
  return undefined;
}

function teamsOfLabel(resolver: TeamResolver, sport: string, label: unknown): string[] {
  const parts = String(label ?? "").split(/\s*@\s*/).map((s) => s.trim()).filter(Boolean);
  if (parts.length !== 2) return [];
  return parts.map((p) => resolver.canon(sport, p));
}

/** "Milwaukee Bucks +12.5" → "Milwaukee Bucks"; "Norfolk State 1H +16.5" → "Norfolk State". */
function teamOfPick(pick: string): string {
  return pick
    .replace(/\s+1H\b/i, "")
    .replace(/\s+(ML|spread)\s*$/i, "")
    .replace(/\s+[+-]?\d+(\.\d+)?\s*$/, "")
    .trim();
}

function refFromAgentPick(resolver: TeamResolver, sport: string, p: Record<string, any>): Ref | null {
  const teams = teamsOfLabel(resolver, sport, p.matchup);
  const pick = String(p.pick ?? "");
  const betType = String(p.bet_type ?? "");
  if (betType === "prop") {
    const m = pick.match(/^(.*?)\s+(Over|Under)\s+[\d.]+\s+(.*)$/i);
    const player = p.prop_player ?? m?.[1];
    const direction = p.prop_direction ?? m?.[2];
    const market = p.prop_market ?? m?.[3];
    if (!player || !direction) return null;
    return { sport, teams, player: normPlayer(player), family: "prop", market: propKey(market), side: String(direction).toLowerCase() };
  }
  const family = familyOfMarket(betType);
  if (!family) return null;
  if (family === "total") {
    const dir = pick.match(/\b(over|under)\b/i)?.[1]?.toLowerCase();
    return dir ? { sport, teams, family, side: dir } : null;
  }
  return { sport, teams, family, side: resolver.canon(sport, teamOfPick(pick)) };
}

/** Bet-shaped claims of a detection. Reads fields the detectors set explicitly
 *  (bet_team, bet_direction, direction...) — it never parses a display label
 *  except for agent picks, which only exist as text. */
export function refsOf(resolver: TeamResolver, d: Detection): Ref[] {
  const f = (d.facts ?? {}) as Record<string, any>;
  const sport = d.sport;
  let teams = teamsOfLabel(resolver, sport, d.game_label);
  if (teams.length !== 2 && f.away && f.home) teams = [resolver.canon(sport, f.away), resolver.canon(sport, f.home)];
  const other = (team: string) => teams.find((t) => !sameTeam(sport, t, team)) ?? "";

  switch (d.situation) {
    case "sharp_split": {
      const family = familyOfMarket(f.market);
      if (!family) return [];
      const side = family === "total" ? String(f.money_side).toLowerCase() : resolver.canon(sport, f.money_side);
      return [{ sport, teams, family, side }];
    }
    case "hot_signal":
    case "ncaab_matchup":
    case "agent_fade":
    case "ev:signal":
    case "ev:model":
    case "ev:money": {
      const family = familyOfMarket(f.market);
      if (!family) return [];
      const side = family === "total" ? String(f.bet_direction ?? "").toLowerCase() : resolver.canon(sport, f.bet_team);
      return side ? [{ sport, teams, family, side }] : [];
    }
    case "prop_signal":
    case "prop_context":
    case "prop_streak":
    case "owns_opponent":
      return [{ sport, teams, player: normPlayer(f.player), family: "prop", market: propKey(f.market), side: String(f.direction) }];
    case "birthday":
    case "star_out":
    case "book_gap":
      return [{ sport, teams, player: normPlayer(f.player) }];
    case "team_streak": {
      const team = resolver.canon(sport, f.team_abbr);
      if (f.kind === "ou") return [{ sport, teams, family: "total", side: f.direction === "O" ? "over" : "under" }];
      // Ten straight losses says nothing about covering +12.5, so a straight-up
      // streak is a story of its own and never evidence for a side.
      if (f.kind === "su") return [];
      // A covering streak backs the team; a non-covering one backs its opponent.
      return [{ sport, teams, family: "side", side: f.direction === "W" ? team : other(team) }];
    }
    case "team_spot": {
      const team = resolver.canon(sport, f.team_abbr);
      if (f.kind === "ou") return [{ sport, teams, family: "total", side: String(f.direction) }];
      return [{ sport, teams, family: "side", side: f.direction === "cover" ? team : other(team) }];
    }
    case "ref_lean":
      return [{ sport, teams, family: "total", side: String(f.direction) }];
    case "weather":
      return [{ sport, teams, family: "total", side: "under" }];
    case "agent_consensus":
    case "agents_model":
    case "agents_model_signal":
    case "hot_agent_combo":
    case "ev:top_agent": {
      const r = refFromAgentPick(resolver, sport, f);
      return r ? [r] : [];
    }
    case "hot_agent":
      return ((f.picks ?? []) as Record<string, any>[])
        .map((p) => refFromAgentPick(resolver, String(p.sport ?? sport), p))
        .filter((r): r is Ref => r !== null);
    default:
      return [];
  }
}

// ---------------------------------------------------------------------------
// Base strength: how good the trigger is by itself, 0-40
// ---------------------------------------------------------------------------

const clamp = (n: number, lo: number, hi: number) => Math.max(lo, Math.min(hi, n));

export function baseScore(d: Detection): number {
  const f = (d.facts ?? {}) as Record<string, any>;
  const s = Number(d.score ?? 0);
  switch (d.situation) {
    case "sharp_split": // money% minus bets% on the money side, 20-95
      return clamp(s * 0.45, 10, 40);
    case "hot_signal": {
      const streak = Number(f.current_streak ?? 0);
      return clamp(12 + Number(f.season_roi ?? 0) * 0.8 + streak * 2, 10, 40);
    }
    case "prop_signal":
      return clamp(20 + s, 10, 40); // s = season wins minus losses for the flag
    case "prop_streak":
      return clamp(20 + (Number(f.hits_last10 ?? 8) - 8) * 10, 20, 40);
    case "owns_opponent":
      return clamp(10 + Number(f.meetings ?? 3) * 6, 18, 36);
    case "prop_context":
      // The pieces themselves are scored as confluence (matchupPieces), so three
      // agreeing pieces lands near 65 and five near 90. A better number at one
      // book lifts the story a little; it never makes one.
      return f.book_gap ? 40 : 36;
    case "ncaab_matchup": // its combos are scored as confluence (ncaabPieces): one lands near 50, two near 64
      return 36;
    case "team_streak": {
      const raw = 15 + (s - 5) * 4;
      // A straight-up streak says less about a bet than an ATS or O/U streak.
      return clamp(f.kind === "su" ? raw * 0.6 : raw, 8, 40);
    }
    case "team_spot": // s = lopsidedness 75-100
      return clamp(20 + (s - 75) * 0.8, 20, 40);
    case "ref_lean": // s = points of over% away from 50
      return clamp(10 + s * 2, 10, 30);
    case "weather": // s = wind mph
      return clamp(15 + (s - 15) * 2, 15, 35);
    case "star_out": // s = player impact x100, 12+
      return clamp(20 + (s - 12) * 2.5, 20, 40);
    case "book_gap": // s = line gap in stat units
      return clamp(15 + s * 8, 15, 35);
    case "birthday":
      return clamp(22 + s * 0.5, 22, 30);
    case "agent_consensus": // s = agents on the side, 8+
      return clamp(18 + (s - 8), 18, 35);
    case "agents_model_signal": // s = agents on the side, 5+
      return clamp(34 + (s - 5), 34, 40);
    case "agents_model":
      return clamp(28 + (s - 5), 28, 40);
    case "agent_fade": // s = agents on the side being faded, 5+
      return clamp(26 + (s - 5) * 1.5, 26, 40);
    case "hot_agent_combo": // s = hot agents on the pick, 3+
      return clamp(24 + (s - 3) * 5, 24, 40);
    case "hot_agent": // s = win streak, 5+
      return clamp(20 + (s - 5) * 4, 20, 40);
    default:
      return 15;
  }
}

// ---------------------------------------------------------------------------
// Confluence
// ---------------------------------------------------------------------------

/** What an agreeing item of each kind is worth. A conflict costs half. */
const WEIGHT: Record<string, number> = {
  model: 25,
  prop_signal: 25,
  hot_signal: 20,
  sharp_split: 20,
  agent_consensus: 15,
  hot_agent_combo: 15,
  prop_context: 20,
  ncaab_matchup: 15,
  prop_streak: 15,
  owns_opponent: 12,
  team_spot: 12,
  signal: 10,
  money: 8,
  team_streak: 8,
  ref_lean: 8,
  weather: 6,
};
const RELATED_POINTS = 5;

/** The kind an item counts as when it supports someone else's story. */
function supportKind(d: Detection): string | null {
  const f = (d.facts ?? {}) as Record<string, any>;
  switch (d.situation) {
    case "ev:model":
      return "model";
    case "ev:signal":
      return "signal";
    case "ev:money":
      return "money";
    case "ev:top_agent":
      return "top_agent";
    case "hot_signal":
      return f.is_model ? "model" : "hot_signal";
    case "birthday":
    case "star_out":
    case "book_gap":
    case "stacked":
      return null; // context for the owner, not evidence for a side
    case "agent_fade":
    case "agents_model":
    case "agents_model_signal":
      return null; // built from agents + model/signal, which already count on their own
    case "hot_agent":
      return null; // his picks already count through ev:top_agent
    default:
      return d.situation;
  }
}

// Two readings of the same feed cannot confirm each other: a sharp split on the
// spread and a money lean on the moneyline are one set of bettors seen twice.
const SOURCE: Record<string, string> = { sharp_split: "splits", "ev:money": "splits" };

// What each combination trigger is made of. Its own ingredients cannot confirm or dock it.
const COMBO_PARTS: Record<string, Set<string>> = {
  agent_fade: new Set(["hot_signal", "ev:signal", "agent_consensus", "hot_agent_combo"]),
  agents_model: new Set(["ev:model", "agent_consensus"]),
  agents_model_signal: new Set(["ev:model", "hot_signal", "ev:signal", "agent_consensus"]),
};

type Relation = "agree" | "conflict" | "related" | null;

function relate(a: Ref, b: Ref): Relation {
  if (a.sport !== b.sport) return null;
  if (a.player && b.player) {
    if (a.player !== b.player) return null;
    if (a.family === "prop" && b.family === "prop" && a.market === b.market && a.side && b.side) {
      return a.side === b.side ? "agree" : "conflict";
    }
    return "related";
  }
  if (a.player || b.player) return null; // a prop and a game bet say nothing about each other
  if (!a.family || a.family !== b.family || !a.side || !b.side) return null;
  if (!sameGame(a, b)) return null;
  if (a.family === "total") return a.side === b.side ? "agree" : "conflict";
  return sameTeam(a.sport, a.side, b.side) ? "agree" : "conflict";
}

function describe(kind: string, d: Detection): string {
  const f = (d.facts ?? {}) as Record<string, any>;
  switch (kind) {
    case "model":
      return `our model (${d.subject_label ?? f.bet})`;
    case "hot_signal":
    case "signal":
      return `the "${f.signal_name ?? f.signal_key}" signal${f.season_record ? ` (${f.season_record})` : ""}`;
    case "sharp_split":
      return `sharp money (${f.money_pct_on_money_side}% of money vs ${f.bets_pct_on_money_side}% of bets)`;
    case "money":
      return `the money (${f.money_pct}% of money vs ${f.bets_pct}% of bets)`;
    case "hot_agent_combo":
      return `${f.hot_agents} hot agents on the same pick (${f.record_wins}-${f.record_losses} over the last ${f.record_days} days)`;
    case "agent_consensus":
      return `agent consensus (${f.agents_on_side} of ${f.agents_in_market} agents)`;
    case "prop_signal":
      return `a prop flag on the same player (${String(f.flag ?? "").replace(/^nba_/, "").replace(/_/g, " ")})`;
    case "prop_streak":
      return `his recent form (${f.hits_last10} of his last 10)`;
    case "prop_context":
      return `${f.pieces_count} pieces of matchup context on the same player`;
    case "ncaab_matchup":
      return `a college matchup edge (${d.subject_label})`;
    case "owns_opponent":
      return `his history vs this opponent (${f.hits} of ${f.meetings})`;
    case "team_spot":
      return `a team spot (${d.subject_label})`;
    case "team_streak":
      return `a team streak (${d.subject_label})`;
    case "ref_lean":
      return `the referee (${d.subject_label})`;
    case "weather":
      return `the weather (${d.subject_label})`;
    default:
      return d.subject_label ?? kind;
  }
}

const POSITION_NAME: Record<string, string> = { G: "guards", F: "forwards", C: "centers" };
const ordinal = (n: number) => `${n}${n % 100 >= 11 && n % 100 <= 13 ? "th" : ["th", "st", "nd", "rd"][n % 10] ?? "th"}`;

/**
 * A matchup edge is confluence by construction: every piece is separate
 * evidence for the same prop. Game-level items (models, agents, splits) can
 * never agree with a prop, so without this these stories sat at the bottom of
 * the owner's list no matter how many pieces lined up.
 * Each piece is worth 8-12: 8 for clearing the bar, up to 12 for a lopsided one.
 */
function matchupPieces(d: Detection): ConfluenceItem[] {
  const f = (d.facts ?? {}) as Record<string, any>;
  const pieces: Record<string, any>[] = Array.isArray(f.pieces) ? f.pieces : [];
  const dir = String(f.direction ?? "");
  const opp = String(f.opponent ?? "this opponent");
  const stat = String(f.market_label ?? "").toLowerCase();
  const pos = POSITION_NAME[String(f.position ?? "")] ?? "his position";
  const rate = (p: Record<string, any>) => clamp((Number(p.hits) / Math.max(1, Number(p.games)) - 0.6) / 0.3, 0, 1);
  const record = (p: Record<string, any>) => `${p.hits} of ${p.games}`;
  return pieces.map((p) => {
    let strength = 0, text = "";
    switch (p.piece) {
      case "position_allowed": {
        const teams = Number(p.teams ?? 30), rank = Number(p.rank ?? 0);
        const fromEdge = dir === "over" ? rank : teams - rank + 1; // 1 = most extreme
        strength = clamp((6 - fromEdge) / 5, 0, 1);
        text = `${opp} allow the ${fromEdge === 1 ? "" : ordinal(fromEdge) + " "}${dir === "over" ? "most" : "fewest"} ${stat} to ${pos}`;
        break;
      }
      case "position_line":
        strength = rate(p);
        text = `${pos} have gone ${dir} their ${stat} line in ${record(p)} games vs ${opp}`;
        break;
      case "scorer_rank_line":
        strength = rate(p);
        text = `players in his scoring role have gone ${dir} this line in ${record(p)} games vs ${opp}`;
        break;
      case "vs_opponent":
        strength = rate(p);
        text = `${dir} this line in ${record(p)} games vs ${opp}`;
        break;
      case "weekday":
        strength = rate(p);
        text = `${dir} this line in ${record(p)} games on ${p.spot ?? "this day"}s`;
        break;
      case "rest":
        strength = rate(p);
        text = `${dir} this line in ${record(p)} games on this much rest`;
        break;
      case "venue":
        strength = rate(p);
        text = `${dir} this line in ${record(p)} games ${p.spot === "home" ? "at home" : p.spot === "away" ? "on the road" : "in this spot"}`;
        break;
      default:
        strength = 0;
        text = "a winning prop flag points the same way";
    }
    return { kind: "matchup", agrees: true, points: Math.round(8 + 4 * strength), text: `Agrees: ${text}` };
  });
}

/**
 * A college basketball matchup edge carries one piece per situation x KenPom
 * combo that fired on the bet. Each is worth 12-18 by its long-run record
 * (55% -> 12, 61%+ -> 18); a second combo on the same bet is the boost.
 * Stacks went 137-95 against 882-728 for single combos over three seasons.
 */
function ncaabPieces(d: Detection): ConfluenceItem[] {
  const pieces: Record<string, any>[] = Array.isArray((d.facts as any)?.pieces) ? (d.facts as any).pieces : [];
  return pieces.map((p) => {
    const w = Number(p.hist_wins) || 0, l = Number(p.hist_losses) || 0;
    const pct = w + l > 0 ? w / (w + l) : 0.5;
    return { kind: "matchup", agrees: true, points: Math.round(12 + clamp((pct - 0.55) * 100, 0, 6)),
      text: `Agrees: ${w.toLocaleString("en-US")}-${l.toLocaleString("en-US")} ${p.card_text}` };
  });
}

export function scoreDetections(all: Detection[], directory: TeamDirectoryRow[]): ScoredDetection[] {
  const resolver = new TeamResolver(directory);

  // The same bet can arrive twice — a hot signal and its evidence twin share a
  // subject_key, as do a sharp split and its money-lean twin. Count it once,
  // under its strongest reading.
  const supporters = new Map<string, { kind: string; d: Detection; refs: Ref[] }>();
  for (const d of all) {
    const kind = supportKind(d);
    if (!kind) continue;
    const key = `${d.sport}|${d.subject_key}`;
    const prev = supporters.get(key);
    if (!prev || (WEIGHT[kind] ?? 0) > (WEIGHT[prev.kind] ?? 0)) {
      supporters.set(key, { kind, d, refs: refsOf(resolver, d) });
    }
  }
  const supportList = [...supporters.values()];

  return all
    .filter((d) => !d.situation.startsWith("ev:"))
    .map((d) => {
      const myRefs = refsOf(resolver, d);
      const items: ConfluenceItem[] =
        d.situation === "prop_context" ? matchupPieces(d) : d.situation === "ncaab_matchup" ? ncaabPieces(d) : [];
      const topFor = new Map<string, string>(); // agent id → name
      const topAgainst = new Map<string, string>();

      for (const sup of supportList) {
        if (sup.d.subject_key === d.subject_key && sup.d.sport === d.sport) continue;
        // Two flags of the same signal are the same idea, not confirmation.
        if (sup.d.situation === d.situation && sup.d.group_key === d.group_key && d.situation === "hot_signal") continue;
        if (SOURCE[d.situation] && SOURCE[d.situation] === SOURCE[sup.d.situation]) continue;
        if (COMBO_PARTS[d.situation]?.has(sup.d.situation)) continue;

        let best: Relation = null;
        for (const a of myRefs) {
          for (const b of sup.refs) {
            const r = relate(a, b);
            if (r === "agree" || (r === "conflict" && best !== "agree") || (r === "related" && !best)) best = r;
          }
        }
        if (!best) continue;

        if (sup.kind === "top_agent") {
          const f = sup.d.facts as Record<string, any>;
          // A hot agent's own picks are not confirmation of the hot agent.
          // The combo already IS the hot agents; counting them again as top agents double-pays.
          if (d.situation === "hot_agent_combo" || d.situation === "agent_fade") continue;
          if (d.situation === "hot_agent" && f.agent_id === (d.facts as Record<string, any>).agent_id) continue;
          if (best === "agree") topFor.set(String(f.agent_id), String(f.agent_name));
          else if (best === "conflict") topAgainst.set(String(f.agent_id), String(f.agent_name));
          continue;
        }

        const w = WEIGHT[sup.kind] ?? 6;
        const what = describe(sup.kind, sup.d);
        if (best === "agree") items.push({ kind: sup.kind, agrees: true, points: w, text: `Agrees: ${what}` });
        else if (best === "conflict") items.push({ kind: sup.kind, agrees: false, points: -Math.round(w / 2), text: `Against: ${what}` });
        else items.push({ kind: sup.kind, agrees: null, points: RELATED_POINTS, text: `Also on this player: ${what}` });
      }

      // An agent on both sides of a market (spread one way, a prop the other) is
      // not a vote; drop them rather than count them twice.
      for (const id of topFor.keys()) if (topAgainst.has(id)) { topFor.delete(id); topAgainst.delete(id); }
      if (topFor.size + topAgainst.size > 0) {
        const total = topFor.size + topAgainst.size;
        const names = [...topFor.values()].slice(0, 4).join(", ");
        const points = Math.min(24, topFor.size * 6) - Math.min(12, topAgainst.size * 3);
        items.push({
          kind: "top_agent",
          agrees: topFor.size >= topAgainst.size,
          points,
          text:
            total === 1
              ? topFor.size === 1
                ? `Top agent ${names} is on this side`
                : `Top agent ${[...topAgainst.values()][0]} is on the other side`
              : `${topFor.size} of the ${total} top agents betting this are on this side` +
                (names ? ` (${names})` : "") +
                (topAgainst.size ? `; ${topAgainst.size} on the other` : ""),
        });
      }

      items.sort((x, y) => Math.abs(y.points) - Math.abs(x.points));
      const base = baseScore(d);
      const bonus = items.reduce((sum, i) => sum + i.points, 0);
      return { ...d, priority: Math.round(clamp(base + bonus, 0, 100)), confluence: items };
    });
}
