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

Plus (valid subscription JWS in `X-Subscription`): 300 / month each. Rate limits: 20 req/min per device,
120/min per IP on device routes, 30/min per IP on attest/admin, 20 registrations per IP (IPv6 /64) per day.
A paid book's purchase unlocks downloads on at most 10 devices (Sandbox: 3). The dev bypass is pinned to one
device (`dev-bypass`), so all simulators share one free quota.

## Configuration

`wrangler.toml` vars: `APP_ID` (`S6BT656CHX.com.danielgergely.KitchenOS`), `BUNDLE_ID`, `GEMINI_MODELS`
(fallback chain, comma separated), `STORE_PUBLIC_BUCKET` (`store_assets`), `STORE_PRIVATE_BUCKET` (`store_books`),
`PLUS_SUBSCRIPTION_GROUP_ID` (`placeholder` = Plus off), `APP_ATTEST_ALLOW_DEVELOPMENT` (`true` accepts Xcode
debug-build keys).

Storage:
- KV `mealos-api-kv`: attested public keys (written once at registration) and attest challenges (5 min TTL).
- Durable Object `MealState` (SQLite-backed, free plan OK), one instance per name:
  `dev:<keyId>` = assertion counter, monthly usage, per-minute limit, DeviceCheck token;
  `reg:<ip>` = registrations today; `tx:<originalTransactionId>` = devices that downloaded with it.
  Every method is synchronous inside the object, so check-and-increment is atomic. Old KV device records
  (counter + usage) seed the object on first access.

Secrets (`npx wrangler secret list`):

| secret | status | source |
|---|---|---|
| `GEMINI_API_KEY` | set | `GOOGLE_API_KEY` from `KitchenOS/Config.xcconfig` |
| `SUPABASE_URL` | set | `SUPABASE_URL` from Config.xcconfig |
| `SUPABASE_PUBLISHABLE_KEY` | set | Config.xcconfig (reads the `recipe_books` table) |
| `ADMIN_TOKEN` | set | random; macOS Keychain `mealos-api-admin-token` (account `mealos`) |
| `DEV_BYPASS_TOKEN` | set | random; Keychain `mealos-api-dev-bypass`. Delete the secret to turn the bypass off |
| `SUPABASE_SERVICE_KEY` | **missing** | Supabase → Project Settings → API → `service_role` key |
| `DEVICECHECK_KEY_ID`, `DEVICECHECK_PRIVATE_KEY`, `APPLE_TEAM_ID` | optional, missing | see DeviceCheck below |

### DeviceCheck (optional: keeps the free quota across reinstalls)

A reinstall creates a new App Attest key and so a new device with a fresh quota. With DeviceCheck, Apple keeps
two bits per physical device: bit0 = free recipe imports used up, bit1 = free receipt scans used up, both valid
for the month in `last_update_time`. At `/v1/attest/register` the Worker reads the bits (if the app sent
`deviceCheckToken`) and starts the new device with those kinds used up; when a device uses its last free unit,
the Worker sets the bit (after the request succeeded) with the request's `X-DeviceCheck-Token`, else the token
stored at registration.

1. developer.apple.com → Keys → new key with **DeviceCheck** → download the `.p8` (once) and note the Key ID.
2. `npx wrangler secret put DEVICECHECK_KEY_ID`, `cat AuthKey_XXXX.p8 | npx wrangler secret put DEVICECHECK_PRIVATE_KEY`,
   `npx wrangler secret put APPLE_TEAM_ID` (`S6BT656CHX`).
3. App: send `deviceCheckToken` (`DCDevice.current.generateToken()`, base64) in the register body, and ideally a
   fresh one as `X-DeviceCheck-Token` on recipe/receipt requests.

Without the three secrets or the token, this is skipped; Apple errors fail open. Caveats: DeviceCheck tokens are
short-lived, so marking with the stored registration token can fail (logged as `devicecheck_failed`); untested
against the real Apple service. And the field is optional, so a modified client can leave it out.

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

## Launch checklist

- [ ] `APP_ATTEST_ALLOW_DEVELOPMENT = "false"` in `wrangler.toml` (only App Store / TestFlight keys), redeploy.
- [ ] `npx wrangler secret delete DEV_BYPASS_TOKEN`, or keep developing against a separate staging Worker
      (`mealos-api-staging`: add an `[env.staging]` block with its own KV namespace, deploy with `--env staging`) and leave the bypass off in production.
- [ ] Supabase: private `store_books` bucket for paid books, RLS locked down (see 3. above), `SUPABASE_SERVICE_KEY` set.
- [ ] DeviceCheck secrets set and the app sending `deviceCheckToken` (then consider making it required).
- [ ] Rotate the Gemini key (see 5.).
- [ ] Workers plan. Free plan per day: 100k Worker requests, 100k Durable Object requests (every device request
      makes 1, AI requests 2, failed AI requests 3), 1,000 KV writes (now only registrations + challenges: about
      2 per install). Past a free limit requests fail. Workers Paid ($5/month) lifts all of these; worth it once
      daily active devices reach the low thousands.

## Known limits

- Quotas are per App Attest key; without DeviceCheck a reinstall gets a fresh free quota.
- One purchase can unlock a book on 10 devices at a time (Family Sharing headroom); a device unused for 180 days
  frees its slot. A buyer with many reinstalls in a short time could hit the cap.
- Plus is accepted from any device holding a valid subscription JWS; binding it to `appAccountToken` or the
  App Store Server API (notifications v2) is the next step when the subscription launches.
- Per-IP limits use `cf-connecting-ip`; carrier NAT can put many users behind one IP (hence the loose 120/min).
- Gemini model names change; if all of `GEMINI_MODELS` fail the API returns `502 ai_unavailable`. Update the
  var and redeploy.
