import { AttestError, verifyAttestation } from "../appattest";
import { DeviceRecord, deviceKvKey, newRecord } from "../device";
import { Env } from "../env";
import { HttpError, str } from "../http";
import { b64url } from "../util";

const CHALLENGE_TTL_S = 300;

export async function attestChallenge(env: Env) {
  const challenge = b64url(crypto.getRandomValues(new Uint8Array(32)));
  await env.KV.put(`ch:${challenge}`, "1", { expirationTtl: CHALLENGE_TTL_S });
  return { challenge, expiresIn: CHALLENGE_TTL_S };
}

export async function attestRegister(body: any, env: Env, opts: { roots?: Uint8Array[]; now?: Date } = {}) {
  const keyId = str(body.keyId, "keyId", { max: 100, min: 1 })!;
  const attestation = str(body.attestation, "attestation", { max: 20_000, min: 1 })!;
  const challenge = str(body.challenge, "challenge", { max: 100, min: 1 })!;
  if (!/^[A-Za-z0-9_-]{43}$/.test(challenge)) throw new HttpError(400, "invalid_request", "bad challenge");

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
  // Keep the month's usage if the same key re-registers.
  const existing = await env.KV.get<DeviceRecord>(kvKey, "json");
  const record: DeviceRecord = { ...(existing ?? newRecord(now)), key };
  await env.KV.put(kvKey, JSON.stringify(record));
  return { ok: true, environment: key.env };
}
