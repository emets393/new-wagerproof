import { describe, expect, it } from "vitest";
import { propKey, scoreDetections, type TeamDirectoryRow } from "./scoring";
import type { Detection } from "./runDetectors";

const DIR: TeamDirectoryRow[] = [
  { sport: "nba", abbr: "MIL", name: "Milwaukee Bucks" },
  { sport: "nba", abbr: "OKC", name: "Oklahoma City Thunder" },
  { sport: "nba", abbr: "CLE", name: "Cleveland Cavaliers" },
  { sport: "nba", abbr: "BOS", name: "Boston Celtics" },
];

function det(p: Partial<Detection> & Pick<Detection, "situation" | "subject_key">): Detection {
  return { group_key: "", sport: "nba", subject_label: p.subject_key, game_label: null, starts_at: null, score: 0, facts: {}, ...p };
}

const byKey = (rows: ReturnType<typeof scoreDetections>, key: string) => rows.find((r) => r.subject_key === key)!;

describe("propKey", () => {
  it("reduces the three spellings of one market to one key", () => {
    expect(propKey("player_points_rebounds_assists")).toBe(propKey("Pts + Reb + Ast"));
    expect(propKey("Points + Rebounds + Assists")).toBe(propKey("Pts + Reb + Ast"));
    expect(propKey("player_threes")).toBe(propKey("3-Pointers Made"));
    expect(propKey("player_rush_yds")).toBe(propKey("Rushing Yards"));
  });
});

