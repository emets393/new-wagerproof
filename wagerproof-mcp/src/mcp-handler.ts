import { reportUsage } from "./analytics";
import {
  buildTools,
  indexByName,
  getTodayInET,
  type Tool,
  type ToolContext,
} from "@wagerproof/tool-core";
import type { Env, Props } from "./types";
import { INSTRUCTIONS, serverInfo } from "./instructions";
import {
  createCfbClient,
  createCfbServiceClient,
  createServiceMainClient,
  createUserMainClient,
  getUserAccessToken,
} from "./supabase";

import { validate } from "./validation";
import { accountTag, classify, messages, release, type Outcome } from "./outcome";

const LATEST_PROTOCOL = "2025-06-18";

// The connector exposes the user's own data tools + the global sports tools.
const TOOLS: Tool[] = buildTools({ includeUserTools: true });
const TOOLS_BY_NAME = indexByName(TOOLS);

interface JsonRpcRequest {
  jsonrpc: "2.0";
  id?: string | number | null;
  method: string;
  params?: Record<string, unknown>;
}

function ok(id: unknown, result: unknown) {
  return { jsonrpc: "2.0" as const, id, result };
}
function rpcError(id: unknown, code: number, message: string) {
  return { jsonrpc: "2.0" as const, id, error: { code, message } };
}

function serializeTool(t: Tool) {
  return {
    name: t.name,
    title: t.title,
    description: t.description,
    inputSchema: t.inputSchema,
    annotations: t.annotations,
  };
}

function corsHeaders(origin: string | null, allowed: Set<string>): Record<string, string> {
  const allowOrigin = !origin ? "*" : allowed.has(origin) ? origin : "";
  return {
    "Access-Control-Allow-Origin": allowOrigin || "null",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Access-Control-Allow-Headers": "Content-Type, Authorization, Mcp-Session-Id, MCP-Protocol-Version",
    "Access-Control-Max-Age": "86400",
    Vary: "Origin",
  };
}

/**
 * Build the per-call ToolContext with the right trust tier:
 *  - user tools  → user-scoped Main client (RLS) + the user's id
 *  - global tools → service-role Main client (no identity)
 * CFB (sports) is always the anon client.
 */
async function buildToolContext(tool: Tool, env: Env, props: Props): Promise<ToolContext> {
  const cfb = createCfbClient(env);
  const cfbService = ["get_sports_schema", "query_sports_database"].includes(tool.name)
    ? createCfbServiceClient(env) : undefined;
  const today = getTodayInET;

  if (tool.scope === "user") {
    const { accessToken, userId } = await getUserAccessToken(props.grantId, env, props.userId);
    return { strictReads: true, main: createUserMainClient(env, accessToken), cfb, cfbService, today, userId };
  }
  return { strictReads: true, main: createServiceMainClient(env), cfb, cfbService, today };
}

// Existing access tokens predate accessTokenProps. Resolve their scope from
// the verified provider grant, never from caller-supplied MCP arguments.
async function canRead(request: Request, env: Env, props: Props) {
  if (!props.userId) return false;
  if (props.scope) return props.scope.includes("wagerproof:read");
  const [user, grant] = (request.headers.get("Authorization") ?? "").slice(7).split(":");
  if (!grant || user !== props.userId) return false;
  const prior = await env.OAUTH_KV.get<{ scope: string[] }>(`grant:${user}:${grant}`, "json");
  return Array.isArray(prior?.scope) && (!prior.scope.length || prior.scope.includes("wagerproof:read"));
}

