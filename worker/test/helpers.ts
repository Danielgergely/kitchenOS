import { createSign } from "node:crypto";
// Test-only X.509 / JWS / App Attest builders using WebCrypto, so tests run on generated certs.
import { encodeCbor } from "../src/cbor";
import { Env } from "../src/env";
import { MealState } from "../src/state";
import { b64encode, b64url, concat, sha256 } from "../src/util";

// --- DER encoding ---
function len(n: number): number[] {
  if (n < 128) return [n];
  const b: number[] = [];
  while (n > 0) {
    b.unshift(n & 255);
    n >>= 8;
  }
  return [0x80 | b.length, ...b];
}
export const tlv = (tag: number, ...c: Uint8Array[]) => {
  const body = concat(...c);
  return concat(new Uint8Array([tag, ...len(body.length)]), body);
};
export const seq = (...c: Uint8Array[]) => tlv(0x30, ...c);
export const ctx = (n: number, ...c: Uint8Array[]) => tlv(0xa0 | n, ...c);
export const octet = (b: Uint8Array) => tlv(0x04, b);
export function int(b: Uint8Array | number): Uint8Array {
  let v = typeof b === "number" ? new Uint8Array([b]) : b;
  let i = 0;
  while (i < v.length - 1 && v[i] === 0 && !(v[i + 1] & 0x80)) i++;
  v = v.subarray(i);
  if (v[0] & 0x80) v = concat(new Uint8Array([0]), v);
  return tlv(0x02, v);
}
export function oid(s: string): Uint8Array {
  const p = s.split(".").map(Number);
  const out = [40 * p[0] + p[1]];
  for (const n of p.slice(2)) {
    const b = [n & 0x7f];
    let x = Math.floor(n / 128);
    while (x > 0) {
      b.unshift((x & 0x7f) | 0x80);
      x = Math.floor(x / 128);
    }
    out.push(...b);
  }
  return tlv(0x06, new Uint8Array(out));
}
const utf8 = (s: string) => tlv(0x0c, new TextEncoder().encode(s));
const name = (cn: string) => seq(tlv(0x31, seq(oid("2.5.4.3"), utf8(cn))));
function gtime(d: Date) {
  const s = d.toISOString().replace(/[-:T]/g, "").slice(0, 14) + "Z";
  return tlv(0x18, new TextEncoder().encode(s));
}
const bool = (v: boolean) => tlv(0x01, new Uint8Array([v ? 0xff : 0]));
const bitstring = (b: Uint8Array) => tlv(0x03, new Uint8Array([0]), b);

export function rawToDerSig(raw: Uint8Array): Uint8Array {
  const h = raw.length / 2;
  return seq(int(raw.subarray(0, h)), int(raw.subarray(h)));
}

export type Curve = "P-256" | "P-384";
export interface TestCert {
  der: Uint8Array;
  keys: CryptoKeyPair;
  curve: Curve;
  cn: string;
}

export async function genKeys(curve: Curve): Promise<CryptoKeyPair> {
  return (await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: curve }, true, ["sign", "verify"])) as CryptoKeyPair;
}

export async function makeCert(o: {
  cn: string;
  curve: Curve;
  issuer?: TestCert; // self-signed if absent
  isCA: boolean;
  notBefore?: Date;
  notAfter?: Date;
  extensions?: { oid: string; value: Uint8Array }[];
  keys?: CryptoKeyPair;
}): Promise<TestCert> {
  const keys = o.keys ?? (await genKeys(o.curve));
  const signerCurve = o.issuer?.curve ?? o.curve;
  const signerKey = o.issuer?.keys.privateKey ?? keys.privateKey;
  const hash = signerCurve === "P-384" ? "SHA-384" : "SHA-256";
  const sigAlg = seq(oid(signerCurve === "P-384" ? "1.2.840.10045.4.3.3" : "1.2.840.10045.4.3.2"));
  const spki = new Uint8Array(await crypto.subtle.exportKey("spki", keys.publicKey));
  const exts = [
    seq(oid("2.5.29.19"), bool(true), octet(o.isCA ? seq(bool(true)) : seq())),
    ...(o.extensions ?? []).map((e) => seq(oid(e.oid), octet(e.value))),
  ];
  const tbs = seq(
    ctx(0, int(2)),
    int(crypto.getRandomValues(new Uint8Array(8))),
    sigAlg,
    name(o.issuer?.cn ?? o.cn),
    seq(gtime(o.notBefore ?? new Date(Date.now() - 86400e3)), gtime(o.notAfter ?? new Date(Date.now() + 365 * 86400e3))),
    name(o.cn),
    spki,
    ctx(3, seq(...exts)),
  );
  const raw = new Uint8Array(await crypto.subtle.sign({ name: "ECDSA", hash }, signerKey, tbs));
  const der = seq(tbs, sigAlg, bitstring(rawToDerSig(raw)));
  return { der, keys, curve: o.curve, cn: o.cn };
}

