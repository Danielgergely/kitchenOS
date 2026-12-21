import { describe, expect, it } from "vitest";
import { AttestError, verifyAssertion, verifyAttestation } from "../src/appattest";
import { decodeCbor, encodeCbor } from "../src/cbor";
import { parseCertificate, pemToDer } from "../src/der";
import { verifyAppleJws } from "../src/jws";
import { APPLE_APP_ATTEST_ROOT, APPLE_ROOT_CA_G3 } from "../src/roots";
import { verifyChain, verifySignedBy } from "../src/x509";
import { AAGUID_DEV, buildAssertion, buildAttestation, signJws, storeKitChain, TEST_APP_ID } from "./helpers";

const payload = {
  bundleId: "com.danielgergely.KitchenOS",
  productId: "book.italian",
  transactionId: "2000000123",
  environment: "Sandbox",
  signedDate: Date.now() - 1000,
};

describe("pinned Apple roots", () => {
  it("parse as self-signed P-384 CAs", async () => {
    for (const pem of [APPLE_ROOT_CA_G3, APPLE_APP_ATTEST_ROOT]) {
      const c = parseCertificate(pemToDer(pem));
      expect(c.isCA).toBe(true);
      expect(c.curve).toBe("1.3.132.0.34");
      expect(await verifySignedBy(c, c)).toBe(true);
    }
  });
});

describe("StoreKit JWS", () => {
  it("accepts a valid chain and signature", async () => {
    const chain = await storeKitChain();
    const jws = await signJws(payload, chain);
    const p = await verifyAppleJws(jws, { roots: [chain.root.der] });
    expect(p.productId).toBe("book.italian");
  });

  it("rejects a tampered payload", async () => {
    const chain = await storeKitChain();
    const [h, , s] = (await signJws(payload, chain)).split(".");
    const forged = Buffer.from(JSON.stringify({ ...payload, productId: "book.other" })).toString("base64url");
    await expect(verifyAppleJws(`${h}.${forged}.${s}`, { roots: [chain.root.der] })).rejects.toThrow(/signature/);
  });

  it("rejects a chain from an untrusted root (including the real Apple root pin)", async () => {
    const chain = await storeKitChain();
    const jws = await signJws(payload, chain);
    await expect(verifyAppleJws(jws)).rejects.toThrow(/trusted root/);
    const other = await storeKitChain();
    await expect(verifyAppleJws(jws, { roots: [other.root.der] })).rejects.toThrow(/trusted root/);
  });

  it("rejects a leaf without Apple's StoreKit marker OID", async () => {
    const chain = await storeKitChain({ leafOid: false });
    await expect(verifyAppleJws(await signJws(payload, chain), { roots: [chain.root.der] })).rejects.toThrow(/StoreKit/);
  });

  it("rejects an expired leaf", async () => {
    const chain = await storeKitChain({ leafNotAfter: new Date(Date.now() - 3600e3) });
    await expect(
      verifyAppleJws(await signJws({ ...payload, signedDate: Date.now() }, chain), { roots: [chain.root.der] }),
    ).rejects.toThrow(/expired/);
  });

  it("rejects garbage and non-ES256", async () => {
    await expect(verifyAppleJws("a.b")).rejects.toThrow();
    await expect(verifyAppleJws("!!.??.**")).rejects.toThrow();
    const h = Buffer.from(JSON.stringify({ alg: "none", x5c: [] })).toString("base64url");
    await expect(verifyAppleJws(`${h}.e30.`)).rejects.toThrow(/alg/);
  });
});

describe("chain validation", () => {
  it("ignores a root copy appended to x5c and never trusts it", async () => {
    const chain = await storeKitChain();
    await expect(verifyChain([chain.leaf.der, chain.inter.der, chain.root.der], [], new Date())).rejects.toThrow();
    const certs = await verifyChain([chain.leaf.der, chain.inter.der, chain.root.der], [chain.root.der], new Date());
    expect(certs).toHaveLength(2);
  });
});

