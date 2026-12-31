// Edge Stories — candidate detection.
//
// Finds everything on the slate worth a story (birthdays, sharp splits, hot
// signals, streaks, agent consensus...) and folds it into ONE candidate per
// situation per day for the owner to review. Nothing here writes prose or sends
// a push: a candidate reaches users only after the owner approves it.
//
// The detectors themselves are SQL functions that live next to the data —
// sports data in the CFB project (scripts/sql/story_detectors_cfb.sql), agent
// data in MAIN (supabase/migrations/20261229120000_edge_stories.sql). There is
// no cross-project SQL, so this task is the only place the two meet.
// See .claude/docs/36_edge_stories.md.

import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import { buildAgentCombos, type AgentMajority, type SignalSide } from "./agentCombos";
import { attachPicks, dropStarted, priceSlate, type SlateGame, type SlatePriceRow } from "./picks";
import { scoreDetections, type TeamDirectoryRow } from "./scoring";
import { runRecap } from "./recap";

export interface Detection {
  situation: string;
  group_key: string;
  sport: string;
  subject_key: string;
  subject_label: string | null;
  game_label: string | null;
  starts_at: string | null;
  score: number | null;
  facts: Record<string, unknown>;
}

// One RPC per detector rather than story_detect_all(): PostgREST pins an 8s
// statement timeout on the whole request, and twelve detectors in one statement
// would share it. Split, each gets its own budget and fails alone.
const CFB_DETECTORS: Record<string, string> = {
  birthday: "story_detect_birthdays",
  sharp_split: "story_detect_sharp_splits",
  hot_signal: "story_detect_hot_signals",
  prop_signal: "story_detect_prop_signals",
  prop_streak: "story_detect_prop_streaks",
  // Replaces the NBA "8 of 10" streak and "owns this opponent" triggers: both are
  // now one fact each inside a stacked-context story. See scripts/sql/nba_prop_context.sql.
  prop_context: "story_detect_prop_context",
  team_streak: "story_detect_team_streaks",
  team_spot: "story_detect_team_spots",
  ref_lean: "story_detect_ref_leans",
  weather: "story_detect_weather",
  star_out: "story_detect_star_out",
  // College basketball: situation x KenPom combos. See scripts/sql/ncaab_matchup_edge.sql.
  ncaab_matchup: "story_detect_ncaab_matchup",
  // No book_gap: a better number at one book is context on a prop_context story, not a story.
};

// story_detect_agents returns both of these in one call.
const MAIN_SITUATIONS = ["agent_consensus", "hot_agent_combo", "hot_agent"];

export function storyMainClient(): SupabaseClient {
  return createClient(process.env.SUPABASE_URL!, process.env.SUPABASE_SERVICE_ROLE_KEY!, {
    auth: { persistSession: false },
  });
}

// Service role, NOT the anon key the rest of this worker uses for CFB: the
// detectors are revoked from anon so a signed-out client cannot read tomorrow's
// stories off the wire before the owner publishes them.
export function storyCfbClient(): SupabaseClient {
  const key = process.env.CFB_SUPABASE_SERVICE_ROLE_KEY;
  if (!key) throw new Error("CFB_SUPABASE_SERVICE_ROLE_KEY is not set");
  return createClient(process.env.CFB_SUPABASE_URL!, key, { auth: { persistSession: false } });
}

export interface DetectorRunResult {
  detections: number;
  ranSituations: string[];
  failed: { situation: string; error: string }[];
  bySituation: Record<string, number>;
  ingest: unknown;
  /** Highest-priority subjects this run, for the run log. */
  top: { situation: string; label: string | null; priority: number }[];
}

