# WagerProof MCP connector

A remote **MCP server** ("Sign in with WagerProof") that lets a user link their
WagerProof account to an AI assistant (Claude, ChatGPT, …) and ask about **their
own data** plus WagerProof's **model analytics** — **read-only**.

It is a single **Cloudflare Worker** that is BOTH the MCP server AND its own
OAuth 2.1 authorization server (Dynamic Client Registration + PKCE), adapted
from the Honeydew connector pattern. Tool logic lives in the shared, runtime-
agnostic [`@wagerproof/tool-core`](../wagerproof-tool-core) package so the same
tools can later back WagerBot chat and agent generation.

## Architecture

```
Claude/ChatGPT ──OAuth──▶ /authorize (consent = Supabase sign-in)
                         └▶ /callback  (verify token → encrypt refresh token in KV → mint grant)
Claude/ChatGPT ──Bearer─▶ POST /mcp (JSON-RPC: initialize / tools/list / tools/call)
                         └▶ per call: refresh user access token → build clients → run tool
```

- **Two trust tiers per request** (WagerProof-specific):
  - `scope: "user"` tools → a **user-JWT Main client** (RLS enforces isolation).
  - `scope: "global"` tools → **service-role Main** + **anon CFB** clients (public data).
- **New users can sign up on the consent page**: "Create an account" switches the email form
  to `supabase.auth.signUp`, and Google/Apple create the account on first sign-in. It has to
  happen on this page — sending the user elsewhere drops the pending OAuth request. If the
  Supabase project requires email confirmation, the user confirms and then signs in here.
- **No password is ever seen**: the consent page runs Supabase sign-in client-side
  and posts only the resulting `{access_token, refresh_token}` to `/callback`.
- **Token verification** is delegated to Supabase (`GET /auth/v1/user`) — no JWT
  secret/JWKS in the Worker.
- The **refresh token** is AES-GCM-encrypted in KV; the MCP token carries only an
  opaque `grantId`.

### Source map
| File | Role |
|------|------|
| `src/index.ts` | `OAuthProvider` wiring (apiRoute `/mcp`, `/authorize` `/token` `/register`) |
| `src/mcp-handler.ts` | Stateless Streamable-HTTP JSON-RPC; builds per-tool two-tier context |
| `src/auth-app.ts` | Consent page (Supabase sign-in), `/oauth-return`, `/callback`, `/docs` `/privacy` `/terms`, icon, RFC 9728 metadata |
| `scripts/build-assets.mjs` | Generates `public/` (static-asset icon) from `src/icon.ts`; runs via `predev`/`predeploy` |
| `scripts/apple-client-secret.mjs` | Regenerates the Apple web client-secret JWT for Supabase (expires every 6 months) |
| `src/supabase.ts` | Token verify, refresh exchange (+ rotation), AES-GCM, client factories |
| `src/instructions.ts` | The `initialize` instructions string + serverInfo |
| `src/icon.ts` | Connector icon — base64 WagerProof shield, 256×256 from the iOS `AppIcon-1024.png` |

### Tools (all read-only)
**Your data** (RLS-scoped): `list_my_agents`, `get_agent_performance`,
`list_my_agent_picks`, `list_my_follows`, `get_my_community_activity`,
`get_my_record`.
**Public analytics**: `get_game_agent_consensus`, `get_sport_predictions`, `get_game_detail`, `search_games`,
`get_market_odds`, `get_editor_picks`, `get_top_community_agent_picks`,
`get_game_agent_consensus`.

`get_game_agent_consensus` wraps the Main RPC of the same name (the one behind
the `/games` feed cards — see `.claude/docs/18_agent_consensus.md`): per game,
how many public agents have a pick, the most-backed selection, and agreement
within that selection's market. Inputs are `sport` and an optional `date`
(defaults to today; NFL/CFB default to the current Tuesday–Monday week). It
adds a matchup label from the CFB feed tables (falling back to
`avatar_picks.matchup` for games the feeds have already dropped), reduces the
RPC's `avatars` to names, and deliberately omits `threshold`.
**SQL exploration** (signed-in only): `query_sports_database` — one read-only
SELECT per call against the sports warehouse, executed by `public.mcp_run_sql`
on the CFB project. Built for analysis, not export: SELECT-only grammar check,
runs as the SELECT-only `mcp_explorer` role, 12s statement timeout, 100-row /
20-column / ~200KB caps, and a per-user query budget (60/hour, 500/day) logged
in `mcp_query_log` (hidden from the exploration role). EXECUTE is
service-role-only. `get_sports_schema` serves the table/column catalog. Both
require the `CFB_SERVICE_ROLE_KEY` secret; without it they return a clear
"not configured" error.

