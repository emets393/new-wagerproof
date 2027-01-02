// Edge Stories — checks a draft before the owner ever sees it.
//
// Pure functions, no imports, so they run the same under Deno and in a unit
// test. The rule they enforce is the one the retired widget-headline pipeline
// broke: the model writes sentences, it never supplies a number. Every number
// in a draft must already be in the fact sheet or in the owner's own notes.
// See .claude/docs/36_edge_stories.md.

export interface StoryDraft {
  headline: string;
  push_title: string;
  push_body: string;
  /** Excerpt for older clients and search metadata. */
  read: string[];
  /** Full article for native readers and the website. Absent on drafts written before it existed. */
  article?: ArticleSection[];
  /** Shown to non-subscribers when the pick is locked. Sells the story, never names the bet. */
  teaser: string;
  /** One line to the owner on what this draft does or changed. */
  note: string;
}

export interface ArticleSection {
  heading: string;
  paragraphs: string[];
}

// A notification header must sit on ONE line of a phone's lock screen. iOS gives
// the bold title roughly 35 characters on a standard iPhone before it wraps or
// clips, and an emoji is as wide as two letters, so 32 leaves a margin.
export const PUSH_TITLE_MAX = 32;
export const PUSH_BODY_MAX = 240;
// What the writer aims for: one sentence that fits two lines of a notification.
// PUSH_BODY_MAX stays the hard limit for text the owner types himself.
export const PUSH_BODY_TARGET = 110;
// The text always ends by pointing at the story.
export const PUSH_POINTER = '👉';

/** True when the text opens with an emoji (a flag or a keycap counts). */
export function startsWithEmoji(text: string): boolean {
  return /^\s*(?:\p{Extended_Pictographic}|\p{Regional_Indicator})/u.test(text ?? '');
}

export function hasEmoji(text: string): boolean {
  return /\p{Extended_Pictographic}|\p{Regional_Indicator}/u.test(text ?? '');
}

/**
 * Every emoji in the text, one entry per emoji as a reader sees it. Skin tones
 * and the invisible "show as emoji" mark are dropped so 👍 and 👍🏽 count as the
 * same emoji; a joined sequence (👨‍👩‍👧) or a flag counts once.
 */
export function emojisIn(text: string): string[] {
  const found = (text ?? '').match(/\p{Regional_Indicator}{2}|\p{Extended_Pictographic}(?:[\uFE0F\u{1F3FB}-\u{1F3FF}]|\u200D\p{Extended_Pictographic})*/gu) ?? [];
  return found.map((e) => e.replace(/[\uFE0F\u{1F3FB}-\u{1F3FF}]/gu, ''));
}

/**
 * Agent names on the fact sheet. An agent can be called anything, including a
 * real athlete's name, so the article has to say it is a WagerProof agent.
 */
export function agentNames(sheet: unknown): string[] {
  const names = new Set<string>();
  const walk = (v: unknown, key = '') => {
    if (typeof v === 'string') {
      if (key === 'agent_name' || key === 'top_agent') names.add(v.trim());
      // "10 of the 10 top agents betting this are on this side (Modelbase, The Underdog Sniper)"
      const list = /agents?\b[^()]*\(([^()]+)\)/i.exec(v);
      if (list) for (const n of list[1].split(',')) names.add(n.trim());
    } else if (Array.isArray(v)) v.forEach((x) => walk(x, key));
    else if (v && typeof v === 'object') for (const [k, x] of Object.entries(v)) walk(x, k);
  };
  walk(sheet);
  return [...names].filter((n) => n.length >= 3);
}

/** Agents the article names without saying, in that same paragraph, that they are agents. */
export function unexplainedAgents(draft: StoryDraft, sheet: unknown): string[] {
  const paragraphs = (draft.article ?? []).flatMap((s) => s.paragraphs ?? []);
  return agentNames(sheet).filter((name) => {
    const first = paragraphs.find((p) => p.toLowerCase().includes(name.toLowerCase()));
    return first !== undefined && !/\bagents?\b/i.test(first);
  });
}

export function articleText(draft: StoryDraft): string[] {
  return (draft.article ?? []).flatMap((s) => [s.heading ?? '', ...(s.paragraphs ?? [])]);
}

/** Numbers as a reader sees them: "61-48" is 61 and 48, "+14.5" is 14.5, "56%" is 56. */
export function numbersIn(text: string): string[] {
  const out: string[] = [];
  for (const m of text.replace(/[−–]/g, '-').matchAll(/\d+(?:\.\d+)?/g)) out.push(m[0]);
  return out;
}

