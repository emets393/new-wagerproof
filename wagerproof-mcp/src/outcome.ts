import type { Env } from "./types";

export const release = "audit-2";
const encode = new TextEncoder();

// Domain-separated keyed pseudonyms. Never fall back to a raw identifier.
export async function accountTag(env: Env, id: string): Promise<string | undefined> {
  if (!env.TOKEN_ENC_KEY || !id) return;
  try {
    const key = await crypto.subtle.importKey("raw", Uint8Array.from(atob(env.TOKEN_ENC_KEY), c => c.charCodeAt(0)),
      { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
    const bytes = await crypto.subtle.sign("HMAC", key, encode.encode("mcp-account-v1:" + id));
    return Array.from(new Uint8Array(bytes).slice(0, 16), b => b.toString(16).padStart(2, "0")).join("");
  } catch { return undefined; }
}

export const messages = {
  schema: "Table or column unavailable. Check get_sports_schema for current names and revise only the requested analysis.",
  expression: "Check SQL syntax, types and functions. Use one read-only SELECT.",
  unknown: "Unknown tool. Refresh the connector tool list.",
  invalid: "Check the tool's required fields, allowed values and YYYY-MM-DD dates.",
  reconnect: "Reconnect WagerProof in connector settings with the original account, then retry only this request.",
  forbidden: "Access denied. Check the account's read permissions before retrying.",
  limited: "Query budget reached. Wait for the limit to reset before retrying.",
  timeout: "The data service timed out. Try a narrower request later.",
  upstream: "The data service failed. Please retry later.",
  setup: "The connector administrator must configure the sports database credentials.",
  exception: "The connector could not complete this request.",
};
export type Outcome = keyof typeof messages | "ok" | "empty" | "partial";
export function classify(error: unknown): keyof typeof messages {
  const m = error instanceof Error ? error.message : "";
  if (m === "SQL schema mismatch") return "schema";
  if (m === "SQL expression invalid") return "expression";
  if (m === "Missing read scope" || m === "Identity mismatch" || /JWT expired/i.test(m)) return "reconnect";
  if (error instanceof Error && error.name === "TimeoutError") return "timeout";
  if (/^No refresh token|^Supabase token refresh failed: (400|401|403)\b/.test(m)) return "reconnect";
  if (/^Invalid |^date must|^sport must|^sql is required/.test(m)) return "invalid";
  if (/not configured/i.test(m)) return "setup";
  if (/query budget|rate limit|quota exceeded|query limit|queries per|failed: 429|hourly limit|daily limit|too many requests/i.test(m)) return "limited";
  if (/timeout|timed out/i.test(m)) return "timeout";
  if (/permission denied|row.level security/i.test(m)) return "forbidden";
  if (/failed:/i.test(m)) return "upstream";
  return "exception";
}
