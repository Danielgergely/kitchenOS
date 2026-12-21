import { describe, expect, it, vi } from "vitest";
import { assertionClientData, LIMITS } from "../src/device";
import { handle, REGISTRATIONS_PER_IP_PER_DAY } from "../src/index";
import { MealState } from "../src/state";
import { ipKey, monthKey } from "../src/util";
import { buildAssertion, buildAttestation, geminiReply, req, signJws, storeKitChain, testEnv } from "./helpers";

const DEV = { "x-dev-bypass": "dev-token" };
const receiptBody = { lines: ["M-Bud Rahm 2.5dl 1.95"], locale: "de_CH" };
const items = { items: [{ name: "cream", amount: 2.5, unit: "dl", area: "fridge", keepsDays: 10, isFood: true, sourceLine: "x" }] };
// Gemini that really awaits, so parallel requests overlap.
const slowGemini = () =>
  vi.fn(async () => {
    await new Promise((r) => setTimeout(r, 5 + Math.random() * 10));
    return geminiReply(items);
  }) as unknown as typeof fetch;

type Env = ReturnType<typeof testEnv>;

async function register(env: Env, extra: Record<string, unknown> = {}, deps: { fetch?: typeof fetch; ip?: string } = {}) {
  const ch = await (await handle(req("/v1/attest/challenge", {}), env)).json();
  const a = await buildAttestation({ challenge: ch.challenge });
  const r = await handle(
    req("/v1/attest/register", { keyId: a.keyId, attestation: a.attestation, challenge: ch.challenge, ...extra }, deps.ip ? { "cf-connecting-ip": deps.ip } : {}),
    env, { fetch: deps.fetch ?? fetch, attestRoots: [a.root.der] },
  );
  expect(r.status).toBe(200);
  const signed = async (path: string, body: unknown, counter: number, method = "POST") => {
    const ts = String(Math.floor(Date.now() / 1000));
    const text = body === undefined ? "" : JSON.stringify(body);
    const cd = await assertionClientData(method, path, ts, new TextEncoder().encode(text));
    return req(path, body === undefined ? undefined : text, {
      "x-device-key": a.keyId, "x-request-time": ts, "x-assertion": await buildAssertion(a.credKeys, cd, counter),
    }, method);
  };
  return { ...a, signed };
}

describe("atomic per-device state", () => {
  it("N parallel requests: exactly the quota succeeds", async () => {
    const env = testEnv();
    const f = slowGemini();
    const rs = await Promise.all(Array.from({ length: 12 }, () => handle(req("/v1/receipt/parse", receiptBody, DEV), env, { fetch: f })));
    const statuses = rs.map((r) => r.status);
    expect(statuses.filter((s) => s === 200)).toHaveLength(LIMITS.free.receipt);
    expect(statuses.filter((s) => s === 429)).toHaveLength(12 - LIMITS.free.receipt);
    expect(f).toHaveBeenCalledTimes(LIMITS.free.receipt);
    expect((await (await handle(req("/v1/quota", undefined, DEV, "GET"), env)).json()).receipt.used).toBe(3);
  });

  it("parallel failures release their reservations", async () => {
    const env = testEnv();
    const down = vi.fn(async () => new Response("down", { status: 500 })) as any;
    await Promise.all(Array.from({ length: 3 }, () => handle(req("/v1/receipt/parse", receiptBody, DEV), env, { fetch: down })));
    expect((await (await handle(req("/v1/quota", undefined, DEV, "GET"), env)).json()).receipt.used).toBe(0);
  });

  it("assertion counter only moves forward, also under concurrency", async () => {
    const env = testEnv();
    const d = await register(env);
    const f = slowGemini();
    expect((await handle(await d.signed("/v1/receipt/parse", receiptBody, 5), env, { fetch: f })).status).toBe(200);
    expect((await handle(await d.signed("/v1/receipt/parse", receiptBody, 3), env, { fetch: f })).status).toBe(401);
    expect((await handle(await d.signed("/v1/receipt/parse", receiptBody, 5), env, { fetch: f })).status).toBe(401);
    // Same counter fired twice in parallel: one wins.
    const twins = await Promise.all([1, 2].map(async () => handle(await d.signed("/v1/quota", undefined, 9, "GET"), env)));
    expect(twins.map((r) => r.status).sort()).toEqual([200, 401]);
    expect((await handle(await d.signed("/v1/quota", undefined, 10, "GET"), env)).status).toBe(200);
  });

  it("seeds counter and usage from the legacy KV record on first access", async () => {
    const env = testEnv();
    const d = await register(env);
    const kvKey = [...env.KV.data.keys()].find((k) => k.startsWith("dev:"))!;
    const rec = JSON.parse(env.KV.data.get(kvKey)!);
    env.KV.data.set(kvKey, JSON.stringify({ ...rec, key: { ...rec.key, counter: 10 }, month: monthKey(new Date()), usage: { recipe: 0, receipt: 3, recommend: 0 } }));
    expect((await handle(await d.signed("/v1/receipt/parse", receiptBody, 7), env, { fetch: slowGemini() })).status).toBe(401);
    const r = await handle(await d.signed("/v1/receipt/parse", receiptBody, 11), env, { fetch: slowGemini() });
    expect(r.status).toBe(429);
    expect((await r.json()).error).toBe("quota_exceeded");
  });

  it("per-minute device limit", async () => {
    const env = testEnv();
    const statuses = [];
    const now = () => new Date("2026-12-21T10:00:05Z");
    for (let i = 0; i < 21; i++) statuses.push((await handle(req("/v1/quota", undefined, DEV, "GET"), env, { fetch, now })).status);
    expect(statuses.slice(0, 20).every((s) => s === 200)).toBe(true);
    expect(statuses[20]).toBe(429);
  });
});

