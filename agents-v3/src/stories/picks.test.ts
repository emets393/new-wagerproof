import { describe, expect, it } from "vitest";
import { attachPicks, dropStarted, pickFor, priceSlate, shortTeam, type SlateGame } from "./picks";
import type { Detection } from "./runDetectors";

const slate: SlateGame[] = [
  { sport: "nba", game_id: "21718386", game_date: "2026-12-29", starts_at: "2026-12-30T01:00:00+00:00",
    away_team: "Milwaukee Bucks", home_team: "Oklahoma City Thunder", away_abbr: "MIL", home_abbr: "OKC",
    home_spread: -12.5, total: 226.5, home_ml: -800, away_ml: 550 },
  { sport: "nba", game_id: "21718381", game_date: "2026-12-29", starts_at: "2026-12-30T00:10:00+00:00",
    away_team: "Chicago Bulls", home_team: "Atlanta Hawks", away_abbr: "CHI", home_abbr: "ATL",
    home_spread: -5.5, total: 233.5, home_ml: -216, away_ml: 180 },
  { sport: "ncaab", game_id: "376300", game_date: "2026-12-29", starts_at: "2026-12-30T01:00:00+00:00",
    away_team: "Denver", home_team: "Colorado", away_abbr: null, home_abbr: null,
    away_logo: "https://a.espncdn.com/i/teamlogos/ncaa/500/2172.png", home_logo: null, away_short: "DEN", home_short: "COLO",
    home_spread: -15.5, total: 150.5, home_ml: -1011, away_ml: 1100 },
  { sport: "nfl", game_id: "2026_17_BAL_CIN", game_date: "2026-12-31", starts_at: "2027-01-01T01:15:00+00:00",
    away_team: "Baltimore Ravens", home_team: "Cincinnati Bengals", away_abbr: "BAL", home_abbr: "CIN",
    home_spread: -8.5, total: 51.75, home_ml: -437.5, away_ml: 340 },
];

const det = (p: Partial<Detection>): Detection => ({
  situation: "hot_signal", group_key: "", sport: "nba", subject_key: "x", subject_label: null,
  game_label: null, starts_at: null, score: null, facts: {}, ...p,
});

