// Strongly consistent per-key state in a SQLite-backed Durable Object: one instance per device
// (assertion counter, monthly usage, per-minute rate limit), per IP window and per StoreKit transaction.
// Every method body is synchronous (sync KV API, no await), so each call is atomic.

import { DurableObject } from "cloudflare:workers";

export type QuotaKind = "recipe" | "receipt" | "recommend";
export type Usage = Record<QuotaKind, number>;

export interface DeviceState {
  counter: number;
  month: string;
  usage: Usage;
  rlMinute: number;
  rlCount: number;
  dcToken?: string;
  dcEnv?: "production" | "development";
}

export interface DeviceSeed {
  counter?: number;
  month?: string;
  usage?: Partial<Usage>;
}

export type BeginResult =
  | { ok: true; month: string; usage: Usage }
  | { ok: false; error: "counter_replay" | "rate_limited" };

export interface ReserveResult {
  ok: boolean;
  used: number;
  /** This reservation used up the last free unit, and the DeviceCheck token stored at registration. */
  exhaustedNow: boolean;
  dcToken?: string;
  dcEnv?: "production" | "development";
}

const zeroUsage = (): Usage => ({ recipe: 0, receipt: 0, recommend: 0 });
const TX_DEVICE_TTL_MS = 180 * 86400_000;

export class MealState extends DurableObject {
  private get kv() {
    return this.ctx.storage.kv;
  }

  private load(seed?: DeviceSeed): DeviceState {
    const s = this.kv.get<DeviceState>("device");
    if (s) return s;
    return {
      counter: seed?.counter ?? 0,
      month: seed?.month ?? "",
      usage: { ...zeroUsage(), ...(seed?.usage ?? {}) },
      rlMinute: 0,
      rlCount: 0,
    };
  }

  private roll(s: DeviceState, month: string) {
    if (s.month !== month) {
      s.month = month;
      s.usage = zeroUsage();
    }
  }

  /** Advances the App Attest counter (strictly increasing), resets the month, applies the per-minute limit. */
  begin(o: { counter?: number; seed?: DeviceSeed; month: string; nowMs: number; perMinute: number }): BeginResult {
    const s = this.load(o.seed);
    if (o.counter !== undefined) {
      if (!(o.counter > s.counter)) return { ok: false, error: "counter_replay" };
      s.counter = o.counter;
    }
    this.roll(s, o.month);
    const minute = Math.floor(o.nowMs / 60_000);
    if (s.rlMinute !== minute) {
      s.rlMinute = minute;
      s.rlCount = 0;
    }
    s.rlCount++;
    this.kv.put("device", s);
    if (s.rlCount > o.perMinute) return { ok: false, error: "rate_limited" };
    return { ok: true, month: s.month, usage: s.usage };
  }

  reserve(o: { kind: QuotaKind; quota: number; month: string; seed?: DeviceSeed }): ReserveResult {
    const s = this.load(o.seed);
    this.roll(s, o.month);
    const used = s.usage[o.kind] ?? 0;
    if (used >= o.quota) return { ok: false, used, exhaustedNow: false };
    s.usage[o.kind] = used + 1;
    this.kv.put("device", s);
    const exhaustedNow = used + 1 === o.quota;
    return { ok: true, used: used + 1, exhaustedNow, ...(exhaustedNow ? { dcToken: s.dcToken, dcEnv: s.dcEnv } : {}) };
  }

  release(o: { kind: QuotaKind; month: string }) {
    const s = this.kv.get<DeviceState>("device");
    if (!s || s.month !== o.month || !(s.usage[o.kind] > 0)) return;
    s.usage[o.kind]--;
    this.kv.put("device", s);
  }

  /** At registration: remember the DeviceCheck token and mark kinds already exhausted on this device this month. */
  registered(o: { month: string; seed?: DeviceSeed; exhausted: Partial<Usage>; dcToken?: string; dcEnv?: "production" | "development" }) {
    const s = this.load(o.seed);
    this.roll(s, o.month);
    for (const [k, quota] of Object.entries(o.exhausted) as [QuotaKind, number][]) s.usage[k] = Math.max(s.usage[k] ?? 0, quota);
    if (o.dcToken) {
      s.dcToken = o.dcToken;
      s.dcEnv = o.dcEnv;
    }
    this.kv.put("device", s);
  }

  /** Fixed-window counter (e.g. registrations per IP per day). Counts attempts, not successes. */
  hit(o: { window: string; limit: number }): boolean {
    const w = this.kv.get<{ window: string; count: number }>("window");
    const count = w?.window === o.window ? w.count + 1 : 1;
    this.kv.put("window", { window: o.window, count });
    return count <= o.limit;
  }

  /** Distinct devices per StoreKit original transaction; a device already listed is always allowed. */
  claim(o: { deviceId: string; cap: number; nowMs: number }): { ok: boolean; devices: number } {
    const all = this.kv.get<Record<string, number>>("devices") ?? {};
    for (const [id, seen] of Object.entries(all)) if (o.nowMs - seen > TX_DEVICE_TTL_MS) delete all[id];
    if (!(o.deviceId in all) && Object.keys(all).length >= o.cap) return { ok: false, devices: Object.keys(all).length };
    all[o.deviceId] = o.nowMs;
    this.kv.put("devices", all);
    return { ok: true, devices: Object.keys(all).length };
  }
}
