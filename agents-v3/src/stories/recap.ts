/**
 * Edge Stories — recaps. Grades the picks published stories gave out, and the
 * morning after raises ONE "recap" trigger in the owner inbox with every pick
 * and how it did, so he can have the writer turn it into a results story.
 *
 * Picks live in MAIN (stories.picks) and results in the sports DB, so the
 * grading is done here, where both clients exist. Graded on the pick's own
 * line — what the story showed — by story_grade_picks (scripts/sql).
 * See .claude/docs/36_edge_stories.md.
 */
import type { SupabaseClient } from "@supabase/supabase-js";
import type { ScoredDetection } from "./scoring";

type Result = "win" | "loss" | "push";
export interface PickResult { result: Result; away_score?: number; home_score?: number; actual?: number; graded_at: string }
interface Pick {
  title?: string | null; sport?: string | null; game_id?: string | null; game_key?: string | null;
  market?: string | null; side?: string | null; line?: number | null; period?: string | null;
  player?: string | null; prop_market?: string | null; starts_at?: string | null; matchup?: string | null;
  away?: unknown; home?: unknown;
}
export interface PublishedStory { id: string; title: string | null; picks: Pick[] | null; pick_results: (PickResult | null)[] | null }

const etDate = (d: Date | string) =>
  new Intl.DateTimeFormat("en-CA", { timeZone: "America/New_York" }).format(typeof d === "string" ? new Date(d) : d);

/** The day before an ET calendar date ("2026-12-31" -> "2026-12-30"). */
export function dayBefore(date: string): string {
  const d = new Date(`${date}T12:00:00Z`);
  d.setUTCDate(d.getUTCDate() - 1);
  return d.toISOString().slice(0, 10);
}

// One bet, however many stories carried it.
const betKey = (p: Pick) =>
  [p.game_key ?? `${p.sport}|${p.game_id}`, p.market, p.side, p.line, p.period, p.player, p.prop_market].join("|").toLowerCase();

const WORD: Record<Result, string> = { win: "Won", loss: "Lost", push: "Push" };

function finalText(p: Pick, r: PickResult): string {
  if (r.actual !== undefined) return `finished with ${r.actual}`;
  if (r.away_score === undefined || r.home_score === undefined) return "";
  const [away, home] = (p.matchup ?? "").split(/\s*@\s*/);
  const half = p.period === "h1" ? " at the half" : "";
  return away && home ? `${away} ${r.away_score}, ${home} ${r.home_score}${half}` : `${r.away_score}-${r.home_score}${half}`;
}

/**
 * The recap trigger for one day's picks: one subject per distinct bet. Empty
 * until at least one of that day's picks has a result. Pure, so it is tested.
 */
