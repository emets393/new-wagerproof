// Edge Stories — agent COMBINATION triggers.
//
// What the agents bet is worth more (or less) depending on what our model and
// signals say about the same game. Three triggers come out of that:
//
//   agents_model_signal  most agents, the model AND a signal on one side
//   agents_model         most agents and the model on one side
//   agent_fade           most agents one way, a signal the other → back the signal
//
// Built here, not in SQL: agent picks live in MAIN, models and signals in the
// sports project, and this worker is the only place the two meet. Both feeds
// carry the same game id, so the join needs no team-name resolver.
//
// Owner rules (2026-12-29): a trigger fires ONLY when games like it have a
// winning record, and that record is re-counted from graded results on every
// run, so the number on a story is right the day it is shown.
// See .claude/docs/36_edge_stories.md.

import type { Detection } from "./runDetectors";

export interface AgentMajority {
  sport: string;
  game_id: string;
  game_date: string;
  bet_type: string;
  period: string;
  label: string;
  matchup: string | null;
  side_agents: number;
  market_agents: number;
  won: number;
  lost: number;
  /** Also passes the stricter consensus rule (see story_detect_agents). */
  consensus: boolean;
}

export interface SignalSide {
  sport: string;
  game_id: string;
  game_date: string;
  market: string;
  bet_team: string | null;
  bet_direction: string | null;
  side: string | null;
  signal_key: string;
  is_model: boolean;
  signal_name: string | null;
  season_record: string | null;
  season_wins?: number | null;
  season_losses?: number | null;
  trigger: string | null;
  result: string | null;
}

export interface ComboRecord {
  wins: number;
  losses: number;
  /** Look-back the record covers; null = the whole season. */
  days: number | null;
}

type Family = "side" | "total";
type Combo = "agents_model_signal" | "agents_model" | "agent_fade";
type Level = "consensus" | "majority";

/** "Milwaukee Bucks +12.5" / "UTSA 1H +12.5" / "Under 227.5" → a comparable side. */
function sideOfPick(betType: string, label: string): { family: Family; side: string } | null {
  const l = label.toLowerCase().trim();
  if (betType === "total") {
    if (l.startsWith("over")) return { family: "total", side: "over" };
    if (l.startsWith("under")) return { family: "total", side: "under" };
    return null; // team totals and anything else we cannot read
  }
  const team = l.replace(/\b(1h|ml|pk)\b|[+-]?\d+(\.\d+)?/g, " ").replace(/\s+/g, " ").trim();
  return team ? { family: "side", side: team } : null;
}

function sideOfSignal(s: SignalSide): { family: Family; side: string } | null {
  if (s.market.includes("total")) {
    const dir = (s.bet_direction ?? "").toLowerCase();
    return dir ? { family: "total", side: dir } : null;
  }
  const team = (s.bet_team ?? "").toLowerCase().trim();
  return team ? { family: "side", side: team } : null;
}

// Agent picks spell the full name, flags sometimes the short one — a prefix
// either way is the same team within one game.
const sameTeam = (a: string, b: string) => a === b || a.startsWith(b) || b.startsWith(a);

const daysBefore = (date: string, n: number) => {
  const d = new Date(date + "T00:00:00Z");
  d.setUTCDate(d.getUTCDate() - n);
  return d.toISOString().slice(0, 10);
};

interface Read {
  m: AgentMajority;
  modelFor: SignalSide[];
  signalFor: SignalSide[];
  signalAgainst: SignalSide[];
}

const winning = (s: SignalSide) => (s.season_wins ?? 0) > (s.season_losses ?? 0);

// Only a signal that is winning this season can be the reason to fade, best record first.
const fadeSignals = (r: Read) =>
  r.signalAgainst.filter(winning).sort((a, b) =>
    ((b.season_wins ?? 0) - (b.season_losses ?? 0)) - ((a.season_wins ?? 0) - (a.season_losses ?? 0)));

/** Which combos a game belongs to. A game can be in more than one. */
function combosOf(r: Read): Combo[] {
  const out: Combo[] = [];
  if (r.modelFor.length && r.signalFor.length) out.push("agents_model_signal");
  if (r.modelFor.length) out.push("agents_model");
  // Fade only on a winning signal, and never when the model or a winning signal
  // backs the agents: on 2026-12-29 a 12-29 signal faded agents that a 22-15
  // signal agreed with.
  if (fadeSignals(r).length && !r.modelFor.length && !r.signalFor.some(winning)) out.push("agent_fade");
  return out;
}

/**
 * The record users may see: the 30-day record if it is winning, else 15, 10,
 * then 5 days. Flat or losing in every window = null = the trigger stays quiet.
 */
function winningRecord(past: { date: string; win: boolean }[], today: string): ComboRecord | null {
  for (const days of [30, 15, 10, 5]) {
    const from = daysBefore(today, days);
    const inWindow = past.filter((p) => p.date >= from);
    const wins = inWindow.filter((p) => p.win).length;
    const losses = inWindow.length - wins;
    if (wins > losses) return { wins, losses, days };
  }
  return null;
}

const describeFlag = (a: SignalSide) => ({
  signal_key: a.signal_key,
  signal_name: a.signal_name,
  bet: a.side,
  season_record: a.season_record,
  trigger: a.trigger,
});

