import { assertEquals } from 'https://deno.land/std@0.168.0/testing/asserts.ts';
import { agentNames, draftProblems, emojisIn, winRates, missingSubjects, numbersIn, unsupportedNumbers, type StoryDraft } from './guard.ts';

const sheet = {
  subjects: [
    { label: 'Denver +14.5', facts: { season_record: '61-48 (56.0%) in 2026-27', over_pct: 0.407, wind_mph: 16.8 } },
    { label: 'Princeton +14.5' },
    { label: 'Air Force +12' },
  ],
};
const draft = (p: Partial<StoryDraft> = {}): StoryDraft => ({
  headline: 'Denver has the signal and the money',
  push_title: '💰 56% ROAD DOG SIGNAL 📈',
  push_body: 'This 61-48 road-dog signal is active for Denver 👉',
  read: ['3 teams fit tonight.'],
  teaser: 'The agents all landed on the same side of tonight\'s Denver game.',
  note: 'First pass.',
  ...p,
});

Deno.test('reads a record as two numbers and a typographic minus as a minus', () => {
  assertEquals(numbersIn('61-48, Pacers −2.5, 56%'), ['61', '48', '2.5', '56']);
});

Deno.test('passes a draft that only quotes the sheet, a subject count and prose words', () => {
  assertEquals(draftProblems(draft(), sheet, '', 3), []);
});

Deno.test('flags every number the sheet does not hold', () => {
  const bad = draft({ push_body: 'This signal is 70-30 and hits 64% of the time 👉' });
  assertEquals(unsupportedNumbers(bad, sheet, '', 3), ['70', '30', '64']);
});

Deno.test('lets a share be quoted as a percent, from either side, and a decimal rounded', () => {
  const d = draft({ read: ['59% of his games go under, 41% go over, with wind at 17 mph.'] });
  assertEquals(unsupportedNumbers(d, sheet, '', 3), []);
});

Deno.test('accepts a number the owner typed in their notes', () => {
  const d = draft({ push_body: 'He has scored 30 in back-to-back games 👉' });
  assertEquals(unsupportedNumbers(d, sheet, 'mention he scored 30 twice in a row', 3), []);
});

Deno.test('reports an over-long notification title', () => {
  assertEquals(draftProblems(draft({ push_title: '💰 ' + 'X'.repeat(40) + ' 📈' }), sheet, '', 3), ['push_title is over 32 characters']);
});

Deno.test('rejects a teaser that gives away a number', () => {
  assertEquals(draftProblems(draft({ teaser: 'Take Denver +14.5 tonight.' }), sheet, '', 3),
    ['teaser must not contain any number']);
});

Deno.test('a notification without emojis is sent back', () => {
  const d = draft({ push_title: 'ROAD DOG SIGNAL', push_body: 'This 61-48 road-dog signal is active for Denver.' });
  assertEquals(draftProblems(d, sheet, '', 3), ['push_title needs exactly two emojis: one at the very start and a different one at the very end',
    'push_body must end with 👉 and use no other emoji']);
});

Deno.test('a short article can stand alone and still gets number and emoji checks', () => {
  const section = (heading: string, p: string) => ({ heading, paragraphs: [p] });
  const good = draft({ article: [section('The signal', 'It is 61-48 this season.'), section('Tonight', '3 teams fit: Princeton and Air Force too.'), section('Denver', 'Denver +14.5.')] });
  assertEquals(draftProblems(good, sheet, '', 3), []);
  const invented = draft({ article: [section('The signal', 'It is 88-13.'), section('Princeton and Air Force', 'x'), section('Denver', 'y')] });
  assertEquals(draftProblems(invented, sheet, '', 3), ["these numbers are not in the fact sheet or the owner's notes: 88, 13"]);
  const thin = draft({ article: [section('Denver, Princeton and Air Force', 'x 🔥')] });
  assertEquals(draftProblems(thin, sheet, '', 3), ['no emojis in read or article']);
});

Deno.test('a missing body is flagged even if a legacy excerpt is present', () => {
  for (const article of [[], [{ heading: '', paragraphs: ['  '] }]]) {
    assertEquals(draftProblems(draft({ article }), sheet, '', 3),
      ['article needs actual prose in each section; omit empty sections']);
  }
});

Deno.test('rejects a list of outcomes and prop spoilers in public copy but allows them in commentary', () => {
  const facts = { subjects: [{facts: { pick: { title: 'Henry Under 12.5', side: 'under', line: 12.5, price: 101 }, carries: [17, 11, 13] }}] };
  const clean = draft({ headline: 'Henry faces Cincinnati again', push_title: '🏈 HENRY AGAIN 👀', push_body: 'Look at his last game against the Bengals 👉',
    teaser: 'I’d love to get that old line again.', read: ['I’d take under 12.5 at +101.'] });
  assertEquals(draftProblems(clean, facts, '', 1), []);
  for (const field of ['headline', 'teaser', 'push_title', 'push_body'] as const) {
    const bad = { ...clean, [field]: clean[field] + ' The under cashed.' };
    assertEquals(draftProblems(bad, facts, '', 1).some((p) => p.startsWith('remove the pick')), true);
  }
  const log = { ...clean, article: [{heading:'', paragraphs:['17, 17, 11, 13.']}] };
  assertEquals(draftProblems(log, facts, '', 1), ['replace the list of numbers with one telling play or game from the sheet']);
});

