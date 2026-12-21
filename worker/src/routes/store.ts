import { DeviceContext } from "../device";
import { Env } from "../env";
import { HttpError, str, UUID_RE } from "../http";
import { JwsError, verifyAppleJws } from "../jws";
import { fetchBook, publicExists, publicUrl, signedUrl } from "../supabase";
import type { Deps } from "./ai";

const URL_TTL_S = 300;
// Distinct devices per purchase (Family Sharing + a few reinstalls); Sandbox is App Review / testers.
export const TX_DEVICE_CAP = { production: 10, sandbox: 3 };

// --- POST /v1/store/download ---

export async function storeDownload(body: any, env: Env, ctx: DeviceContext, deps: Deps & { jwsRoots?: Uint8Array[] }) {
  const bookId = str(body.bookId, "bookId", { max: 36 })!.toLowerCase();
  if (!UUID_RE.test(bookId)) throw new HttpError(400, "invalid_request", "bookId must be a UUID");
  const signedTransaction = str(body.signedTransaction, "signedTransaction", { max: 20_000, optional: true });

  const book = await fetchBook(env, bookId, deps.fetch);
  if (!book || !book.is_published) throw new HttpError(404, "not_found", "Book not found");

  let transactionId: string | undefined;
  if (book.price > 0) {
    if (!signedTransaction) throw new HttpError(402, "purchase_required", "This book must be purchased first");
    if (!book.storekit_id) throw new HttpError(409, "store_misconfigured", "Paid book has no product id");
    let p;
    try {
      p = await verifyAppleJws(signedTransaction, { now: ctx.now, roots: deps.jwsRoots });
    } catch (e) {
      throw new HttpError(403, "purchase_invalid", e instanceof JwsError ? e.message : "Invalid transaction");
    }
    if (p.bundleId !== env.BUNDLE_ID) throw new HttpError(403, "purchase_invalid", "Transaction is for another app");
    if (p.productId !== book.storekit_id) throw new HttpError(403, "purchase_invalid", "Transaction is for another product");
    if (p.revocationDate) throw new HttpError(403, "purchase_invalid", "Purchase was refunded or revoked");
    transactionId = p.transactionId;
    const txKey = p.originalTransactionId ?? p.transactionId;
    if (!txKey) throw new HttpError(403, "purchase_invalid", "Transaction has no id");
    const cap = p.environment === "Sandbox" ? TX_DEVICE_CAP.sandbox : TX_DEVICE_CAP.production;
    const stub = env.STATE.get(env.STATE.idFromName(`tx:${txKey}`));
    if (!(await stub.claim({ deviceId: ctx.id, cap, nowMs: ctx.now.getTime() })).ok)
      throw new HttpError(403, "purchase_device_limit", "This purchase is already used on too many devices");
  }

  // Paths come from the id only, never from a URL stored in the row. The old app uploaded
  // books/<UPPERCASE uuid>.json (Swift uuidString); storage keys are case-sensitive.
  const paths = [`books/${bookId}.json`, `books/${bookId.toUpperCase()}.json`];
  const expiresAt = new Date(ctx.now.getTime() + URL_TTL_S * 1000).toISOString();
  if (!env.SUPABASE_SERVICE_KEY) {
    if (book.price > 0) throw new HttpError(503, "not_configured", "Paid downloads need the store service key");
    for (const path of paths) {
      const url = publicUrl(env, env.STORE_PUBLIC_BUCKET, path);
      if (await publicExists(url, deps.fetch)) return { bookId, url, expiresAt: null };
    }
    throw new HttpError(404, "book_file_missing", "Book file not found in storage");
  }
  let url: string | null = null;
  for (const bucket of [env.STORE_PRIVATE_BUCKET, env.STORE_PUBLIC_BUCKET]) {
    for (const path of paths) {
      url ??= await signedUrl(env, bucket, path, URL_TTL_S, deps.fetch);
    }
  }
  if (!url) throw new HttpError(404, "book_file_missing", "Book file not found in storage");
  return { bookId, url, expiresAt, ...(transactionId ? { transactionId } : {}) };
}