describe("early rejection and IP limits", () => {
  const trackedBody = () => {
    const state = { pulled: false };
    const body = new ReadableStream({ pull(c) { state.pulled = true; c.enqueue(new Uint8Array(1000)); c.close(); } }, { highWaterMark: 0 });
    return { state, body };
  };
  const streamReq = (headers: Record<string, string>, body: ReadableStream) =>
    new Request("https://api.test/v1/recipe/extract", { method: "POST", headers, body, duplex: "half" } as any);

  it("rejects missing headers, bad bypass and unknown keys before reading the body", async () => {
    for (const headers of [
      {},
      { "x-dev-bypass": "wrong" },
      { "x-device-key": "AAAA", "x-assertion": "AAAA", "x-request-time": String(Math.floor(Date.now() / 1000)) },
      { "x-device-key": "AAAA", "x-assertion": "AAAA", "x-request-time": "1000000000" },
    ]) {
      const t = trackedBody();
      const r = await handle(streamReq(headers, t.body), testEnv());
      expect(r.status).toBe(401);
      expect(t.state.pulled).toBe(false);
    }
    // Control: with a valid bypass the body is read.
    const t = trackedBody();
    await handle(streamReq(DEV, t.body), testEnv());
    expect(t.state.pulled).toBe(true);
  });

  it("rejects an oversized declared body with 413", async () => {
    const r = await handle(new Request("https://api.test/v1/receipt/parse", { method: "POST", headers: { ...DEV, "content-length": "200000" }, body: "x" }), testEnv());
    expect(r.status).toBe(413);
  });

  it("limits registrations per IP per day, counting failed attempts", async () => {
    const env = testEnv();
    const bad = { keyId: "AAAA", attestation: "AAAA", challenge: "x".repeat(43) };
    for (let i = 0; i < REGISTRATIONS_PER_IP_PER_DAY; i++)
      expect((await handle(req("/v1/attest/register", bad, { "cf-connecting-ip": "203.0.113.9" }), env)).status).toBe(401);
    expect((await handle(req("/v1/attest/register", bad, { "cf-connecting-ip": "203.0.113.9" }), env)).status).toBe(429);
    expect((await handle(req("/v1/attest/register", bad, { "cf-connecting-ip": "203.0.113.10" }), env)).status).toBe(401);
    // IPv6 is limited per /64.
    const e2 = testEnv();
    for (let i = 0; i < REGISTRATIONS_PER_IP_PER_DAY; i++)
      await handle(req("/v1/attest/register", bad, { "cf-connecting-ip": `2001:db8:1:2::${i + 1}` }), e2);
    expect((await handle(req("/v1/attest/register", bad, { "cf-connecting-ip": "2001:db8:1:2:ffff::1" }), e2)).status).toBe(429);
  });

  it("device routes use the per-IP limiter keyed by /64", async () => {
    const keys: string[] = [];
    const env = testEnv({ DEVICE_IP_LIMITER: { limit: async ({ key }) => (keys.push(key), { success: keys.length < 2 }) } });
    expect((await handle(req("/v1/quota", undefined, { ...DEV, "cf-connecting-ip": "2001:db8::5" }, "GET"), env)).status).toBe(200);
    expect((await handle(req("/v1/receipt/parse", receiptBody, { "cf-connecting-ip": "2001:db8::6" }), env)).status).toBe(429);
    expect(keys).toEqual(["2001:db8:0:0::/64", "2001:db8:0:0::/64"]);
  });

  it("ipKey", () => {
    expect(ipKey("198.51.100.7")).toBe("198.51.100.7");
    expect(ipKey("2001:0db8:0001:0002:0003:0004:0005:0006")).toBe("2001:db8:1:2::/64");
    expect(ipKey("::1")).toBe("0:0:0:0::/64");
    expect(ipKey(null)).toBe("unknown");
  });
});

