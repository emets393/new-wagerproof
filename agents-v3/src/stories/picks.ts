// Edge Stories — gives every trigger one standard pick.
//
// Triggers describe a situation in whatever terms their source uses: an ESPN
// id, an Action Network id, a team abbreviation, "TOR spread". The app cannot
// save a bet or open a game card from any of that. This step joins each
// trigger to the app's own game feed (story_slate_games) and writes
// `facts.pick`: the game id the feed uses, the market, the side, the current
// line and the price. Deterministic, no model in the loop.
// See .claude/docs/36_edge_stories.md.

import { matchSplitsToGames, nameScore, type PublicSplitRow } from "../shared/publicSplits";
import type { Detection } from "./runDetectors";

export interface SlateGame {
  sport: string;
  game_id: string;
  game_date: string;
  starts_at: string | null;
  away_team: string;
  home_team: string;
  away_abbr: string | null;
  home_abbr: string | null;
  /** College teams only: the logo URL the app's game cards use. Pro logos come from the abbreviation. */
  away_logo?: string | null;
  home_logo?: string | null;
  /** College teams only: the school's short code ("WKU"), for display. Never used to match text. */
  away_short?: string | null;
  home_short?: string | null;
  home_spread: number | null;
  total: number | null;
  home_ml: number | null;
  away_ml: number | null;
  // Filled by priceSlate() from Action's consensus. A price is only quoted for
  // the exact line it belongs to, so each one rides with its line.
  action_game_id?: string;
  priced_home_spread?: number | null;
  spread_home_price?: number | null;
  spread_away_price?: number | null;
  priced_total?: number | null;
  over_price?: number | null;
  under_price?: number | null;
}

export interface SlatePriceRow {
  sport: string;
  game_id: unknown;
  market: string;
  away: string;
  home: string;
  away_cons: number | null;
  home_cons: number | null;
  away_cons_price: number | null;
  home_cons_price: number | null;
}

/** Adds spread and total prices to the slate, matching Action's games by team name. */
export function priceSlate(slate: SlateGame[], prices: SlatePriceRow[]): SlateGame[] {
  const out = slate.map((g) => ({ ...g }));
  for (const sport of new Set(prices.map((r) => r.sport))) {
    const games = out.filter((g) => g.sport === sport);
    const rows = prices.filter((r) => r.sport === sport).map((r) => ({
      ...r, bets_away: null, bets_home: null, money_away: null, money_home: null,
      tickets: null, snap_ts: null, has_split: null,
    })) as (PublicSplitRow & SlatePriceRow)[];
    const matched = matchSplitsToGames(rows, games);
    for (const g of games) {
      const m = matched.get(g.game_id);
      if (!m) continue;
      for (const r of m.rows as (PublicSplitRow & SlatePriceRow)[]) {
        g.action_game_id = String(r.game_id);
        if (r.market === "spread") {
          // Action can list our home team as the away side at a neutral site.
          g.priced_home_spread = m.swapped ? r.away_cons : r.home_cons;
          g.spread_home_price = m.swapped ? r.away_cons_price : r.home_cons_price;
          g.spread_away_price = m.swapped ? r.home_cons_price : r.away_cons_price;
        } else if (r.market === "total") {
          g.priced_total = r.away_cons;
          g.over_price = r.away_cons_price;
          g.under_price = r.home_cons_price;
        }
      }
    }
  }
  return out;
}

export type PickMarket = "spread" | "moneyline" | "total" | "prop";
export type PickSide = "away" | "home" | "over" | "under";

