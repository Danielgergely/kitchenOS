# mealos-api: request/response contracts

Base URL: `https://mealos-api.249dw4m8s8.workers.dev` (workers.dev, no custom domain yet).
All bodies are JSON (`content-type: application/json`), UTF-8. All responses are JSON.

## Errors

Every non-2xx response:

```json
{ "error": "<code>", "message": "human readable", ...extra }
```

| status | error | when |
|---|---|---|
| 400 | `invalid_json`, `invalid_request` | malformed body or a field fails validation (`message` names the field) |
| 401 | `unauthorized`, `unknown_device` | missing/invalid App Attest assertion, unregistered key, bad bypass/admin token |
| 401 | `challenge_invalid`, `attestation_invalid` | `/attest/register` only |
| 402 | `purchase_required` | paid book without `signedTransaction` |
| 403 | `purchase_invalid` | JWS fails verification, wrong product/app, refunded |
| 403 | `purchase_device_limit` | this purchase (`originalTransactionId`) was already downloaded on 10 other devices (3 in Sandbox); devices unused for 180 days drop off |
| 404 | `not_found`, `book_file_missing` | |
| 409 | `store_misconfigured` | paid book row without `storekit_id` |
| 413 | `payload_too_large` | body over the endpoint's cap (recipe/extract 8.6 MB, recommend 512 KB, receipt/parse 128 KB, store/download 32 KB) |
| 429 | `quota_exceeded` | extra: `kind`, `plan`, `quota`, `used`, `resetsAt` (ISO, first day of next month UTC) |
| 429 | `rate_limited` | more than 20 req/min per device, 120/min per IP on device routes, 30/min per IP on attest/admin, 20 registrations per IP (IPv6: per /64) per day. extra: `retryAfter` (s) |
| 502 | `ai_unavailable`, `ai_bad_output`, `store_unavailable` | upstream failed; quota is NOT charged |
| 503 | `not_configured` | a secret the endpoint needs isn't set |

On `429 quota_exceeded` the app should fall back to its free on-device path (Foundation Models / rules) and show the reset date.

## Device authentication (App Attest)

Needed by: `/v1/recipe/extract`, `/v1/recommend`, `/v1/receipt/parse`, `/v1/store/download`, `/v1/quota`.

### One-time registration (per install / per key)

1. `POST /v1/attest/challenge` (no body) → `{ "challenge": "<43 chars base64url>", "expiresIn": 300 }`
2. On device: `keyId = try await DCAppAttestService.shared.generateKey()`
   `attestation = try await attestKey(keyId, clientDataHash: Data(SHA256.hash(data: Data(challenge.utf8))))`
   (hash the **UTF-8 bytes of the challenge string**, not its base64-decoded bytes)
3. `POST /v1/attest/register`
   ```json
   { "keyId": "<keyId as returned by generateKey (base64)>", "attestation": "<attestation.base64EncodedString()>", "challenge": "<same challenge>",
     "deviceCheckToken": "<optional: DCDevice.current.generateToken().base64EncodedString()>" }
   ```
   `deviceCheckToken` is optional. When sent (and the server has DeviceCheck configured), a reinstall on a
   device that already used up its free recipe imports or receipt scans this month starts with them used up.
   → `{ "ok": true, "environment": "production" | "development" }`

Store `keyId` in the Keychain. If a request returns `401 unknown_device` (e.g. the server lost the key), generate a new key and register again. If `generateKey`/`attestKey` throws `DCError.serverUnavailable`, retry later; `DCError.invalidKey` → new key.

App setup: add the **App Attest** capability (entitlement `com.apple.developer.devicecheck.appattest-environment`;
`development` for debug builds, `production` for TestFlight/App Store). Check `DCAppAttestService.shared.isSupported`
first; when it is false (simulator, some old devices) use the dev bypass in debug builds or the on-device path.

### Every authenticated request

Headers:

| header | value |
|---|---|
| `X-Device-Key` | the keyId (base64) |
| `X-Request-Time` | Unix time in seconds, e.g. `1766349000` (must be within ±5 min of server time) |
| `X-Assertion` | `assertion.base64EncodedString()` from `generateAssertion(keyId, clientDataHash:)` |
| `X-Subscription` | optional: the Plus subscription's `Transaction.jwsRepresentation` (see Plus) |
| `X-DeviceCheck-Token` | optional: a fresh `DCDevice.current.generateToken()` (base64); used to mark this device when it uses its last free recipe import / receipt scan of the month |

`clientDataHash = SHA256(clientData)` where `clientData` is the UTF-8 string

```
"<METHOD> <PATH>\n<X-Request-Time>\n<lowercase hex SHA256 of the exact body bytes sent>"
```

e.g. `"POST /v1/receipt/parse\n1766349000\n9f86d0…"`. For `GET` (empty body) hash the empty data
(`e3b0c442…b855`). PATH has no host and no query, no trailing slash.