describe("pickFor", () => {
  it("reads an agent pick off its own game id and takes the agents' line", () => {
    const p = pickFor(det({ situation: "agent_consensus", subject_key: "nba:21718386:2026-12-29",
      game_label: "Milwaukee Bucks @ Oklahoma City Thunder",
      facts: { pick: "Milwaukee Bucks +12.5", bet_type: "spread", period: "full" } }), slate)!;
    expect(p).toMatchObject({ game_key: "nba|21718386", market: "spread", side: "away", line: 12.5, price: null,
      title: "Bucks Spread (+12.5)" });
  });

  it("fills a team spot's line from the feed", () => {
    const p = pickFor(det({ situation: "team_spot", game_label: "CHI @ ATL",
      facts: { kind: "ats", direction: "cover", team: "Chicago", team_abbr: "CHI" } }), slate)!;
    expect(p).toMatchObject({ market: "spread", side: "away", line: 5.5, title: "Bulls Spread (+5.5)" });
  });

  it("turns a losing streak into the other team's moneyline, with its price", () => {
    const p = pickFor(det({ situation: "team_streak", game_label: "CHI @ ATL",
      facts: { kind: "su", direction: "L", team_abbr: "CHI" } }), slate)!;
    expect(p).toMatchObject({ market: "moneyline", side: "home", price: -216, title: "Hawks Moneyline (-216)" });
  });

  it("gives a referee lean tonight's total", () => {
    const p = pickFor(det({ situation: "ref_lean", subject_key: "nba:401910216", game_label: "MIL @ OKC",
      facts: { direction: "under" } }), slate)!;
    expect(p).toMatchObject({ game_id: "21718386", market: "total", side: "under", line: 226.5, title: "Under 226.5" });
  });

  it("matches a college game by school name and swaps in the feed's id", () => {
    const p = pickFor(det({ situation: "sharp_split", sport: "ncaab", subject_key: "ncaab:298578:spread",
      game_label: "Denver @ Colorado", facts: { market: "spread", money_side: "Denver" } }), slate)!;
    expect(p).toMatchObject({ game_id: "376300", side: "away", line: 15.5, title: "Denver Spread (+15.5)" });
  });

  it("matches an NFL signal whose label has no spaces around the @", () => {
    const p = pickFor(det({ sport: "nfl", subject_key: "nfl:11543", game_label: "BAL@CIN",
      facts: { market: "total", bet: "UNDER 54", bet_direction: "under" } }), slate)!;
    expect(p).toMatchObject({ game_id: "2026_17_BAL_CIN", market: "total", side: "under" });
  });

  it("turns a college matchup edge into a first-half under at its own line", () => {
    const p = pickFor(det({ situation: "ncaab_matchup", sport: "ncaab", subject_key: "ncaab:376300:h1_total:under", game_label: "Denver @ Colorado",
      facts: { market: "h1_total", bet: "UNDER 70.5", bet_direction: "under", line: 70.5 } }), slate)!;
    expect(p).toMatchObject({ game_id: "376300", market: "total", side: "under", line: 70.5, period: "h1" });
    const side = pickFor(det({ situation: "ncaab_matchup", sport: "ncaab", subject_key: "ncaab:376300:spread:1", game_label: "Denver @ Colorado",
      facts: { market: "spread", bet: "Denver +15.5", bet_team: "Denver" } }), slate)!;
    expect(side).toMatchObject({ market: "spread", side: "away", line: 15.5, period: "full" });
    // A college pick carries its logo; a team without one carries no logo key at all.
    expect(side.away).toEqual({ name: "Denver", abbr: "DEN", logo: "https://a.espncdn.com/i/teamlogos/ncaa/500/2172.png" });
    expect(side.home).toEqual({ name: "Colorado", abbr: "COLO" });
  });

  it("keeps a first-half signal on its own line, never the full-game one", () => {
    const p = pickFor(det({ sport: "ncaab", game_label: "Denver @ Colorado",
      facts: { market: "h1_spread", bet: "Denver +8.5", bet_team: "Denver" } }), slate)!;
    expect(p).toMatchObject({ period: "h1", line: 8.5, title: "1H Denver Spread (+8.5)" });
  });

  it("builds a prop with the price for its side", () => {
    const p = pickFor(det({ situation: "prop_streak", sport: "nfl", game_label: "BAL @ CIN",
      facts: { player: "Derrick Henry", market: "player_rush_attempts", direction: "under", line: 12.5,
        over_price: -131, under_price: 101 } }), slate)!;
    expect(p).toMatchObject({ market: "prop", side: "under", line: 12.5, price: 101, game_id: "2026_17_BAL_CIN",
      title: "Derrick Henry Under 12.5 Rush Attempts (+101)" });
  });

  it("needs odds for an anytime touchdown, which has no line", () => {
    const td = (facts: Record<string, unknown>) => pickFor(det({ situation: "prop_signal", sport: "nfl",
      game_label: "BAL @ CIN", facts: { player: "Derrick Henry", market: "player_anytime_td", ...facts } }), slate)!;
    expect(td({ over_price: -140 })).toMatchObject({ market: "prop", side: "over", line: null, price: -140,
      title: "Derrick Henry Anytime Touchdown (-140)" });
    expect(td({})).toMatchObject({ market: null, title: null });
  });

  it("returns the game with no bet when the trigger names none", () => {
    const p = pickFor(det({ situation: "birthday", game_label: "CHI @ ATL", facts: { player: "Kyshawn George" } }), slate)!;
    expect(p).toMatchObject({ game_id: "21718381", market: null, title: null, player: "Kyshawn George" });
  });

  it("keeps an agent pick on a game the feed lacks, without inventing a line", () => {
    const p = pickFor(det({ situation: "agent_consensus", sport: "cfb", subject_key: "cfb:401874424:2026-12-29",
      game_label: "East Carolina @ South Carolina", facts: { pick: "South Carolina -14", bet_type: "spread" } }), slate)!;
    expect(p).toMatchObject({ game_key: "cfb|401874424", side: "home", line: -14, title: "South Carolina Spread (-14)" });
  });

  it("returns null when the game is not on the slate", () => {
    expect(pickFor(det({ situation: "ref_lean", game_label: "BOS @ NYK", facts: { direction: "over" } }), slate)).toBeNull();
  });
});

