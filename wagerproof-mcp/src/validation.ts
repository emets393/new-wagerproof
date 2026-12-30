import type { Tool } from "@wagerproof/tool-core";

type Field = { type: string; enum?: string[] };

/** The registry uses flat objects of strings and numbers. Reject malformed
 * filters before a helper can coerce them to a broader, unfiltered read. */
export function validate(tool: Tool, raw: unknown): Record<string, unknown> {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) throw Error("Invalid arguments");
  const schema = tool.inputSchema as { required?: string[]; properties?: Record<string, Field> };
  const fields = schema.properties ?? {};
  const args: Record<string, unknown> = {};
  for (const [key, value] of Object.entries(raw)) {
    if (!Object.hasOwn(fields, key)) throw Error("Invalid field");
    const field = fields[key];
    if (typeof value !== field.type) throw Error("Invalid type");
    if (typeof value === "string") {
      const trimmed = value.trim();
      const v = field.enum ? trimmed.toLowerCase() : trimmed;
      if (!v || (field.enum && !field.enum.includes(v))) throw Error("Invalid value");
      if (key === "date" && (!/^\d{4}-\d{2}-\d{2}$/.test(v) || !Number.isFinite(Date.parse(v)) ||
          new Date(v).toISOString().slice(0, 10) !== v)) throw Error("Invalid date");
      args[key] = v;
    } else if (Number.isSafeInteger(value) && value >= 1 && value <= 100) {
      args[key] = value;
    } else throw Error("Invalid limit");
  }
  if (schema.required?.some(k => !Object.hasOwn(args, k))) throw Error("Invalid required field");
  return args;
}