describe("dev bypass pinning", () => {
  it("every X-Dev-Device name shares one device and quota", async () => {
    const env = testEnv();
    for (let i = 0; i < 3; i++)
      expect((await handle(req("/v1/receipt/parse", receiptBody, { ...DEV, "x-dev-device": `farm${i}` }), env, { fetch: slowGemini() })).status).toBe(200);
    expect((await handle(req("/v1/receipt/parse", receiptBody, { ...DEV, "x-dev-device": "farm9" }), env, { fetch: slowGemini() })).status).toBe(429);
    expect([...env.STATE.instances.keys()]).toEqual(["dev:dev-bypass"]);
  });
});

describe("one StoreKit transaction, limited devices", () => {
  const ID = "0b7f5a52-8a4f-4c3a-9a43-5b0f6b1a2c3d";
  const paid = { id: ID, title: "Italian", price: 4, storekit_id: "book.italian", is_published: true };
  const supabase = vi.fn(async (url: string) => {
    if (url.includes("/rest/v1/recipe_books")) return new Response(JSON.stringify([paid]));
    if (url.includes("/object/sign/store_books/")) return new Response(JSON.stringify({ signedURL: "/object/sign/store_books/x?token=t" }));
    return new Response("{}", { status: 400 });
  }) as any;

  it("Sandbox: 3 devices, repeats from a known device stay allowed", async () => {
    const env = testEnv({ SUPABASE_SERVICE_KEY: "svc" });
    const chain = await storeKitChain();
    const jws = await signJws({ bundleId: "com.danielgergely.KitchenOS", productId: "book.italian", transactionId: "t2", originalTransactionId: "o1", environment: "Sandbox", signedDate: Date.now() }, chain);
    const devices = await Promise.all([0, 1, 2, 3].map(() => register(env)));
    const dl = async (d: Awaited<ReturnType<typeof register>>, c: number) =>
      (await handle(await d.signed("/v1/store/download", { bookId: ID, signedTransaction: jws }, c), env, { fetch: supabase, jwsRoots: [chain.root.der] }));
    for (const d of devices.slice(0, 3)) expect((await dl(d, 1)).status).toBe(200);
    const fourth = await dl(devices[3], 1);
    expect(fourth.status).toBe(403);
    expect((await fourth.json()).error).toBe("purchase_device_limit");
    expect((await dl(devices[0], 2)).status).toBe(200);
  });

  it("Production cap is 10 and stale devices age out", () => {
    const data = new Map<string, unknown>();
    const s = new MealState({ storage: { kv: { get: (k: string) => data.get(k), put: (k: string, v: unknown) => data.set(k, v) } } } as any, {} as any);
    const t0 = Date.parse("2026-01-01");
    for (let i = 0; i < 10; i++) expect(s.claim({ deviceId: `d${i}`, cap: 10, nowMs: t0 }).ok).toBe(true);
    expect(s.claim({ deviceId: "d10", cap: 10, nowMs: t0 }).ok).toBe(false);
    expect(s.claim({ deviceId: "d3", cap: 10, nowMs: t0 }).ok).toBe(true);
    expect(s.claim({ deviceId: "d10", cap: 10, nowMs: t0 + 181 * 86400_000 }).ok).toBe(true);
  });
});

