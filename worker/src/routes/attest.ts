import { AttestError, verifyAttestation } from "../appattest";
import { DeviceRecord, deviceKvKey, deviceStub, LIMITS, newRecord, seedFrom } from "../device";
import { queryBits } from "../devicecheck";
import { Env } from "../env";
import { HttpError, str } from "../http";
import { b64url, monthKey } from "../util";

const CHALLENGE_TTL_S = 300;

export async function attestChallenge(env: Env) {
  const challenge = b64url(crypto.getRandomValues(new Uint8Array(32)));
  await env.KV.put(`ch:${challenge}`, "1", { expirationTtl: CHALLENGE_TTL_S });
  return { challenge, expiresIn: CHALLENGE_TTL_S };
}

export async function attestRegister(body: any, env: Env, opts: { roots?: Uint8Array[]; now?: Date; fetch?: typeof fetch } = {}) {
  const keyId = str(body.keyId, "keyId", { max: 100, min: 1 })!;
  const attestation = str(body.attestation, "attestation", { max: 20_000, min: 1 })!;
  const challenge = str(body.challenge, "challenge", { max: 100, min: 1 })!;
  if (!/^[A-Za-z0-9_-]{43}$/.test(challenge)) throw new HttpError(400, "invalid_request", "bad challenge");
  const dcToken = str(body.deviceCheckToken, "deviceCheckToken", { max: 10_000, optional: true });
  if (dcToken !== undefined && !/^[A-Za-z0-9+/=]+$/.test(dcToken)) throw new HttpError(400, "invalid_request", "deviceCheckToken must be base64");

  const chKey = `ch:${challenge}`;
  if (!(await env.KV.get(chKey))) throw new HttpError(401, "challenge_invalid", "Challenge unknown or expired");
  await env.KV.delete(chKey);

  let key;
  try {
    key = await verifyAttestation(keyId, attestation, challenge, {
      appId: env.APP_ID,
      allowDevelopment: env.APP_ATTEST_ALLOW_DEVELOPMENT === "true",
      roots: opts.roots,
      now: opts.now,
    });
  } catch (e) {
    throw new HttpError(401, "attestation_invalid", e instanceof AttestError ? e.message : "Attestation rejected");
  }
  const now = opts.now ?? new Date();
  const kvKey = deviceKvKey(keyId);
  const existing = await env.KV.get<DeviceRecord>(kvKey, "json");
  const record: DeviceRecord = { ...(existing ?? newRecord(now)), key };
  await env.KV.put(kvKey, JSON.stringify(record));

  // A reinstall gets a new key; DeviceCheck bits say whether this device already used up its free quota.
  const month = monthKey(now);
  const exhausted: { recipe?: number; receipt?: number } = {};
  if (dcToken) {
    const bits = await queryBits(env, dcToken, key.env, opts.fetch ?? fetch, now);
    if (bits && bits.month === month) {
      if (bits.bit0) exhausted.recipe = LIMITS.free.recipe;
      if (bits.bit1) exhausted.receipt = LIMITS.free.receipt;
    }
  }
  if (dcToken || existing)
    await deviceStub(env, kvKey.slice(4)).registered({ month, seed: seedFrom(existing), exhausted, dcToken, dcEnv: key.env });
  return { ok: true, environment: key.env };
}