export async function runStoryDetectors(opts: { date?: string; days?: number } = {}): Promise<DetectorRunResult> {
  const main = storyMainClient();
  const cfb = storyCfbClient();
  // Always send a real date. The sports-DB detectors have no default for
  // p_date, and a null there compares to nothing: every one of them would
  // return zero rows without erroring.
  const today = opts.date ?? new Intl.DateTimeFormat("en-CA", { timeZone: "America/New_York" }).format(new Date());
  const args = { p_date: today, p_days: opts.days ?? 1 };

  const rows: Detection[] = [];
  const ranSituations: string[] = [];
  const failed: { situation: string; error: string }[] = [];

  const jobs = Object.entries(CFB_DETECTORS).map(async ([situation, fn]) => {
    const { data, error } = await cfb.rpc(fn, args);
    if (error) {
      failed.push({ situation, error: error.message });
      return;
    }
    ranSituations.push(situation);
    rows.push(...((data ?? []) as Detection[]));
  });

  jobs.push(
    (async () => {
      const { data, error } = await main.rpc("story_detect_agents", args);
      if (error) {
        for (const situation of MAIN_SITUATIONS) failed.push({ situation, error: error.message });
        return;
      }
      ranSituations.push(...MAIN_SITUATIONS);
      rows.push(...((data ?? []) as Detection[]));
    })()
  );

  // Evidence: facts that are not stories themselves but decide how strong one
  // is (every signal on the slate, the model's side, the money, the top agents'
  // picks). A failure here only costs the bonuses — candidates still land with
  // their base score — so it is logged, not thrown.
  const evidence: Detection[] = [];
  let directory: TeamDirectoryRow[] = [];
  jobs.push(
    (async () => {
      const { data, error } = await cfb.rpc("story_evidence", args);
      if (error) failed.push({ situation: "ev:sports", error: error.message });
      else evidence.push(...((data ?? []) as Detection[]));
    })(),
    (async () => {
      const { data, error } = await main.rpc("story_evidence_agents", args);
      if (error) failed.push({ situation: "ev:agents", error: error.message });
      else evidence.push(...((data ?? []) as Detection[]));
    })(),
    (async () => {
      const { data, error } = await cfb.rpc("story_team_directory");
      if (error) failed.push({ situation: "team_directory", error: error.message });
      else directory = (data ?? []) as TeamDirectoryRow[];
    })()
  );

  // The agent combination triggers need both projects: agent majorities from
  // MAIN, model + signal sides from the sports DB. Either feed failing skips
  // them this run and leaves them out of ranSituations, so their open
  // candidates are untouched.
  let majorities: AgentMajority[] | null = null;
  let signalSides: SignalSide[] | null = null;
  jobs.push(
    (async () => {
      const { data, error } = await main.rpc("story_agent_majorities", args);
      if (error) failed.push({ situation: "agent_combos", error: error.message });
      else majorities = (data ?? []) as AgentMajority[];
    })(),
    (async () => {
      const { data, error } = await cfb.rpc("story_signal_sides", args);
      if (error) failed.push({ situation: "agent_combos", error: error.message });
      else signalSides = (data ?? []) as SignalSide[];
    })()
  );

  // The app's own game feed, so every trigger can carry a pick the app can save.
  // A failure here is not fatal: triggers still ingest, just without `facts.pick`.
  let slate: SlateGame[] = [];
  let slatePrices: SlatePriceRow[] = [];
  jobs.push(
    (async () => {
      const { data, error } = await cfb.rpc("story_slate_games", args);
      if (error) failed.push({ situation: "slate_games", error: error.message });
      else slate = (data ?? []) as SlateGame[];
    })(),
    (async () => {
      const { data, error } = await cfb.rpc("story_slate_prices", args);
      if (error) failed.push({ situation: "slate_prices", error: error.message });
      else slatePrices = (data ?? []) as SlatePriceRow[];
    })()
  );

  await Promise.all(jobs);

  if (majorities && signalSides) {
    ranSituations.push("agents_model_signal", "agents_model", "agent_fade");
    rows.push(...buildAgentCombos(majorities, signalSides, today));
  }

  const scored = dropStarted(attachPicks(scoreDetections([...rows, ...evidence], directory), priceSlate(slate, slatePrices)));

  // Recap: grade what published stories gave out and raise yesterday's results as
  // one trigger. Added after scoring: it is not a bet, so nothing agrees with it
  // and it gets no pick. A failure costs the recap, never the day's triggers.
  try {
    scored.push(...(await runRecap(main, cfb, today)));
    ranSituations.push("recap");
  } catch (e) {
    failed.push({ situation: "recap", error: e instanceof Error ? e.message : String(e) });
  }

  // ranSituations tells the ingest which situations it may mark "stopped
  // firing". A detector that errored is left out, so its existing candidates
  // keep their subjects instead of being emptied by an outage.
  const { data: ingest, error: ingestError } = await main.rpc("story_ingest_detections", {
    p_rows: scored,
    p_situations: ranSituations,
  });
  if (ingestError) throw new Error(`story_ingest_detections: ${ingestError.message}`);

  const bySituation: Record<string, number> = {};
  for (const r of rows) bySituation[r.situation] = (bySituation[r.situation] ?? 0) + 1;

  const top = [...scored]
    .sort((a, b) => b.priority - a.priority)
    .slice(0, 10)
    .map((r) => ({ situation: r.situation, label: r.subject_label, priority: r.priority }));

  return { detections: rows.length, ranSituations, failed, bySituation, ingest, top };
}
