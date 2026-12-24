// Run from the project root with node --test supabase/tests/agent-history-medals.test.mjs
// The cases follow AgentMedalEvaluatorTests.swift.
import { after, before, test } from 'node:test';
import assert from 'node:assert/strict';
import { agentId, insertAgent, medals, openDatabase } from './agent-history-fixture.mjs';

let db, agents = 0, games = 0;
before(async () => { db = await openDatabase(); });
after(() => db.close());

/** Day `offset` counted from 1 January 2025. */
const day = (offset) => new Date(Date.UTC(2025, 0, 1 + offset)).toISOString().slice(0, 10);
const pick = (date, result, extra = {}) => ({
  game_id: `g${++games}`, sport: 'nfl', game_date: date, bet_type: 'spread', pick_selection: `s${games}`, odds: '+100',
  units: 1, confidence: 3, result, period: 'full', ...extra,
});
const prop = (date, result, player, extra = {}) =>
  pick(date, result, { bet_type: 'prop', prop_player: player, prop_market: 'player_pass_yds', prop_direction: 'over', ...extra });
const parlay = (date, result, legs, { sports = ['nfl'], count, settled, ...extra } = {}) => ({
  isParlay: true, legs_count: count ?? legs.length, combined_odds: '+600', units: 1, result, target_date: date, scope: 'daily',
  ai_audit_payload: settled === undefined ? null : { settled_decimal: settled },
  legs: legs.map((leg_result, i) => ({ sport: sports[i % sports.length], game_date: date, leg_result })), ...extra,
});
/** Repeats a pattern, `perDay` picks a day: "wwl" is two wins then a loss. */
const run = (pattern, count, perDay, from = 0, extra = {}) => Array.from({ length: count }, (_, i) =>
  pick(day(from + Math.floor(i / perDay)), pattern[i % pattern.length] === 'w' ? 'won' : 'lost', extra));

async function earned(items, today = '2026-12-24') {
  const id = agentId(++agents);
  await insertAgent(db, id, items.filter((i) => !i.isParlay), items.filter((i) => i.isParlay));
  return medals(db, id, today);
}
const times = (n, make) => Array.from({ length: n }, (_, i) => make(i));

test('foundation counts pushes, parlays and bad odds but not pending', async () => {
  const items = [...times(7, (i) => pick(day(i), 'push', { odds: null })), pick(day(6), 'won'), pick(day(7), 'pending'),
    parlay(day(8), 'lost', ['lost', 'won']), pick(day(9), 'lost', { odds: 'EVEN' })];
  assert.equal((await earned(items))['agent.foundation.cornerstone#1'], undefined);
  assert.equal((await earned([...items, pick(day(12), 'won')]))['agent.foundation.cornerstone#1'], day(12));
  // A missing result is pending. A parlay without a target date uses its first leg.
  const unset = [...items, pick(day(12), null)];
  assert.equal((await earned(unset))['agent.foundation.cornerstone#1'], undefined);
  assert.equal((await earned([...unset, parlay(day(13), 'lost', ['lost', 'won'], { target_date: null })]))['agent.foundation.cornerstone#1'], day(13));
});

test('edge needs two checkpoints in a row, one per day', async () => {
  const flint = async (items) => (await earned(items))['agent.edge.flint#1'];
  assert.equal(await flint(run('wwwll', 145, 5)), undefined);
  assert.equal(await flint([...run('wwwll', 145, 5), ...run('wwwll', 5, 5, 29)]), day(29));
  assert.equal(await flint([...run('wwwll', 95, 5), ...run('wwwll', 60, 60, 40)]), undefined);
  // 100 passes, 150 fails, 200 and 250 pass.
  assert.equal(await flint([...run('wwwll', 100, 10), ...run('l', 50, 10, 10), ...run('w', 100, 10, 15)]), day(24));
});

test('confidence is measured by game', async () => {
  assert.ok((await earned(run('wwwll', 300, 10)))['agent.edge.chisel#1']);
  const grouped = await earned(times(300, (i) => prop(day(Math.floor(i / 12)), i % 5 < 3 ? 'won' : 'lost', `player ${i}`, { game_id: `g-${day(Math.floor(i / 12))}` })));
  assert.ok(grouped['agent.edge.flint#1']);
  assert.equal(grouped['agent.edge.chisel#1'], undefined);
});

