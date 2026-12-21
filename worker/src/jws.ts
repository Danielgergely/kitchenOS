// StoreKit 2 signed transaction (JWS) verification: x5c chain to Apple Root CA - G3,
// Apple's marker OIDs on leaf and intermediate, ES256 signature.

import { pemToDer } from "./der";
import { APPLE_ROOT_CA_G3 } from "./roots";
import { b64decode } from "./util";
import { ChainError, importEcKey, verifyChain } from "./x509";

export class JwsError extends Error {}

const LEAF_OID = "1.2.840.113635.100.6.11.1";
const INTERMEDIATE_OID = "1.2.840.113635.100.6.2.1";

export interface TransactionPayload {
  bundleId?: string;
  productId?: string;
  transactionId?: string;
  originalTransactionId?: string;
  environment?: string;
  type?: string;
  revocationDate?: number;
  expiresDate?: number;
  signedDate?: number;
  purchaseDate?: number;
  subscriptionGroupIdentifier?: string;
  [k: string]: unknown;
}

export interface JwsOptions {
  roots?: Uint8Array[];
  now?: Date;
}

export async function verifyAppleJws(jws: string, opts: JwsOptions = {}): Promise<TransactionPayload> {
  if (typeof jws !== "string" || jws.length > 20_000) throw new JwsError("bad jws");
  const parts = jws.split(".");
  if (parts.length !== 3) throw new JwsError("bad jws");
  let header: { alg?: string; x5c?: string[] };
  let payload: TransactionPayload;
  try {
    header = JSON.parse(new TextDecoder().decode(b64decode(parts[0])));
    payload = JSON.parse(new TextDecoder().decode(b64decode(parts[1])));
  } catch {
    throw new JwsError("bad jws encoding");
  }
  if (header.alg !== "ES256") throw new JwsError("unsupported alg");
  if (!Array.isArray(header.x5c) || header.x5c.length < 2) throw new JwsError("missing x5c");
  if (!payload || typeof payload !== "object") throw new JwsError("bad payload");

  // Validate the chain at signing time so restored, older purchases still verify.
  const now = opts.now ?? new Date();
  const signed = typeof payload.signedDate === "number" ? new Date(payload.signedDate) : now;
  const at = signed > now ? now : signed;
  const roots = opts.roots ?? [pemToDer(APPLE_ROOT_CA_G3)];
  let certs;
  try {
    certs = await verifyChain(header.x5c.map((c) => b64decode(c)), roots, at);
  } catch (e) {
    throw new JwsError(e instanceof ChainError ? e.message : "bad certificate chain");
  }
  if (!certs[0].extensions.has(LEAF_OID)) throw new JwsError("leaf is not a StoreKit signing cert");
  if (certs.length < 2 || !certs[1].extensions.has(INTERMEDIATE_OID)) throw new JwsError("unexpected intermediate");

  const key = await importEcKey(certs[0]);
  const sig = b64decode(parts[2]);
  if (sig.length !== 64) throw new JwsError("bad signature");
  const ok = await crypto.subtle.verify(
    { name: "ECDSA", hash: "SHA-256" },
    key,
    sig,
    new TextEncoder().encode(`${parts[0]}.${parts[1]}`),
  );
  if (!ok) throw new JwsError("signature mismatch");
  return payload;
}
