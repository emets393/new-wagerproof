import { afterEach, expect, it, vi } from 'vitest';
import serve from '../../../../netlify/functions/story-page.mts';

const id = '7b0b7c1e-5c0b-4f5e-9b43-0d6e6e7b8a11';
const root = 'https://wagerproof.bet/stories/';
const fixture = { id, title: 'A <test> headline', published_at: '2026-12-29T21:40:00Z',
  blocks: [{type: 'article', sections: [{heading: 'Why', paragraphs: ['Full post.']}]}] };
afterEach(() => vi.unstubAllGlobals());

it('uses identical markup for legacy app links and the canonical URL', async () => {
  vi.stubGlobal('fetch', vi.fn(async () => Response.json(fixture)));
  const app = await serve(new Request(root + id + '?view=app', {headers: {authorization: 'Bearer example'}}));
  expect(vi.mocked(fetch).mock.calls[0][1]?.headers).toMatchObject({authorization:'Bearer example'});
  expect(app.headers.get('cache-control')).toContain('no-store');
  const web = await serve(new Request(root + id));
  const html = await web.text();
  expect(await app.text()).toEqual(html);
  expect(html).toContain('Full post.');
  expect(html).toContain('href="' + root + id + '"');
});

it('archives published summaries and lists their canonical URLs without using user credentials', async () => {
  vi.stubGlobal('fetch', vi.fn(async () => Response.json([fixture])));
  const index = await serve(new Request(root, {headers:{authorization:'Bearer example'}}));
  expect(vi.mocked(fetch).mock.calls[0][1]?.headers).not.toMatchObject({authorization:'Bearer example'});
  expect(await index.text()).toContain('A &lt;test&gt; headline');
  const xml = await serve(new Request(root+'sitemap.xml'));
  expect(await xml.text()).toContain('<loc>'+root+id+'</loc>');
});

it('keeps missing drafts out of search and distinguishes outages', async () => {
  vi.stubGlobal('fetch', vi.fn().mockResolvedValueOnce(Response.json(null)).mockResolvedValueOnce(new Response(null,{status:500})));
  const missing = await serve(new Request(root+id));
  expect(missing.status).toBe(404);
  expect(await missing.text()).toContain('noindex');
  expect((await serve(new Request(root+id))).status).toBe(503);
});