/**
 * Numbers in the draft that the fact sheet and notes do not contain.
 * The count of subjects is allowed ("3 games tonight"): it is a count of the sheet,
 * not a stat. Spelled-out numbers are deliberately NOT checked — "two things going
 * for it" is prose, and flagging it sent good drafts back for repair.
 */
export function unsupportedNumbers(draft: StoryDraft, factSheet: unknown, notes: string, subjectCount: number): string[] {
  const allowed = new Set<string>();
  const add = (n: string) => {
    allowed.add(n);
    const f = Number(n);
    // 0.593 on the sheet supports "59%" and "59.3%"; 16.8 supports "17".
    if (Number.isFinite(f)) {
      allowed.add(String(Math.round(f)));
      if (f > 0 && f < 1) {
        allowed.add(String(Math.round(f * 100)));
        allowed.add((f * 100).toFixed(1));
        // A lean is quoted from the side that leans: 0.407 over is "59% under".
        allowed.add(String(Math.round((1 - f) * 100)));
      }
      allowed.add(String(Math.abs(f)));
    }
  };
  for (const n of numbersIn(JSON.stringify(factSheet ?? {}))) add(n);
  for (const n of winRates(factSheet)) allowed.add(n);
  for (const n of numbersIn(notes ?? '')) add(n);
  allowed.add(String(subjectCount));

  const text = [draft.headline, draft.push_title, draft.push_body, ...(draft.read ?? []), ...articleText(draft)].join(' \n ');
  const bad = new Set<string>();
  for (const n of numbersIn(text)) if (!allowed.has(n) && !allowed.has(String(Number(n)))) bad.add(n);
  return [...bad];
}

/**
 * Win percentages the draft may quote: one for every record on the sheet. A
 * notification leads with "62%" where the sheet holds "38-23", so the rate is
 * derived here instead of trusting the model's arithmetic. Records arrive as
 * a pair of keys (season_wins / season_losses, wins / losses) or as "38-23".
 */
export function winRates(sheet: unknown): string[] {
  const out = new Set<string>();
  const add = (w: unknown, l: unknown) => {
    const wins = Number(w), losses = Number(l);
    if (Number.isFinite(wins) && Number.isFinite(losses) && wins >= 0 && losses >= 0 && wins + losses > 0) {
      out.add(String(Math.round((wins / (wins + losses)) * 100)));
    }
  };
  const walk = (v: unknown) => {
    if (typeof v === 'string') {
      for (const m of v.replace(/[−–]/g, '-').matchAll(/(?<![\d.+-])(\d{1,5})-(\d{1,5})(?![\d.-])/g)) add(m[1], m[2]);
    } else if (Array.isArray(v)) v.forEach(walk);
    else if (v && typeof v === 'object') {
      const o = v as Record<string, unknown>;
      for (const k of Object.keys(o)) if (/wins$/.test(k)) add(o[k], o[k.replace(/wins$/, 'losses')]);
      Object.values(o).forEach(walk);
    }
  };
  walk(sheet);
  return [...out];
}

// The article can be locked later. Test public copy against the actual
// market, rather than guessing a bet from ordinary words like "home".
function revealsPick(draft: StoryDraft, sheet: unknown): boolean {
  type Pick = { side?: string; line?: number; price?: number; title?: string };
  const data = sheet as { subjects?: { facts?: { pick?: Pick } }[]; pick?: string };
  const copy = [draft.headline, draft.teaser, draft.push_title, draft.push_body].join('\n').toLowerCase().replace(/−/g, '-');
  const numbers = numbersIn(copy).map(Number);
  if (typeof data?.pick === 'string' && data.pick.trim() && copy.includes(data.pick.trim().toLowerCase())) return true;
  return (data?.subjects ?? []).some(({ facts }) => {
    const pick = facts?.pick;
    if (!pick?.title) return false;
    if (copy.includes(pick.title.toLowerCase())) return true;
    if (['under', 'over'].includes(pick.side ?? '') && /\b(?:over|under)\b/.test(copy)) return true;
    return [pick.line, pick.price].some(n => typeof n === 'number' &&
      (Number.isInteger(n) ? copy.includes(n > 0 ? '+' + n : String(n)) : numbers.includes(Math.abs(n))));
  });
}

