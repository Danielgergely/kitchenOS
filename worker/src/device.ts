// Device identity (App Attest assertion or dev bypass), plan and quotas.
// Attested public keys live in KV; counter, usage and rate limit in the MealState Durable Object.

import { AttestedKey, AttestError, verifyAssertion } from "./appattest";
import { markExhausted } from "./devicecheck";
import { Env } from "./env";
import type { DeviceSeed, MealState, QuotaKind, Usage } from "./state";
import { HttpError } from "./http";
import { verifyAppleJws } from "./jws";
import { b64decode, b64url, hex, monthKey, nextMonthStart, sha256, timingSafeEqualStr } from "./util";

export type { QuotaKind } from "./state";
export type Plan = "free" | "plus";

export const LIMITS: Record<Plan, Record<QuotaKind, number>> = {
  free: { recipe: 5, receipt: 3, recommend: 30 },
  plus: { recipe: 300, receipt: 300, recommend: 300 },
};

export const PER_MINUTE = 20;
export const BYPASS_DEVICE_ID = "dev-bypass";

/** KV record per attested key. Usage/counter here are legacy: only read once to seed the Durable Object. */
export interface DeviceRecord {
  key?: AttestedKey;
  createdAt: string;
  month?: string;
  usage?: Record<QuotaKind, number>;
}

export interface DeviceContext {
  id: string;
  stub: DurableObjectStub<MealState>;
  month: string;
  usage: Usage;
  plan: Plan;
  now: Date;
  env: Env;
  fetch: typeof fetch;
  keyEnv?: "production" | "development";
  reserved?: QuotaKind;
  /** Set when this request used the last free unit: mark DeviceCheck once it succeeds. */
  exhausted?: { bit: "bit0" | "bit1"; token?: string; dcEnv?: "production" | "development" };
  dcToken?: string; // optional fresh X-DeviceCheck-Token from the app
}

export type PreAuth =
  | { kind: "bypass" }
  | { kind: "attest"; keyId: string; assertion: string; ts: string; kvKey: string; record: DeviceRecord & { key: AttestedKey } };

const CLOCK_SKEW_S = 300;

export const deviceKvKey = (keyIdB64: string) => `dev:${b64url(b64decode(keyIdB64))}`;
export const deviceStub = (env: Env, deviceId: string) => env.STATE.get(env.STATE.idFromName(`dev:${deviceId}`));
export const seedFrom = (r: DeviceRecord | null | undefined): DeviceSeed | undefined =>
  r ? { counter: r.key?.counter, month: r.month, usage: r.usage } : undefined;

export function newRecord(now: Date): DeviceRecord {
  return { createdAt: now.toISOString() };
}

/** The exact string the app signs with App Attest for each request. */
export async function assertionClientData(method: string, path: string, timestamp: string, body: Uint8Array): Promise<string> {
  return `${method.toUpperCase()} ${path}\n${timestamp}\n${hex(await sha256(body))}`;
}

/** Everything that can be checked before the body is read: headers, time window, bypass token, known key. */
export async function preAuthenticate(req: Request, env: Env, now: Date): Promise<PreAuth> {
  const bypass = req.headers.get("x-dev-bypass");
  if (bypass !== null) {
    if (!env.DEV_BYPASS_TOKEN || !timingSafeEqualStr(bypass, env.DEV_BYPASS_TOKEN))
      throw new HttpError(401, "unauthorized", "Invalid dev bypass token");
    return { kind: "bypass" };
  }
  const keyId = req.headers.get("x-device-key");
  const assertion = req.headers.get("x-assertion");
  const ts = req.headers.get("x-request-time");
  if (!keyId || !assertion || !ts) throw new HttpError(401, "unauthorized", "App Attest headers missing");
  if (keyId.length > 100 || assertion.length > 4000) throw new HttpError(401, "unauthorized", "Bad App Attest headers");
  if (!/^\d{9,11}$/.test(ts) || Math.abs(Number(ts) - now.getTime() / 1000) > CLOCK_SKEW_S)
    throw new HttpError(401, "unauthorized", "Request time outside the allowed window");
  let kvKey: string;
  try {
    kvKey = deviceKvKey(keyId);
  } catch {
    throw new HttpError(401, "unauthorized", "Bad device key");
  }
  const record = await env.KV.get<DeviceRecord>(kvKey, "json");
  if (!record?.key) throw new HttpError(401, "unknown_device", "Device is not registered; attest first");
  return { kind: "attest", keyId, assertion, ts, kvKey, record: record as DeviceRecord & { key: AttestedKey } };
}

