import { assertEquals, assertStringIncludes } from 'https://deno.land/std@0.168.0/testing/asserts.ts';
import { generateDraft, type Turn } from './writer.ts';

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