describe("CBOR", () => {
  it("round-trips the structures App Attest uses", () => {
    const v = { fmt: "apple-appattest", attStmt: { x5c: [new Uint8Array([1, 2])] }, n: 70000, neg: -5, ok: true };
    expect(decodeCbor(encodeCbor(v))).toEqual(v);
  });
  it("rejects truncated and trailing input", () => {
    const b = encodeCbor({ a: "hello" });
    expect(() => decodeCbor(b.subarray(0, b.length - 1))).toThrow();
    expect(() => decodeCbor(new Uint8Array([...b, 0]))).toThrow();
    expect(() => decodeCbor(new Uint8Array([0x5f]))).toThrow(); // indefinite length
  });
});

describe("App Attest attestation", () => {
  const challenge = "c".repeat(43);
  const opts = (root: Uint8Array, allowDevelopment = true) => ({ appId: TEST_APP_ID, allowDevelopment, roots: [root] });

  it("accepts a valid attestation", async () => {
    const a = await buildAttestation({ challenge });
    const key = await verifyAttestation(a.keyId, a.attestation, challenge, opts(a.root.der));
    expect(key.env).toBe("production");
    expect(key.counter).toBe(0);
  });

  it("rejects the wrong challenge (nonce mismatch)", async () => {
    const a = await buildAttestation({ challenge });
    await expect(verifyAttestation(a.keyId, a.attestation, "x".repeat(43), opts(a.root.der))).rejects.toThrow(/nonce/);
    const t = await buildAttestation({ challenge, tamperNonce: true });
    await expect(verifyAttestation(t.keyId, t.attestation, challenge, opts(t.root.der))).rejects.toThrow(/nonce/);
  });

  it("rejects another app id, non-zero counter, wrong credential id", async () => {
    const a = await buildAttestation({ challenge, appId: "TEAM.other.app" });
    await expect(verifyAttestation(a.keyId, a.attestation, challenge, opts(a.root.der))).rejects.toThrow(/rpIdHash/);
    const b = await buildAttestation({ challenge, counter: 3 });
    await expect(verifyAttestation(b.keyId, b.attestation, challenge, opts(b.root.der))).rejects.toThrow(/counter/);
    const c = await buildAttestation({ challenge, wrongKeyId: true });
    await expect(verifyAttestation(c.keyId, c.attestation, challenge, opts(c.root.der))).rejects.toThrow(/credentialId/);
  });

  it("rejects development keys unless allowed", async () => {
    const a = await buildAttestation({ challenge, aaguid: AAGUID_DEV });
    expect((await verifyAttestation(a.keyId, a.attestation, challenge, opts(a.root.der))).env).toBe("development");
    await expect(verifyAttestation(a.keyId, a.attestation, challenge, opts(a.root.der, false))).rejects.toThrow(/aaguid/);
  });

  it("rejects a chain that doesn't reach the pinned root", async () => {
    const a = await buildAttestation({ challenge });
    await expect(verifyAttestation(a.keyId, a.attestation, challenge, { appId: TEST_APP_ID, allowDevelopment: true })).rejects.toThrow(
      AttestError,
    );
  });

  it("rejects garbage", async () => {
    await expect(verifyAttestation("abc", "%%%", challenge, opts(new Uint8Array()))).rejects.toThrow(AttestError);
  });
});

describe("App Attest assertion", () => {
  it("verifies, then rejects a replayed counter and a different body", async () => {
    const challenge = "d".repeat(43);
    const a = await buildAttestation({ challenge });
    const key = await verifyAttestation(a.keyId, a.attestation, challenge, { appId: TEST_APP_ID, allowDevelopment: true, roots: [a.root.der] });
    const cd = "POST /v1/receipt/parse\n123\nabc";
    const assertion = await buildAssertion(a.credKeys, cd, 1);
    const counter = await verifyAssertion(assertion, new TextEncoder().encode(cd), key, TEST_APP_ID);
    expect(counter).toBe(1);
    await expect(verifyAssertion(assertion, new TextEncoder().encode(cd), { ...key, counter }, TEST_APP_ID)).rejects.toThrow(/replay/);
    await expect(verifyAssertion(assertion, new TextEncoder().encode(cd + "x"), key, TEST_APP_ID)).rejects.toThrow(/signature/);
  });
});
