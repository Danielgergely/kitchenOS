// Apple App Attest: attestation (key registration) and assertion verification.
// https://developer.apple.com/documentation/devicecheck/validating-apps-that-connect-to-your-server

import { decodeCbor } from "./cbor";
import { children, content, derSignatureToRaw, pemToDer, readNode } from "./der";
import { APPLE_APP_ATTEST_ROOT } from "./roots";
import { b64decode, b64encode, bytesEqual, concat, sha256 } from "./util";
import { verifyChain } from "./x509";

export class AttestError extends Error {}

const NONCE_OID = "1.2.840.113635.100.8.2";
const AAGUID_PROD = concat(new TextEncoder().encode("appattest"), new Uint8Array(7));
const AAGUID_DEV = new TextEncoder().encode("appattestdevelop");

export interface AttestedKey {
  publicKey: string; // base64 SPKI DER
  env: "production" | "development";
  counter: number;
}

interface AuthData {
  rpIdHash: Uint8Array;
  flags: number;
  counter: number;
  aaguid?: Uint8Array;
  credentialId?: Uint8Array;
}

export function parseAuthData(b: Uint8Array, withCredential: boolean): AuthData {
  if (b.length < 37) throw new AttestError("authData too short");
  const counter = new DataView(b.buffer, b.byteOffset + 33, 4).getUint32(0);
  const out: AuthData = { rpIdHash: b.subarray(0, 32), flags: b[32], counter };
  if (withCredential) {
    if (b.length < 55) throw new AttestError("authData missing credential");
    out.aaguid = b.subarray(37, 53);
    const len = (b[53] << 8) | b[54];
    if (55 + len > b.length) throw new AttestError("credentialId truncated");
    out.credentialId = b.subarray(55, 55 + len);
  }
  return out;
}

/** The nonce sits in extension 1.2.840.113635.100.8.2 as SEQUENCE { [1] { OCTET STRING } }. */
function extractNonce(ext: Uint8Array): Uint8Array {
  const seq = readNode(ext);
  for (const c of children(seq)) {
    if (c.tag === 0xa1) {
      const inner = children(c)[0];
      if (inner?.tag === 0x04) return content(inner);
    }
  }
  throw new AttestError("nonce missing");
}

export interface AttestOptions {
  appId: string;
  allowDevelopment: boolean;
  roots?: Uint8Array[];
  now?: Date;
}

export async function verifyAttestation(
  keyIdB64: string,
  attestationB64: string,
  challenge: string,
  opts: AttestOptions,
): Promise<AttestedKey> {
  let obj: any;
  let keyId: Uint8Array;
  try {
    keyId = b64decode(keyIdB64);
    obj = decodeCbor(b64decode(attestationB64));
  } catch {
    throw new AttestError("undecodable attestation");
  }
  if (keyId.length !== 32) throw new AttestError("bad keyId");
  if (!obj || obj.fmt !== "apple-appattest") throw new AttestError("bad fmt");
  const x5c = obj.attStmt?.x5c;
  const authDataBytes = obj.authData;
  if (!Array.isArray(x5c) || x5c.length < 2 || !x5c.every((c: unknown) => c instanceof Uint8Array))
    throw new AttestError("bad x5c");
  if (!(authDataBytes instanceof Uint8Array)) throw new AttestError("bad authData");

  // 1. Chain to the pinned App Attestation root.
  let certs;
  try {
    certs = await verifyChain(x5c, opts.roots ?? [pemToDer(APPLE_APP_ATTEST_ROOT)], opts.now ?? new Date());
  } catch (e) {
    throw new AttestError(`chain: ${(e as Error).message}`);
  }
  const cred = certs[0];

  // 2-4. nonce = SHA256(authData || SHA256(challenge)) must match the certificate extension.
  const clientDataHash = await sha256(challenge);
  const nonce = await sha256(concat(authDataBytes, clientDataHash));
  const ext = cred.extensions.get(NONCE_OID);
  if (!ext) throw new AttestError("nonce extension missing");
  let certNonce: Uint8Array;
  try {
    certNonce = extractNonce(ext);
  } catch {
    throw new AttestError("nonce unreadable");
  }
  if (!bytesEqual(certNonce, nonce)) throw new AttestError("nonce mismatch");

  // 5. keyId = SHA256(public key point).
  if (!bytesEqual(await sha256(cred.publicKey), keyId)) throw new AttestError("keyId mismatch");

  // 6-9. authenticator data.
  const ad = parseAuthData(authDataBytes, true);
  if (!bytesEqual(ad.rpIdHash, await sha256(opts.appId))) throw new AttestError("rpIdHash mismatch");
  if (ad.counter !== 0) throw new AttestError("counter not zero");
  let env: AttestedKey["env"];
  if (bytesEqual(ad.aaguid!, AAGUID_PROD)) env = "production";
  else if (bytesEqual(ad.aaguid!, AAGUID_DEV) && opts.allowDevelopment) env = "development";
  else throw new AttestError("aaguid not accepted");
  if (!bytesEqual(ad.credentialId!, keyId)) throw new AttestError("credentialId mismatch");

  return { publicKey: b64encode(cred.spki), env, counter: 0 };
}

/**
 * Verifies an assertion over clientData. Returns the new counter; the caller
 * must store it. Signature is DER ECDSA-SHA256 over nonce = SHA256(authData || clientDataHash).
 */
export async function verifyAssertion(
  assertionB64: string,
  clientData: Uint8Array,
  key: AttestedKey,
  appId: string,
): Promise<number> {
  let obj: any;
  try {
    obj = decodeCbor(b64decode(assertionB64));
  } catch {
    throw new AttestError("undecodable assertion");
  }
  const sig = obj?.signature;
  const authData = obj?.authenticatorData;
  if (!(sig instanceof Uint8Array) || !(authData instanceof Uint8Array)) throw new AttestError("bad assertion");
  const pub = await crypto.subtle.importKey(
    "spki",
    b64decode(key.publicKey),
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["verify"],
  );
  let raw: Uint8Array;
  try {
    raw = derSignatureToRaw(sig, 32);
  } catch {
    throw new AttestError("bad signature encoding");
  }
  // Apple signs the nonce itself, so the ECDSA digest is SHA256(nonce).
  const nonce = await sha256(concat(authData, await sha256(clientData)));
  const ok = await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, pub, raw, nonce);
  if (!ok) throw new AttestError("signature mismatch");
  const ad = parseAuthData(authData, false);
  if (!bytesEqual(ad.rpIdHash, await sha256(appId))) throw new AttestError("rpIdHash mismatch");
  if (ad.counter <= key.counter) throw new AttestError("counter replay");
  return ad.counter;
}