export interface StoryPick {
  sport: string;
  game_id: string;
  /** Same key the app's feed and Watchlist use: "<sport>|<game id>". */
  game_key: string;
  starts_at: string | null;
  matchup: string;
  away: { name: string; abbr: string | null; logo?: string | null };
  home: { name: string; abbr: string | null; logo?: string | null };
  /** null when the trigger names a game or player but no bet (a birthday, a star out). */
  market: PickMarket | null;
  side: PickSide | null;
  line: number | null;
  /** The number the trigger itself saw, when today's line has moved off it. */
  trigger_line: number | null;
  /**
   * American odds, never assumed. Always present on a moneyline or an anytime
   * touchdown, where the odds are the whole bet; a spread, total or other prop
   * may show its number alone.
   */
  price: number | null;
  /** "full" or "h1". A first-half bet is not the same bet as the full game. */
  period: "full" | "h1";
  player: string | null;
  prop_market: string | null;
  /** How the bet reads to a user: "Lakers Spread (+3.5)", "Under 226.5". */
  title: string | null;
}

const ANYTIME_TD = "player_anytime_td";
const AGENT_SITUATIONS = new Set([
  "agent_consensus", "hot_agent_combo", "hot_agent", "agents_model", "agents_model_signal", "agent_fade",
]);
// Triggers whose label IS the bet, so the label follows today's line.
const BET_LABEL_SITUATIONS = new Set(["hot_signal", "ncaab_matchup", "agent_consensus", "hot_agent_combo", "agents_model", "agents_model_signal"]);
const PROP_SITUATIONS = new Set(["prop_signal", "prop_context", "prop_streak", "owns_opponent", "book_gap", "birthday", "star_out"]);

const norm = (s: string | null | undefined) =>
  (s ?? "").toLowerCase().replace(/&/g, "and").replace(/[^a-z0-9 ]/g, "").replace(/\s+/g, " ").trim();

function exactTeam(text: string, name: string, abbr: string | null): boolean {
  const t = norm(text);
  return !!t && (t === norm(name) || (!!abbr && t === norm(abbr)));
}

// Exact first, then "the name starts with it" ("Atlanta" for the Atlanta Hawks,
// "Denver" for Denver Pioneers). Never a shared last word: that is how East
// Carolina and South Carolina become the same team.
function sameTeam(text: string, name: string, abbr: string | null): boolean {
  if (exactTeam(text, name, abbr)) return true;
  const t = norm(text), n = norm(name);
  return !!t && (n.startsWith(t + " ") || t.startsWith(n + " "));
}

function sideOf(team: string | null | undefined, g: SlateGame): "away" | "home" | null {
  if (!team) return null;
  for (const match of [exactTeam, sameTeam]) {
    const away = match(team, g.away_team, g.away_abbr);
    const home = match(team, g.home_team, g.home_abbr);
    if (away !== home) return away ? "away" : "home";
  }
  // Last resort for book-style names ("Michigan St" for Michigan State): the
  // side it clearly scores better against, or neither.
  const a = nameScore(team, g.away_team), h = nameScore(team, g.home_team);
  return Math.max(a, h) >= 0.99 && a !== h ? (a > h ? "away" : "home") : null;
}

function findGame(d: Detection, slate: SlateGame[]): SlateGame | null {
  const inSport = slate.filter((g) => g.sport === d.sport);
  if (AGENT_SITUATIONS.has(d.situation)) {
    // Agent picks are made off the feed, so their key already holds its game id.
    const id = d.subject_key.split(":")[1];
    const hit = inSport.find((g) => g.game_id === id);
    if (hit) return hit;
  }
  if (d.situation === "sharp_split") {
    // Sharp money only knows Action's id; priceSlate() tied that to a feed game.
    const hit = inSport.find((g) => g.action_game_id === d.subject_key.split(":")[1]);
    if (hit) return hit;
  }
  // NFL signal labels come as "DET@CHI" with no spaces; everything else is "A @ B".
  const [awayText, homeText] = (d.game_label ?? "").split(/\s*@\s*/);
  if (!awayText || !homeText) return null;
  const hits = inSport.filter(
    (g) => sameTeam(awayText, g.away_team, g.away_abbr) && sameTeam(homeText, g.home_team, g.home_abbr)
  );
  if (hits.length <= 1) return hits[0] ?? null;
  // Same two teams twice in the window: take the one nearest the trigger's start.
  const at = d.starts_at ? Date.parse(d.starts_at) : NaN;
  if (!Number.isFinite(at)) return hits[0];
  return hits.sort(
    (a, b) => Math.abs(Date.parse(a.starts_at ?? a.game_date) - at) - Math.abs(Date.parse(b.starts_at ?? b.game_date) - at)
  )[0];
}

