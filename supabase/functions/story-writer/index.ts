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
// schedule. The model writes the headline, the notification text and the article.
// The app draws charts and lists from the fact sheet. A draft that quotes a number the sheet does not hold is
// sent back to the model once and otherwise returned flagged — see guard.ts.
// See .claude/docs/36_edge_stories.md.
// =============================================================================

import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { createClient, type SupabaseClient } from 'https://esm.sh/@supabase/supabase-js@2.39.3';
import { PUSH_BODY_MAX, PUSH_TITLE_MAX, type StoryDraft } from './guard.ts';
import { DRAFT_SCHEMA, SYSTEM_PROMPT, generateDraft, withCurrentLineResults, type GeneratedDraft, type Turn } from './writer.ts';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

// Pin the FULL id: bare "gpt-5.6" routes to a different model. Overridable so
// the writer can move without a redeploy of the agents.
const MODEL = Deno.env.get('STORY_WRITER_MODEL') ?? 'gpt-5.6-luna';

const DEFAULT_BRIEF = "Write it up like you’re texting a buddy who likes the pick. Tell me what you’d say back, in your own words. Be honest if you’d pass. Keep it short and don’t talk like a sportsbook.";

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
  const sheet = factSheet(candidate.situation, candidate.slate_date, subjects);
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
  const sheet = factSheet(candidate.situation, candidate.slate_date, subjects);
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
  const sheet = { situation: 'custom', owner_text: text, pick: pick || null, subjects: [] };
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
  const { data: story, error } = await db.from('stories').select('id, facts, status').eq('id', storyId).maybeSingle();
  if (error) throw error;
  if (!story) return json({ error: 'Story not found' }, 404);
  if (story.status === 'published') return json({ error: 'This story has already been sent' }, 409);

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
    const { draft, problems } = await generateDraft(input => callModel(openaiKey, input), turns, sheet, ownerText);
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
function picksOf(subjects: SubjectRow[]): unknown[] {
  return subjects
    .map((s) => (s.facts as { pick?: { title?: string | null } } | null)?.pick)
    .filter((p) => p && p.title);
}

function firstTurn(sheet: unknown, notes: string): string {
  return `FACT SHEET (only quote numbers from here or the editor's notes):\n${JSON.stringify(sheet)}\n\nEDITOR'S NOTES:\n${notes}`;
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
  const body = await res.json();
  // /v1/responses returns a list of output items; the text lives in the message item.
  const text = (body.output ?? [])
    .filter((o: { type: string }) => o.type === 'message')
    .flatMap((o: { content: { type: string; text?: string }[] }) => o.content ?? [])
    .filter((c: { type: string }) => c.type === 'output_text')
    .map((c: { text?: string }) => c.text ?? '')
    .join('');
  if (!text) throw new Error('OpenAI returned no text');
  return JSON.parse(text);
}

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { ...corsHeaders, 'Content-Type': 'application/json' } });
}
