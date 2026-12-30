// One server-rendered post per story, with entitlement decisions made by get_story.
// The archive and sitemap use only the public summary fields returned by list_stories.
import { renderArchive, renderStoryNotFound, renderStoryPage, type StoryPayload } from '../../src/features/stories/page/renderStoryPage';

// The anon key is public by design (it is in the web bundle); the env vars let
// a preview deploy point somewhere else.
const SUPABASE_URL = process.env.VITE_SUPABASE_URL ?? 'https://gnjrklxotmbvnxbnnqgq.supabase.co';
const SUPABASE_ANON_KEY = process.env.VITE_SUPABASE_ANON_KEY
  ?? 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImduanJrbHhvdG1idm54Ym5ucWdxIiwicm9sZSI6ImFub24iLCJpYXQiOjE3NDk0MDMzOTMsImV4cCI6MjA2NDk3OTM5M30.5jjBRWuvBoXhoYeLPMuvgAOB7izKqXLx7_D3lEfoXLQ';

const UUID = /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const root = 'https://wagerproof.bet/stories/';
const response = (body: string, status = 200, type = 'text/html', cache = 'private, no-store') =>
  new Response(body, { status, headers: { 'content-type': type + '; charset=utf-8', 'cache-control': cache, vary: 'Authorization' } });

async function rpc(name: string, params: Record<string, unknown>, auth?: string | null) {
  const res = await fetch(`${SUPABASE_URL}/rest/v1/rpc/${name}`, {
    method: 'POST',
    headers: { apikey: SUPABASE_ANON_KEY, authorization: auth ?? `Bearer ${SUPABASE_ANON_KEY}`, 'content-type': 'application/json' },
    body: JSON.stringify(params),
  });
  if (!res.ok) throw new Error('Story lookup failed');
  return res.json();
}

export default async (req: Request) => {
  const path = new URL(req.url).pathname.replace(/\/$/, '');
  try {
    if (path === '/stories' || path === '/stories/sitemap.xml') {
      const posts: StoryPayload[] = await rpc('list_stories', { p_limit: 100 });
      const cache = 'public, max-age=0, s-maxage=60';
      if (path === '/stories') return response(renderArchive(posts), 200, 'text/html', cache);
      const links = posts.filter(p => p.id.length === 36 && UUID.test(p.id))
        .map(p => `<url><loc>${root}${p.id}</loc></url>`).join('');
      return response(`<?xml version="1.0" encoding="UTF-8"?><urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9"><url><loc>${root}</loc></url>${links}</urlset>`, 200, 'application/xml', cache);
    }
    const id = path.match(UUID)?.[0].toLowerCase();
    if (!id) return response(renderStoryNotFound(), 404);
    const story = await rpc('get_story', { p_id: id }, req.headers.get('authorization'));
    if (!story) return response(renderStoryNotFound(), 404);
    return response(renderStoryPage(story, { url: root + id }));
  } catch {
    return response(renderStoryNotFound(), 503);
  }
};

export const config = { path: ['/stories', '/stories/*'] };
