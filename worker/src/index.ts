import { authenticateDevice, DeviceContext, LIMITS, markDeviceCheck, preAuthenticate, quotaStatus, releaseReservation } from "./device";
import { Env } from "./env";
import { errorResponse, HttpError, json, parseJson, readBody } from "./http";
import { adminPublish, requireAdmin } from "./routes/admin";
import { Deps, receiptParse, recipeExtract, recommend } from "./routes/ai";
import { attestChallenge, attestRegister } from "./routes/attest";
import { storeDownload } from "./routes/store";
import { ipKey } from "./util";

export { MealState } from "./state";

export const VERSION = "1.0.0";

export interface AppDeps extends Deps {
  now?: () => Date;
  jwsRoots?: Uint8Array[];
  attestRoots?: Uint8Array[];
}

type DeviceHandler = (body: any, env: Env, ctx: DeviceContext, deps: AppDeps) => Promise<unknown>;

const DEVICE_ROUTES: Record<string, { handler: DeviceHandler; maxBody: number }> = {
  // Photo imports carry an 8 MB base64 image (+ OCR text); everything else is small.
  "/v1/recipe/extract": { handler: recipeExtract, maxBody: 8_600_000 },
  "/v1/recommend": { handler: recommend, maxBody: 512_000 },
  "/v1/receipt/parse": { handler: receiptParse, maxBody: 128_000 },
  "/v1/store/download": { handler: storeDownload, maxBody: 32_000 },
};

export const REGISTRATIONS_PER_IP_PER_DAY = 20;

const tooMany = () => new HttpError(429, "rate_limited", "Too many requests, slow down", { retryAfter: 60 });

async function ipLimit(req: Request, limiter: Env["IP_LIMITER"]) {
  if (!limiter) return;
  const { success } = await limiter.limit({ key: ipKey(req.headers.get("cf-connecting-ip")) });
  if (!success) throw tooMany();
}

async function registrationLimit(req: Request, env: Env, now: Date) {
  const ip = ipKey(req.headers.get("cf-connecting-ip"));
  const stub = env.STATE.get(env.STATE.idFromName(`reg:${ip}`));
  if (!(await stub.hit({ window: now.toISOString().slice(0, 10), limit: REGISTRATIONS_PER_IP_PER_DAY })))
    throw new HttpError(429, "rate_limited", "Too many registrations from this network today", { retryAfter: 3600 });
}

export async function handle(req: Request, env: Env, deps: AppDeps = { fetch }): Promise<Response> {
  const url = new URL(req.url);
  const path = url.pathname.replace(/\/+$/, "") || "/";
  const now = deps.now?.() ?? new Date();
  const started = Date.now();
  let status = 500;
  let ctx: DeviceContext | undefined;
  try {
    let res: Response;
    if (path === "/v1/health" && req.method === "GET") {
      res = json({ ok: true, version: VERSION });
    } else if (path === "/v1/attest/challenge" && req.method === "POST") {
      await ipLimit(req, env.IP_LIMITER);
      res = json(await attestChallenge(env));
    } else if (path === "/v1/attest/register" && req.method === "POST") {
      await ipLimit(req, env.IP_LIMITER);
      await registrationLimit(req, env, now);
      res = json(await attestRegister(parseJson(await readBody(req, 32_000)), env, { roots: deps.attestRoots, now, fetch: deps.fetch }));
    } else if (path === "/v1/quota" && req.method === "GET") {
      await ipLimit(req, env.DEVICE_IP_LIMITER);
      const pre = await preAuthenticate(req, env, now);
      ctx = await authenticateDevice(req, env, path, new Uint8Array(), pre, now, deps.fetch);
      res = json({
        plan: ctx.plan,
        month: ctx.month,
        recipe: quotaStatus(ctx, "recipe"),
        receipt: quotaStatus(ctx, "receipt"),
        recommend: quotaStatus(ctx, "recommend"),
      });
    } else if (DEVICE_ROUTES[path]) {
      if (req.method !== "POST") throw new HttpError(405, "method_not_allowed", "Use POST");
      const route = DEVICE_ROUTES[path];
      await ipLimit(req, env.DEVICE_IP_LIMITER);
      // Reject unauthenticated callers before reading (up to MBs of) body.
      const pre = await preAuthenticate(req, env, now);
      const body = await readBody(req, route.maxBody);
      ctx = await authenticateDevice(req, env, path, body, pre, now, deps.fetch);
      res = json(await route.handler(parseJson(body), env, ctx, deps));
      await markDeviceCheck(ctx);
    } else if (path === "/v1/admin/check" && req.method === "POST") {
      await ipLimit(req, env.IP_LIMITER);
      requireAdmin(req, env);
      res = json({ ok: true });
    } else if (path === "/v1/admin/publish" && req.method === "POST") {
      await ipLimit(req, env.IP_LIMITER);
      requireAdmin(req, env);
      res = json(await adminPublish(parseJson(await readBody(req, 40_000_000)), env, deps));
    } else {
      throw new HttpError(404, "not_found", "No such endpoint");
    }
    status = res.status;
    return res;
  } catch (e) {
    const err = e instanceof HttpError ? e : new HttpError(500, "internal", "Internal error");
    if (!(e instanceof HttpError)) console.error(JSON.stringify({ evt: "unhandled", kind: (e as Error)?.name ?? "Error" }));
    status = err.status;
    if (ctx?.reserved) await releaseReservation(ctx).catch(() => console.error(JSON.stringify({ evt: "release_failed" })));
    return errorResponse(err);
  } finally {
    console.log(JSON.stringify({ evt: "req", path, status, ms: Date.now() - started, plan: ctx?.plan }));
  }
}

export default {
  fetch: (req: Request, env: Env) => handle(req, env),
} satisfies ExportedHandler<Env>;

export { LIMITS };
