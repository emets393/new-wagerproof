// =============================================================================
// story-writer
// The owner's editor loop for Edge Stories. JWT required + has_role('admin').
//
//   start     { candidate_id, notes }      first draft for a trigger
//   start_manual { notes, pick_title? }    first draft from the owner's own notes, no trigger
//   reply     { story_id, message }        another draft, after the owner's note
//   use_draft { story_id, message_id }     make an earlier draft the current one
//
// A story is written ONLY when the owner asks: nothing calls this on a
// schedule. Before the first draft the fact sheet is widened twice: `context`
// per game from the sports database (form, who is out, our model) and `research`
// (a web search for news, with sources). Both fail soft: a story is still
// written from the trigger's own facts when either is unavailable.
// The model writes the headline, the notification text and the article.
// The app draws charts and lists from the fact sheet. A draft that quotes a number the sheet does not hold is
// sent back to the model once and otherwise returned flagged — see guard.ts.
// See .claude/docs/36_edge_stories.md.
// =============================================================================

import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { createClient, type SupabaseClient } from 'https://esm.sh/@supabase/supabase-js@2.39.3';
import { PUSH_BODY_MAX, PUSH_TITLE_MAX, emojisIn, type StoryDraft } from './guard.ts';
import { DRAFT_SCHEMA, SYSTEM_PROMPT, generateDraft, withCurrentLineResults, type GeneratedDraft, type Turn } from './writer.ts';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

// Pin the FULL id: bare "gpt-5.6" routes to a different model. Overridable so
// the writer can move without a redeploy of the agents.
const MODEL = Deno.env.get('STORY_WRITER_MODEL') ?? 'gpt-5.6-luna';

// The news search is a separate, smaller job; it can run on a cheaper model.
const RESEARCH_MODEL = Deno.env.get('STORY_RESEARCH_MODEL') ?? MODEL;
// The app waits on this request, so research gets a fixed slice of the time.
const RESEARCH_TIMEOUT_MS = 40_000;

const DEFAULT_BRIEF = "Write it up. Make the pick clear, make the case with whatever on the sheet actually matters for this game, and say it the way you'd say it to a friend. Be honest about what could go wrong.";

interface SubjectRow {
  subject_label: string | null;
  game_label: string | null;
  sport: string;
  starts_at: string | null;
  priority: number;
  confluence: unknown;
  facts: unknown;
}

serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });

  try {
    const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? '';
    const anonKey = Deno.env.get('SUPABASE_ANON_KEY') ?? '';
    const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
    const openaiKey = Deno.env.get('OPENAI_API_KEY') ?? '';
    if (!supabaseUrl || !anonKey || !serviceKey) return json({ error: 'Missing Supabase configuration' }, 500);
    if (!openaiKey) return json({ error: 'OPENAI_API_KEY is not set' }, 500);

    const authHeader = req.headers.get('Authorization') ?? '';
    if (!authHeader.startsWith('Bearer ')) return json({ error: 'Unauthorized' }, 401);
    const jwt = authHeader.slice('Bearer '.length).trim();
    const userClient = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: authHeader } },
      auth: { autoRefreshToken: false, persistSession: false },
    });
    const payload = await req.json();
    // Preview uses ONLY the incoming identity. Both candidate tables are
    // admin-only under RLS. No model call until both reads succeed.
    if (payload?.action === 'preview_candidate') {
      return await previewCandidate(userClient, openaiKey, String(payload.candidate_id ?? ''),
        String(payload.subject_id ?? ''), String(payload.notes ?? ''));
    }
    // Pass the JWT explicitly: with persistSession false, getUser() has no session to read.
    const { data: userData, error: userError } = await userClient.auth.getUser(jwt);
    const user = userData?.user;
    if (userError || !user) return json({ error: 'Unauthorized' }, 401);
    const { data: isAdmin, error: roleError } = await userClient.rpc('has_role', { _user_id: user.id, _role: 'admin' });
    if (roleError || isAdmin !== true) return json({ error: 'Forbidden' }, 403);

    // Service role from here: the caller is a verified admin, and the writes
    // span four tables that should land or fail together from one place.
    const db = createClient(supabaseUrl, serviceKey, { auth: { autoRefreshToken: false, persistSession: false } });

    switch (payload?.action) {
      case 'start':
        return await start(db, openaiKey, user.id, String(payload.candidate_id ?? ''), String(payload.notes ?? ''));
      case 'start_manual':
        return await startManual(db, openaiKey, user.id, String(payload.notes ?? ''), String(payload.pick_title ?? ''));
      case 'reply':
        return await reply(db, openaiKey, String(payload.story_id ?? ''), String(payload.message ?? ''));
      case 'use_draft':
        return await useDraft(db, String(payload.story_id ?? ''), String(payload.message_id ?? ''));
      default:
        return json({ error: 'Unknown action' }, 400);
    }
  } catch (e) {
    console.error('[story-writer] failed:', e);
    return json({ error: e instanceof Error ? e.message : 'Unexpected error' }, 500);
  }
});