describe("attachPicks", () => {
  it("fills a missing start time and leaves evidence rows alone", () => {
    const out = attachPicks([
      det({ situation: "agents_model", subject_key: "nba:21718386:2026-12-29:agents_model:spread",
        game_label: "Milwaukee Bucks @ Oklahoma City Thunder", facts: { pick: "Milwaukee Bucks +12.5", bet_type: "spread" } }),
      det({ situation: "ev:model", game_label: "MIL @ OKC" }),
    ], slate);
    expect(out[0].starts_at).toBe("2026-12-30T01:00:00+00:00");
    expect(out[1].facts.pick).toBeUndefined();
  });
});

describe("attachPicks headline and start", () => {
  const rows = attachPicks([
    det({ sport: "ncaab", subject_label: "Denver +4", game_label: "Denver @ Colorado",
      starts_at: "2026-12-30T00:00:00+00:00", facts: { market: "spread", bet: "Denver +4", bet_team: "Denver" } }),
    det({ situation: "team_spot", subject_label: "Atlanta covers 9-3", game_label: "CHI @ ATL",
      facts: { kind: "ats", team_abbr: "ATL", direction: "cover" } }),
  ], slate);

  it("headlines a signal with today's line and takes the feed's start over a placeholder", () => {
    expect(rows[0].subject_label).toBe("Denver Spread (+15.5)");
    expect(rows[0].starts_at).toBe("2026-12-30T01:00:00+00:00");
    expect(rows[0].facts.start_time_known).toBe(true);
    expect(rows[1].subject_label).toBe("Atlanta covers 9-3");
  });

  it("drops a started game but keeps later ones, evidence, and guessed starts", () => {
    const now = new Date("2026-12-30T00:30:00+00:00");
    const guessed = det({ subject_key: "g", starts_at: "2026-12-30T00:00:00+00:00", facts: { start_time_known: false } });
    const kept = dropStarted([...rows, guessed, det({ situation: "ev:model", starts_at: "2026-12-29T00:00:00+00:00" })], now);
    expect(kept.map((r) => r.subject_label)).toEqual(["Denver Spread (+15.5)", null, null]);
  });
});

describe("shortTeam", () => {
  it("uses the nickname in pro leagues and the school in college", () => {
    expect(shortTeam("Portland Trail Blazers", "nba")).toBe("Trail Blazers");
    expect(shortTeam("Boston Celtics", "nba")).toBe("Celtics");
    expect(shortTeam("Morgan State", "ncaab")).toBe("Morgan State");
  });
});

describe("priceSlate", () => {
  const priced = priceSlate(slate, [
    { sport: "ncaab", game_id: 298578, market: "spread", away: "Denver", home: "Colorado",
      away_cons: 15.5, home_cons: -15.5, away_cons_price: -110, home_cons_price: -108 },
    { sport: "nba", game_id: 77, market: "total", away: "Bucks", home: "Thunder",
      away_cons: 226.5, home_cons: 226.5, away_cons_price: -109, home_cons_price: -111 },
  ]);

  it("lets a sharp-money trigger find its game by Action's id, with the price", () => {
    const p = pickFor(det({ situation: "sharp_split", sport: "ncaab", subject_key: "ncaab:298578:spread",
      game_label: "Denver U @ Colo", facts: { market: "spread", money_side: "Denver" } }), priced)!;
    expect(p).toMatchObject({ game_id: "376300", line: 15.5, price: -110 });
  });

  it("posts today's line and price even when the agents bet an older number", () => {
    const p = pickFor(det({ situation: "agent_consensus", subject_key: "nba:21718386:2026-12-29",
      game_label: "Milwaukee Bucks @ Oklahoma City Thunder", facts: { pick: "Under 228.5", bet_type: "total" } }), priced)!;
    expect(p).toMatchObject({ line: 226.5, price: -111, trigger_line: 228.5, title: "Under 226.5 (-111)" });
  });
});