test('a pending pick holds back its day and everything after it for seven days', async () => {
  const flint = async (open, today, extra) =>
    (await earned([...run('wwwll', 150, 5), pick(day(open), 'pending', extra)], day(today)))['agent.edge.flint#1'];
  assert.equal(await flint(29, 35), undefined);
  assert.equal(await flint(29, 36), day(29));
  assert.equal(await flint(25, 31), undefined);
  assert.equal(await flint(25, 32), day(29));
  // A pending pick with no usable price can never change the record.
  assert.equal(await flint(29, 29, { odds: 'EVEN' }), day(29));
});

test('pending holds a league medal only for its own league', async () => {
  const items = run('wwwll', 100, 5, 0, { sport: 'mlb' });
  const open = async (sport) => (await earned([...items, pick(day(0), 'pending', { sport })], day(6)));
  // Game days after `today` are ignored, so shift the check to the last day.
  const at = async (sport) => earned([...items, pick(day(18), 'pending', { sport })], day(19));
  assert.deepEqual(await open('nfl'), {});
  assert.equal((await at('nfl'))['agent.specialist.nine-innings#1'], day(19));
  assert.equal((await at('mlb'))['agent.specialist.nine-innings#1'], undefined);
});

test('near-duplicate picks are one position, chosen before results', async () => {
  const star = async (items) => (await earned(items))['agent.orbit.shooting-star#1'];
  const two = () => [pick(day(0), 'won'), pick(day(0), 'won')];
  const sides = (kept, dropped) => star([...two(), pick(day(0), kept, { game_id: 'x', units: 2 }), pick(day(0), dropped, { game_id: 'x', bet_type: 'moneyline' })]);
  assert.equal(await sides('won', 'lost'), day(0));
  assert.equal(await sides('lost', 'won'), undefined);
  assert.equal(await star([pick(day(0), 'won'), pick(day(0), 'won', { game_id: 'x' }), pick(day(0), 'won', { game_id: 'x', bet_type: 'moneyline' })]), undefined);
  const props = (first, second) => star([...two(),
    prop(day(0), second, 'Josh Allen', { game_id: 'x', units: 5, prop_line: 260.5, created_at: '2025-01-01T12:00Z' }),
    prop(day(0), first, 'josh allen', { game_id: 'x', prop_line: 250.5, created_at: '2025-01-01T09:00Z' })]);
  assert.equal(await props('won', 'lost'), day(0));
  assert.equal(await props('lost', 'won'), undefined);
});

test('unusable odds never count toward performance', async () => {
  const star = async (odds) => (await earned(times(3, () => pick(day(0), 'won', { odds }))))['agent.orbit.shooting-star#1'];
  for (const odds of [null, 'EVEN', '-50', '1.91', '+99', '10001', '-10001', '', '+', '0', '--110', '110\n', '9'.repeat(40)]) {
    assert.equal(await star(odds), undefined, JSON.stringify(odds));
  }
  for (const odds of ['-110', ' +100 ', '100', '-10000', '\t0150']) assert.equal(await star(odds), day(0), odds);
});

test('treasury needs units and tickets together, with parlay losses counted', async () => {
  const of = async (items, slug, today) => (await earned(items, today))[`agent.treasury.${slug}#1`];
  assert.equal(await of(run('w', 24, 6), 'seedling'), undefined);
  assert.equal(await of(run('w', 25, 5), 'seedling'), day(4));
  // The grader stores 0 for a lost parlay.
  assert.equal(await of([...run('w', 25, 25), ...times(21, () => parlay(day(0), 'lost', ['lost', 'won'], { settled: 0 }))], 'seedling'), undefined);
  const base = () => run('wl', 74, 2);
  const huge = [...base(), parlay(day(40), 'won', ['won', 'won'], { settled: 31 })];
  assert.equal(await of(huge, 'seedling'), day(40));
  assert.equal(await of(huge, 'stack'), undefined);
  assert.equal(await of([...base(), ...run('w', 20, 20, 40)], 'stack'), day(40));
  // Quoted parlay odds may pass +10000. A won parlay with no price is left out.
  assert.equal(await of([...base(), parlay(day(40), 'won', ['won', 'won'], { combined_odds: '+15000' })], 'seedling'), day(40));
  assert.equal(await of([...base(), parlay(day(40), 'won', ['won', 'won'], { combined_odds: null })], 'seedling'), undefined);
  // A pending parlay holds the day open here, but not for straight-pick rules.
  const open = [...run('w', 25, 5), parlay(day(4), 'pending', ['pending', 'won'])];
  assert.equal(await of(open, 'seedling', day(10)), undefined);
  assert.equal(await of(open, 'seedling', day(11)), day(4));
});

