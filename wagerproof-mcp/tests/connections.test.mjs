import assert from 'node:assert/strict';
import { build } from 'esbuild';
import { fileURLToPath } from 'node:url';

// Bundle the real Hono app. Replace only the two remote services.
const { outputFiles } = await build({
  entryPoints: [fileURLToPath(new URL('../src/auth-app.ts', import.meta.url))],
  bundle: true, write: false, platform: 'node', format: 'esm', packages: 'external',
});
const source = outputFiles[0].text.replaceAll('from "hono"', 'from "' + import.meta.resolve('hono') + '"')
  .replaceAll('from "@supabase/supabase-js"', 'from "' + import.meta.resolve('@supabase/supabase-js') + '"');
const { authApp } = await import('data:text/javascript;base64,' + Buffer.from(source).toString('base64'));
globalThis.fetch = async (url, options) => {
  assert.equal(url, 'https://auth.test/auth/v1/user');
  return options.headers.Authorization === 'Bearer valid'
    ? Response.json({id: 'owner'}) : new Response(null, {status: 401});
};
const revoked = [];
const grant = (id, clientId, userId = 'owner') => ({id, clientId, userId});
const env = {
  MAIN_URL: 'https://auth.test',
  OAUTH_PROVIDER: {
    async listUserGrants(user, {cursor}) {
      assert.equal(user, 'owner');
      return cursor ? {items: [grant('2', 'claude.ai'), grant('3', 'chatgpt.com'), {...grant('4', 'legacy'), metadata: {assistant: 'muse'}}]}
        : {items: [grant('1', 'claude.ai'), grant('5', 'claude.ai.evil.test'), grant('6', 'claude.ai', 'other')], cursor: 'next'};
    },
    async lookupClient(host) { return {clientName: 'Claude', redirectUris: ['https://' + host + '/callback']}; },
    async revokeGrant(id, user) { revoked.push([id, user]); },
  },
};
const request = (suffix = '', token = 'valid') => authApp.request('/app/connections' + suffix, {
  method: suffix ? 'DELETE' : 'GET', headers: {Authorization: 'Bearer ' + token},
}, env);
assert.equal((await request('/claude', 'invalid')).status, 401);
assert.equal((await request('/unknown')).status, 400);
assert.deepEqual(await (await request()).json(), {providers: ['claude', 'chatgpt', 'muse']});
assert.deepEqual(revoked, []);
assert.deepEqual(await (await request('/claude')).json(), {providers: ['chatgpt', 'muse']});
assert.deepEqual(revoked, [['1', 'owner'], ['2', 'owner']]);
console.log('PASS account isolation, provider matching, pagination and scoped disconnect');