// A read-only preview uses the same fact sheet, model and guard as a first
// draft. It never claims a trigger, writes a story or sends a notification.
async function previewCandidate(db: SupabaseClient, key: string, candidateId: string, subjectId: string, notes: string) {
  const candidate = await loadCandidate(db, candidateId);
  if (candidate instanceof Response) return candidate;
  const subjects = await loadSubjects(db, candidateId, subjectId);
  if (subjects instanceof Response) return subjects;
  const sheet = await enrich(key, factSheet(candidate.situation, candidate.slate_date, subjects));
  const brief = notes.trim() || DEFAULT_BRIEF;
  const { draft, problems } = await generateDraft(input => callModel(key, input),
    [{ role: 'user', content: firstTurn(sheet, brief) }], sheet, brief);
  return json({ model: MODEL, draft, warnings: problems, facts: sheet });
}

async function loadCandidate(db: SupabaseClient, candidateId: string) {
  if (!candidateId) return json({ error: 'candidate_id is required' }, 400);
  const { data: candidate, error: cErr } = await db
    .from('story_candidates').select('id, situation, slate_date, story_id').eq('id', candidateId).maybeSingle();
  if (cErr) throw cErr;
  if (!candidate) return json({ error: 'Trigger not found' }, 404);
  return candidate;
}

async function loadSubjects(db: SupabaseClient, candidateId: string, subjectId = '') {
  const query = db
    .from('story_candidate_subjects')
    .select('subject_label, game_label, sport, starts_at, priority, confluence, facts')
    .eq('candidate_id', candidateId).eq('removed', false).order('priority', { ascending: false });
  if (subjectId) query.eq('id', subjectId).eq('still_firing', true);
  const { data: subjects, error: sErr } = await query;
  if (sErr) throw sErr;
  if (!subjects?.length) return json({ error: 'Every game or player has been left out of this story' }, 400);

  return subjects as SubjectRow[];
}

async function start(db: SupabaseClient, openaiKey: string, userId: string, candidateId: string, notes: string) {
  const candidate = await loadCandidate(db, candidateId);
  if (candidate instanceof Response) return candidate;
  // A second request continues the same thread instead of forking the story.
  if (candidate.story_id) return await reply(db, openaiKey, candidate.story_id, notes || 'Write a fresh draft.');
  const subjects = await loadSubjects(db, candidateId);
  if (subjects instanceof Response) return subjects;
  const sheet = await enrich(openaiKey, factSheet(candidate.situation, candidate.slate_date, subjects));
  const { data: story, error: stErr } = await db
    .from('stories')
    .insert({ candidate_id: candidateId, situation: candidate.situation, source: 'auto', status: 'generating',
      facts: sheet, picks: picksOf(subjects), owner_brief: notes, model: MODEL, created_by: userId,
      // A recap gives out no bet, so there is nothing to lock: everyone can read it.
      ...(candidate.situation === 'recap' ? { include_picks: false, pick_access: 'everyone' } : {}) })
    .select('id').single();
  if (stErr) throw stErr;
  await db.from('story_candidates').update({ story_id: story.id, status: 'drafted' }).eq('id', candidateId);
  const ownerNote = notes.trim() || 'Write it up.';
  await db.from('story_messages').insert({ story_id: story.id, role: 'owner', body: ownerNote });

  return await writeDraft(db, openaiKey, story.id, sheet, [{ role: 'user', content: firstTurn(sheet, notes.trim() || DEFAULT_BRIEF) }], ownerNote);
}

