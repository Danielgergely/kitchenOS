import { Env } from "../env";
import { HttpError, num, str } from "../http";
import { insertBook, publicUrl, upload } from "../supabase";
import { b64decode, timingSafeEqualStr } from "../util";
import type { Deps } from "./ai";

export function requireAdmin(req: Request, env: Env) {
  if (!env.ADMIN_TOKEN) throw new HttpError(503, "not_configured", "Admin token not set");
  const h = req.headers.get("authorization") ?? "";
  const token = h.startsWith("Bearer ") ? h.slice(7) : "";
  if (!token || !timingSafeEqualStr(token, env.ADMIN_TOKEN)) throw new HttpError(401, "unauthorized", "Bad admin token");
}

const IMG_TYPES = ["image/jpeg", "image/png", "image/webp"];
const ext = (t: string) => (t === "image/png" ? "png" : t === "image/webp" ? "webp" : "jpg");

function image(v: any, field: string): { data: Uint8Array; type: string } | null {
  if (v == null) return null;
  const b64 = str(v.base64, `${field}.base64`, { max: 8_000_000 })!;
  const type = str(v.contentType, `${field}.contentType`, { max: 20, optional: true }) ?? "image/jpeg";
  if (!IMG_TYPES.includes(type)) throw new HttpError(400, "invalid_request", `${field}.contentType must be jpeg, png or webp`);
  try {
    return { data: b64decode(b64), type };
  } catch {
    throw new HttpError(400, "invalid_request", `${field}.base64 is not base64`);
  }
}

export function slugify(s: string): string {
  return s
    .normalize("NFKD")
    .replace(/[\u0300-\u036f]/g, "")
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "_")
    .replace(/^_+|_+$/g, "")
    .slice(0, 60);
}

// --- POST /v1/admin/publish --- (what AdminPublishService does in the app, with the service key)

export async function adminPublish(body: any, env: Env, deps: Deps) {
  const title = str(body.title, "title", { max: 200, min: 1 })!.trim();
  const description = str(body.description, "description", { max: 4000, optional: true }) ?? "A wonderful collection of recipes.";
  const author = str(body.author, "author", { max: 100, optional: true }) ?? "Admin";
  const price = num(body.price, "price", { min: 0, max: 1000 })!;
  const slugIn = str(body.productSlug, "productSlug", { max: 60, optional: true });
  if (slugIn && !/^[a-z0-9_]+$/.test(slugIn)) throw new HttpError(400, "invalid_request", "productSlug may only contain a-z, 0-9 and _");
  const backup = body.backup;
  if (!backup || typeof backup !== "object" || !Array.isArray(backup.books) || !Array.isArray(backup.recipes))
    throw new HttpError(400, "invalid_request", "backup must be a TransferBackup {books, recipes}");
  const cover = image(body.cover, "cover");
  const previewsIn = body.previews ?? [];
  if (!Array.isArray(previewsIn) || previewsIn.length > 5) throw new HttpError(400, "invalid_request", "previews must be an array of at most 5");
  const previews = previewsIn.map((p: any, i: number) => ({
    title: str(p?.title, `previews[${i}].title`, { max: 300 })!,
    timeMinutes: num(p?.timeMinutes, `previews[${i}].timeMinutes`, { min: 0, max: 100_000, int: true })!,
    category: str(p?.category, `previews[${i}].category`, { max: 40 })!,
    image: image(p?.image, `previews[${i}].image`),
  }));
  if (!env.SUPABASE_SERVICE_KEY) throw new HttpError(503, "not_configured", "SUPABASE_SERVICE_KEY is not set");

  const id = crypto.randomUUID();
  const pub = env.STORE_PUBLIC_BUCKET;
  let coverUrl: string | null = null;
  if (cover) {
    const path = `covers/${id}.${ext(cover.type)}`;
    await upload(env, pub, path, cover.data, cover.type, deps.fetch);
    coverUrl = publicUrl(env, pub, path);
  }
  const previewRows = [];
  for (const p of previews) {
    let imageUrl: string | null = null;
    if (p.image) {
      const path = `previews/${id}_${crypto.randomUUID()}.${ext(p.image.type)}`;
      await upload(env, pub, path, p.image.data, p.image.type, deps.fetch);
      imageUrl = publicUrl(env, pub, path);
    }
    previewRows.push({ title: p.title, timeMinutes: p.timeMinutes, category: p.category, imageUrl });
  }

  const json = JSON.stringify(backup);
  const bookPath = `books/${id}.json`;
  await upload(env, env.STORE_PRIVATE_BUCKET, bookPath, json, "application/json", deps.fetch);
  // Free books also go to the public bucket so app versions that read json_download_url keep working.
  let jsonUrl: string | null = null;
  if (price === 0) {
    await upload(env, pub, bookPath, json, "application/json", deps.fetch);
    jsonUrl = publicUrl(env, pub, bookPath);
  }

  const storekitId = price > 0 ? `book.${slugIn || slugify(title) || id.replace(/-/g, "")}` : null;
  const row = await insertBook(
    env,
    {
      id,
      title,
      description,
      author,
      price,
      storekit_id: storekitId,
      cover_image_url: coverUrl,
      json_download_url: jsonUrl,
      is_published: true,
      recipe_count: backup.recipes.length,
      preview_recipes: previewRows,
    },
    deps.fetch,
  );
  return { id, storekitId, book: row };
}
