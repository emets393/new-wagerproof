import { assertEquals, assertStringIncludes } from 'https://deno.land/std@0.168.0/testing/asserts.ts';
import { generateDraft, withCurrentLineResults, type Turn } from './writer.ts';

const sheet = { subjects: [{ label: 'Bucks +12.5', agents_on_side: 28, agreement_pct: 100 }] };
const notes = "If OKC's up 12 late, all I want is for them to dribble it out.";
const turns: Turn[] = [{ role: 'user', content: notes }];
const paragraphs = [
  'I think OKC wins. Give me 12 and a half with Milwaukee though? I’ll take it.',
  'All 28 agents who played the spread took the Bucks +12.5.',
  'If OKC’s up 12 late, all I want is for them to dribble it out.',
];
const response = {
  headline: 'All 28 agents agreed on the Bucks–Thunder spread',
  teaser: 'I figured somebody would talk themselves into the other side.',
  push_title: '🏀 Everybody agreed on Bucks–Thunder?',
  push_body: 'All 28 agents who played the spread picked the same side. 👀',
  article: [{ heading: '', paragraphs }],
  note: 'I kept your ending.',
};

Deno.test('one uninterrupted column supplies the article and the legacy excerpt', async () => {
  let calls = 0;
  const { draft, problems } = await generateDraft(() => {
    calls++;
    return Promise.resolve(response);
  }, turns, sheet, notes);
  assertEquals(calls, 1);
  assertEquals(problems, []);
  assertEquals(draft.article, response.article);
  assertEquals(draft.read, paragraphs.slice(0, 2));
});

Deno.test('repairs report headings, canned copy and duplication without another brief or excerpt', async () => {
  const bad = { ...response, article: [{ heading: 'The takeaway', paragraphs: Array(2).fill('Let’s break it down.') }] };
  let calls = 0;
  const repaired = await generateDraft(input => {
    if (++calls === 1) return Promise.resolve(bad);
    assertEquals(input[0], turns[0]);
    assertEquals(JSON.parse(input[1].content), bad);
    for (const issue of ['repeated article paragraph', 'generic report headings', 'canned setup']) {
      assertStringIncludes(input[2].content, issue);
    }
    return Promise.resolve(response);
  }, turns, sheet, notes);
  assertEquals(calls, 2);
  assertEquals(repaired.problems, []);
  assertEquals(repaired.draft.read, paragraphs.slice(0, 2));
});

Deno.test('does not keep retrying or hide remaining factual or copy problems', async () => {
  let calls = 0;
  const result = await generateDraft(() => {
    calls++;
    return Promise.resolve({ ...response, article: [{ heading: '', paragraphs: ['Only time will tell.', 'They won by 77.'] }] });
  }, turns, sheet, notes);
  assertEquals(calls, 2);
  assertEquals(result.problems.length, 2);
  assertStringIncludes(result.problems[0], 'canned setup');
  assertStringIncludes(result.problems[1], '77');
});

Deno.test('historical prop wins stay separate from results at the new line, with pushes and incomplete logs', () => {
  const facts = { line: 12.5, direction: 'under', hits_last10: 8,
    recent_games: [17, 17, 11, 17, 10, 13, 20, 15, 10, 17].map(actual => ({ actual })) };
  assertEquals(withCurrentLineResults(facts), { ...facts,
    current_line_results: { comparisons: [], line: 12.5, direction: 'under', hits: 3, games: 10, pushes: 0 } });
  const other = { line: 4, direction: 'over', recent_games: [{ value: 4 }, { value: 6 }] };
  assertEquals(withCurrentLineResults(other), { ...other,
    current_line_results: { comparisons: [], line: 4, direction: 'over', hits: 1, games: 2, pushes: 1 } });
  const partial = { ...other, recent_games: [{ value: null }] };
  assertEquals(withCurrentLineResults(partial), partial);
});

Deno.test('a single result can win at the posted line and lose at the new line', () => {
  const facts = { line: 12.5, direction: 'under', recent_games: [{ actual: 17, line: 19 }] };
  assertEquals(withCurrentLineResults(facts), { ...facts, current_line_results: {
    comparisons: [{ actual: 17, previous_line: 19, at_previous_line: 'win', at_current_line: 'loss' }],
    line: 12.5, direction: 'under', games: 1, hits: 0, pushes: 0,
  } });
});