export function buildRecapRows(stories: PublishedStory[], day: string): ScoredDetection[] {
  const seen = new Map<string, { pick: Pick; result: PickResult | null; story: PublishedStory }>();
  for (const s of stories) {
    (s.picks ?? []).forEach((p, i) => {
      if (!p?.title || !p.starts_at || etDate(p.starts_at) !== day) return;
      const key = betKey(p);
      const result = s.pick_results?.[i] ?? null;
      if (!seen.has(key) || (result && !seen.get(key)!.result)) seen.set(key, { pick: p, result, story: s });
    });
  }
  const all = [...seen.entries()];
  const graded = all.filter(([, v]) => v.result);
  if (!graded.length) return [];
  const count = (r: Result) => graded.filter(([, v]) => v.result!.result === r).length;
  const record = { wins: count("win"), losses: count("loss"), pushes: count("push"), pending: all.length - graded.length };
  const recordText = `${record.wins}-${record.losses}${record.pushes ? `-${record.pushes}` : ""}`;
  // A winning day is worth telling people about; the owner still sees the rest.
  const priority = record.wins > record.losses ? 75 : 45;

  return all.map(([key, { pick, result, story }]) => {
    const word = result ? WORD[result.result] : "Pending";
    const final = result ? finalText(pick, result) : "";
    return {
      situation: "recap", group_key: day, sport: pick.sport ?? "", subject_key: `recap:${key}`,
      subject_label: `${word}: ${pick.title}`, game_label: pick.matchup ?? null,
      // No start time: the game is over, and a past time would file this under yesterday's slate.
      starts_at: null, score: record.wins,
      priority: priority + (result?.result === "win" ? 1 : 0),
      confluence: [
        { kind: "recap", agrees: null, points: 0, text: `Picks from ${day}: ${recordText}${record.pending ? `, ${record.pending} not final yet` : ""}` },
        ...(final ? [{ kind: "recap", agrees: result!.result === "win" ? true : null, points: 0, text: `${word} — ${final}` }] : []),
      ],
      facts: {
        recap_date: day, record, result: result?.result ?? "pending",
        // "graded_pick", never "pick": a recap gives out no bet, so nothing here may look saveable.
        graded_pick: { title: pick.title, sport: pick.sport, matchup: pick.matchup, away: pick.away, home: pick.home,
          market: pick.market, side: pick.side, line: pick.line, period: pick.period, player: pick.player },
        away_score: result?.away_score, home_score: result?.home_score, actual: result?.actual,
        final_text: final || null, from_story: story.title,
        how_to_read: "A finished pick WagerProof gave out. result is how it graded on the line shown at the time. record is the whole day.",
      },
    } as ScoredDetection;
  });
}

/**
 * Grade what can be graded, save it, and return today's recap rows (yesterday's
 * picks). Throws on a read or grading failure; the caller logs it and moves on.
 */
export async function runRecap(main: SupabaseClient, cfb: SupabaseClient, today: string, now = new Date()): Promise<ScoredDetection[]> {
  const since = new Date(now.getTime() - 5 * 86_400_000).toISOString();
  const { data, error } = await main.from("stories")
    .select("id, title, picks, pick_results").eq("status", "published").gte("published_at", since);
  if (error) throw new Error(`recap stories: ${error.message}`);
  const stories = ((data ?? []) as PublishedStory[]).filter((s) => (s.picks ?? []).length);

  // Anything that tipped 2+ hours ago and has no grade yet. A first half is final well before that.
  const asks: (Pick & { i: number })[] = [];
  const where: { story: PublishedStory; index: number }[] = [];
  for (const story of stories) {
    (story.picks ?? []).forEach((p, index) => {
      if (story.pick_results?.[index] || !p?.game_id || !p.starts_at) return;
      if (Date.parse(p.starts_at) > now.getTime() - 2 * 3_600_000) return;
      asks.push({ i: asks.length, sport: p.sport, game_id: String(p.game_id), market: p.market, side: p.side,
        line: p.line, period: p.period ?? "full", player: p.player, prop_market: p.prop_market });
      where.push({ story, index });
    });
  }
  if (asks.length) {
    const { data: graded, error: gErr } = await cfb.rpc("story_grade_picks", { p_picks: asks });
    if (gErr) throw new Error(`story_grade_picks: ${gErr.message}`);
    const touched = new Set<PublishedStory>();
    for (const g of (graded ?? []) as (Omit<PickResult, "graded_at"> & { i: number })[]) {
      const at = where[g.i];
      if (!at) continue;
      const list = [...(at.story.pick_results ?? [])];
      while (list.length < (at.story.picks ?? []).length) list.push(null);
      const { i: _i, ...result } = g;
      list[at.index] = { ...result, graded_at: now.toISOString() };
      at.story.pick_results = list;
      touched.add(at.story);
    }
    for (const s of touched) {
      const { error: uErr } = await main.from("stories").update({ pick_results: s.pick_results }).eq("id", s.id);
      if (uErr) throw new Error(`recap save: ${uErr.message}`);
    }
  }
  return buildRecapRows(stories, dayBefore(today));
}
