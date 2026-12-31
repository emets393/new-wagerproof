import type { Env } from "./types";

// Background telemetry is separate from the caller's OAuth scope and tool execution.
// Never accept request bodies, tool arguments, results, grant IDs or tokens here.
export function reportUsage(ctx: ExecutionContext, env: Env, user: string,
  event: "AI Integration Connected" | "AI Tool Used",
  fields: { tool?: string; outcome?: string; latency_ms?: number } = {}) {
  if (!env.MIXPANEL_TOKEN) return;
  const userId = user.toLowerCase();
  const send = async () => {
    const response = await fetch("https://api.mixpanel.com/track?ip=0", {
      method: "POST", headers: { "content-type": "application/json" },
      body: JSON.stringify([{ event, properties: {
        ...fields, event_source: "server", surface: "mcp", environment: "production",
        token: env.MIXPANEL_TOKEN, distinct_id: userId, $user_id: userId,
        $insert_id: crypto.randomUUID(), time: Math.floor(Date.now() / 1000),
      } }]),
      signal: AbortSignal.timeout(3000),
    });
    if (!response.ok || (await response.text()).trim() !== "1") throw Error();
  };
  ctx.waitUntil(send().catch(() => console.warn("MCP usage reporting unavailable")));
}
