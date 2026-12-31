/**
 * An in-memory stand-in for the slice of PostgREST that supabase-js sends, so
 * the demo runs the app's real queries against fixture rows. Unsupported
 * operators fail loudly instead of returning a wrong answer.
 */
export type Row = Record<string, any>;
export type Tables = Record<string, Row[]>;
export type Handler = (body: Row) => unknown;

export interface Relation { table: string; from: string; to: string; many: boolean }

export interface FakeProject {
  tables: Tables;
  rpc: Record<string, Handler>;
  functions: Record<string, Handler>;
  /** `table.embed` → how to join it. */
  relations: Record<string, Relation>;
  onInsert?: (table: string, row: Row) => Row;
  /** Called after any write, so the caller can persist. */
  onWrite?: () => void;
}

const json = (body: unknown, status = 200, headers: Record<string, string> = {}) =>
  new Response(body === undefined ? null : JSON.stringify(body), { status, headers: { 'content-type': 'application/json', ...headers } });

function splitTopLevel(text: string): string[] {
  const parts: string[] = [];
  let depth = 0;
  let quoted = false;
  let current = '';
  for (const char of text) {
    if (char === '"') quoted = !quoted;
    if (!quoted && char === '(') depth += 1;
    if (!quoted && char === ')') depth -= 1;
    if (char === ',' && depth === 0 && !quoted) {
      parts.push(current);
      current = '';
    } else current += char;
  }
  if (current) parts.push(current);
  return parts.map((part) => part.trim());
}

const unquote = (text: string) => text.replace(/^"(.*)"$/, '$1');

function compare(a: unknown, b: unknown): number {
  if (typeof a === 'number' && b !== '' && Number.isFinite(Number(b))) return a - Number(b);
  const [left, right] = [String(a), String(b)];
  const [leftTime, rightTime] = [left, right].map((text) => (/^\d{4}-\d{2}-\d{2}T/.test(text) ? Date.parse(text) : Number.NaN));
  if (Number.isFinite(leftTime) && Number.isFinite(rightTime)) return leftTime - rightTime;
  return left < right ? -1 : left > right ? 1 : 0;
}

export function matchesFilter(value: unknown, expression: string): boolean {
  if (expression.startsWith('not.')) return !matchesFilter(value, expression.slice(4));
  const dot = expression.indexOf('.');
  const [operator, operand] = [expression.slice(0, dot), expression.slice(dot + 1)];
  if (operator === 'is') return operand === 'null' ? value == null : String(value) === operand;
  if (operator === 'cs') {
    return Array.isArray(value) && splitTopLevel(operand.replace(/^\{|\}$/g, '')).every((item) => value.map(String).includes(unquote(item)));
  }
  // SQL: a comparison with NULL is never true.
  if (value == null) return false;
  if (operator === 'eq') return compare(value, operand) === 0;
  if (operator === 'neq') return compare(value, operand) !== 0;
  if (operator === 'gt') return compare(value, operand) > 0;
  if (operator === 'gte') return compare(value, operand) >= 0;
  if (operator === 'lt') return compare(value, operand) < 0;
  if (operator === 'lte') return compare(value, operand) <= 0;
  if (operator === 'in') return splitTopLevel(operand.slice(1, -1)).some((item) => compare(value, unquote(item)) === 0);
  if (operator === 'ilike' || operator === 'like') {
    const pattern = operand.replace(/[.*+?^${}()|[\]\\]/g, '\\$&').replace(/%/g, '.*');
    return new RegExp(`^${pattern}$`, operator === 'ilike' ? 'i' : '').test(String(value));
  }
  throw new Error(`Demo backend: unsupported filter "${operator}"`);
}

const RESERVED = new Set(['select', 'order', 'limit', 'offset', 'columns', 'on_conflict']);

function filterRows(rows: Row[], params: URLSearchParams): Row[] {
  let out = rows;
  params.forEach((expression, column) => {
    if (RESERVED.has(column)) return;
    if (column === 'or' || column === 'and') throw new Error(`Demo backend: unsupported filter "${column}"`);
    out = out.filter((row) => matchesFilter(row[column], expression));
  });
  return out;
}