Deno.test('sends an inverted under result back for repair', () => {
  const sheet = { subjects: [{ facts: { current_line_results: {
    direction: 'under', line: 12.5,
    comparisons: [{ actual: 17, previous_line: 19, at_previous_line: 'win', at_current_line: 'loss' }],
  } } }] };
  const issue = (result: string) => draftProblems(draft({ article: [{ heading: '', paragraphs:
    [`He had 17 carries. That was enough to ${result} the under at 19.`] }] }), sheet, '', 1);
  assertEquals(issue('lose')[0], 'check the grading: 17 against under 19 is a win; at 12.5 it is a loss');
  assertEquals(issue('win').some(w => w.startsWith('check the grading')), false);
});

Deno.test('flags every play the article never mentions, and leaves a recap alone', () => {
  const subject = (title: string, away: string, home: string) => ({ label: title, game: `${away} @ ${home}`, facts: { pick: { title, away: { name: away }, home: { name: home } } } });
  const sheet = { situation: 'agents_model', subjects: [subject('Timberwolves Spread (+1.5)', 'Denver Nuggets', 'Minnesota Timberwolves'),
    subject('Heat Spread (+2.5)', 'Miami Heat', 'Oklahoma City Thunder'), { label: 'Over 44.5', game: 'Baylor @ Missouri', facts: {} }] };
  const draft = (paragraphs: string[]) => ({ headline: 'h', push_title: 'p', push_body: 'b', read: [], teaser: 't', note: 'n', article: [{ heading: '', paragraphs }] }) as StoryDraft;
  assertEquals(missingSubjects(draft(['I like Minnesota here.']), sheet), ['Heat Spread (+2.5)', 'Over 44.5']);
  assertEquals(missingSubjects(draft(['I like Minnesota here.', 'Miami can hang around.', 'Baylor and Missouri will score.']), sheet), []);
  assertEquals(missingSubjects(draft(['Good day.']), { ...sheet, situation: 'recap' }), []);
});

Deno.test('a notification follows the fixed format: capitals header framed by two emojis, one sentence ending with a pointer', () => {
  const problems = (p: Partial<StoryDraft>) => draftProblems(draft(p), sheet, '', 3);
  assertEquals(emojisIn('🏀 Buffalo 👍🏽 again 🇺🇸 ☀️'), ['🏀', '👍', '🇺🇸', '☀']);
  assertEquals(problems({}), []);
  assertEquals(problems({ push_title: '💰 56% ROAD DOG SIGNAL' }), ['push_title needs exactly two emojis: one at the very start and a different one at the very end']);
  assertEquals(problems({ push_title: '💰 56% ROAD DOG SIGNAL 💰' }), ['the two emojis in push_title must be different']);
  assertEquals(problems({ push_title: '💰 56% road dog signal 📈' }), ['push_title must be in CAPITALS']);
  assertEquals(problems({ push_title: '👉 56% ROAD DOG SIGNAL 📈' }), ['keep 👉 out of push_title; it closes push_body']);
  assertEquals(problems({ push_body: 'This 61-48 road-dog signal is active for Denver 🔥' }), ['push_body must end with 👉 and use no other emoji']);
  assertEquals(problems({ push_body: '🔥 This 61-48 road-dog signal is active for Denver 👉' }), ['push_body must end with 👉 and use no other emoji']);
  assertEquals(problems({ push_body: 'This 61-48 road-dog signal is active for Denver, and ' + 'it keeps going '.repeat(6) + '👉' }),
    ['push_body must be one sentence of at most 110 characters']);
});

Deno.test('a win percentage worked out from a record on the sheet is an allowed number', () => {
  assertEquals(winRates({ a: { season_wins: 38, season_losses: 23 }, b: 'Minnesota covers 9-2 as a dog', c: { wins: 0, losses: 0 } }).sort(), ['62', '82']);
  // 61-48 on the sheet supports "56%"; nothing on it supports 70%.
  assertEquals(unsupportedNumbers(draft(), sheet, '', 3), []);
  assertEquals(unsupportedNumbers(draft({ push_title: '💰 70% ROAD DOG SIGNAL 📈' }), sheet, '', 3), ['70']);
});

Deno.test('header emojis from recent notifications are sent back so alerts do not all look alike', () => {
  assertEquals(draftProblems(draft(), sheet, '', 3, { avoidEmojis: ['💰', '🏀'] }),
    ["recent notifications already used 💰; pick emojis that fit THIS story's angle instead"]);
  // The pointer closes every notification, so it is never "already used".
  assertEquals(draftProblems(draft(), sheet, '', 3, { avoidEmojis: ['🏀', '👉'] }), []);
});

Deno.test('an agent must be introduced as a WagerProof agent the first time it is named', () => {
  const agentSheet = { subjects: [{ label: 'Denver +14.5', facts: { agents: [{ agent_name: 'Lebron James', last7: '5-2' }] },
    reasons: [{ text: 'Agrees: 3 of the 3 top agents betting this are on this side (The Underdog Sniper, Modelbase)' }] }] };
  assertEquals(agentNames(agentSheet).sort(), ['Lebron James', 'Modelbase', 'The Underdog Sniper']);
  const art = (paragraphs: string[]) => draft({ read: [], push_title: '🤖 AGENTS LIKE DENVER 👀', push_body: 'Denver keeps showing up on the road 👉', article: [{ heading: '', paragraphs }] });
  assertEquals(draftProblems(art(['Lebron James is on Denver too.', 'He is an agent, for what it is worth.']), agentSheet, '', 1),
    ['readers will not know these are WagerProof agents: Lebron James. Say so the first time each is named, e.g. a WagerProof agent called "Lebron James"']);
  assertEquals(draftProblems(art(['A WagerProof agent called "Lebron James" is on Denver too.', 'Lebron James has been hot.']), agentSheet, '', 1), []);
  // An agent the article never names is not a problem.
  assertEquals(draftProblems(art(['Denver keeps covering on the road.']), agentSheet, '', 1), []);
});
