// Run from the project root with node --test supabase/tests/agent-history-parity.test.mjs
// Compiles the app's own AgentMedalEvaluator.swift and checks that it and the SQL
// give the same medals and dates on random histories. Skipped without swiftc.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFile, execFileSync, spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { promisify } from 'node:util';
import { agentId, insertAgent, medals, openDatabase } from './agent-history-fixture.mjs';

const models = 'wagerproof-ios-native/WagerproofKit/Sources/WagerproofModels/';
const catalogue = 'wagerproof-ios-native/Wagerproof/Resources/AgentMedals.json';
const main = `
import Foundation
struct Agent: Decodable { let today: String; let picks: [AgentPick]; let parlays: [AgentParlay] }
let agents = try JSONDecoder().decode([Agent].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
let results = agents.map { agent -> [String: String] in
    let items = agent.picks.map(AgentBetItem.pick) + agent.parlays.map(AgentBetItem.parlay)
    let grades = AgentMedalEvaluator.earnedGrades(items: items, today: agent.today)
    var all: [String: String] = [:]
    for (id, day) in AgentMedalEvaluator.earned(items: items, today: agent.today) where grades[id] == nil { all[id + "#1"] = day }
    for (id, days) in grades { for (grade, day) in days { all[id + "#\\(grade)"] = day } }
    return all.filter { !$0.key.hasPrefix("agent.craft.quick-start") }
}
print(String(data: try JSONEncoder().encode(results), encoding: .utf8)!)
`;