describe("scoreDetections", () => {
  it("scores every piece of a matchup edge, so three agreeing pieces outranks a lone trigger", () => {
    const piece = { piece: "vs_opponent", direction: "under", hits: 3, games: 4 };
    const mk = (id: string, n: number) => det({ situation: "prop_context", subject_key: `nba:${id}:player_rebounds`,
      game_label: "CLE @ BOS", score: n, facts: { player: id === "1" ? "Derrick White" : "Darius Garland", market: "player_rebounds", market_label: "Rebounds",
        direction: "under", opponent: "BOS", position: "G", pieces_count: n,
        pieces: [{ piece: "position_allowed", direction: "under", rank: 29, teams: 30 }, ...Array(n - 1).fill(piece)] } });
    const rows = scoreDetections([mk("1", 3), mk("2", 4)], DIR);
    const three = byKey(rows, "nba:1:player_rebounds"), four = byKey(rows, "nba:2:player_rebounds");
    expect(three.priority).toBeGreaterThanOrEqual(60);
    expect(four.priority).toBeGreaterThanOrEqual(three.priority + 8);
    expect(three.confluence).toHaveLength(3);
    expect(three.confluence.map((c) => c.text)).toContain("Agrees: BOS allow the 2nd fewest rebounds to guards");
  });

  it("scores a college matchup edge by its combos, and a second combo on the same bet lifts it", () => {
    const piece = (w: number, l: number) => ({ key: "k", card_text: "against the spread in this spot", hist_wins: w, hist_losses: l });
    const mk = (id: string, pieces: unknown[]) => det({ situation: "ncaab_matchup", sport: "ncaab", subject_key: `ncaab:${id}:spread:1`,
      game_label: "Denver @ Colorado", score: pieces.length, facts: { market: "spread", bet_team: "Denver", bet: "Denver +15.5", pieces } });
    // Scored apart: two stories on the same team would count as agreeing with each other.
    const one = byKey(scoreDetections([mk("1", [piece(371, 270)])], DIR), "ncaab:1:spread:1");
    const two = byKey(scoreDetections([mk("2", [piece(371, 270), piece(743, 554)])], DIR), "ncaab:2:spread:1");
    expect(one.priority).toBe(36 + 15);
    expect(one.confluence[0].text).toBe("Agrees: 371-270 against the spread in this spot");
    expect(two.priority).toBeGreaterThanOrEqual(one.priority + 12);
  });

  it("lifts a prop streak when a flag on the same player points the same way", () => {
    const streak = det({ situation: "prop_streak", subject_key: "nba:1:player_points", game_label: "CLE @ BOS", score: 9,
      facts: { player: "James Harden", market: "player_points", direction: "over", hits_last10: 9 } });
    const flag = det({ situation: "prop_signal", subject_key: "nba:1:player_points:f", game_label: "CLE @ BOS",
      facts: { player: "James Harden", market: "player_points", direction: "over", flag: "nba_into_lineup_g2_over" } });
    const alone = byKey(scoreDetections([streak], DIR), streak.subject_key);
    const withFlag = byKey(scoreDetections([streak, flag], DIR), streak.subject_key);
    expect(withFlag.priority).toBe(alone.priority + 25);
    expect(withFlag.confluence[0]).toMatchObject({ kind: "prop_signal", agrees: true });
  });

  it("penalises a prop streak when the flag points the other way", () => {
    const streak = det({ situation: "prop_streak", subject_key: "a", facts: { player: "James Harden", market: "player_points", direction: "over", hits_last10: 9 } });
    const flag = det({ situation: "prop_signal", subject_key: "b", facts: { player: "James Harden Jr.", market: "Points", direction: "under" } });
    const scored = byKey(scoreDetections([streak, flag], DIR), "a");
    expect(scored.confluence[0]).toMatchObject({ agrees: false, points: -13 });
  });

  it("credits a team spot when the model is on the same team, across name formats", () => {
    const spot = det({ situation: "team_spot", subject_key: "nba:MIL:ats:is_dog", game_label: "MIL @ OKC", score: 80,
      facts: { team_abbr: "MIL", kind: "ats", direction: "cover" } });
    const model = det({ situation: "ev:model", subject_key: "nba:77", game_label: "MIL @ OKC",
      facts: { market: "spread", bet_team: "Milwaukee Bucks", bet: "MIL +12.5" } });
    const scored = byKey(scoreDetections([spot, model], DIR), spot.subject_key);
    expect(scored.confluence[0]).toMatchObject({ kind: "model", agrees: true, points: 25 });
  });

  it("counts the top agents for and against an agent-consensus side", () => {
    const consensus = det({ situation: "agent_consensus", subject_key: "nba:g:d", game_label: "Milwaukee Bucks @ Oklahoma City Thunder", score: 21,
      facts: { pick: "Milwaukee Bucks +12.5", bet_type: "spread", matchup: "Milwaukee Bucks @ Oklahoma City Thunder" } });
    const pick = (id: string, sel: string) => det({ situation: "ev:top_agent", subject_key: "pick:" + id, game_label: "Milwaukee Bucks @ Oklahoma City Thunder",
      facts: { agent_id: id, agent_name: "Agent " + id, pick: sel, bet_type: "spread", matchup: "Milwaukee Bucks @ Oklahoma City Thunder" } });
    const scored = byKey(scoreDetections([consensus, pick("1", "Milwaukee Bucks +12"), pick("2", "Milwaukee Bucks ML"), pick("3", "Oklahoma City Thunder -12.5")], DIR), consensus.subject_key);
    const top = scored.confluence.find((c) => c.kind === "top_agent")!;
    expect(top.points).toBe(2 * 6 - 3);
    expect(top.text).toContain("2 of the 3 top agents");
  });

  it("lifts an agent-consensus side when hot agents are on the same pick, without re-counting them as top agents", () => {
    const g = "Milwaukee Bucks @ Oklahoma City Thunder";
    const f = { pick: "Milwaukee Bucks +12.5", bet_type: "spread", matchup: g };
    const consensus = det({ situation: "agent_consensus", subject_key: "nba:g:d", game_label: g, score: 21, facts: f });
    const combo = det({ situation: "hot_agent_combo", subject_key: "nba:g:d:spread:full:hot", game_label: g, score: 3,
      facts: { ...f, hot_agents: 3, record_wins: 9, record_losses: 6, record_days: 10 } });
    const top = det({ situation: "ev:top_agent", subject_key: "pick:1", game_label: g, facts: { ...f, agent_id: "1", agent_name: "Agent 1" } });
    const rows = scoreDetections([consensus, combo, top], DIR);
    const hit = byKey(rows, consensus.subject_key).confluence.find((c) => c.kind === "hot_agent_combo")!;
    expect(hit).toMatchObject({ agrees: true, points: 15 });
    expect(hit.text).toContain("3 hot agents on the same pick (9-6 over the last 10 days)");
    expect(byKey(rows, combo.subject_key).confluence.some((c) => c.kind === "top_agent")).toBe(false);
  });

  it("does not let two readings of the same splits feed confirm each other", () => {
    const base = { game_label: "Oklahoma @ Wisconsin", sport: "cfb", score: 40 };
    const ml = det({ ...base, situation: "sharp_split", subject_key: "cfb:1:ml", facts: { market: "ml", money_side: "Wisconsin", away: "Oklahoma", home: "Wisconsin" } });
    const spread = det({ ...base, situation: "sharp_split", subject_key: "cfb:1:spread", facts: { market: "spread", money_side: "Wisconsin", away: "Oklahoma", home: "Wisconsin" } });
    expect(byKey(scoreDetections([ml, spread], DIR), "cfb:1:ml").confluence).toEqual([]);
  });

  it("never lets a straight-up streak count against a spread", () => {
    const consensus = det({ situation: "agent_consensus", subject_key: "c", game_label: "Milwaukee Bucks @ Oklahoma City Thunder", score: 10,
      facts: { pick: "Milwaukee Bucks +12.5", bet_type: "spread", matchup: "Milwaukee Bucks @ Oklahoma City Thunder" } });
    const streak = det({ situation: "team_streak", subject_key: "s", game_label: "MIL @ OKC", score: 10, facts: { team_abbr: "MIL", kind: "su", direction: "L" } });
    expect(byKey(scoreDetections([consensus, streak], DIR), "c").confluence).toEqual([]);
  });

  it("drops evidence rows from the output", () => {
    const out = scoreDetections([det({ situation: "ev:signal", subject_key: "x" })], DIR);
    expect(out).toEqual([]);
  });
});