// A story with no trigger behind it: the owner's notes are the whole fact
// sheet, so the only numbers the writer may use are the ones he typed.
async function startManual(db: SupabaseClient, openaiKey: string, userId: string, notes: string, pickTitle: string) {
  const text = notes.trim();
  if (!text) return json({ error: 'notes are required' }, 400);
  const pick = pickTitle.trim();
  const sheet = await enrich(openaiKey, { situation: 'custom', owner_text: text, pick: pick || null, subjects: [] });
  const { data: story, error } = await db
    .from('stories')
    .insert({ situation: 'custom', source: 'manual', status: 'generating', facts: sheet,
      picks: pick ? [{ title: pick }] : [], owner_brief: text, model: MODEL, created_by: userId })
    .select('id').single();
  if (error) throw error;
  await db.from('story_messages').insert({ story_id: story.id, role: 'owner', body: text });
  const ask = pick ? `${text}\n\nThe pick is: ${pick}` : `${text}\n\nThere is no pick. This story is information only: do not recommend a bet.`;
  return await writeDraft(db, openaiKey, story.id, sheet, [{ role: 'user', content: firstTurn(sheet, ask) }], ask);
}

async function reply(db: SupabaseClient, openaiKey: string, storyId: string, message: string) {
  if (!storyId || !message.trim()) return json({ error: 'story_id and message are required' }, 400);
  const { data: story, error } = await db.from('stories').select('id, facts, status, picks, source').eq('id', storyId).maybeSingle();
  if (error) throw error;
  if (!story) return json({ error: 'Story not found' }, 404);
  if (story.status === 'published') return json({ error: 'This story has already been sent' }, 409);
  // Repair a draft saved before stacked picks were read from their angles.
  if (story.source === 'auto' && !(story.picks ?? []).length) {
    const found = picksOf((story.facts as { subjects?: { facts?: unknown }[] })?.subjects ?? []);
    if (found.length) await db.from('stories').update({ picks: found }).eq('id', storyId);
  }

  const { data: thread, error: tErr } = await db
    .from('story_messages').select('role, body, draft').eq('story_id', storyId).order('created_at');
  if (tErr) throw tErr;
  await db.from('story_messages').insert({ story_id: storyId, role: 'owner', body: message });

  // Replay the thread so "make it shorter" has the draft it refers to. The
  // fact sheet rides on the first turn only; it does not change mid-thread.
  const turns: Turn[] = [];
  let ownerText = '';
  for (const [i, m] of (thread ?? []).entries()) {
    if (m.role === 'owner') {
      ownerText += ' ' + (m.body ?? '');
      turns.push({ role: 'user', content: i === 0 ? firstTurn(story.facts, m.body ?? '') : (m.body ?? '') });
    } else if (m.draft) {
      const { read: _excerpt, ...previous } = m.draft;
      turns.push({ role: 'assistant', content: JSON.stringify(previous.article?.length ? previous : m.draft) });
    }
  }
  if (!turns.length) turns.push({ role: 'user', content: firstTurn(story.facts, message) });
  else turns.push({ role: 'user', content: message });
  await db.from('stories').update({ status: 'generating', error: null }).eq('id', storyId);
  return await writeDraft(db, openaiKey, storyId, story.facts, turns, ownerText + ' ' + message);
}