// Catch explicit claims such as "17 carries ... lose the under at 19".
// Only check the result near the stated line, never an unrelated season record.
function wrongPropGrade(text: string, sheet: unknown): string | undefined {
  type Row = { actual: number; previous_line: number; at_previous_line: string; at_current_line: string };
  type Results = { line: number; direction: string; comparisons?: Row[] };
  const data = sheet as { subjects?: { facts?: { current_line_results?: Results } }[] };
  for (const subject of data?.subjects ?? []) {
    const results = subject.facts?.current_line_results;
    if (!results) continue;
    for (const row of results.comparisons ?? []) {
      if (!numbersIn(text).includes(String(row.actual)) || row.at_previous_line === row.at_current_line) continue;
      for (const [line, grade] of [[row.previous_line, row.at_previous_line], [results.line, row.at_current_line]] as const) {
        const contrary = grade === 'win' ? 'lose|lost|loss|loses|miss|missed' :
          grade === 'loss' ? 'win|won|wins|cash|cashed|cashes' : 'won|lost|win|lose';
        const claim = new RegExp(`\\b(?:${contrary}) (?:the |that )?${results.direction} (?:at |of )?${String(line).replace('.', '\\.')}\\b(?!\\.\\d)`, 'i');
        if (claim.test(text)) return `check the grading: ${row.actual} against ${results.direction} ${row.previous_line} is a ${row.at_previous_line}; at ${results.line} it is a ${row.at_current_line}`;
      }
    }
  }
}

/**
 * Subjects the article never mentions. A story with six plays that writes up
 * one is the failure this catches: each play must be named by its player, one
 * of its teams, or its game. A recap lists results instead, so it is exempt.
 */