async function handleMessage(execution: ExecutionContext, msg: JsonRpcRequest, env: Env, props: Props, allowed: () => Promise<boolean>): Promise<object | null> {
  if (!msg || typeof msg !== "object") return rpcError(null, -32600, "Invalid request");
  const { id, method, params } = msg;
  const isNotification = id === undefined || id === null;

  switch (method) {
    case "initialize": {
      const clientProtocol = (params?.protocolVersion as string) || LATEST_PROTOCOL;
      return ok(id, {
        protocolVersion: clientProtocol,
        capabilities: { tools: { listChanged: false } },
        serverInfo: serverInfo(env.MCP_BASE_URL),
        instructions: INSTRUCTIONS,
      });
    }

    case "tools/list":
      return ok(id, { tools: TOOLS.map(serializeTool) });

    case "tools/call": {
      const start = Date.now();
      const tool = typeof params?.name === "string" ? TOOLS_BY_NAME.get(params.name) : undefined;
      let code: Outcome = "exception";
      let account: string | undefined;
      let dispatched = false;
      try {
        account = await accountTag(env, props.userId);
        if (!tool) {
          code = "unknown";
          return rpcError(id, -32602, messages.unknown);
        }
        if (!await allowed()) throw Error("Missing read scope");
        const args = validate(tool, params?.arguments === undefined ? {} : params.arguments);
        const ctx = await buildToolContext(tool, env, props);
        dispatched = true;
        const result = await tool.execute(args, ctx);
        const text = JSON.stringify(result);
        const data = result as Record<string, unknown> | null;
        code = data?.partial === true ? "partial" : data?.found === false || data?.total_picks === 0 || data?.count === 0 || data?.row_count === 0 ||
          data?.table_count === 0 || (data?.message && Object.values(data).some(v => Array.isArray(v) && !v.length))
          ? "empty" : "ok";
        return ok(id, { content: [{ type: "text", text }], structuredContent: result, isError: false });
      } catch (err) {
        code = classify(err);
        return ok(id, { content: [{ type: "text", text: messages[code] }], isError: true });
      } finally {
        if (dispatched && tool) reportUsage(execution, env, props.userId, "AI Tool Used", {
          tool: tool.name, outcome: code, latency_ms: Math.max(0, Date.now() - start),
        });
        console.log({ event: "mcp_attempt", release, tool: tool?.name ?? "unknown",
          code, duration_ms: Math.max(0, Date.now() - start), account });
      }
    }

    case "ping":
      return ok(id, {});

    default:
      if (isNotification) return null;
      return rpcError(id, -32601, `Method not found: ${method}`);
  }
}

/** Stateless Streamable-HTTP MCP endpoint at POST /mcp. */
export const mcpApiHandler = {
  async fetch(request: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
    const origin = request.headers.get("Origin");
    const allowed = new Set(
      env.ALLOWED_ORIGINS.split(",").map((s) => s.trim()).filter(Boolean),
    );
    const cors = corsHeaders(origin, allowed);

    if (request.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
    if (origin && !allowed.has(origin)) {
      return new Response("Forbidden origin", { status: 403, headers: cors });
    }
    if (request.method === "GET") {
      return new Response("Method Not Allowed", {
        status: 405,
        headers: { ...cors, Allow: "POST, OPTIONS" },
      });
    }
    if (request.method !== "POST") {
      return new Response("Method Not Allowed", { status: 405, headers: cors });
    }

    const props = (ctx as ExecutionContext & { props?: Props }).props;
    if (!props || !props.grantId) {
      return new Response("Unauthorized", { status: 401, headers: cors });
    }

    let body: unknown;
    try {
      body = await request.json();
    } catch {
      return Response.json(rpcError(null, -32700, "Parse error"), { status: 400, headers: cors });
    }

    let permission: Promise<boolean> | undefined;
    const allowedRead = () => permission ??= canRead(request, env, props);
    const jsonHeaders = { ...cors, "content-type": "application/json" };

    if (Array.isArray(body)) {
      const responses = (
        await Promise.all(body.map((m) => handleMessage(ctx, m as JsonRpcRequest, env, props, allowedRead)))
      ).filter((r): r is object => r !== null);
      if (responses.length === 0) return new Response(null, { status: 202, headers: cors });
      return Response.json(responses, { headers: jsonHeaders });
    }

    const response = await handleMessage(ctx, body as JsonRpcRequest, env, props, allowedRead);
    if (response === null) return new Response(null, { status: 202, headers: cors });
    return Response.json(response, { headers: jsonHeaders });
  },
};