test('rebound and plumb line', async () => {
  const steady = await earned(run('wwl', 201, 3));
  assert.equal(steady['agent.composure.plumb-line#1'], day(66));
  assert.equal(steady['agent.composure.rebound#1'], undefined);
  const fall = () => [...run('w', 40, 20), ...run('l', 10, 10, 2)];
  assert.equal((await earned([...fall(), ...run('w', 10, 10, 3)]))['agent.composure.rebound#1'], undefined);
  assert.equal((await earned([...fall(), ...run('w', 11, 11, 3)]))['agent.composure.rebound#1'], day(3));
  assert.equal((await earned([...run('l', 11, 11), ...run('w', 200, 20, 1)]))['agent.composure.plumb-line#1'], undefined);
});

test('even keel compares stakes after losses and wins', async () => {
  const keel = async (chase) => (await earned(times(120, (i) => {
    const won = Math.floor(i / 2) % 2 === 0;
    return pick(day(Math.floor(i / 2)), won ? 'won' : 'lost', { units: won ? chase : 10 });
  })))['agent.composure.even-keel#1'];
  assert.equal(await keel(10.5), day(49));
  assert.equal(await keel(11), undefined);
});

test('true pitch compares confidence groups', async () => {
  const pitch = async (sure, unsure) => (await earned([...run(sure, 75, 5, 0, { confidence: 4 }), ...run(unsure, 75, 5, 0, { confidence: 2 })]))['agent.composure.true-pitch#1'];
  assert.equal(await pitch('wwwll', 'wwlll'), day(14));
  assert.equal(await pitch('wwwll', 'wwwll'), undefined);
  assert.equal(await pitch('wwlll', 'l'), undefined);
});

test('shooting star ignores pushes and waits for pending', async () => {
  const star = async (extra, today) => (await earned([...times(3, () => pick(day(0), 'won')), pick(day(0), extra)], today))['agent.orbit.shooting-star#1'];
  assert.equal(await star('push'), day(0));
  assert.equal(await star('lost'), undefined);
  assert.equal(await star('pending', day(1)), undefined);
  assert.equal(await star('pending', day(7)), day(0));
});

test('crescent skips empty days and breaks on a losing day', async () => {
  const crescent = async (items) => (await earned(items))['agent.orbit.crescent#1'];
  assert.equal(await crescent([...run('w', 10, 2), pick(day(2), 'push')]), day(4));
  assert.equal(await crescent([...run('w', 4, 2), pick(day(3), 'push'), ...run('w', 6, 2, 5)]), day(7));
  assert.equal(await crescent(run('w', 9, 2)), undefined);
  assert.equal(await crescent([...run('w', 8, 2), ...run('l', 2, 2, 4), ...run('w', 2, 2, 5)]), undefined);
});

test('months must be finished and consecutive across a year end', async () => {
  const month = (prefix) => times(20, (i) => pick(`${prefix}-${String(i + 1).padStart(2, '0')}`, i % 5 < 3 ? 'won' : 'lost'));
  const winter = () => [...month('2025-11'), ...month('2025-12'), ...month('2026-01')];
  const all = await earned(winter());
  assert.equal(all['agent.orbit.full-moon#1'], '2025-11-20');
  assert.equal(all['agent.orbit.constellation#1'], '2026-01-20');
  assert.equal((await earned(winter(), '2026-01-31'))['agent.orbit.constellation#1'], undefined);
  assert.equal((await earned(month('2025-11'), '2025-11-30'))['agent.orbit.full-moon#1'], undefined);
  assert.equal((await earned([...month('2025-10'), ...month('2025-12'), ...month('2026-01')]))['agent.orbit.constellation#1'], undefined);
});