function sortRows(rows: Row[], order: string | null): Row[] {
  if (!order) return rows;
  const keys = order.split(',').map((part) => {
    const [column, direction] = part.split('.');
    return { column, sign: direction === 'desc' ? -1 : 1 };
  });
  return [...rows].sort((a, b) => {
    for (const { column, sign } of keys) {
      const [left, right] = [a[column], b[column]];
      if (left == null && right == null) continue;
      if (left == null) return sign;
      if (right == null) return -sign;
      const result = compare(left, right);
      if (result) return result * sign;
    }
    return 0;
  });
}

function embed(project: FakeProject, table: string, row: Row, select: string | null): Row {
  const out = { ...row };
  splitTopLevel(select ?? '').forEach((part) => {
    const match = /^(?:(\w+):)?(\w+)(?:!\w+)?\(/.exec(part);
    if (!match) {
      const alias = /^(\w+):(\w+)$/.exec(part);
      if (alias) out[alias[1]] = row[alias[2]] ?? null;
      return;
    }
    const relation = project.relations[`${table}.${match[2]}`];
    if (!relation) throw new Error(`Demo backend: unknown relation ${table}.${match[2]}`);
    const related = (project.tables[relation.table] ?? []).filter((item) => item[relation.to] === row[relation.from]);
    out[match[1] ?? match[2]] = relation.many ? related : related[0] ?? null;
  });
  return out;
}

export async function handleSupabase(project: FakeProject, url: URL, method: string, headers: Headers, bodyText: string): Promise<Response> {
  const body = bodyText ? JSON.parse(bodyText) : {};
  const [, service, ...rest] = url.pathname.split('/');
  try {
    if (service === 'functions') {
      const name = rest[1];
      const handler = project.functions[name];
      return handler ? json(handler(body)) : json({ error: `"${name}" isn't part of the fixture demo` }, 501);
    }
    if (service !== 'rest') return json({ message: 'Sign-in is off in the fixture demo' }, 501);
    if (rest[1] === 'rpc') {
      const handler = project.rpc[rest[2]];
      return json(handler ? handler(body) : null);
    }

    const table = rest[1];
    const rows = (project.tables[table] ??= []);
    const select = url.searchParams.get('select');
    const wantsObject = (headers.get('accept') ?? '').includes('vnd.pgrst.object');
    const reply = (result: Row[], status = 200) => {
      const shaped = result.map((row) => embed(project, table, row, select));
      if (!wantsObject) return json(shaped, status, { 'content-range': `0-${Math.max(shaped.length - 1, 0)}/${shaped.length}` });
      return shaped.length === 1
        ? json(shaped[0], status)
        : json({ code: 'PGRST116', message: 'JSON object requested, multiple (or no) rows returned', details: `${shaped.length} rows`, hint: null }, 406);
    };
    const wantsRows = (headers.get('prefer') ?? '').includes('return=representation');

    if (method === 'GET' || method === 'HEAD') {
      const sorted = sortRows(filterRows(rows, url.searchParams), url.searchParams.get('order'));
      const offset = Number(url.searchParams.get('offset') ?? 0);
      const limit = url.searchParams.get('limit');
      return reply(sorted.slice(offset, limit === null ? undefined : offset + Number(limit)));
    }
    if (method === 'POST') {
      const added = (Array.isArray(body) ? body : [body]).map((row) => project.onInsert?.(table, row) ?? row);
      rows.push(...added);
      project.onWrite?.();
      return wantsRows ? reply(added, 201) : json(undefined, 201);
    }
    const targets = filterRows(rows, url.searchParams);
    if (method === 'PATCH') targets.forEach((row) => Object.assign(row, body));
    else if (method === 'DELETE') project.tables[table] = rows.filter((row) => !targets.includes(row));
    else return json({ message: `Unsupported method ${method}` }, 405);
    project.onWrite?.();
    return wantsRows ? reply(targets) : new Response(null, { status: 204 });
  } catch (error) {
    const known = error as { status?: number; code?: string; message?: string };
    // A fixture rule with its own status (duplicate name) is an answer, not a demo fault.
    if (!known.status) console.error('[app demo]', method, url.pathname, error);
    return json({ message: known.message ?? 'Demo backend error', code: known.code ?? 'DEMO' }, known.status ?? 400);
  }
}
