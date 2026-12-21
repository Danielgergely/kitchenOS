// Device identity (App Attest assertion or dev bypass), plan, quotas and rate limits.
// One KV record per device so each request costs at most one KV write.

import { AttestedKey, AttestError, verifyAssertion } from "./appattest";
import { Env } from "./env";
import { HttpError } from "./http";
import { verifyAppleJws } from "./jws";
import { b64decode, b64url, hex, monthKey, nextMonthStart, sha256, timingSafeEqualStr } from "./util";

export type QuotaKind = "recipe" | "receipt" | "recommend";
export type Plan = "free" | "plus";

export const LIMITS: Record<Plan, Record<QuotaKind, number>> = {
  free: { recipe: 5, receipt: 3, recommend: 30 },
  plus: { recipe: 300, receipt: 300, recommend: 300 },
};

export interface DeviceRecord {
  key?: AttestedKey; // absent for dev-bypass devices
  createdAt: string;
  month: string;
  usage: Record<QuotaKind, number>;
}

export interface DeviceContext {
  id: string;
  kvKey: string;
  record: DeviceRecord;
  dirty: boolean;
  plan: Plan;
  now: Date;
}

const CLOCK_SKEW_S = 300;

export const deviceKvKey = (keyIdB64: string) => `dev:${b64url(b64decode(keyIdB64))}`;

export function newRecord(now: Date): DeviceRecord {
  return { createdAt: now.toISOString(), month: monthKey(now), usage: { recipe: 0, receipt: 0, recommend: 0 } };
}

/** The exact string the app signs with App Attest for each request. */
export async function assertionClientData(method: string, path: string, timestamp: string, body: Uint8Array): Promise<string> {
  return `${method.toUpperCase()} ${path}\n${timestamp}\n${hex(await sha256(body))}`;
}

export async function authenticateDevice(req: Request, env: Env, path: string, body: Uint8Array, now = new Date()): Promise<DeviceContext> {
  const bypass = req.headers.get("x-dev-bypass");
  let ctx: DeviceContext;
  if (bypass !== null) {
    if (!env.DEV_BYPASS_TOKEN || !timingSafeEqualStr(bypass, env.DEV_BYPASS_TOKEN))
      throw new HttpError(401, "unauthorized", "Invalid dev bypass token");
    const name = (req.headers.get("x-dev-device") ?? "default").replace(/[^A-Za-z0-9_-]/g, "").slice(0, 40) || "default";
    const kvKey = `dev:bypass-${name}`;
    const record = (await env.KV.get<DeviceRecord>(kvKey, "json")) ?? newRecord(now);
    ctx = { id: `bypass-${name}`, kvKey, record, dirty: true, plan: "free", now };
  } else {
    const keyId = req.headers.get("x-device-key");
    const assertion = req.headers.get("x-assertion");
    const ts = req.headers.get("x-request-time");
    if (!keyId || !assertion || !ts) throw new HttpError(401, "unauthorized", "App Attest headers missing");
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
    try {
      const counter = await verifyAssertion(
        assertion,
        new TextEncoder().encode(await assertionClientData(req.method, path, ts, body)),
        record.key,
        env.APP_ID,
      );
      record.key.counter = counter;
    } catch (e) {
      throw new HttpError(401, "unauthorized", e instanceof AttestError ? `Assertion rejected: ${e.message}` : "Assertion rejected");
    }
    ctx = { id: kvKey.slice(4), kvKey, record, dirty: true, plan: "free", now };
  }

  if (env.DEVICE_LIMITER) {
    const { success } = await env.DEVICE_LIMITER.limit({ key: ctx.id });
    if (!success) {
      await saveDevice(env, ctx); // keep the advanced counter
      throw new HttpError(429, "rate_limited", "Too many requests, slow down", { retryAfter: 60 });
    }
  }
  if (ctx.record.month !== monthKey(now)) {
    ctx.record.month = monthKey(now);
    ctx.record.usage = { recipe: 0, receipt: 0, recommend: 0 };
  }
  ctx.plan = await planFor(req, env, now);
  return ctx;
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
    used: ctx.record.usage[kind] ?? 0,
    resetsAt: nextMonthStart(ctx.now),
  };
}

export function checkQuota(ctx: DeviceContext, kind: QuotaKind) {
  const s = quotaStatus(ctx, kind);
  if (s.used >= s.quota) throw new HttpError(429, "quota_exceeded", `Monthly ${kind} limit reached`, { kind, plan: ctx.plan, ...s });
}

export function chargeQuota(ctx: DeviceContext, kind: QuotaKind) {
  ctx.record.usage[kind] = (ctx.record.usage[kind] ?? 0) + 1;
  ctx.dirty = true;
}

export async function saveDevice(env: Env, ctx: DeviceContext) {
  if (!ctx.dirty) return;
  await env.KV.put(ctx.kvKey, JSON.stringify(ctx.record));
  ctx.dirty = false;
}
