# mealos-api

Cloudflare Worker between MealOS and Gemini / Supabase, so no API key or admin password ships in the app and
paid Recipe Store books need a real purchase. Contracts for the app: [API.md](API.md).

Live: `https://mealos-api.249dw4m8s8.workers.dev` (workers.dev, no custom domain).

## Endpoints

| | auth | quota |
|---|---|---|
| `GET /v1/health` | none | |
| `POST /v1/attest/challenge`, `/v1/attest/register` | none (IP rate limit) | |
| `POST /v1/recipe/extract` | App Attest | 5 / month free |
| `POST /v1/recommend` | App Attest | 30 / month free |
| `POST /v1/receipt/parse` | App Attest | 3 / month free |
| `POST /v1/store/download` | App Attest + StoreKit JWS for paid books | |
| `GET /v1/quota` | App Attest | |
| `POST /v1/admin/check`, `/v1/admin/publish` | `Authorization: Bearer ADMIN_TOKEN` | |

Plus (valid subscription JWS in `X-Subscription`): 300 / month each. Rate limit 20 req/min per device.

## Configuration

`wrangler.toml` vars: `APP_ID` (`S6BT656CHX.com.danielgergely.KitchenOS`), `BUNDLE_ID`, `GEMINI_MODELS`
(fallback chain, comma separated), `STORE_PUBLIC_BUCKET` (`store_assets`), `STORE_PRIVATE_BUCKET` (`store_books`),
`PLUS_SUBSCRIPTION_GROUP_ID` (`placeholder` = Plus off), `APP_ATTEST_ALLOW_DEVELOPMENT` (`true` accepts Xcode
debug-build keys). KV namespace `mealos-api-kv` holds device keys, counters and monthly usage (one record per
device) and attest challenges (5 min TTL).

Secrets (`npx wrangler secret list`):

| secret | status | source |
|---|---|---|
| `GEMINI_API_KEY` | set | `GOOGLE_API_KEY` from `KitchenOS/Config.xcconfig` |
| `SUPABASE_URL` | set | `SUPABASE_URL` from Config.xcconfig |
| `SUPABASE_PUBLISHABLE_KEY` | set | Config.xcconfig (reads the `recipe_books` table) |
| `ADMIN_TOKEN` | set | random; macOS Keychain `mealos-api-admin-token` (account `mealos`) |
| `DEV_BYPASS_TOKEN` | set | random; Keychain `mealos-api-dev-bypass`. Delete the secret to turn the bypass off |
| `SUPABASE_SERVICE_KEY` | **missing** | Supabase → Project Settings → API → `service_role` key |

Read a token: `security find-generic-password -s mealos-api-admin-token -a mealos -w`.

## Deploy

```bash
cd worker
nvm use            # Node 24 (wrangler needs >= 22.19)
npm ci
npm test           # vitest
npm run typecheck
npx wrangler deploy
```

Set a secret without it touching disk or shell history, e.g.
`pbpaste | npx wrangler secret put SUPABASE_SERVICE_KEY`. Logs: `npx wrangler tail` (only path, status, timing,
plan and model names are logged; never keys, bodies or device ids).

## What Daniel must do

1. **Supabase project doesn't resolve.** On 21 Dec 2026 the `SUPABASE_URL` host from Config.xcconfig is NXDOMAIN on public DNS (1.1.1.1, 8.8.8.8)
   so the store endpoints return `502 store_unavailable` (the app's Recipe Store is affected the same
   way). Restore/unpause the project, or update the URL: `… | npx wrangler secret put SUPABASE_URL`.
2. **Set `SUPABASE_SERVICE_KEY`** (see above). Without it, paid downloads and `/v1/admin/publish` return
   `503 not_configured`; free downloads fall back to the public URL.
3. **Close the free-download hole in Supabase** (the Worker alone can't):
   - Create a **private** bucket `store_books`. Move every paid book's `store_assets/books/<id>.json` there
     (same file name; the old app wrote the id in UPPERCASE, keep it as is), then delete it from `store_assets`.
     The Worker tries `store_books/books/<id>.json` (lower, then upper case) and falls back to `store_assets`.
   - Set `json_download_url = null` on paid rows.
   - RLS: the app publishes with the publishable key today, so anonymous insert/upload must be open. Restrict
     `recipe_books` to `select` for `anon` (where `is_published`), and remove anon `insert`/`update` on the
     table and on `storage.objects` for `store_assets`. Publishing then only works through the Worker.
4. **App Store Connect**: create one non-consumable IAP per paid book with product id = `recipe_books.storekit_id`
   (`book.<slug>` for books published through the Worker; for old rows either rename the row's `storekit_id` or
   use its `com.kitchenos.…` value). Create the Plus subscription group later and put its id in
   `PLUS_SUBSCRIPTION_GROUP_ID`.
5. **After the app ships with the Worker integration**: rotate the Gemini key in Google AI Studio (the old one
   is in every shipped build), put the new one in the Worker only
   (`… | npx wrangler secret put GEMINI_API_KEY`), and remove `GOOGLE_API_KEY` and `ADMIN_PASSWORD` from
   Config.xcconfig, Info.plist, `ci_scripts/ci_post_clone.sh` and the Xcode Cloud environment.
6. For App Store builds consider `APP_ATTEST_ALLOW_DEVELOPMENT = "false"` and deleting `DEV_BYPASS_TOKEN` once
   simulator testing is done.

## Known limits

- KV is eventually consistent and not atomic: the assertion counter and quotas are best-effort (parallel
  requests from one device can be counted once). The app serialises requests per device.
- KV writes: every authenticated request writes the device record once, and every attest challenge writes
  once. The Workers Free plan allows about 1,000 KV writes a day; past that, writes fail, which is logged
  (`kv_write_failed`) but not surfaced, so quotas silently stop counting. Check the plan before launch
  (Workers Paid: 1M writes a month included).
- Quotas are per App Attest key. Deleting and reinstalling the app creates a new key and a fresh free quota.
  DeviceCheck's two per-device bits could close this later.
- Plus is accepted from any device holding a valid subscription JWS; binding it to `appAccountToken` or the
  App Store Server API (notifications v2) is the next step when the subscription launches.
- Gemini model names change; if all of `GEMINI_MODELS` fail the API returns `502 ai_unavailable`. Update the
  var and redeploy.
