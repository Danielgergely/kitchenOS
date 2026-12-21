import { authenticateDevice, DeviceContext, LIMITS, quotaStatus, saveDevice } from "./device";
import { Env } from "./env";
import { errorResponse, HttpError, json, parseJson, readBody } from "./http";
import { adminPublish, requireAdmin } from "./routes/admin";
import { Deps, receiptParse, recipeExtract, recommend } from "./routes/ai";
import { attestChallenge, attestRegister } from "./routes/attest";
import { storeDownload } from "./routes/store";

export const VERSION = "1.0.0";

export interface AppDeps extends Deps {
  now?: () => Date;
  jwsRoots?: Uint8Array[];
  attestRoots?: Uint8Array[];
}

type DeviceHandler = (body: any, env: Env, ctx: DeviceContext, deps: AppDeps) => Promise<unknown>;

const DEVICE_ROUTES: Record<string, { handler: DeviceHandler; maxBody: number }> = {
  "/v1/recipe/extract": { handler: recipeExtract, maxBody: 10_000_000 },
  "/v1/recommend": { handler: recommend, maxBody: 512_000 },
  "/v1/receipt/parse": { handler: receiptParse, maxBody: 128_000 },
  "/v1/store/download": { handler: storeDownload, maxBody: 32_000 },
};

async function ipLimit(req: Request, env: Env) {
  if (!env.IP_LIMITER) return;
  const ip = req.headers.get("cf-connecting-ip") ?? "unknown";
  const { success } = await env.IP_LIMITER.limit({ key: ip });
  if (!success) throw new HttpError(429, "rate_limited", "Too many requests, slow down", { retryAfter: 60 });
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
      await ipLimit(req, env);
      res = json(await attestChallenge(env));
    } else if (path === "/v1/attest/register" && req.method === "POST") {
      await ipLimit(req, env);
      res = json(await attestRegister(parseJson(await readBody(req, 32_000)), env, { roots: deps.attestRoots, now }));
    } else if (path === "/v1/quota" && req.method === "GET") {
      ctx = await authenticateDevice(req, env, path, new Uint8Array(), now);
      res = json({
        plan: ctx.plan,
        month: ctx.record.month,
        recipe: quotaStatus(ctx, "recipe"),
        receipt: quotaStatus(ctx, "receipt"),
        recommend: quotaStatus(ctx, "recommend"),
      });
    } else if (DEVICE_ROUTES[path]) {
      if (req.method !== "POST") throw new HttpError(405, "method_not_allowed", "Use POST");
      const route = DEVICE_ROUTES[path];
      const body = await readBody(req, route.maxBody);
      ctx = await authenticateDevice(req, env, path, body, now);
      res = json(await route.handler(parseJson(body), env, ctx, deps));
    } else if (path === "/v1/admin/check" && req.method === "POST") {
      await ipLimit(req, env);
      requireAdmin(req, env);
      res = json({ ok: true });
    } else if (path === "/v1/admin/publish" && req.method === "POST") {
      await ipLimit(req, env);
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
    return errorResponse(err);
  } finally {
    // The assertion counter advanced (and usage may have), so persist once per request.
    if (ctx) await saveDevice(env, ctx).catch(() => console.error(JSON.stringify({ evt: "kv_write_failed" })));
    console.log(JSON.stringify({ evt: "req", path, status, ms: Date.now() - started, plan: ctx?.plan }));
  }
}

export default {
  fetch: (req: Request, env: Env) => handle(req, env),
} satisfies ExportedHandler<Env>;

export { LIMITS };