async function useDraft(db: SupabaseClient, storyId: string, messageId: string) {
  const { data: msg, error } = await db
    .from('story_messages').select('draft').eq('id', messageId).eq('story_id', storyId).eq('role', 'writer').maybeSingle();
  if (error) throw error;
  const draft = msg?.draft as StoryDraft | undefined;
  if (!draft) return json({ error: 'Draft not found' }, 404);
  await applyDraft(db, storyId, draft);
  return await threadResponse(db, storyId, []);
}

async function writeDraft(db: SupabaseClient, openaiKey: string, storyId: string, sheet: unknown, turns: Turn[], ownerText: string) {
  try {
    const avoidEmojis = await recentEmojis(db, storyId);
    // The list rides on the last turn so a revision sees it too.
    const input = avoidEmojis.length
      ? [...turns.slice(0, -1), { ...turns[turns.length - 1], content: `${turns[turns.length - 1].content}\n\nEmojis recent notifications already used (do not use these): ${avoidEmojis.join(' ')}` }]
      : turns;
    const { draft, problems } = await generateDraft(input => callModel(openaiKey, input), input, sheet, ownerText, { avoidEmojis });
    // Trim rather than fail: the columns have hard length checks.
    draft.push_title = [...draft.push_title].slice(0, PUSH_TITLE_MAX).join('');
    draft.push_body = [...draft.push_body].slice(0, PUSH_BODY_MAX).join('');
    await db.from('story_messages').insert({ story_id: storyId, role: 'writer', body: draft.note, draft });
    await applyDraft(db, storyId, draft);
    return await threadResponse(db, storyId, problems);
  } catch (e) {
    const message = e instanceof Error ? e.message : 'Writer failed';
    await db.from('stories').update({ status: 'failed', error: message }).eq('id', storyId);
    return json({ error: message, story_id: storyId }, 502);
  }
}

async function applyDraft(db: SupabaseClient, storyId: string, draft: StoryDraft) {
  const { error } = await db.from('stories').update({
    status: 'ready', error: null, title: draft.headline, push_title: draft.push_title, push_body: draft.push_body,
    teaser: draft.teaser ?? null,
    // Legacy clients use the excerpt. Both current readers show the full article.
    blocks: [{ type: 'read', paragraphs: draft.read }, ...(draft.article?.length ? [{ type: 'article', sections: draft.article }] : [])],
  }).eq('id', storyId);
  if (error) throw error;
}

async function threadResponse(db: SupabaseClient, storyId: string, warnings: string[]) {
  const [{ data: story }, { data: messages }] = await Promise.all([
    db.from('stories').select('id, candidate_id, situation, status, title, push_title, push_body, teaser, picks, include_picks, pick_access, target_subscription, target_platforms, dramatic_intro, intro_title, blocks, error').eq('id', storyId).single(),
    db.from('story_messages').select('id, role, body, draft, created_at').eq('story_id', storyId).order('created_at'),
  ]);
  // warnings = what the guard still objects to after the repair pass. The
  // owner sees them next to the draft and decides; nothing is hidden.
  return json({ story, messages: messages ?? [], warnings });
}

// Emojis on the last few notifications written. Readers see these back to back
// on a lock screen, so the next one should not open with the same picture.
async function recentEmojis(db: SupabaseClient, storyId: string): Promise<string[]> {
  const { data } = await db.from('stories').select('push_title, push_body')
    .neq('id', storyId).not('push_title', 'is', null).order('created_at', { ascending: false }).limit(5);
  // Header emojis only: every notification's text ends with the same pointer on purpose.
  return [...new Set((data ?? []).flatMap((r) => emojisIn(r.push_title ?? '')))];
}

type Sheet = { situation: string; subjects: { sport?: string; game?: string | null; label?: string | null; starts_at?: string | null; facts?: unknown; context?: unknown }[]; owner_text?: string; [k: string]: unknown };

