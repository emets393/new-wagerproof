// Edge Stories — serves a story's page at /stories/<anything>-<story id>.
//
// Rendered on request from the database, not at build time like /guides: a
// story has to exist the moment the owner presses send, and the notification
// that goes out with it links here.
//
// The same address serves both readers. The apps load it with `?view=app`
// (short version, no site header) and pass the signed-in user's token, so a
// subscriber sees a pick that is locked to the public. `get_story` makes that
// decision; this function only forwards who is asking.
// See .claude/docs/36_edge_stories.md.

import { renderStoryNotFound, renderStoryPage } from '../../src/features/stories/page/renderStoryPage';

// The anon key is public by design (it is in the web bundle); the env vars let
// a preview deploy point somewhere else.
const SUPABASE_URL = process.env.VITE_SUPABASE_URL ?? 'https://gnjrklxotmbvnxbnnqgq.supabase.co';
const SUPABASE_ANON_KEY = process.env.VITE_SUPABASE_ANON_KEY
  ?? 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImduanJrbHhvdG1idm54Ym5ucWdxIiwicm9sZSI6ImFub24iLCJpYXQiOjE3NDk0MDMzOTMsImV4cCI6MjA2NDk3OTM5M30.5jjBRWuvBoXhoYeLPMuvgAOB7izKqXLx7_D3lEfoXLQ';

const UUID = /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i;
const html = (body: string, status: number, cache: string) =>
  new Response(body, { status, headers: { 'content-type': 'text/html; charset=utf-8', 'cache-control': cache } });

export default async (req: Request) => {
  const url = new URL(req.url);
  const id = url.pathname.match(UUID)?.[0];
  if (!id) return html(renderStoryNotFound(), 404, 'public, max-age=60');

  const auth = req.headers.get('authorization');
  const res = await fetch(`${SUPABASE_URL}/rest/v1/rpc/get_story`, {
    method: 'POST',
    headers: { apikey: SUPABASE_ANON_KEY, authorization: auth ?? `Bearer ${SUPABASE_ANON_KEY}`, 'content-type': 'application/json' },
    body: JSON.stringify({ p_id: id }),
  });
  if (!res.ok) return html(renderStoryNotFound(), 502, 'no-store');
  const story = await res.json();
  if (!story) return html(renderStoryNotFound(), 404, 'public, max-age=60');

  const page = renderStoryPage(story, {
    mode: url.searchParams.get('view') === 'app' ? 'app' : 'web',
    url: `https://wagerproof.bet${url.pathname}`,
  });
  // A signed-in reader may be seeing a members-only pick: never let a shared
  // cache hand that page to someone else.
  return html(page, 200, auth ? 'private, no-store' : 'public, max-age=0, s-maxage=120, stale-while-revalidate=600');
};

export const config = { path: '/stories/*' };