export function buildAgentCombos(majorities: AgentMajority[], flags: SignalSide[], today: string): Detection[] {
  const byGame = new Map<string, SignalSide[]>();
  for (const s of flags) {
    const k = `${s.sport}:${s.game_id}`;
    byGame.set(k, [...(byGame.get(k) ?? []), s]);
  }

  // A spread majority and a moneyline majority on one team are one opinion:
  // keep the larger so a game is never counted (or shipped) twice.
  const sides = new Map<string, { m: AgentMajority; family: Family; side: string }>();
  for (const m of majorities) {
    const s = sideOfPick(m.bet_type, m.label);
    if (!s) continue;
    const k = `${m.sport}:${m.game_id}:${s.family}:${s.side}`;
    const prev = sides.get(k);
    if (!prev || m.side_agents > prev.m.side_agents) sides.set(k, { m, ...s });
  }

  const past: Read[] = [];
  const pending: Read[] = [];
  for (const { m, family, side } of sides.values()) {
    const isPending = m.game_date >= today && m.won === 0 && m.lost === 0;
    const isPast = m.game_date < today && m.won !== m.lost;
    if (!isPending && !isPast) continue;
    const r: Read = { m, modelFor: [], signalFor: [], signalAgainst: [] };
    for (const f of byGame.get(`${m.sport}:${m.game_id}`) ?? []) {
      if (isPending && f.result != null) continue; // a graded flag cannot be tonight's
      const fs = sideOfSignal(f);
      if (!fs || fs.family !== family) continue;
      const agrees = family === "total" ? fs.side === side : sameTeam(fs.side, side);
      if (f.is_model) {
        if (agrees) r.modelFor.push(f);
      } else (agrees ? r.signalFor : r.signalAgainst).push(f);
    }
    (isPending ? pending : past).push(r);
  }

  // One record per combo per level. A consensus game is also a majority game,
  // so it counts in both; a pending consensus game reads the consensus record
  // first and falls back to the wider majority record.
  const records = new Map<string, { shown: ComboRecord | null; season: ComboRecord }>();
  for (const combo of ["agents_model_signal", "agents_model", "agent_fade"] as Combo[]) {
    for (const level of ["consensus", "majority"] as Level[]) {
      const games = past
        .filter((r) => (level === "majority" || r.m.consensus) && combosOf(r).includes(combo))
        // A fade wins when the agents lose; the others win when the agents win.
        .map((r) => ({ date: r.m.game_date, win: combo === "agent_fade" ? r.m.lost > r.m.won : r.m.won > r.m.lost }));
      const wins = games.filter((g) => g.win).length;
      records.set(`${combo}:${level}`, {
        shown: winningRecord(games, today),
        season: { wins, losses: games.length - wins, days: null },
      });
    }
  }

  const out: Detection[] = [];
  for (const r of pending) {
    // Most specific combo with a winning record wins the game, so one pick
    // never lands in two of these stories. The fade is a different bet (the
    // other side), so it is judged on its own.
    for (const group of [["agents_model_signal", "agents_model"], ["agent_fade"]] as Combo[][]) {
      const mine = combosOf(r);
      for (const combo of group) {
        if (!mine.includes(combo)) continue;
        const levels: Level[] = r.m.consensus ? ["consensus", "majority"] : ["majority"];
        const level = levels.find((l) => records.get(`${combo}:${l}`)!.shown);
        if (!level) continue;
        const rec = records.get(`${combo}:${level}`)!;
        out.push(toDetection(combo, level, r, rec.shown!, rec.season));
        break;
      }
    }
  }
  return out;
}

function toDetection(combo: Combo, level: Level, r: Read, shown: ComboRecord, season: ComboRecord): Detection {
  const { m } = r;
  const record = {
    record_wins: shown.wins,
    record_losses: shown.losses,
    record_days: shown.days,
    record_level: level,
    // Season-long tally for the owner's eyes; users see the record above.
    season_wins: season.wins,
    season_losses: season.losses,
    start_time_known: false,
  };
  if (combo === "agent_fade") {
    const against = fadeSignals(r);
    const sig = against[0];
    return {
      situation: combo,
      group_key: "",
      sport: m.sport,
      subject_key: `${m.sport}:${m.game_id}:${m.game_date}:fade:${sig.market}`,
      subject_label: `${sig.side} — fade ${m.side_agents} agents on ${m.label}`,
      game_label: m.matchup,
      starts_at: null,
      score: m.side_agents,
      facts: {
        fade_pick: sig.side,
        agents_pick: m.label,
        agents_on_side: m.side_agents,
        matchup: m.matchup,
        // Same field names as a signal flag so the scorer reads the side the usual way.
        market: sig.market,
        bet_team: sig.bet_team,
        bet_direction: sig.bet_direction,
        signals: against.map(describeFlag),
        ...record,
      },
    };
  }
  return {
    situation: combo,
    group_key: "",
    sport: m.sport,
    subject_key: `${m.sport}:${m.game_id}:${m.game_date}:${combo}:${m.bet_type}`,
    subject_label: m.label,
    game_label: m.matchup,
    starts_at: null,
    score: m.side_agents,
    facts: {
      // Same field names as agent_consensus so the scorer reads the side the usual way.
      pick: m.label,
      bet_type: m.bet_type,
      period: m.period,
      matchup: m.matchup,
      agents_on_side: m.side_agents,
      is_consensus: m.consensus,
      models: r.modelFor.map(describeFlag),
      signals: combo === "agents_model_signal" ? r.signalFor.map(describeFlag) : [],
      ...record,
    },
  };
}