export function missingSubjects(draft: StoryDraft, sheet: unknown): string[] {
  type Team = { name?: string; abbr?: string };
  type Subject = { label?: string; game?: string; facts?: { pick?: { player?: string; away?: Team; home?: Team; title?: string } } };
  const data = sheet as { situation?: string; subjects?: Subject[] };
  const subjects = data?.subjects ?? [];
  // Drafts from before the full article existed have only an excerpt to judge.
  if (subjects.length < 2 || data.situation === 'recap' || !draft.article?.length) return [];
  const text = articleText(draft).join(' ').toLowerCase();
  if (!text.trim()) return []; // an empty article is already its own problem
  const has = (s?: string | null) => !!s && s.trim().length > 2 && text.includes(s.trim().toLowerCase());
  // "Minnesota Timberwolves" is usually written as "Minnesota" or "the Timberwolves".
  const team = (t?: Team) => has(t?.name) || (t?.name ?? '').split(/\s+/).some((w) => w.length > 3 && has(w));
  return subjects.filter((s) => {
    const pick = s.facts?.pick;
    if (has(pick?.player) || team(pick?.away) || team(pick?.home)) return false;
    // No pick on the sheet: fall back to the names in the game or the label.
    return !`${s.game ?? ''} ${s.label ?? ''}`.split(/[\s@]+/).some((w) => w.length > 3 && /^[a-z'.-]+$/i.test(w) && has(w));
  }).map((s) => s.facts?.pick?.title ?? s.label ?? s.game ?? 'a play');
}

/** Everything wrong with a draft, in words the model can act on. Empty = usable. */
export function draftProblems(draft: StoryDraft, factSheet: unknown, notes: string, subjectCount: number,
  opts: { avoidEmojis?: string[] } = {}): string[] {
  const problems: string[] = [];
  if (!draft.headline?.trim()) problems.push('headline is empty');
  if (!draft.push_title?.trim()) problems.push('push_title is empty');
  if (!draft.push_body?.trim()) problems.push('push_body is empty');
  if ([...(draft.push_title ?? '')].length > PUSH_TITLE_MAX) problems.push(`push_title is over ${PUSH_TITLE_MAX} characters`);
  if ([...(draft.push_body ?? '')].length > PUSH_BODY_MAX) problems.push(`push_body is over ${PUSH_BODY_MAX} characters`);
  // The notification is the only thing most people ever see. The owner's rule:
  // it always carries emojis, without him having to ask.
  // The notification format (the owner's, after Action Network's):
  //   📈 66% BOWL SYSTEM 🏆
  //   This 82-42 postseason system is active for the Liberty Bowl 👉
  // A capitals header framed by two different emojis, then one sentence that
  // ends by pointing at the story.
  const inTitle = emojisIn(draft.push_title), inBody = emojisIn(draft.push_body);
  const title = (draft.push_title ?? '').trim(), body = (draft.push_body ?? '').trim();
  const endsWithEmoji = (t: string) => /(?:\p{Extended_Pictographic}|\p{Regional_Indicator})[\uFE0F\u{1F3FB}-\u{1F3FF}]?$/u.test(t);
  if (title && (inTitle.length !== 2 || !startsWithEmoji(title) || !endsWithEmoji(title))) {
    problems.push('push_title needs exactly two emojis: one at the very start and a different one at the very end');
  } else if (title && inTitle[0] === inTitle[1]) problems.push('the two emojis in push_title must be different');
  if (title && /\p{Ll}/u.test(title)) problems.push('push_title must be in CAPITALS');
  if (inTitle.includes(PUSH_POINTER)) problems.push(`keep ${PUSH_POINTER} out of push_title; it closes push_body`);
  if (body && (inBody.length !== 1 || inBody[0] !== PUSH_POINTER || !body.endsWith(PUSH_POINTER))) {
    problems.push(`push_body must end with ${PUSH_POINTER} and use no other emoji`);
  }
  if ([...body].length > PUSH_BODY_TARGET) problems.push(`push_body must be one sentence of at most ${PUSH_BODY_TARGET} characters`);
  const stale = inTitle.filter((e) => (opts.avoidEmojis ?? []).includes(e));
  if (stale.length) problems.push(`recent notifications already used ${[...new Set(stale)].join(' ')}; pick emojis that fit THIS story's angle instead`);
  const unnamed = unexplainedAgents(draft, factSheet);
  if (unnamed.length) problems.push(`readers will not know these are WagerProof agents: ${unnamed.join(', ')}. Say so the first time each is named, e.g. a WagerProof agent called "${unnamed[0]}"`);
  const gradingError = wrongPropGrade(articleText(draft).join(' '), factSheet);
  if (gradingError) problems.push(gradingError);
  if (revealsPick(draft, factSheet)) {
    problems.push('remove the pick, line, price and over/under wording from headline, teaser and both push fields');
  }
  if (!draft.article && !draft.read?.length) problems.push('read has no paragraphs');
  if (draft.article) {
    const paragraphs = draft.article.flatMap(s => s.paragraphs).map(p => p.trim().toLowerCase());
    if (!draft.article.length || draft.article.some(s => !s.paragraphs.length || s.paragraphs.some(p => !p.trim()))) {
      problems.push('article needs actual prose in each section; omit empty sections');
    }
    if (paragraphs.some(p => /(?:\d+(?:\.\d+)?\s*,\s*){3}\d/.test(p))) {
      problems.push('replace the list of numbers with one telling play or game from the sheet');
    }
    if (new Set(paragraphs).size < paragraphs.length) problems.push('remove the repeated article paragraph');
    if (draft.article.some(s => /^(the (play|edge|evidence|takeaway|bottom line)|what the (numbers|data) (say|tell us)|why (it|this) matters|what the vote leaves out)[.!?:]?$/i.test(s.heading.trim()))) {
      problems.push('drop generic report headings; leave the heading empty for a single story');
    }
    if (/\b(let['’]s (dive in|break (it|this) down)|here['’]s (what that (means|tells us)|why (it|this) matters)|it['’]s (important|worth) (to note|noting)|only time will tell|raises a fair question|the cleanest reminder|worth keeping in mind)\b/i
      .test([draft.headline, draft.teaser, draft.push_title, draft.push_body, ...paragraphs].join('\n'))) {
      problems.push('cut the canned setup and say what happens in this matchup instead');
    }
  }
  const missing = missingSubjects(draft, factSheet);
  if (missing.length) problems.push(`the article leaves out ${missing.length === 1 ? 'a play' : 'plays'} that are in this story; give each its own section: ${missing.join('; ')}`);
  if (hasEmoji(articleText(draft).join(' ')) || hasEmoji((draft.read ?? []).join(' '))) problems.push('no emojis in read or article');
  if (!draft.teaser?.trim()) problems.push('teaser is empty');
  // The teaser is what a locked-out reader sees. Any number in it is the line,
  // the price or the record, so the simplest safe rule is: no numbers at all.
  else if (numbersIn(draft.teaser).length) problems.push('teaser must not contain any number');
  const bad = unsupportedNumbers(draft, factSheet, notes, subjectCount);
  if (bad.length) problems.push(`these numbers are not in the fact sheet or the owner's notes: ${bad.join(', ')}`);
  return problems;
}