describe("DeviceCheck", () => {
  async function dcEnv() {
    const k = (await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"])) as CryptoKeyPair;
    const pkcs8 = Buffer.from(await crypto.subtle.exportKey("pkcs8", k.privateKey)).toString("base64");
    const pem = `-----BEGIN PRIVATE KEY-----\n${pkcs8.match(/.{1,64}/g)!.join("\n")}\n-----END PRIVATE KEY-----`;
    return { env: testEnv({ DEVICECHECK_KEY_ID: "KEY123", DEVICECHECK_PRIVATE_KEY: pem, APPLE_TEAM_ID: "TEAM" }), pub: k.publicKey };
  }
  const apple = (bits: string, calls: { url: string; body: any; auth: string }[]) =>
    vi.fn(async (url: string, init: any) => {
      if (url.includes("devicecheck.apple.com")) {
        calls.push({ url, body: JSON.parse(init.body), auth: init.headers.authorization });
        return new Response(url.endsWith("query_two_bits") ? bits : "", { status: 200 });
      }
      await new Promise((r) => setTimeout(r, 2));
      return geminiReply(items);
    }) as any;
  const month = monthKey(new Date());

  it("a reinstall on a device that used up its free scans this month starts exhausted", async () => {
    const { env, pub } = await dcEnv();
    const calls: any[] = [];
    const f = apple(JSON.stringify({ bit0: false, bit1: true, last_update_time: month }), calls);
    const d = await register(env, { deviceCheckToken: "dGVzdA==" }, { fetch: f });
    expect(calls[0].url).toBe("https://api.devicecheck.apple.com/v1/query_two_bits");
    expect(calls[0].body.device_token).toBe("dGVzdA==");
    const [h, p, sig] = calls[0].auth.slice(7).split(".");
    expect(JSON.parse(Buffer.from(h, "base64url").toString())).toEqual({ alg: "ES256", kid: "KEY123" });
    expect(JSON.parse(Buffer.from(p, "base64url").toString()).iss).toBe("TEAM");
    expect(await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, pub, Buffer.from(sig, "base64url"), new TextEncoder().encode(`${h}.${p}`))).toBe(true);
    const q = await (await handle(await d.signed("/v1/quota", undefined, 1, "GET"), env)).json();
    expect(q.receipt.used).toBe(3);
    expect(q.recipe.used).toBe(0);
  });

  it("bits from an older month or never set don't seed; using up the quota sets the bit", async () => {
    const { env } = await dcEnv();
    for (const bits of [JSON.stringify({ bit0: true, bit1: true, last_update_time: "2020-01" }), "Bit State Not Found"]) {
      const calls: any[] = [];
      const f = apple(bits, calls);
      const d = await register(env, { deviceCheckToken: "dGVzdA==" }, { fetch: f });
      for (let i = 1; i <= 3; i++) expect((await handle(await d.signed("/v1/receipt/parse", receiptBody, i), env, { fetch: f })).status).toBe(200);
      const update = calls.find((c) => c.url.endsWith("update_two_bits"));
      expect(update.body).toMatchObject({ device_token: "dGVzdA==", bit1: true, bit0: false });
    }
  });

  it("marks only after success, preferring a fresh X-DeviceCheck-Token", async () => {
    const { env } = await dcEnv();
    const calls: any[] = [];
    const ok = apple("Bit State Not Found", calls);
    const d = await register(env, { deviceCheckToken: "b2xk" }, { fetch: ok });
    for (let i = 1; i <= 2; i++) expect((await handle(await d.signed("/v1/receipt/parse", receiptBody, i), env, { fetch: ok })).status).toBe(200);
    // Third (last free) scan fails upstream: released, nothing marked.
    const down = vi.fn(async (url: string, init: any) =>
      url.includes("devicecheck") ? (calls.push({ url, body: JSON.parse(init.body) }), new Response("Bit State Not Found")) : new Response("x", { status: 500 })) as any;
    expect((await handle(await d.signed("/v1/receipt/parse", receiptBody, 3), env, { fetch: down })).status).toBe(502);
    expect(calls.filter((c) => c.url.endsWith("update_two_bits"))).toHaveLength(0);
    const r = await d.signed("/v1/receipt/parse", receiptBody, 4);
    r.headers.set("x-devicecheck-token", "ZnJlc2g=");
    expect((await handle(r, env, { fetch: ok })).status).toBe(200);
    const update = calls.find((c) => c.url.endsWith("update_two_bits"));
    expect(update.body).toMatchObject({ device_token: "ZnJlc2g=", bit1: true });
  });

  it("is skipped silently without the secrets, and Apple errors fail open", async () => {
    const calls: any[] = [];
    const env = testEnv();
    await register(env, { deviceCheckToken: "dGVzdA==" }, { fetch: apple("{}", calls) });
    expect(calls).toHaveLength(0);
    const { env: e2 } = await dcEnv();
    const boom = vi.fn(async () => new Response("Server Error", { status: 500 })) as any;
    const d = await register(e2, { deviceCheckToken: "dGVzdA==" }, { fetch: boom });
    expect((await (await handle(await d.signed("/v1/quota", undefined, 1, "GET"), e2)).json()).receipt.used).toBe(0);
  });
});