export async function authenticateDevice(
  req: Request, env: Env, path: string, body: Uint8Array, pre: PreAuth, now: Date, fetcher: typeof fetch,
): Promise<DeviceContext> {
  let id: string;
  let counter: number | undefined;
  let seed: DeviceSeed | undefined;
  let keyEnv: "production" | "development" | undefined;
  if (pre.kind === "bypass") {
    id = BYPASS_DEVICE_ID;
  } else {
    try {
      counter = await verifyAssertion(
        pre.assertion,
        new TextEncoder().encode(await assertionClientData(req.method, path, pre.ts, body)),
        pre.record.key,
        env.APP_ID,
      );
    } catch (e) {
      throw new HttpError(401, "unauthorized", e instanceof AttestError ? `Assertion rejected: ${e.message}` : "Assertion rejected");
    }
    id = pre.kvKey.slice(4);
    seed = seedFrom(pre.record);
    keyEnv = pre.record.key.env;
  }
  const stub = deviceStub(env, id);
  const r = await stub.begin({ counter, seed, month: monthKey(now), nowMs: now.getTime(), perMinute: PER_MINUTE });
  if (!r.ok) {
    if (r.error === "counter_replay") throw new HttpError(401, "unauthorized", "Assertion rejected: counter replay");
    throw new HttpError(429, "rate_limited", "Too many requests, slow down", { retryAfter: 60 });
  }
  const plan = await planFor(req, env, now);
  const dcToken = req.headers.get("x-devicecheck-token") ?? undefined;
  return {
    id, stub, month: r.month, usage: r.usage, plan, now, env, fetch: fetcher, keyEnv,
    dcToken: dcToken && dcToken.length <= 10_000 && /^[A-Za-z0-9+/=]+$/.test(dcToken) ? dcToken : undefined,
  };
}

/** Plus = a verified, unexpired, unrevoked subscription JWS from the configured group. */
export async function planFor(req: Request, env: Env, now: Date): Promise<Plan> {
  const jws = req.headers.get("x-subscription");
  const group = env.PLUS_SUBSCRIPTION_GROUP_ID?.trim();
  if (!jws || !group || group === "placeholder") return "free";
  try {
    const p = await verifyAppleJws(jws, { now });
    if (p.bundleId !== env.BUNDLE_ID) return "free";
    if (p.subscriptionGroupIdentifier !== group) return "free";
    if (p.revocationDate) return "free";
    if (typeof p.expiresDate !== "number" || p.expiresDate < now.getTime()) return "free";
    return "plus";
  } catch {
    return "free";
  }
}

export function quotaStatus(ctx: DeviceContext, kind: QuotaKind) {
  return {
    quota: LIMITS[ctx.plan][kind],
    used: ctx.usage[kind] ?? 0,
    resetsAt: nextMonthStart(ctx.now),
  };
}

/** Atomically takes one unit of quota before the AI call; released again if the request fails. */
export async function reserveQuota(ctx: DeviceContext, kind: QuotaKind) {
  const quota = LIMITS[ctx.plan][kind];
  const r = await ctx.stub.reserve({ kind, quota, month: ctx.month });
  ctx.usage[kind] = r.used;
  if (!r.ok) throw new HttpError(429, "quota_exceeded", `Monthly ${kind} limit reached`, { kind, plan: ctx.plan, ...quotaStatus(ctx, kind) });
  ctx.reserved = kind;
  if (r.exhaustedNow && ctx.plan === "free" && kind !== "recommend")
    ctx.exhausted = { bit: kind === "recipe" ? "bit0" : "bit1", token: r.dcToken, dcEnv: r.dcEnv };
}

/** The request succeeded: keep the reserved unit. */
export function chargeQuota(ctx: DeviceContext, _kind: QuotaKind) {
  ctx.reserved = undefined;
}

/** After a successful request that used the last free unit: set the DeviceCheck bit (fresh header token first). */
export async function markDeviceCheck(ctx: DeviceContext) {
  const e = ctx.exhausted;
  ctx.exhausted = undefined;
  const token = ctx.dcToken ?? e?.token;
  if (!e || !token) return;
  await markExhausted(ctx.env, token, ctx.keyEnv ?? e.dcEnv ?? "production", e.bit, ctx.month, ctx.fetch, ctx.now);
}

export async function releaseReservation(ctx: DeviceContext) {
  const kind = ctx.reserved;
  if (!kind) return;
  ctx.reserved = undefined;
  ctx.usage[kind] = Math.max(0, (ctx.usage[kind] ?? 0) - 1);
  await ctx.stub.release({ kind, month: ctx.month });
}