Maintenance: `mcp_explorer` sees tables via per-table `mcp_explorer_read`
policies (RLS) — when a NEW table with RLS is added to the CFB project, add
`CREATE POLICY mcp_explorer_read ON <t> FOR SELECT TO mcp_explorer USING (true)`
or the SQL tool silently sees zero rows there. New SECURITY DEFINER functions
should REVOKE EXECUTE FROM PUBLIC so the exploration role can't call them.

## Local development

```bash
npm install
cp wrangler.example.jsonc wrangler.jsonc   # fill in anon keys; wrangler.jsonc is gitignored
npm run typecheck
npm run dev          # serves on http://localhost:8787
```

Public endpoints work without auth: `/`, `/docs`, `/privacy`, `/terms`,
`/icon.png`, `/.well-known/oauth-protected-resource`,
`/.well-known/oauth-authorization-server`. `POST /mcp` returns 401 until a grant
exists (complete the sign-in flow against a deployed instance with real keys).

## Config & secrets

`vars` in `wrangler.jsonc` (publishable): `MAIN_URL`, `MAIN_ANON_KEY`, `CFB_URL`,
`CFB_ANON_KEY`, `MCP_BASE_URL`, `ALLOWED_ORIGINS`, `GOOGLE_ENABLED`,
`APPLE_ENABLED`, `EMAIL_ENABLED`.

Secrets (`wrangler secret put`):
- `MAIN_SERVICE_ROLE_KEY` — service-role key for **global** Main reads (Polymarket, editor picks).
- `CFB_SERVICE_ROLE_KEY` — service-role key for the CFB project; enables the SQL exploration tools.
- `TOKEN_ENC_KEY` — `openssl rand -base64 32` (encrypts refresh tokens at rest).

## One-time Supabase console setup

1. **Allowed redirect URLs** (Auth → URL Configuration): add
   `https://<worker-host>/oauth-return` (workers.dev URL first, then the custom
   domain). Required for Google/Apple sign-in — this exact URL, no wildcard.
   Supabase glob-matches the *whole* `redirect_to` and, on any mismatch, silently
   substitutes the project Site URL (the symptom is landing on wagerproof.bet
   mid-sign-in rather than an error). That is why the consent page carries its
   `ls` login-state handle in same-origin `localStorage` instead of a query
   param — appending one would break the match against this entry.
2. **Providers**: enable Email, and Google/Apple if you flip their `*_ENABLED`
   vars to `"true"`. (Email works with no extra provider config.) Both are
   already enabled on the Main project, and both vars ship as `"true"`.
3. **Apple needs a web client secret.** The native apps use
   `signInWithIdToken(provider:.apple)`, which needs only the bundle id
   (`com.wagerproof.mobile`) and NO secret. This connector is the only caller of
   the web flow, which exchanges Apple's code using a Services ID
   (`com.wagerproof.mobile.auth`) plus an ES256 client-secret JWT. Apple caps that
   JWT at 6 months, so it expires silently — every step before the exchange works
   without it, and the only symptom is Supabase's `Unable to exchange external
   code: <code>` *after* Apple has already accepted the sign-in. Regenerate with:

   ```bash
   node scripts/apple-client-secret.mjs --key AuthKey_<KEYID>.p8 \
     --key-id <KEYID> --team-id <TEAMID> --services-id com.wagerproof.mobile.auth
   ```

   Paste the output into Auth → Providers → Apple → **Secret Key (for OAuth)**.
   Note `sub` must be the Services ID, not the bundle id.
3. **RLS audit** (critical — see below) before exposing user tools.

## Deploy

```bash
wrangler login
wrangler kv namespace create OAUTH_KV     # paste id into wrangler.jsonc
wrangler secret put MAIN_SERVICE_ROLE_KEY
wrangler secret put TOKEN_ENC_KEY
wrangler deploy                            # Stage 1: *.workers.dev
# Stage 2 (custom domain, zone on Cloudflare): add to wrangler.jsonc
#   "routes": [{ "pattern": "mcp.wagerproof.bet", "custom_domain": true }]
# then set MCP_BASE_URL to the custom domain and redeploy.
```

## Validation checklist

- [ ] `npx @modelcontextprotocol/inspector` against the live `…/mcp`: sign in,
      run **every** tool, run one **invalid input** (expect a clean `isError`),
      eyeball `initialize` (serverInfo + instructions).
- [ ] **Isolation test**: sign in as two seeded accounts; confirm `list_my_*`
      returns only the signed-in user's rows; confirm sports tools return the
      same global data for both.
- [ ] Seed a **test account** so every tool returns non-empty data.
- [x] Favicon shows the brand mark — `src/icon.ts` holds the real WagerProof
      shield, downscaled to 256×256 from the iOS `AppIcon-1024.png` so the
      connector listing matches the App Store icon. `public/` is generated from it
      at deploy time, so never hand-edit `public/icon.png`: Cloudflare serves
      assets ahead of the worker route and a stale file there would silently win.
      Check with `https://www.google.com/s2/favicons?domain=<host>`.
