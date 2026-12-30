import { describe, expect, it } from "vitest";
import { buildAgentCombos, type AgentMajority, type SignalSide } from "./agentCombos";

const TODAY = "2026-12-29";
const maj = (p: Partial<AgentMajority>): AgentMajority => ({
  sport: "nba", game_id: "1", game_date: TODAY, bet_type: "spread", period: "full", label: "Cleveland Cavaliers +9.5",
  matchup: "Cleveland Cavaliers @ Boston Celtics", side_agents: 9, market_agents: 12, won: 0, lost: 0, consensus: false, ...p,
});
const flag = (p: Partial<SignalSide>): SignalSide => ({
  sport: "nba", game_id: "1", game_date: TODAY, market: "spread", bet_team: "Boston Celtics", bet_direction: null,
  side: "BOS -9.5", signal_key: "nba_home_rest_edge", is_model: false, signal_name: "Home rest edge", season_record: null,
  season_wins: 20, season_losses: 10, trigger: null, result: null, ...p,
});
const CLE = { bet_team: "Cleveland Cavaliers", side: "CLE +9.5" };
const model = (p: Partial<SignalSide> = {}) => flag({ ...CLE, signal_key: "nba_originator_spread", is_model: true, ...p });

/** Past games: `agentWins` where the agents won, `agentLosses` where they lost, each with the given flags. */
function history(agentWins: number, agentLosses: number, flags: Partial<SignalSide>[], opts: { date?: string; consensus?: boolean } = {}) {
  const date = opts.date ?? "2026-12-20";
  const m: AgentMajority[] = [], s: SignalSide[] = [];
  for (let i = 0; i < agentWins + agentLosses; i++) {
    const id = `h${i}-${date}-${flags.length}-${opts.consensus ? "c" : "m"}`;
    m.push(maj({ game_id: id, game_date: date, won: i < agentWins ? 9 : 0, lost: i < agentWins ? 0 : 9, consensus: !!opts.consensus }));
    for (const f of flags) s.push(flag({ ...f, game_id: id, game_date: date, result: "win" }));
  }
  return { m, s };
}
const run = (pendingFlags: SignalSide[], hs: ReturnType<typeof history>[], pending = maj({})) =>
  buildAgentCombos([pending, ...hs.flatMap((h) => h.m)], [...pendingFlags, ...hs.flatMap((h) => h.s)], TODAY);

describe("buildAgentCombos", () => {
  it("fires agents + model with the record of past agents + model games", () => {
    const out = run([model()], [history(6, 3, [{ ...CLE, signal_key: "nba_originator_spread", is_model: true }])]);
    expect(out).toHaveLength(1);
    expect(out[0].situation).toBe("agents_model");
    expect(out[0].facts).toMatchObject({ pick: "Cleveland Cavaliers +9.5", record_wins: 6, record_losses: 3, record_days: 30,
      record_level: "majority", season_wins: 6, season_losses: 3 });
  });

  it("prefers the three-way combo when it is winning, and never emits both for one pick", () => {
    const both = [{ ...CLE, signal_key: "nba_originator_spread", is_model: true }, { ...CLE }];
    const out = run([model(), flag({ ...CLE })], [history(4, 1, both)]);
    expect(out.map((d) => d.situation)).toEqual(["agents_model_signal"]);
    expect((out[0].facts as any).signals).toHaveLength(1);
  });

  it("falls back to agents + model when the three-way record is not winning", () => {
    const both = [{ ...CLE, signal_key: "nba_originator_spread", is_model: true }, { ...CLE }];
    const modelOnly = [{ ...CLE, signal_key: "nba_originator_spread", is_model: true }];
    // three-way games go 1-3; with the model-only games agents + model is 7-4
    const out = run([model(), flag({ ...CLE })], [history(1, 3, both), history(6, 1, modelOnly)]);
    expect(out.map((d) => d.situation)).toEqual(["agents_model"]);
    expect(out[0].facts).toMatchObject({ record_wins: 7, record_losses: 4 });
  });

  it("stays quiet when no window has a winning record", () => {
    expect(run([model()], [history(3, 3, [{ ...CLE, signal_key: "nba_originator_spread", is_model: true }])])).toEqual([]);
  });

  it("uses the consensus record for a consensus pick and the majority record otherwise", () => {
    const f = [{ ...CLE, signal_key: "nba_originator_spread", is_model: true }];
    const hs = [history(5, 0, f, { consensus: true }), history(2, 4, f)];
    expect(run([model()], hs, maj({ consensus: true }))[0].facts).toMatchObject({ record_wins: 5, record_losses: 0, record_level: "consensus" });
    expect(run([model()], hs)[0].facts).toMatchObject({ record_wins: 7, record_losses: 4, record_level: "majority" });
  });

  it("fades the agents onto the signal's side, counting a fade win when the agents lose", () => {
    const out = run([flag({})], [history(1, 3, [{}])]);
    expect(out).toHaveLength(1);
    expect(out[0].situation).toBe("agent_fade");
    expect(out[0].facts).toMatchObject({ fade_pick: "BOS -9.5", agents_pick: "Cleveland Cavaliers +9.5", record_wins: 3, record_losses: 1 });
  });

  it("never fades on a losing signal, or against a winning signal that backs the agents", () => {
    const h = history(1, 3, [{}]);
    expect(run([flag({ season_wins: 12, season_losses: 29 })], [h])).toHaveLength(0);
    const backing = flag({ ...CLE, signal_key: "nba_tv_close", season_wins: 22, season_losses: 15 });
    expect(run([flag({}), backing], [h])).toHaveLength(0);
    // A losing signal on the agents' side does not protect them.
    expect(run([flag({}), { ...backing, season_wins: 3, season_losses: 9 }], [h])[0].situation).toBe("agent_fade");
  });

  it("falls back to a shorter window when the 30-day record is not winning", () => {
    const old = history(4, 1, [{}], { date: "2026-12-05" }), recent = history(0, 2, [{}], { date: "2026-12-27" });
    expect(run([flag({})], [old, recent])[0].facts).toMatchObject({ record_wins: 2, record_losses: 0, record_days: 15 });
  });

  it("does not read a total against a side, or a graded flag as tonight's", () => {
    const h = history(0, 3, [{}]);
    const total = flag({ market: "total", bet_team: null, bet_direction: "under", side: "UNDER 228.5" });
    expect(run([total, flag({ result: "win" })], [h])).toEqual([]);
  });

  it("counts a spread majority and a moneyline majority on one team once", () => {
    const h = history(0, 3, [{}]);
    const ml = maj({ bet_type: "moneyline", label: "Cleveland Cavaliers ML", side_agents: 6 });
    expect(buildAgentCombos([maj({}), ml, ...h.m], [flag({}), ...h.s], TODAY)).toHaveLength(1);
  });
});
