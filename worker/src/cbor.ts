// Small CBOR decoder (RFC 8949) for App Attest objects. Maps with text keys
// decode to plain objects; other maps to Map.

export class CborError extends Error {}

const MAX_DEPTH = 16;

export function decodeCbor(bytes: Uint8Array): unknown {
  let p = 0;
  const need = (n: number) => {
    if (p + n > bytes.length) throw new CborError("truncated");
  };
  const readArg = (info: number): number => {
    if (info < 24) return info;
    const n = info === 24 ? 1 : info === 25 ? 2 : info === 26 ? 4 : info === 27 ? 8 : -1;
    if (n < 0) throw new CborError("indefinite lengths unsupported");
    need(n);
    let v = 0;
    for (let i = 0; i < n; i++) v = v * 256 + bytes[p++];
    if (!Number.isSafeInteger(v)) throw new CborError("integer too large");
    return v;
  };
  const item = (depth: number): unknown => {
    if (depth > MAX_DEPTH) throw new CborError("too deep");
    need(1);
    const ib = bytes[p++];
    const major = ib >> 5;
    const info = ib & 0x1f;
    switch (major) {
      case 0:
        return readArg(info);
      case 1:
        return -1 - readArg(info);
      case 2: {
        const n = readArg(info);
        need(n);
        const v = bytes.slice(p, p + n);
        p += n;
        return v;
      }
      case 3: {
        const n = readArg(info);
        need(n);
        const v = new TextDecoder("utf-8", { fatal: true }).decode(bytes.subarray(p, p + n));
        p += n;
        return v;
      }
      case 4: {
        const n = readArg(info);
        if (n > bytes.length) throw new CborError("array too long");
        const arr: unknown[] = [];
        for (let i = 0; i < n; i++) arr.push(item(depth + 1));
        return arr;
      }
      case 5: {
        const n = readArg(info);
        if (n > bytes.length) throw new CborError("map too long");
        const entries: [unknown, unknown][] = [];
        for (let i = 0; i < n; i++) entries.push([item(depth + 1), item(depth + 1)]);
        if (entries.every(([k]) => typeof k === "string")) {
          const o: Record<string, unknown> = Object.create(null);
          for (const [k, v] of entries) o[k as string] = v;
          return o;
        }
        return new Map(entries);
      }
      case 6:
        readArg(info);
        return item(depth + 1);
      default: {
        if (info === 20) return false;
        if (info === 21) return true;
        if (info === 22 || info === 23) return null;
        if (info === 25 || info === 26 || info === 27) {
          const n = info === 25 ? 2 : info === 26 ? 4 : 8;
          need(n);
          const dv = new DataView(bytes.buffer, bytes.byteOffset + p, n);
          p += n;
          if (n === 4) return dv.getFloat32(0);
          if (n === 8) return dv.getFloat64(0);
          return dv.getUint16(0); // half floats aren't used here
        }
        throw new CborError("unsupported simple value");
      }
    }
  };
  const v = item(0);
  if (p !== bytes.length) throw new CborError("trailing bytes");
  return v;
}

/** Encoder for tests. */
export function encodeCbor(v: unknown): Uint8Array {
  const out: number[] = [];
  const head = (major: number, n: number) => {
    if (n < 24) out.push((major << 5) | n);
    else if (n < 256) out.push((major << 5) | 24, n);
    else if (n < 65536) out.push((major << 5) | 25, n >> 8, n & 255);
    else out.push((major << 5) | 26, (n >>> 24) & 255, (n >> 16) & 255, (n >> 8) & 255, n & 255);
  };
  const enc = (x: unknown) => {
    if (typeof x === "number" && Number.isInteger(x)) x >= 0 ? head(0, x) : head(1, -1 - x);
    else if (typeof x === "string") {
      const b = new TextEncoder().encode(x);
      head(3, b.length);
      out.push(...b);
    } else if (x instanceof Uint8Array) {
      head(2, x.length);
      out.push(...x);
    } else if (Array.isArray(x)) {
      head(4, x.length);
      x.forEach(enc);
    } else if (x && typeof x === "object") {
      const e = Object.entries(x);
      head(5, e.length);
      for (const [k, val] of e) {
        enc(k);
        enc(val);
      }
    } else if (x === true) out.push(0xf5);
    else if (x === false) out.push(0xf4);
    else out.push(0xf6);
  };
  enc(v);
  return new Uint8Array(out);
}