/** A game the feed does not hold (CFB agent picks): names from the label, no lines. */
function gameFromLabel(d: Detection): SlateGame | null {
  if (!AGENT_SITUATIONS.has(d.situation)) return null;
  const [away, home] = (d.game_label ?? "").split(/\s*@\s*/);
  const id = d.subject_key.split(":")[1];
  if (!away || !home || !id) return null;
  return {
    sport: d.sport, game_id: id, game_date: "", starts_at: d.starts_at, away_team: away, home_team: home,
    away_abbr: null, home_abbr: null, home_spread: null, total: null, home_ml: null, away_ml: null,
  };
}

const trailingNumber = (text: string | null | undefined): number | null => {
  const m = (text ?? "").replace(/[−–]/g, "-").match(/([+-]?\d+(?:\.\d+)?)\s*$/);
  return m ? Number(m[1]) : null;
};
const str = (v: unknown): string | null => (typeof v === "string" && v ? v : null);
const num = (v: unknown): number | null => (typeof v === "number" && Number.isFinite(v) ? v : null);
const overUnder = (v: unknown): "over" | "under" | null => {
  const t = String(v ?? "").toLowerCase();
  return t.startsWith("over") || t === "o" ? "over" : t.startsWith("under") || t === "u" ? "under" : null;
};

/** What users call the team: the nickname in pro leagues, the school in college. */
export function shortTeam(name: string, sport: string): string {
  if (sport !== "nba" && sport !== "nfl") return name;
  const words = name.split(" ");
  return name.endsWith("Trail Blazers") ? "Trail Blazers" : words[words.length - 1];
}

const signed = (n: number) => (n > 0 ? `+${n}` : n === 0 ? "PK" : `${n}`);
const priceText = (p: number | null) => (p === null ? "" : ` (${p > 0 ? "+" : ""}${Math.round(p)})`);
// A combo market reads "Rebounds + Assists", never "Rebounds Assists".
const COMBO_LABEL: Record<string, string> = {
  player_points_rebounds: "Points + Rebounds",
  player_points_assists: "Points + Assists",
  player_rebounds_assists: "Rebounds + Assists",
  player_points_rebounds_assists: "Points + Rebounds + Assists",
};
const propLabelBase = (market: string) =>
  market.replace(/^player_/, "").replace(/_/g, " ").replace(/\b\w/g, (c) => c.toUpperCase());
const propLabel = (market: string) => COMBO_LABEL[market] ?? propLabelBase(market);

type Bet = { market: PickMarket | null; side: PickSide | null; line: number | null; price: number | null;
  period: "full" | "h1"; player: string | null; prop_market: string | null; trigger_line: number | null };

const NO_BET: Bet = { market: null, side: null, line: null, price: null, period: "full", player: null, prop_market: null, trigger_line: null };

function teamBet(g: SlateGame, side: "away" | "home" | null, market: "spread" | "moneyline",
                 line: number | null, period: "full" | "h1" = "full"): Bet {
  if (!side) return NO_BET;
  if (market === "moneyline") {
    // The feed's moneyline is the full game's; a first-half price is not it.
    const price = period === "full" ? (side === "home" ? g.home_ml : g.away_ml) : null;
    // A moneyline with no price is not a bet anyone can read or save.
    return price === null ? NO_BET : { ...NO_BET, market, side, price, period };
  }
  // The pick is today's number, not the number the trigger saw. Agents and
  // signals stay on their side when a line moves, and a user can only bet what
  // is posted now. Consensus first (it carries a price), then the feed; the
  // trigger's own line is used only when neither has the game.
  const mine = (home: number | null | undefined) => (home == null ? null : side === "home" ? home : -home);
  const priced = period === "full" ? mine(g.priced_home_spread) : null;
  const feed = period === "full" ? mine(g.home_spread) : null;
  const use = priced ?? feed ?? line;
  if (use === null) return NO_BET;
  const price = priced !== null ? (side === "home" ? g.spread_home_price : g.spread_away_price) ?? null : null;
  return { ...NO_BET, market, side, line: use, price, period, trigger_line: line !== null && line !== use ? line : null };
}

