// Apple DeviceCheck two bits, so a reinstall (new App Attest key) doesn't reset the free quota.
// bit0 = free recipe imports used up, bit1 = free receipt scans used up, both for last_update_time (YYYY-MM).
// Optional: without DEVICECHECK_KEY_ID / DEVICECHECK_PRIVATE_KEY / APPLE_TEAM_ID everything here is skipped.
// Fails open: any Apple error just means no seeding / no marking.

import { Env } from "./env";
import { b64decode, b64url } from "./util";

export type DcEnv = "production" | "development";
export interface Bits {
  bit0: boolean;
  bit1: boolean;
  month?: string; // last_update_time
}

const host = (env: DcEnv) => (env === "development" ? "https://api.development.devicecheck.apple.com" : "https://api.devicecheck.apple.com");

export const deviceCheckEnabled = (env: Env) => !!(env.DEVICECHECK_KEY_ID && env.DEVICECHECK_PRIVATE_KEY && env.APPLE_TEAM_ID);

async function jwt(env: Env, now: Date): Promise<string> {
  const pem = env.DEVICECHECK_PRIVATE_KEY!.replace(/-----[^-]+-----/g, "").replace(/\s+/g, "");
  const key = await crypto.subtle.importKey("pkcs8", b64decode(pem), { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  const enc = (o: object) => b64url(new TextEncoder().encode(JSON.stringify(o)));
  const input = `${enc({ alg: "ES256", kid: env.DEVICECHECK_KEY_ID })}.${enc({ iss: env.APPLE_TEAM_ID, iat: Math.floor(now.getTime() / 1000) })}`;
  const sig = new Uint8Array(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, new TextEncoder().encode(input)));
  return `${input}.${b64url(sig)}`;
}

async function call(env: Env, dcEnv: DcEnv, path: string, body: object, fetcher: typeof fetch, now: Date): Promise<Response> {
  return fetcher(`${host(dcEnv)}/v1/${path}`, {
    method: "POST",
    headers: { authorization: `Bearer ${await jwt(env, now)}`, "content-type": "application/json" },
    body: JSON.stringify({ transaction_id: crypto.randomUUID(), timestamp: now.getTime(), ...body }),
    signal: AbortSignal.timeout(5000),
  });
}

/** null = unknown (disabled or Apple error). Never-set bits ("Bit State Not Found") are both false. */
export async function queryBits(env: Env, token: string, dcEnv: DcEnv, fetcher: typeof fetch, now: Date): Promise<Bits | null> {
  if (!deviceCheckEnabled(env)) return null;
  try {
    const r = await call(env, dcEnv, "query_two_bits", { device_token: token }, fetcher, now);
    if (r.status !== 200) return null;
    const text = await r.text();
    if (!text.trim().startsWith("{")) return { bit0: false, bit1: false };
    const j = JSON.parse(text);
    return { bit0: j.bit0 === true, bit1: j.bit1 === true, month: typeof j.last_update_time === "string" ? j.last_update_time : undefined };
  } catch {
    console.error(JSON.stringify({ evt: "devicecheck_failed", op: "query" }));
    return null;
  }
}

/** Sets one bit for this month; clears the other when the stored bits are from an older month. */
export async function markExhausted(env: Env, token: string, dcEnv: DcEnv, bit: "bit0" | "bit1", month: string, fetcher: typeof fetch, now: Date) {
  if (!deviceCheckEnabled(env)) return;
  const cur = await queryBits(env, token, dcEnv, fetcher, now);
  if (!cur) return;
  const other = bit === "bit0" ? "bit1" : "bit0";
  const update = { [bit]: true, [other]: cur.month === month ? cur[other] : false };
  try {
    const r = await call(env, dcEnv, "update_two_bits", { device_token: token, ...update }, fetcher, now);
    if (r.status !== 200) console.error(JSON.stringify({ evt: "devicecheck_failed", op: "update", status: r.status }));
  } catch {
    console.error(JSON.stringify({ evt: "devicecheck_failed", op: "update" }));
  }
}