// Widen the sheet with everything else we know, then with today's news.
async function enrich<T extends Sheet>(openaiKey: string, sheet: T): Promise<T> {
  if (sheet.situation === 'recap') return sheet; // finished games: nothing to preview
  const [context, news] = await Promise.all([gameContext(sheet), research(openaiKey, sheet)]);
  const subjects = sheet.subjects.map((s) => {
    const key = gameKey(s);
    return key && context[key] ? { ...s, context: context[key] } : s;
  });
  return { ...sheet, subjects, ...(news ? { research: news } : {}) };
}

// A stacked game keeps its pick on an angle rather than at the top.
function gameKey(s: Sheet['subjects'][number]): string | null {
  type Pick = { sport?: string; game_id?: string | number };
  const f = s.facts as { pick?: Pick; angles?: { facts?: { pick?: Pick } }[] } | null;
  const pick = f?.pick ?? f?.angles?.map((a) => a.facts?.pick).find(Boolean);
  const sport = String(pick?.sport ?? s.sport ?? '').toLowerCase();
  return sport && pick?.game_id != null ? `${sport}:${pick.game_id}` : null;
}

// Team form, who is out and our model's numbers, from the sports database.
// See scripts/sql/story_game_context.sql.
async function gameContext(sheet: Sheet): Promise<Record<string, unknown>> {
  const url = Deno.env.get('CFB_SUPABASE_URL'), key = Deno.env.get('CFB_SUPABASE_ANON_KEY');
  const games = [...new Set(sheet.subjects.map(gameKey).filter((k): k is string => !!k))]
    .map((k) => ({ sport: k.slice(0, k.indexOf(':')), game_id: k.slice(k.indexOf(':') + 1) }));
  if (!url || !key || !games.length) return {};
  try {
    const sports = createClient(url, key, { auth: { autoRefreshToken: false, persistSession: false } });
    const { data, error } = await sports.rpc('story_games_context', { p_games: games });
    if (error) throw error;
    return (data ?? {}) as Record<string, unknown>;
  } catch (e) {
    console.error('[story-writer] game context unavailable:', e);
    return {};
  }
}

const RESEARCH_PROMPT = `You are the news desk for a sports column. Search the web for news from the last five days that a fan would want to know before these games: injuries and who is ruled out, doubtful or returning; lineup, starting quarterback or starting pitcher changes; suspensions; coaching changes; trades; unusual travel or rest; and one genuinely interesting storyline per game if there is one.
Rules: report only what a named source says. One sentence per item, in plain words. Give the source by name (the outlet, or the reporter and outlet) and the date it was published. No betting advice, no predictions, no odds or lines. Do not guess and do not fill gaps from memory. If you find nothing solid for a game, return nothing for it. At most three items per game and ten in total.`;

const RESEARCH_SCHEMA = {
  type: 'object', additionalProperties: false, required: ['items'],
  properties: { items: { type: 'array', items: {
    type: 'object', additionalProperties: false, required: ['about', 'fact', 'source', 'date'],
    properties: { about: { type: 'string' }, fact: { type: 'string' }, source: { type: 'string' }, date: { type: 'string' } },
  } } },
};

// A web search for news on the story's games. Its findings join the fact sheet,
// which keeps the writer's one rule intact: every number comes from the sheet.
// The writer itself gets no search tool, so it cannot quote what nobody checked in.
async function research(openaiKey: string, sheet: Sheet): Promise<{ searched_at: string; items: unknown[] } | null> {
  const lines = sheet.subjects.slice(0, 4).map((s) =>
    `- ${String(s.sport ?? '').toUpperCase()}: ${s.game ?? s.label ?? ''}${s.label && s.label !== s.game ? ` (${s.label})` : ''}${s.starts_at ? `, starts ${s.starts_at}` : ''}`);
  if (!lines.length && sheet.owner_text) lines.push(`- The editor is writing about: ${sheet.owner_text.slice(0, 600)}`);
  if (!lines.length) return null;
  try {
    const res = await fetch('https://api.openai.com/v1/responses', {
      method: 'POST',
      headers: { Authorization: `Bearer ${openaiKey}`, 'Content-Type': 'application/json' },
      signal: AbortSignal.timeout(RESEARCH_TIMEOUT_MS),
      body: JSON.stringify({
        model: RESEARCH_MODEL,
        instructions: RESEARCH_PROMPT,
        input: `Today is ${new Date().toISOString().slice(0, 10)}.\n${lines.join('\n')}`,
        tools: [{ type: 'web_search' }],
        text: { format: { type: 'json_schema', name: 'story_research', schema: RESEARCH_SCHEMA, strict: true } },
      }),
    });
    if (!res.ok) throw new Error(`OpenAI ${res.status}: ${(await res.text()).slice(0, 200)}`);
    const items = (JSON.parse(outputText(await res.json())).items ?? []).slice(0, 10);
    return items.length ? { searched_at: new Date().toISOString(), items } : null;
  } catch (e) {
    console.error('[story-writer] research unavailable:', e);
    return null;
  }
}

