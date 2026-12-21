import { Env } from "./env";
import { HttpError } from "./http";

export interface BookRow {
  id: string;
  title: string;
  price: number;
  storekit_id: string | null;
  is_published: boolean;
}

function base(env: Env): string {
  const u = env.SUPABASE_URL?.trim();
  if (!u) throw new HttpError(503, "not_configured", "Store is not configured");
  return u.startsWith("http") ? u.replace(/\/$/, "") : `https://${u.replace(/\/$/, "")}`;
}

function serviceKey(env: Env): string {
  if (!env.SUPABASE_SERVICE_KEY) throw new HttpError(503, "not_configured", "Store service key is not set");
  return env.SUPABASE_SERVICE_KEY;
}

function headers(key: string, extra: Record<string, string> = {}) {
  return { apikey: key, authorization: `Bearer ${key}`, ...extra };
}

export async function fetchBook(env: Env, id: string, f: typeof fetch = fetch): Promise<BookRow | null> {
  const key = env.SUPABASE_SERVICE_KEY || env.SUPABASE_PUBLISHABLE_KEY;
  if (!key) throw new HttpError(503, "not_configured", "Store is not configured");
  const res = await f(`${base(env)}/rest/v1/recipe_books?id=in.(${id.toLowerCase()},${id.toUpperCase()})&select=id,title,price,storekit_id,is_published`, {
    headers: headers(key),
  });
  if (!res.ok) throw new HttpError(502, "store_unavailable", "Store database error");
  const rows = (await res.json()) as BookRow[];
  return rows[0] ?? null;
}

/** Short-lived signed URL for an object; null if the object doesn't exist. */
export async function signedUrl(env: Env, bucket: string, path: string, expiresIn: number, f: typeof fetch = fetch): Promise<string | null> {
  const key = serviceKey(env);
  const res = await f(`${base(env)}/storage/v1/object/sign/${bucket}/${path}`, {
    method: "POST",
    headers: headers(key, { "content-type": "application/json" }),
    body: JSON.stringify({ expiresIn }),
  });
  if (res.status === 400 || res.status === 404) return null;
  if (!res.ok) throw new HttpError(502, "store_unavailable", "Storage error");
  const body = (await res.json()) as { signedURL?: string };
  if (!body.signedURL) return null;
  return `${base(env)}/storage/v1${body.signedURL.startsWith("/") ? "" : "/"}${body.signedURL}`;
}

export function publicUrl(env: Env, bucket: string, path: string): string {
  return `${base(env)}/storage/v1/object/public/${bucket}/${path}`;
}

export async function upload(env: Env, bucket: string, path: string, data: Uint8Array | string, contentType: string, f: typeof fetch = fetch) {
  const key = serviceKey(env);
  const res = await f(`${base(env)}/storage/v1/object/${bucket}/${path}`, {
    method: "POST",
    headers: headers(key, { "content-type": contentType, "x-upsert": "true" }),
    body: data,
  });
  if (!res.ok) throw new HttpError(502, "store_unavailable", `Upload failed (${res.status})`);
}

export async function insertBook(env: Env, row: Record<string, unknown>, f: typeof fetch = fetch): Promise<unknown> {
  const key = serviceKey(env);
  const res = await f(`${base(env)}/rest/v1/recipe_books`, {
    method: "POST",
    headers: headers(key, { "content-type": "application/json", prefer: "return=representation" }),
    body: JSON.stringify(row),
  });
  if (!res.ok) throw new HttpError(502, "store_unavailable", `Insert failed (${res.status})`);
  const rows = (await res.json()) as unknown[];
  return rows[0];
}

/** True if a public object exists (HEAD). */
export async function publicExists(url: string, f: typeof fetch = fetch): Promise<boolean> {
  const res = await f(url, { method: "HEAD" });
  return res.ok;
}
