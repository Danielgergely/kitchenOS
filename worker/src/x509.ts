import { Certificate, derSignatureToRaw, parseCertificate } from "./der";
import { bytesEqual } from "./util";

const CURVES: Record<string, { name: string; size: number }> = {
  "1.2.840.10045.3.1.7": { name: "P-256", size: 32 },
  "1.3.132.0.34": { name: "P-384", size: 48 },
};
const SIG_HASH: Record<string, string> = {
  "1.2.840.10045.4.3.2": "SHA-256",
  "1.2.840.10045.4.3.3": "SHA-384",
};

export class ChainError extends Error {}

export function curveOf(cert: Certificate) {
  const c = cert.curve ? CURVES[cert.curve] : undefined;
  if (cert.keyAlgorithm !== "1.2.840.10045.2.1" || !c) throw new ChainError("unsupported key");
  return c;
}

export async function importEcKey(cert: Certificate): Promise<CryptoKey> {
  const c = curveOf(cert);
  return crypto.subtle.importKey("spki", cert.spki, { name: "ECDSA", namedCurve: c.name }, false, ["verify"]);
}

/** Verifies that `child` was signed by `parent`'s key. */
export async function verifySignedBy(child: Certificate, parent: Certificate): Promise<boolean> {
  const hash = SIG_HASH[child.signatureAlgorithm];
  if (!hash) return false;
  if (!bytesEqual(child.issuer, parent.subject)) return false;
  const key = await importEcKey(parent);
  let sig: Uint8Array;
  try {
    sig = derSignatureToRaw(child.signature, curveOf(parent).size);
  } catch {
    return false;
  }
  return crypto.subtle.verify({ name: "ECDSA", hash }, key, sig, child.tbs);
}

/**
 * Validates a leaf-first chain up to one of the pinned roots. A copy of the
 * root at the end of the chain (as Apple sends in x5c) is ignored; the chain
 * is never trusted from its own last entry.
 */
export async function verifyChain(chainDer: Uint8Array[], trustedRootsDer: Uint8Array[], at: Date): Promise<Certificate[]> {
  if (chainDer.length === 0 || chainDer.length > 4) throw new ChainError("bad chain length");
  const roots = trustedRootsDer.map(parseCertificate);
  let ders = chainDer;
  if (ders.length > 1 && roots.some((r) => bytesEqual(r.der, ders[ders.length - 1]))) ders = ders.slice(0, -1);
  let certs: Certificate[];
  try {
    certs = ders.map(parseCertificate);
  } catch {
    throw new ChainError("unparseable certificate");
  }
  for (const [i, c] of certs.entries()) {
    if (at < c.notBefore || at > c.notAfter) throw new ChainError("certificate expired or not yet valid");
    if (i > 0 && c.isCA !== true) throw new ChainError("intermediate is not a CA");
  }
  for (let i = 0; i < certs.length - 1; i++) {
    if (!(await verifySignedBy(certs[i], certs[i + 1]))) throw new ChainError("bad signature in chain");
  }
  const top = certs[certs.length - 1];
  for (const root of roots) {
    if (at < root.notBefore || at > root.notAfter) continue;
    if (await verifySignedBy(top, root)) return certs;
  }
  throw new ChainError("chain does not end at a trusted root");
}