export const NULL_VALUE = new Uint8Array([0x05, 0x00]);

// --- StoreKit JWS ---
export async function storeKitChain(opts: { leafOid?: boolean; leafNotAfter?: Date } = {}) {
  const root = await makeCert({ cn: "Test Root", curve: "P-384", isCA: true });
  const inter = await makeCert({
    cn: "Test WWDR",
    curve: "P-384",
    issuer: root,
    isCA: true,
    extensions: [{ oid: "1.2.840.113635.100.6.2.1", value: NULL_VALUE }],
  });
  const leaf = await makeCert({
    cn: "Test StoreKit Leaf",
    curve: "P-256",
    issuer: inter,
    isCA: false,
    notAfter: opts.leafNotAfter,
    extensions: opts.leafOid === false ? [] : [{ oid: "1.2.840.113635.100.6.11.1", value: NULL_VALUE }],
  });
  return { root, inter, leaf };
}

export async function signJws(payload: object, chain: { root: TestCert; inter: TestCert; leaf: TestCert }): Promise<string> {
  const enc = (o: object) => b64url(new TextEncoder().encode(JSON.stringify(o)));
  const h = enc({ alg: "ES256", x5c: [chain.leaf.der, chain.inter.der, chain.root.der].map(b64encode) });
  const p = enc(payload);
  const sig = new Uint8Array(
    await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, chain.leaf.keys.privateKey, new TextEncoder().encode(`${h}.${p}`)),
  );
  return `${h}.${p}.${b64url(sig)}`;
}

// --- App Attest ---
export const TEST_APP_ID = "S6BT656CHX.com.danielgergely.KitchenOS";
export const AAGUID_PROD = concat(new TextEncoder().encode("appattest"), new Uint8Array(7));
export const AAGUID_DEV = new TextEncoder().encode("appattestdevelop");

export async function buildAttestation(o: {
  challenge: string;
  appId?: string;
  aaguid?: Uint8Array;
  counter?: number;
  tamperNonce?: boolean;
  wrongKeyId?: boolean;
}) {
  const root = await makeCert({ cn: "Test App Attest Root", curve: "P-384", isCA: true });
  const inter = await makeCert({ cn: "Test App Attest CA", curve: "P-384", issuer: root, isCA: true });
  const credKeys = await genKeys("P-256");
  const point = new Uint8Array(await crypto.subtle.exportKey("raw", credKeys.publicKey));
  const keyId = await sha256(point);
  const credId = o.wrongKeyId ? new Uint8Array(32).fill(7) : keyId;
  const counter = new Uint8Array(4);
  new DataView(counter.buffer).setUint32(0, o.counter ?? 0);
  const authData = concat(
    await sha256(o.appId ?? TEST_APP_ID),
    new Uint8Array([0x40]),
    counter,
    o.aaguid ?? AAGUID_PROD,
    new Uint8Array([0, credId.length]),
    credId,
  );
  let nonce = await sha256(concat(authData, await sha256(o.challenge)));
  if (o.tamperNonce) nonce = await sha256(nonce);
  const cred = await makeCert({
    cn: "cred",
    curve: "P-256",
    issuer: inter,
    isCA: false,
    keys: credKeys,
    extensions: [{ oid: "1.2.840.113635.100.8.2", value: seq(ctx(1, octet(nonce))) }],
  });
  const attestation = encodeCbor({ fmt: "apple-appattest", attStmt: { x5c: [cred.der, inter.der], receipt: new Uint8Array(4) }, authData });
  return { root, keyId: b64encode(keyId), attestation: b64encode(attestation), credKeys };
}