function factSheet(situation: string, slateDate: string, subjects: SubjectRow[]) {
  return {
    situation,
    slate_date: slateDate,
    subjects: subjects.map((s) => ({
      label: s.subject_label,
      game: s.game_label,
      sport: s.sport,
      starts_at: s.starts_at,
      // Why it scored well, already in plain words. Free material for the read.
      reasons: s.confluence,
      facts: situation === 'prop_streak' ? withCurrentLineResults(s.facts) : s.facts,
    })),
  };
}

// The bets this story is about: each subject's standard pick, when it has a
// full one. Empty is normal — a birthday or an article has no bet — and the
// page then shows no Save pick button and nothing to lock.
// A stacked game keeps its bets on its angles, one per trigger, and the same
// bet usually sits on several of them: take each distinct bet once. Reading
// only the top-level pick left every stacked story with no picks at all, so
// its page showed the matchup and never the bet.
function picksOf(subjects: { facts?: unknown }[]): unknown[] {
  type Pick = { title?: string | null; game_id?: string | number | null };
  const seen = new Set<string>();
  return subjects.flatMap((s) => {
    const f = s.facts as { pick?: Pick; angles?: { facts?: { pick?: Pick } }[] } | null;
    return f?.pick ? [f.pick] : (f?.angles ?? []).map((a) => a.facts?.pick);
  }).filter((p): p is Pick => {
    const key = `${p?.game_id ?? ''}|${p?.title ?? ''}`;
    return !!p?.title && !seen.has(key) && !!seen.add(key);
  });
}

function firstTurn(sheet: unknown, notes: string): string {
  return `FACT SHEET (only quote numbers from here or the editor's notes; it includes each game's context and any research):\n${JSON.stringify(sheet)}\n\nEDITOR'S NOTES:\n${notes}`;
}

async function callModel(openaiKey: string, turns: Turn[]): Promise<GeneratedDraft> {
  const res = await fetch('https://api.openai.com/v1/responses', {
    method: 'POST',
    headers: { Authorization: `Bearer ${openaiKey}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({
      model: MODEL,
      instructions: SYSTEM_PROMPT,
      input: turns,
      text: { format: { type: 'json_schema', name: 'story_draft', schema: DRAFT_SCHEMA, strict: true } },
    }),
  });
  if (!res.ok) throw new Error(`OpenAI ${res.status}: ${(await res.text()).slice(0, 300)}`);
  return JSON.parse(outputText(await res.json()));
}

// /v1/responses returns a list of output items (search calls included); the text lives in the message item.
function outputText(body: { output?: { type: string; content?: { type: string; text?: string }[] }[] }): string {
  const text = (body.output ?? [])
    .filter((o) => o.type === 'message')
    .flatMap((o) => o.content ?? [])
    .filter((c) => c.type === 'output_text')
    .map((c) => c.text ?? '')
    .join('');
  if (!text) throw new Error('OpenAI returned no text');
  return text;
}

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { ...corsHeaders, 'Content-Type': 'application/json' } });
}