Send requests **one at a time per device** (serialise them in an actor): the assertion counter must increase
strictly and the server enforces it atomically, so a request whose counter is not higher than the last accepted
one fails with 401 (retry once with a fresh assertion). Requests without these headers (or the dev bypass) are
rejected before the body is read.

### Simulator / dev builds

App Attest isn't available in the simulator. Instead send:

| header | value |
|---|---|
| `X-Dev-Bypass` | the DEV_BYPASS_TOKEN (Keychain item `mealos-api-dev-bypass`; never ship it in a release build) |
| `X-Dev-Device` | accepted and ignored |

All bypass requests share one device (`dev-bypass`): one free quota and one rate limit for every simulator.

## Plans and quotas

Per device per calendar month (UTC):

| kind | endpoint | free | plus |
|---|---|---|---|
| `recipe` | `/v1/recipe/extract` | 5 | 300 |
| `receipt` | `/v1/receipt/parse` | 3 | 300 |
| `recommend` | `/v1/recommend` | 30 | 300 |

Only successful responses are charged. **Plus**: send `X-Subscription: <jwsRepresentation>` of the current
auto-renewable subscription transaction. It counts when the JWS verifies (Apple chain), `bundleId` matches,
`subscriptionGroupIdentifier` equals the server's `PLUS_SUBSCRIPTION_GROUP_ID`, `expiresDate` is in the future and
there is no `revocationDate`. Until the group id is configured (currently `placeholder`) everyone is free.

### `GET /v1/quota`

→
```json
{ "plan": "free", "month": "2026-12",
  "recipe":    { "quota": 5,  "used": 1, "resetsAt": "2027-01-01T00:00:00.000Z" },
  "receipt":   { "quota": 3,  "used": 0, "resetsAt": "…" },
  "recommend": { "quota": 30, "used": 0, "resetsAt": "…" } }
```

## `POST /v1/recipe/extract`

Body cap 10 MB.

```json
{
  "source": "photo" | "text" | "url",
  "text": "…",                 // required unless imageBase64 is given; up to 400 000 chars
  "imageBase64": "…",          // optional, source "photo" only (JPEG ~1600px, q 0.85 is plenty)
  "imageMimeType": "image/jpeg", // image/jpeg | image/png | image/webp | image/heic
  "language": "German",        // RecipeLanguage name ("German") or code/locale ("de", "de_CH"); default English
  "availableTags": ["Vegetarian", "Quick"]  // the user's tag names; output tags are limited to these
}
```

- `source: "url"`: send the page **HTML** in `text` (only when JSON-LD extraction failed on device); `imageUrl` may be returned (og:image).
  If the HTML is longer than 400 000 characters, send `WebPageText.readableText(fromHTML:)` instead (keep its `og:image:` line).
- `source: "photo"`: send `imageBase64` (best) and/or the OCR text in `text`. `imageUrl` is always `null`.
- `source: "text"`: pasted / Notes text. `imageUrl` is always `null`.

Response (200) = the app's `ExtractedRecipe`, every key present:

```json
{ "title": "Rösti", "summary": "…", "instructions": "Step 1…\nStep 2…",
  "prepTime": 10, "cookTime": 20, "type": "Main Dish",
  "tags": ["Vegetarian"],
  "ingredients": [ { "name": "potato", "amount": 500, "unit": "g" } ],
  "imageUrl": null }
```

`type` ∈ `Starter, Soup, Salad, Main Dish, Desert, Snack, Side, Other` (unknown → `Other`).
`unit` ∈ `mg g kg ml dl l piece slice pack tsp tbsp cup lbs oz` (unknown → `piece`). `amount` > 0 (missing → 1).

## `POST /v1/recommend`

Body cap 512 KB. The server builds the prompt (same wording as `AIService.recommendFromLibrary`).

```json
{
  "context": { "mealType": "Dinner", "timeOverride": 30, "vibe": "cozy", "includedIngredients": "leek" },
  "preferences": {
    "cookingSkillLevel": "Beginner", "dietaryPreferences": "None",
    "allergies": ["peanuts"], "dislikedIngredients": [], "favoriteIngredients": [], "favoriteTags": [],
    "targetDailyCalories": 2200, "planLeftovers": false, "maxPrepTimeMinutes": 60
  },
  "upcomingMeals": ["Lasagne"],          // displayTitle of upcoming planned meals
  "pastMeals": ["Pizza"],                // displayTitle of recent meals
  "householdHints": ["The household liked: Lasagne"],  // optional, ≤ 12 × 400 chars; tastes from 👍/👎 votes, no names
  "recipes": [ { "id": "<UUID string>", "title": "…", "type": "Main Dish", "totalMinutes": 45, "summary": "…" } ]
}
```

Use the Swift enums' `rawValue`s for `mealType`, `cookingSkillLevel`, `dietaryPreferences`, `type`.
Optional: `timeOverride`, `targetDailyCalories`, `maxPrepTimeMinutes` (omit or null). `recipes`: 1-500 items.