export async function buildAssertion(keys: CryptoKeyPair, clientData: string, counter: number, appId = TEST_APP_ID) {
  const c = new Uint8Array(4);
  new DataView(c.buffer).setUint32(0, counter);
  const authData = concat(await sha256(appId), new Uint8Array([0x40]), c);
  // Independent of the implementation: node:crypto signs SHA256(nonce) and emits a DER signature, like Apple.
  const nonce = await sha256(concat(authData, await sha256(clientData)));
  const pkcs8 = Buffer.from(await crypto.subtle.exportKey("pkcs8", keys.privateKey));
  const signer = createSign("SHA256");
  signer.update(nonce);
  const der = new Uint8Array(signer.sign({ key: pkcs8, format: "der", type: "pkcs8" }));
  return b64encode(encodeCbor({ signature: der, authenticatorData: authData }));
}

// --- Fake env ---
export class MemoryKV {
  data = new Map<string, string>();
  writes = 0;
  async get(key: string, type?: string) {
    const v = this.data.get(key);
    if (v === undefined) return null;
    return type === "json" ? JSON.parse(v) : v;
  }
  async put(key: string, value: string) {
    this.writes++;
    this.data.set(key, value);
  }
  async delete(key: string) {
    this.data.delete(key);
  }
}

/** Durable Object namespace fake: one MealState per name, sync storage, async RPC with copied values. */
export class FakeDONamespace {
  instances = new Map<string, MealState>();
  idFromName(name: string) {
    return { name };
  }
  get(id: { name: string }) {
    let inst = this.instances.get(id.name);
    if (!inst) {
      const data = new Map<string, unknown>();
      const kv = {
        get: (k: string) => (data.has(k) ? structuredClone(data.get(k)) : undefined),
        put: (k: string, v: unknown) => void data.set(k, structuredClone(v)),
        delete: (k: string) => data.delete(k),
      };
      inst = new MealState({ storage: { kv } } as any, {} as any);
      this.instances.set(id.name, inst);
    }
    const target = inst as any;
    return new Proxy({}, {
      get: (_t, method: string) => async (arg: unknown) => {
        await new Promise((r) => setTimeout(r, Math.random() * 3)); // network hop, lets callers interleave
        return structuredClone(target[method](structuredClone(arg)));
      },
    });
  }
}

export function testEnv(over: Partial<Env> = {}): Env & { KV: MemoryKV; STATE: FakeDONamespace } {
  return {
    KV: new MemoryKV() as any,
    STATE: new FakeDONamespace() as any,
    APP_ID: TEST_APP_ID,
    BUNDLE_ID: "com.danielgergely.KitchenOS",
    GEMINI_MODELS: "model-a,model-b",
    SUPABASE_URL: "https://proj.supabase.co",
    STORE_PUBLIC_BUCKET: "store_assets",
    STORE_PRIVATE_BUCKET: "store_books",
    PLUS_SUBSCRIPTION_GROUP_ID: "placeholder",
    APP_ATTEST_ALLOW_DEVELOPMENT: "true",
    GEMINI_API_KEY: "test-key",
    DEV_BYPASS_TOKEN: "dev-token",
    ADMIN_TOKEN: "admin-token",
    SUPABASE_PUBLISHABLE_KEY: "pub-key",
    ...over,
  } as any;
}

export function geminiReply(obj: unknown, status = 200): Response {
  return new Response(JSON.stringify({ candidates: [{ content: { parts: [{ text: JSON.stringify(obj) }] } }] }), {
    status,
    headers: { "content-type": "application/json" },
  });
}

export const req = (path: string, body?: unknown, headers: Record<string, string> = {}, method = "POST") =>
  new Request(`https://api.test${path}`, {
    method,
    headers: { "content-type": "application/json", ...headers },
    body: body === undefined ? undefined : typeof body === "string" ? body : JSON.stringify(body),
  });