// A small seeded generator, so a failure can be repeated.
function random(seed) {
  return () => {
    seed = (seed + 0x6d2b79f5) | 0;
    let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}
const day = (offset) => new Date(Date.UTC(2023, 7, 1 + offset)).toISOString().slice(0, 10);

function history(seed) {
  const r = random(seed), from = (list) => list[Math.floor(r() * list.length)], between = (a, b) => a + Math.floor(r() * (b - a + 1));
  // Every fifth agent is a busy one-market bettor, to reach the largest samples.
  const market = seed % 5 === 0 ? ['moneyline', 'spread', 'total', 'prop'][(seed / 5) % 4] : null;
  const days = market ? 450 : from([8, 25, 60, 200, 450]), perDay = market ? 7 : from([1, 3, 6, 9]);
  const edge = from(market ? [0.06, 0.1, 0.2] : [-0.05, 0, 0.03, 0.08, 0.15, 0.3]);
  const sports = from([['nfl'], ['mlb'], ['nba', 'ncaab'], ['nfl', 'cfb', 'mlb'], ['nfl', 'cfb', 'nba', 'ncaab', 'mlb']]);
  const pendingRate = from([0, 0, 0.002, 0.05]), badOdds = from([0, 0.05]), gap = from([1, 1, 2]);
  const picks = [], parlays = [];
  const confidenceMatters = r() < 0.5, chases = r() < 0.5;
  let lastDay = 0;
  for (let d = 0; d < days; d += 1) {
    const offset = lastDay = d * gap, date = day(offset);
    const pending = (rate) => r() < (days - d < 5 ? Math.max(rate, pendingRate * 6) : rate);
    let dayNet = 0;
    for (let i = between(0, perDay * 2); i > 0; i -= 1) {
      const sport = from(sports), bet_type = market ?? from(['spread', 'spread', 'moneyline', 'total', 'team_total', 'prop']);
      const price = market === 'moneyline' ? from([119, 120, 135, 220]) : from([-110, -110, -115, -105, 100, 120, 119, 150, -140, 220, -10000]);
      const chance = price > 0 ? 100 / (100 + price) : -price / (100 - price), confidence = between(1, 5);
      const lift = edge * (confidenceMatters ? (confidence >= 4 ? 2 : 0.3) : 1), roll = r();
      const result = pending(pendingRate) ? from(['pending', null]) : roll < 0.03 ? 'push' : r() < chance + lift ? 'won' : 'lost';
      const structured = r() < 0.8;
      picks.push({
        // Few games a day, so picks often share a game or a position.
        game_id: `g${between(1, market ? 40 : 6)}${r() < (market ? 0.98 : 0.5) ? `-${date}` : ''}`, sport, game_date: date, bet_type,
        pick_selection: `Pick ${between(1, 4)}`, odds: r() < badOdds ? from([null, 'EVEN', '-50', '1.91', '+99', '10001', ' -110 ', '']) : (price > 0 ? '+' : '') + price,
        units: chases ? from([1, 2, 3.5]) : from([1, 1, 1.5]), confidence, result, period: bet_type === 'prop' ? 'full' : from(['full', 'full', 'full', 'h1', 'f5']),
        created_at: `${date}T${String(between(8, 12)).padStart(2, '0')}:00:00Z`,
        prop_player: bet_type === 'prop' && structured ? from(['Josh Allen', 'josh allen', 'A. Judge']) : null,
        prop_market: bet_type === 'prop' && structured ? from(['yards', 'hits']) : null, prop_line: bet_type === 'prop' ? between(1, 9) + 0.5 : null,
        prop_direction: bet_type === 'prop' && structured ? from(['over', 'under']) : null,
      });
      dayNet += result === 'won' ? 1 : -1;
    }
    if (r() < 0.25) {
      const legs = Array.from({ length: between(2, 5) }, () => ({ sport: from(sports), game_date: date, leg_result: from(['won', 'won', 'won', 'won', 'won', 'push', 'lost', 'pending']) }));
      const results = legs.map((leg) => leg.leg_result);
      const result = pending(pendingRate) ? 'pending' : results.includes('lost') || results.includes('pending') ? 'lost' : 'won';
      parlays.push({
        legs, legs_count: legs.length + (r() < 0.05 ? 1 : 0), combined_odds: from(['+260', '+600', '+15000', null, '-120']), units: 1, result,
        target_date: r() < 0.1 ? null : date, scope: from(['daily', 'daily', 'weekly']),
        ai_audit_payload: from([null, {}, { settled_decimal: result === 'won' ? 3.64 : 0 }, { settled_decimal: 1 }, { settled_decimal: '5.0' }]),
      });
    }
  }
  return { picks, parlays, today: day(lastDay + from([0, 3, 6, 7, 40, -5])) };
}

const hasSwift = spawnSync('swiftc', ['--version']).status === 0;
test('SQL and Swift award the same medals on random histories', { skip: !hasSwift && 'swiftc is not installed' }, async () => {
  const folder = mkdtempSync(join(tmpdir(), 'agent-medals-')), db = await openDatabase();
  try {
    writeFileSync(join(folder, 'main.swift'), main);
    // JSONValue is declared inside the chat models, which pull in much more.
    const chat = readFileSync(`${models}WagerBotChat.swift`, 'utf8'), from = chat.indexOf('public enum JSONValue');
    writeFileSync(join(folder, 'json.swift'), `import Foundation\n${chat.slice(from, chat.indexOf('\n}\n', from) + 3)}`);
    const compiled = ['AgentMedalEvaluator', 'AgentBetItem', 'AgentPick', 'AgentParlay', 'AgentPersonalityParams', 'JSONValue'];
    // Compiles while the SQL side runs.
    const build = promisify(execFile)('swiftc', ['-O', '-suppress-warnings', '-o', join(folder, 'evaluate'),
      ...compiled.map((name) => `${models}${name}.swift`), join(folder, 'json.swift'), join(folder, 'main.swift')])
      .then(() => null, (error) => error);

    const count = 60, first = Number(process.env.AGENT_HISTORY_FIRST_SEED ?? 1), inputs = [], sql = [];
    let slowest = 0;
    for (let seed = first; seed < first + count; seed += 1) {
      const { picks, parlays, today } = history(seed), id = agentId(seed);
      await insertAgent(db, id, picks, parlays);
      // Swift reads back what the table kept, as the app does.
      const { rows: [stored] } = await db.query(`SELECT
        (SELECT coalesce(jsonb_agg(to_jsonb(p) - 'archived_game_data' - 'archived_personality'), '[]') FROM public.avatar_picks p WHERE p.avatar_id = $1) AS picks,
        (SELECT coalesce(jsonb_agg(to_jsonb(k) - 'archived_personality' || jsonb_build_object('legs',
          (SELECT jsonb_agg(to_jsonb(l) - 'archived_game_data') FROM public.avatar_parlay_legs l WHERE l.parlay_id = k.id))), '[]')
          FROM public.avatar_parlays k WHERE k.avatar_id = $1) AS parlays`, [id]);
      inputs.push({ ...stored, today });
      const started = performance.now();
      sql.push(await medals(db, id, today));
      slowest = Math.max(slowest, performance.now() - started);
    }
    assert.equal(await build, null);
    writeFileSync(join(folder, 'input.json'), JSON.stringify(inputs));
    const swift = JSON.parse(execFileSync(join(folder, 'evaluate'), [join(folder, 'input.json')], { encoding: 'utf8', maxBuffer: 1 << 28 }));
    assert.equal(swift.length, count);
    const seen = {};
    for (const [i, expected] of swift.entries()) {
      assert.deepEqual(sql[i], expected, `seed ${first + i}, today ${inputs[i].today}`);
      for (const id of Object.keys(expected)) seen[id] = (seen[id] ?? 0) + 1;
    }
    // Equal but empty answers would prove nothing, so every medal must turn up.
    const wanted = JSON.parse(readFileSync(catalogue, 'utf8')).medals
      .filter((m) => m.family !== 'standing' && !/patience|quick-start/.test(m.id))
      .flatMap((m) => Array.from({ length: m.grades }, (_, g) => `${m.id}#${g + 1}`));
    assert.equal(new Set(wanted.map((id) => id.split('#')[0])).size, 38);
    console.log(`${count} agents, up to ${Math.max(...inputs.map((i) => i.picks.length))} picks, slowest replay ${slowest.toFixed(0)} ms`, seen);
    assert.deepEqual(wanted.filter((id) => !seen[id]), [], 'medals no history reached');
  } finally {
    await db.close();
    rmSync(folder, { recursive: true, force: true });
  }
});
