import { describe, expect, it } from "vitest";
import { buildRecapRows, dayBefore, type PublishedStory } from "./recap";

const pick = (over: Record<string, unknown>) => ({ title: "Warriors Spread (+1.5)", sport: "nba", game_id: "1", game_key: "nba|1",
  market: "spread", side: "home", line: 1.5, period: "full", matchup: "HOU @ GSW", starts_at: "2026-12-31T03:00:00+00:00", ...over });
const won = { result: "win" as const, away_score: 105, home_score: 106, graded_at: "x" };

describe("recap", () => {
  it("steps back one calendar day", () => {
    expect(dayBefore("2027-01-01")).toBe("2026-12-31");
  });

  it("raises nothing until a pick from that day has a result", () => {
    const s: PublishedStory = { id: "a", title: "T", picks: [pick({})], pick_results: [] };
    expect(buildRecapRows([s], "2026-12-30")).toEqual([]);
  });

  it("files a late tip under its Eastern date, counts one bet once, and carries no saveable pick", () => {
    const stories: PublishedStory[] = [
      { id: "a", title: "First", picks: [pick({}), pick({ title: "Under 219.5", market: "total", side: "under", line: 219.5 })],
        pick_results: [won, { result: "loss", away_score: 120, home_score: 110, graded_at: "x" }] },
      // the same Warriors bet in a second story, plus one still playing, plus one from another day
      { id: "b", title: "Second", picks: [pick({}), pick({ title: "Heat Moneyline (+120)", game_id: "2", game_key: "nba|2", market: "moneyline", side: "away", line: null }),
        pick({ title: "Old", game_id: "3", game_key: "nba|3", starts_at: "2026-12-29T23:00:00+00:00" })], pick_results: [won, null, won] },
    ];
    const rows = buildRecapRows(stories, "2026-12-30");
    expect(rows.map((r) => r.subject_label)).toEqual(["Won: Warriors Spread (+1.5)", "Lost: Under 219.5", "Pending: Heat Moneyline (+120)"]);
    expect(rows[0].facts.record).toEqual({ wins: 1, losses: 1, pushes: 0, pending: 1 });
    expect(rows[0].facts.final_text).toBe("HOU 105, GSW 106");
    expect(rows.every((r) => r.situation === "recap" && r.group_key === "2026-12-30" && r.starts_at === null && !("pick" in r.facts))).toBe(true);
    expect(rows[0].priority).toBeLessThan(70); // 1-1 is not a winning day
  });

  it("ranks a winning day as a major trigger", () => {
    const s: PublishedStory = { id: "a", title: "T", picks: [pick({})], pick_results: [won] };
    expect(buildRecapRows([s], "2026-12-30")[0].priority).toBeGreaterThanOrEqual(75);
  });
});
