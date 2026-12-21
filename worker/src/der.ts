// Minimal DER reader and X.509 parser: enough for Apple's ECDSA certificate chains.

export interface Node {
  tag: number; // full first identifier byte
  cls: number; // 0 universal, 1 application, 2 context, 3 private
  constructed: boolean;
  number: number; // tag number (low 5 bits; multi-byte tags not used by X.509 here)
  start: number; // offset of identifier byte
  contentStart: number;
  end: number; // exclusive
  bytes: Uint8Array; // whole buffer
}

export class DerError extends Error {}

export function readNode(bytes: Uint8Array, offset = 0): Node {
  if (offset + 2 > bytes.length) throw new DerError("truncated");
  const tag = bytes[offset];
  if ((tag & 0x1f) === 0x1f) throw new DerError("multi-byte tags unsupported");
  let len = bytes[offset + 1];
  let p = offset + 2;
  if (len & 0x80) {
    const n = len & 0x7f;
    if (n === 0 || n > 4) throw new DerError("bad length");
    len = 0;
    for (let i = 0; i < n; i++) {
      if (p >= bytes.length) throw new DerError("truncated");
      len = len * 256 + bytes[p++];
    }
  }
  const end = p + len;
  if (end > bytes.length) throw new DerError("length out of range");
  return { tag, cls: tag >> 6, constructed: (tag & 0x20) !== 0, number: tag & 0x1f, start: offset, contentStart: p, end, bytes };
}

export function children(node: Node): Node[] {
  const out: Node[] = [];
  let p = node.contentStart;
  while (p < node.end) {
    const c = readNode(node.bytes, p);
    if (c.end > node.end) throw new DerError("child overflows parent");
    out.push(c);
    p = c.end;
  }
  return out;
}

export const content = (n: Node) => n.bytes.subarray(n.contentStart, n.end);
export const raw = (n: Node) => n.bytes.subarray(n.start, n.end);

export function oidToString(b: Uint8Array): string {
  if (b.length === 0) throw new DerError("empty oid");
  const parts: number[] = [Math.floor(b[0] / 40), b[0] % 40];
  let v = 0;
  for (let i = 1; i < b.length; i++) {
    v = v * 128 + (b[i] & 0x7f);
    if (!(b[i] & 0x80)) {
      parts.push(v);
      v = 0;
    }
  }
  return parts.join(".");
}

function expect(n: Node | undefined, tag: number, what: string): Node {
  if (!n || n.tag !== tag) throw new DerError(`expected ${what}`);
  return n;
}

const SEQ = 0x30;

function parseTime(n: Node): Date {
  const s = new TextDecoder().decode(content(n));
  let m: RegExpMatchArray | null;
  if (n.tag === 0x17 && (m = s.match(/^(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})Z$/))) {
    const yy = +m[1];
    return new Date(Date.UTC(yy < 50 ? 2000 + yy : 1900 + yy, +m[2] - 1, +m[3], +m[4], +m[5], +m[6]));
  }
  if (n.tag === 0x18 && (m = s.match(/^(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})Z$/))) {
    return new Date(Date.UTC(+m[1], +m[2] - 1, +m[3], +m[4], +m[5], +m[6]));
  }
  throw new DerError("bad time");
}

export interface Certificate {
  der: Uint8Array;
  tbs: Uint8Array;
  signatureAlgorithm: string;
  signature: Uint8Array; // DER ECDSA-Sig-Value
  issuer: Uint8Array;
  subject: Uint8Array;
  notBefore: Date;
  notAfter: Date;
  spki: Uint8Array; // SubjectPublicKeyInfo DER, importable as "spki"
  keyAlgorithm: string;
  curve: string | null;
  publicKey: Uint8Array; // raw subjectPublicKey bits (EC point)
  extensions: Map<string, Uint8Array>; // OID -> extnValue contents
  isCA: boolean | null; // null if basicConstraints missing
}

export function parseCertificate(der: Uint8Array): Certificate {
  const root = expect(readNode(der), SEQ, "certificate");
  if (root.end !== der.length) throw new DerError("trailing bytes");
  const [tbsN, sigAlgN, sigN] = children(root);
  expect(tbsN, SEQ, "tbs");
  const sigAlg = oidToString(content(expect(children(expect(sigAlgN, SEQ, "sigalg"))[0], 0x06, "oid")));
  const sigBits = content(expect(sigN, 0x03, "signature bitstring"));
  const t = children(tbsN);
  let i = 0;
  if (t[i]?.tag === 0xa0) i++; // version
  i++; // serial
  i++; // signature algorithm (inner)
  const issuer = raw(expect(t[i++], SEQ, "issuer"));
  const validity = children(expect(t[i++], SEQ, "validity"));
  const subject = raw(expect(t[i++], SEQ, "subject"));
  const spkiN = expect(t[i++], SEQ, "spki");
  const [algN, keyN] = children(spkiN);
  const algParts = children(expect(algN, SEQ, "spki alg"));
  const keyAlgorithm = oidToString(content(algParts[0]));
  const curve = algParts[1]?.tag === 0x06 ? oidToString(content(algParts[1])) : null;
  const keyBits = content(expect(keyN, 0x03, "public key"));
  const extensions = new Map<string, Uint8Array>();
  let isCA: boolean | null = null;
  for (; i < t.length; i++) {
    if (t[i].tag !== 0xa3) continue;
    for (const ext of children(expect(children(t[i])[0], SEQ, "extensions"))) {
      const parts = children(ext);
      const oid = oidToString(content(parts[0]));
      const value = content(parts[parts.length - 1]);
      extensions.set(oid, value);
      if (oid === "2.5.29.19") {
        const bc = children(expect(readNode(value), SEQ, "basicConstraints"));
        isCA = bc[0]?.tag === 0x01 ? content(bc[0])[0] !== 0 : false;
      }
    }
  }
  return {
    der,
    tbs: raw(tbsN),
    signatureAlgorithm: sigAlg,
    signature: sigBits.subarray(1),
    issuer,
    subject,
    notBefore: parseTime(validity[0]),
    notAfter: parseTime(validity[1]),
    spki: raw(spkiN),
    keyAlgorithm,
    curve,
    publicKey: keyBits.subarray(1),
    extensions,
    isCA,
  };
}

/** DER ECDSA-Sig-Value -> raw r||s of the curve's size (what WebCrypto expects). */
export function derSignatureToRaw(sig: Uint8Array, size: number): Uint8Array {
  const [r, s] = children(expect(readNode(sig), SEQ, "ecdsa sig"));
  const out = new Uint8Array(size * 2);
  for (const [idx, n] of [r, s].entries()) {
    let v = content(expect(n, 0x02, "integer"));
    while (v.length > size && v[0] === 0) v = v.subarray(1);
    if (v.length > size) throw new DerError("integer too large");
    out.set(v, idx * size + (size - v.length));
  }
  return out;
}

export function pemToDer(pem: string): Uint8Array {
  const b64 = pem.replace(/-----[^-]+-----/g, "").replace(/\s+/g, "");
  return Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
}
