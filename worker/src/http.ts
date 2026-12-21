export class HttpError extends Error {
  constructor(
    public status: number,
    public code: string,
    message?: string,
    public extra: Record<string, unknown> = {},
  ) {
    super(message ?? code);
  }
}

export function json(body: unknown, status = 200, headers: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store", ...headers },
  });
}

export function errorResponse(e: HttpError): Response {
  return json({ error: e.code, message: e.message, ...e.extra }, e.status);
}

export async function readBody(req: Request, maxBytes: number): Promise<Uint8Array> {
  const declared = Number(req.headers.get("content-length") ?? "0");
  if (declared > maxBytes) throw new HttpError(413, "payload_too_large", `Body over ${maxBytes} bytes`);
  if (!req.body) return new Uint8Array();
  const reader = req.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.length;
    if (total > maxBytes) {
      await reader.cancel();
      throw new HttpError(413, "payload_too_large", `Body over ${maxBytes} bytes`);
    }
    chunks.push(value);
  }
  const out = new Uint8Array(total);
  let o = 0;
  for (const c of chunks) {
    out.set(c, o);
    o += c.length;
  }
  return out;
}

export function parseJson(body: Uint8Array): any {
  try {
    const v = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(body));
    if (!v || typeof v !== "object" || Array.isArray(v)) throw new Error();
    return v;
  } catch {
    throw new HttpError(400, "invalid_json", "Body must be a JSON object");
  }
}

// --- validation helpers ---

export function str(v: unknown, field: string, opts: { max: number; min?: number; optional?: boolean }): string | undefined {
  if (v === undefined || v === null) {
    if (opts.optional) return undefined;
    throw new HttpError(400, "invalid_request", `${field} is required`);
  }
  if (typeof v !== "string") throw new HttpError(400, "invalid_request", `${field} must be a string`);
  if (v.length > opts.max) throw new HttpError(400, "invalid_request", `${field} is longer than ${opts.max}`);
  if (v.trim().length < (opts.min ?? 0)) throw new HttpError(400, "invalid_request", `${field} is empty`);
  return v;
}

export function strArray(v: unknown, field: string, maxItems: number, maxLen: number): string[] {
  if (v === undefined || v === null) return [];
  if (!Array.isArray(v)) throw new HttpError(400, "invalid_request", `${field} must be an array`);
  if (v.length > maxItems) throw new HttpError(400, "invalid_request", `${field} has more than ${maxItems} items`);
  return v.map((x, i) => str(x, `${field}[${i}]`, { max: maxLen })!);
}

export function num(v: unknown, field: string, opts: { min: number; max: number; optional?: boolean; int?: boolean }): number | undefined {
  if (v === undefined || v === null) {
    if (opts.optional) return undefined;
    throw new HttpError(400, "invalid_request", `${field} is required`);
  }
  if (typeof v !== "number" || !Number.isFinite(v) || v < opts.min || v > opts.max || (opts.int && !Number.isInteger(v)))
    throw new HttpError(400, "invalid_request", `${field} must be a number between ${opts.min} and ${opts.max}`);
  return v;
}

export const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