Response (200) = `[LibraryRecommendationResult]`: up to 3 (fewer if the catalog is smaller or the model returned
ids not in the catalog; never ids outside it, never duplicates):

```json
[ { "recipeId": "<UUID from the catalog>", "reason": "…" } ]
```

## `POST /v1/receipt/parse`

Body cap 128 KB. OCR happens on device (`TextRecognizer`), only the lines are sent.

```json
{ "lines": ["M-Bud Rahm 2.5dl 1.95", "2 x 1.40", "…"],   // 1-300 lines, each ≤ 300 chars, top-to-bottom order
  "locale": "de_CH",        // optional, default en_US; Locale.current.identifier
  "currency": "CHF",        // optional ISO code
  "language": "English" }   // optional; item names are written in this language. Default: the locale's language
```

Response (200):

```json
{ "items": [
  { "name": "cream", "amount": 2.5, "unit": "dl", "area": "fridge", "keepsDays": 10, "isFood": true,
    "sourceLine": "M-Bud Rahm 2.5dl 1.95" },
  { "name": "bag", "amount": 1, "unit": "piece", "area": "cupboard", "keepsDays": 365, "isFood": false,
    "sourceLine": "Tragtasche 0.30" }
] }
```

- `name`: generic, singular, lower case, in the requested language, without brand/size.
- `unit`: same values as `Unit` raw values. Count lines ("2 x 1.40") are folded into the product above.
- `area` ∈ `fridge | freezer | cupboard | spices`. `keepsDays`: integer 0-3650, unopened shelf-life estimate.
- `isFood: false` = bags, deposit, discounts, non-food products. Show them as "skipped", don't add to the pantry.
  Totals, payment, VAT and header lines are not returned at all.
- `sourceLine`: the line(s) it came from (joined with ` / `), for the review screen.
- `items` can be empty (nothing recognisable). The user should review before saving.

## `POST /v1/store/download`

Body cap 32 KB. Device auth required; no quota.

```json
{ "bookId": "<StoreRecipeBook.id UUID>",
  "signedTransaction": "<Transaction.jwsRepresentation>" }   // required for paid books (price > 0)
```

For paid books the server verifies the JWS (Apple Root CA G3 chain, Apple marker OIDs, ES256), then checks
`bundleId == com.danielgergely.KitchenOS`, `productId == recipe_books.storekit_id`, no `revocationDate`.
Sandbox/TestFlight transactions are accepted. Transactions from an Xcode `.storekit` configuration file are
signed by a local Xcode certificate and get `403 purchase_invalid`: test paid books with a Sandbox account or TestFlight. After `Product.purchase()` use the `VerificationResult`'s
`jwsRepresentation`; for restore use `Transaction.currentEntitlements` / `Transaction.latest(for:)`.

Response (200):

```json
{ "bookId": "…", "url": "https://…/storage/v1/object/sign/store_books/books/<id>.json?token=…",
  "expiresAt": "2026-12-21T21:05:00.000Z", "transactionId": "2000000…" }
```

GET `url` (no headers) within 5 minutes → the `TransferBackup` JSON, as today. `expiresAt` is `null` for a public
URL (free book while the service key isn't configured). Ignore `json_download_url` from the table from now on.

StoreKit product ids: `recipe_books.storekit_id` is the App Store product id. Books published through
`/v1/admin/publish` get `book.<slug>` (e.g. `book.pasta_night`). Books published by the old app code have
`com.kitchenos.<title>`; they work as long as the App Store Connect product uses that same id.

## Admin

Header `Authorization: Bearer <ADMIN_TOKEN>` (Keychain item `mealos-api-admin-token`). Replaces `ADMIN_PASSWORD`
and the app's direct Supabase writes. The app should ask for the token once (Settings → Admin) and keep it in
the Keychain, never in the bundle.

### `POST /v1/admin/check`

No body → `{ "ok": true }` or 401. Use it to unlock admin mode.

### `POST /v1/admin/publish`

Body cap 40 MB.

```json
{
  "title": "Pasta Night",
  "description": "…",                  // optional
  "author": "Admin",                   // optional
  "price": 3.0,                        // 0 = free
  "productSlug": "pasta_night",        // optional [a-z0-9_]; default slug of the title → storekit_id "book.pasta_night"
  "cover": { "base64": "…", "contentType": "image/jpeg" },                    // optional
  "previews": [ { "title": "…", "timeMinutes": 25, "category": "Main Dish",
                  "image": { "base64": "…", "contentType": "image/jpeg" } } ], // ≤ 5, image optional
  "backup": { "books": [ … ], "recipes": [ … ] }   // TransferBackup, exactly what DataExchangeService exports
}
```

Response (200): `{ "id": "<new UUID>", "storekitId": "book.pasta_night" | null, "book": { …inserted recipe_books row… } }`

The book JSON goes to the private bucket; free books are also copied to the public bucket and get a
`json_download_url` so older app builds keep working. Compress images on device first (as today, JPEG q 0.3).

## `GET /v1/health`

→ `{ "ok": true, "version": "1.0.0" }`