- [ ] `/docs`, `/privacy`, `/terms` live and public.

## RLS audit (do before exposing user tools)

The connector trusts Supabase RLS to scope `scope:"user"` tools. Confirm these
policies restrict `SELECT` to `auth.uid()` (and that public rows are intended):
`avatar_profiles`, `avatar_picks` (via `avatar_id → avatar_profiles.user_id`),
`avatar_performance_cache`, `user_avatar_follows`, `community_picks`,
`user_wins`. See `supabase/migrations/20260205000002_create_avatar_rls_policies.sql`.

## Connectors Directory submission (stretch)

Read Only · OAuth 2.0 + DCR · Streamable HTTP · tool list with titles +
`readOnlyHint`. Frame as **analytics over your own data + public model outputs** —
not betting advice or wagering facilitation. Staking (`units`) is intentionally
omitted from tool output; confidence is surfaced as a 1-5 analytic score.

## Notes / risks

- `@supabase/supabase-js` runs under `nodejs_compat` (verified: bundles to
  ~188 KiB gzip). If a future version breaks on Workers, fall back to
  `@supabase/postgrest-js` over `fetch`.
- Supabase rotates refresh tokens on every refresh — handled in
  `getUserAccessToken` (re-persists the rotated token).
- Writes are a deliberate v2 seam; this release is read-only by construction.

## Production audit and verification

Use the exact deployed source and lockfiles. Verify the active deployment with
`npx wrangler deployments status`, run `npm ci` in both packages, typecheck each,
then run `node --test tests/*.mjs`, `npm run build:assets` and
`npx wrangler deploy --dry-run` here. Compare version bindings before routing
traffic. Roll back with `npx wrangler versions deploy <known-good-uuid>@100% -y`.
Do not republish triggers or replace secrets.

- Count one structured `mcp_attempt` per dispatched tools/call. Use the platform
  event ID to deduplicate overlapping pages. Each batch element and each retry
  counts separately. Only ok, empty and partial are successful. Report partial
  separately. Latency covers dispatch through serialization, excluding OAuth.
  Group by tool, code and release. Count distinct account HMACs across the full
  window, excluding absent tags. Key rotation breaks continuity.
- `mcp_consent` counts successful callback completions, not necessarily token
  exchange or active grants. `mcp_oauth_failure` includes bearer challenges.
  Neither enters the tool denominator. The legacy RATE_LIMIT_ENFORCE variable
  has no consumer in this bundle. No Worker shadow limiter runs. Database SQL
  budgets remain enforced upstream. Never count warnings as failures.
- Use Cloudflare Workers Logs, filter scriptName and event, split UTC time ranges
  below the row cap and reconcile counts with dashboard count aggregates.
  Inspect sampling intervals, retention and ingestion lag before comparing.
  There is no per-tool history before audit-1. Never export raw request logs.
- No achievement RPC is issued. Auth state and existing upstream SQL budget
  accounting still operate. New access tokens carry grant scope. Legacy tokens
  consult the provider grant. Omitted scope defaults to read-only consent.
  User reads require matching grant and Supabase identities. No service-role
  retry or paid-access override exists. Concurrent refresh is coalesced within
  one isolate only. KV cannot serialize refresh across regions.
- strictReads is opt-in for this Worker. Search reports partial coverage, and
  optional enrichment may remain unavailable. SQL schema and expression errors
  give bounded guidance without exposing backend text. For setup failures wait
  for the original user to complete setup and resume only the authorized read.

Keep Workers Logs query-string redaction enabled. Wrangler 4.98's local schema
does not expose this option. After each rollout or rollback read the Worker
script-settings API and verify observability.redact_query_string is true.
If necessary PATCH only observability, copying its live values with that flag
enabled. Verify a harmless /docs query marker is absent in new invocation URLs.
This setting cannot sanitize previously retained platform logs.