test('solar year needs nine months inside the window', async () => {
  const year = async (items) => (await earned(items))['agent.orbit.solar-year#1'];
  assert.equal(await year(run('wwwll', 340, 1)), day(299));
  assert.equal(await year(run('wwwll', 340, 2)), undefined);
  assert.equal(await year(run('wl', 340, 1)), undefined);
  assert.equal(await year(times(300, (i) => pick(day(i * 2), i % 5 < 3 ? 'won' : 'lost'))), undefined);
});

test('every grade is returned with its own date, and Quick Start never is', async () => {
  const all = await earned(run('wwwll', 550, 5, 0, { sport: 'mlb', bet_type: 'total', period: 'f5' }));
  assert.equal(all['agent.specialist.nine-innings#1'], day(19));
  assert.equal(all['agent.specialist.nine-innings#2'], day(44));
  assert.equal(all['agent.specialist.nine-innings#3'], day(104));
  assert.deepEqual(Object.keys(all).filter((id) => id.includes('quick-start') || id.includes('barometer') || id.includes('gridiron')), []);
});

test('slingshot only counts moneylines at +120 or longer', async () => {
  const sling = async (odds, bet_type = 'moneyline') => (await earned(run('wl', 100, 5, 0, { odds, bet_type })))['agent.craft.slingshot#1'];
  assert.equal(await sling('+120'), day(19));
  assert.equal(await sling('+119'), undefined);
  assert.equal(await sling('+120', 'spread'), undefined);
});

test('parlay medals need every leg to win', async () => {
  const W = 'won';
  assert.deepEqual(await earned([parlay(day(0), W, [W, W, W])]), { 'agent.range.interlock#1': day(0) });
  assert.deepEqual(Object.keys(await earned([parlay(day(0), W, [W, W, W, W], { sports: ['nfl', 'nba'], scope: 'weekly' })])),
    ['agent.range.domino-run#1', 'agent.range.interlock#1', 'agent.range.long-haul#1', 'agent.range.passport#1']);
  for (const ticket of [parlay(day(0), W, [W, W, W, 'push']), parlay(day(0), W, [W, W, W, null]), parlay(day(0), W, [W, W, W], { count: 4 }), parlay(day(0), W, [W, W])]) {
    assert.deepEqual(await earned([ticket]), {});
  }
});

test('all-rounder needs three profitable sports at once', async () => {
  const sport = (name, pattern = 'wwwll') => run(pattern, 75, 5, 0, { sport: name });
  assert.equal((await earned([...sport('nfl'), ...sport('mlb'), ...sport('cfb')]))['agent.range.all-rounder#1'], day(14));
  assert.equal((await earned([...sport('nfl'), ...sport('mlb'), ...sport('cfb', 'lw')]))['agent.range.all-rounder#1'], undefined);
});

test('a losing run removes nothing', async () => {
  const items = [...run('wwwll', 400, 4), parlay(day(3), 'won', ['won', 'won', 'won'])];
  const before = await earned(items);
  assert.ok(Object.keys(before).length > 8);
  const after = await earned([...items, ...run('l', 300, 4, 120)]);
  for (const [id, date] of Object.entries(before)) assert.equal(after[id], date, id);
});

test('nothing is awarded without proof', async () => {
  assert.deepEqual(await earned([]), {});
  assert.deepEqual(await earned(times(5, () => pick('2027-01-01', 'won'))), {});
  assert.deepEqual(await earned(run('w', 30, 3), null), {});
});

test('only the service role can run it', async () => {
  const call = `SELECT * FROM public.agent_history_medals('${agentId(1)}', '2026-12-24')`;
  for (const role of ['anon', 'authenticated']) {
    await db.exec(`SET ROLE ${role}`);
    await assert.rejects(db.query(call), /permission denied for function/);
    await db.exec('RESET ROLE');
  }
  await db.exec('SET ROLE service_role');
  try { await db.query(call); } finally { await db.exec('RESET ROLE'); }
});
