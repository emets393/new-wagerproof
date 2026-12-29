import { assertEquals } from 'https://deno.land/std@0.168.0/testing/asserts.ts';
import { draftProblems, numbersIn, unsupportedNumbers, type StoryDraft } from './guard.ts';

const sheet = {
  subjects: [
    { label: 'Denver +14.5', facts: { season_record: '61-48 (56.0%) in 2026-27', over_pct: 0.407, wind_mph: 16.8 } },
    { label: 'Princeton +14.5' },
    { label: 'Air Force +12' },
  ],
};
const draft = (p: Partial<StoryDraft> = {}): StoryDraft => ({
  headline: 'Denver has the signal and the money',
  push_title: '💰 Denver +14.5 has two things going for it',
  push_body: 'Our 61-48 road-dog signal fires on Denver.',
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
  const bad = draft({ push_body: 'This signal is 70-30 and hits 64% of the time.' });
  assertEquals(unsupportedNumbers(bad, sheet, '', 3), ['70', '30', '64']);
});

Deno.test('lets a share be quoted as a percent, from either side, and a decimal rounded', () => {
  const d = draft({ read: ['59% of his games go under, 41% go over, with wind at 17 mph.'] });
  assertEquals(unsupportedNumbers(d, sheet, '', 3), []);
});

Deno.test('accepts a number the owner typed in their notes', () => {
  const d = draft({ push_body: 'He has scored 30 in back-to-back games.' });
  assertEquals(unsupportedNumbers(d, sheet, 'mention he scored 30 twice in a row', 3), []);
});

Deno.test('reports an over-long notification title', () => {
  assertEquals(draftProblems(draft({ push_title: 'x'.repeat(70) }), sheet, '', 3), ['push_title is over 65 characters']);
});

Deno.test('rejects a teaser that gives away a number', () => {
  assertEquals(draftProblems(draft({ teaser: 'Take Denver +14.5 tonight.' }), sheet, '', 3),
    ['teaser must not contain any number']);
});