function totalBet(g: SlateGame, side: "over" | "under" | null, line: number | null,
                  period: "full" | "h1" = "full"): Bet {
  const priced = period === "full" ? g.priced_total ?? null : null;
  const use = priced ?? (period === "full" ? g.total : null) ?? line;
  if (!side || use === null) return NO_BET;
  const price = priced !== null ? (side === "over" ? g.over_price : g.under_price) ?? null : null;
  return { ...NO_BET, market: "total", side, line: use, price, period, trigger_line: line !== null && line !== use ? line : null };
}

const other = (s: "away" | "home" | null) => (s === null ? null : s === "away" ? "home" : "away");

function betFor(d: Detection, g: SlateGame): Bet {
  const f = d.facts;
  if (PROP_SITUATIONS.has(d.situation)) {
    const player = str(f.player) ?? str(f.player_name);
    const market = str(f.market);
    const side = overUnder(f.direction);
    const line = num(f.line);
    if (!player) return NO_BET;
    const noBet = { ...NO_BET, player, prop_market: market };
    if (market === ANYTIME_TD) {
      // A touchdown bet has no line, so its odds ARE the bet: no price, no pick.
      const price = num(f.over_price) ?? num(f.price);
      return price === null ? noBet : { ...noBet, market: "prop", side: "over", price };
    }
    if (!market || !side || line === null) return noBet;
    const price = num(side === "over" ? f.over_price : f.under_price);
    return { ...NO_BET, market: "prop", side, line, price, player, prop_market: market };
  }

  switch (d.situation) {
    case "ref_lean":
      return totalBet(g, overUnder(f.direction), null);
    case "weather":
      // Wind is the only weather trigger, and wind is an under.
      return totalBet(g, "under", null);
    case "team_streak":
    case "team_spot": {
      const team = sideOf(str(f.team_abbr) ?? str(f.team), g);
      const dir = String(f.direction ?? "").toLowerCase();
      if (f.kind === "ou") return totalBet(g, overUnder(dir), null);
      // A streak or spot is ridden, not faded: a run of losses or non-covers
      // points at the other team.
      const going = dir === "w" || dir === "cover" || dir === "win";
      return teamBet(g, going ? team : other(team), f.kind === "su" ? "moneyline" : "spread", null);
    }
    case "sharp_split": {
      const side = str(f.money_side);
      if (f.market === "total") return totalBet(g, overUnder(side), null);
      return teamBet(g, sideOf(side, g), f.market === "ml" ? "moneyline" : "spread", null);
    }
    case "hot_signal":
    case "ncaab_matchup":
    case "agent_fade": {
      const text = str(d.situation === "agent_fade" ? f.fade_pick : f.bet);
      const market = String(f.market ?? "");
      const period = market.startsWith("h1") ? "h1" : "full";
      const kind = market.replace(/^h1_/, "");
      if (kind === "total") return totalBet(g, overUnder(f.bet_direction) ?? overUnder(text), trailingNumber(text), period);
      if (kind !== "spread" && kind !== "ml" && kind !== "moneyline") return NO_BET; // team totals and the like
      const team = sideOf(str(f.bet_team), g) ?? sideOf((text ?? "").replace(/\s+[+-]?\d.*$/, ""), g);
      return teamBet(g, team, kind === "spread" ? "spread" : "moneyline", kind === "spread" ? trailingNumber(text) : null, period);
    }
    default: {
      if (!AGENT_SITUATIONS.has(d.situation)) return NO_BET;
      const text = str(f.pick);
      const type = String(f.bet_type ?? "");
      const period = !f.period || f.period === "full" ? "full" : f.period === "h1" || f.period === "1h" ? "h1" : null;
      if (!text || period === null) return NO_BET;
      if (type === "total") return totalBet(g, overUnder(text), trailingNumber(text), period);
      const team = sideOf(text.replace(/\s+(ML|moneyline|[+-]?\d[\d.]*|PK|pick'?em)\s*$/i, ""), g);
      if (type === "moneyline") return teamBet(g, team, "moneyline", null, period);
      if (type === "spread") return teamBet(g, team, "spread", trailingNumber(text), period);
      return NO_BET;
    }
  }
}

function titleFor(bet: Bet, g: SlateGame): string | null {
  if (!bet.market || !bet.side) return null;
  const half = bet.period === "h1" ? "1H " : "";
  if (bet.market === "prop") {
    if (bet.prop_market === ANYTIME_TD) return `${bet.player} Anytime Touchdown${priceText(bet.price)}`;
    const dir = bet.side === "over" ? "Over" : "Under";
    return `${bet.player} ${dir} ${bet.line} ${propLabel(bet.prop_market ?? "")}${priceText(bet.price)}`;
  }
  if (bet.market === "total") return `${half}${bet.side === "over" ? "Over" : "Under"} ${bet.line}${priceText(bet.price)}`;
  const team = shortTeam(bet.side === "home" ? g.home_team : g.away_team, g.sport);
  return bet.market === "moneyline"
    ? `${half}${team} Moneyline${priceText(bet.price)}`
    : `${half}${team} Spread (${signed(bet.line ?? 0)})`;
}

/** The standard pick for one trigger, or null when its game cannot be found. */
export function pickFor(d: Detection, slate: SlateGame[]): StoryPick | null {
  const g = findGame(d, slate) ?? gameFromLabel(d);
  if (!g) return null;
  const bet = betFor(d, g);
  return {
    sport: g.sport,
    game_id: g.game_id,
    game_key: `${g.sport}|${g.game_id.toLowerCase()}`,
    starts_at: g.starts_at ?? d.starts_at,
    matchup: `${g.away_abbr ?? g.away_team} @ ${g.home_abbr ?? g.home_team}`,
    away: { name: g.away_team, abbr: g.away_abbr ?? g.away_short ?? null, ...(g.away_logo ? { logo: g.away_logo } : {}) },
    home: { name: g.home_team, abbr: g.home_abbr ?? g.home_short ?? null, ...(g.home_logo ? { logo: g.home_logo } : {}) },
    ...bet,
    title: titleFor(bet, g),
  };
}

/**
 * Writes `facts.pick` on every trigger whose game is on the slate, and fills
 * in a missing start time from the feed. Evidence rows (`ev:`) pass through
 * untouched — they are never shown, only counted.
 */
export function attachPicks<T extends Detection>(rows: T[], slate: SlateGame[]): T[] {
  return rows.map((d) => {
    if (d.situation.startsWith("ev:")) return d;
    const pick = pickFor(d, slate);
    if (!pick) return d;
    // The feed's start beats the trigger's own: signal and agent triggers only
    // carry a 7pm placeholder, and the started-game filter needs the real time.
    const feedStart = findGame(d, slate)?.starts_at ?? null;
    return {
      ...d,
      starts_at: feedStart ?? d.starts_at ?? pick.starts_at,
      // The headline is the bet a user can make now, not the number the signal
      // or the agents saw (a flag once read "Dartmouth +4" on a -6.5 favourite).
      subject_label: BET_LABEL_SITUATIONS.has(d.situation) && pick.title ? pick.title : d.subject_label,
      facts: { ...d.facts, pick, ...(feedStart ? { start_time_known: true } : {}) },
    };
  });
}

/**
 * Drops triggers whose game has already started: nobody can bet it, and a run
 * late in the day would otherwise keep half the slate alive. A start we only
 * guessed (`start_time_known: false`) is never used to drop a row.
 */
export function dropStarted<T extends Detection>(rows: T[], now: Date = new Date()): T[] {
  return rows.filter((d) => {
    if (d.situation.startsWith("ev:") || !d.starts_at || d.facts.start_time_known === false) return true;
    return Date.parse(d.starts_at) > now.getTime();
  });
}
