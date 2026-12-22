# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Build & Deploy

```bash
# Build (release, for device) — local check only
xcodebuild -scheme KitchenOS -destination 'generic/platform=iOS' -configuration Release build
```

**Release = push to `master`.** Xcode Cloud's Release Workflow archives and uploads
to App Store Connect, and sets the build number itself (next build number lives in
App Store Connect → Xcode Cloud → Settings). Never archive/upload by hand or bump
`CURRENT_PROJECT_VERSION`: a manual upload takes a number Xcode Cloud then reuses,
and its upload fails with "The bundle version must be higher than the previously
uploaded version". `ci_scripts/ci_post_clone.sh` writes `Config.xcconfig` from the
workflow's environment variables. Submitting for App Store review happens in App
Store Connect.

## Tests

`KitchenOSTests` holds the smart-ingredient suite (normalization, unit/density
conversion, shopping-list aggregation) and `PantryTests` (stock, cooking, receipts). `KitchenOSUITests` has `WeekPagerTests` (run on an iPhone and an iPad) and `PromoTourTests`, which drives the app for the promo video and skips itself unless `TEST_RUNNER_PROMO_PHOTOS` is set.

```bash
xcodebuild test -scheme KitchenOS -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M5)' -only-testing:KitchenOSTests
```

Pick a device that exists for the installed runtime — `xcrun simctl list devices available`.

**CloudKit in the simulator:** simulator builds are signed without entitlements, and
`CKContainer(identifier:)` *traps* (doesn't throw) when the iCloud entitlement is
missing, which used to kill the app on launch and take the unit tests with it —
they run in the app as host. `CloudKitAvailability` gates container creation on
`targetEnvironment(simulator)`, so sharing no-ops there. Device builds always have
the entitlement, so `isAvailable` is unconditionally true and CloudKit behaves
exactly as before. Set `KITCHENOS_ENABLE_CLOUDKIT=1` in the scheme to opt back in.

## Architecture

**Stack:** SwiftUI + SwiftData + CloudKit, targeting iPadOS. The app is called MealOS in user-facing copy but KitchenOS in code/bundle ID.

**Navigation:** `ContentView` hosts one `TabView` (`AppTab`: Today, Plan, Recipes, Shopping, Pantry) on every device, so folding or resizing keeps the open screen and sheet. Cookbooks and the Recipe Store are chips inside Recipes; Settings opens from Today. Screens switch layout by their own width (`onGeometryChange`, 700 pt and up = wide), never by size class or device. `PlanDesk` holds everything a planned meal can open (recipe, picker, vote, cook mode, toast) and is shared by Today and Plan.

**Design system ("Colour Blocks"):** `Design/Theme.swift` (colours, `BlockStyle`, rounded `Font.block`) and `Design/Blocks.swift` (plates, buttons, chips, `ThemedForm`/`ThemedList`). Each meal has its colour (breakfast yellow, lunch green, dinner aubergine, snack orange); recipes and books get a stable one from their title. Use these instead of system colours; new sheets use `ThemedForm`.

**iPhone Duo:** outer 466×678 pt (iOS puts the tab bar on the right edge), inner 951×669 pt. Horizontal scroll views draw under the side bar, so clip them.

**Design checks (DEBUG):** `-seedSampleData -samplePhotos <folder>` fills the app (photos stay on the Mac, `design/photos`), `-debugTab <tab>`, `-debugScreen recipe|cook|editor|cookbooks|day|pastDay|vote|receipt|pantryEditor|storeBook`, `-debugSettings YES` (+ `-debugScreen household|memberEditor`), `-debugSheet <name>` (see `DebugSheet.swift`).

**Persistence:** SwiftData with `cloudKitDatabase: .automatic` syncs 11 `@Model` types to the private CloudKit database automatically. The iCloud container is `iCloud.com.danielgergely.KitchenOS`. SwiftData's automatic sync only mirrors the *private* database. `RecordDeduplicator` merges duplicate `Day`/`UserPreferences` rows by moving and copying only — it never deletes a Day (the cascade would take meals still syncing) or a profile.

**Schema versions** (`Models/SchemaVersions.swift`, `CurrentSchema` alias): V1 = build ≤43, frozen as nested copies; V2 (not shipped yet, so still edited in place) adds `PantryItem`, `HouseholdMember`, `MealVote`, `PlannedMeal.cookedAt/makesExtra/votes`, `Recipe.servings` and `ShoppingItem.fromPlan/coveredByPantry/pantryAddedAt` (lightweight stage). Before changing any `@Model`, freeze the current version the same way and add a stage. CloudKit rules: no `.unique`, every property defaulted or optional, enums on new models as raw strings. New record types/fields must be deployed to the production CloudKit schema.

**Pantry:** `PantryService` (singleton) wraps the pure logic in `PantryStock.swift` (merge by `IngredientNormalizer` key + `UnitConverter`, expiry defaults in `PantryExpiry`, cook/undo in `PantryCooking`, week-plan list in `ShoppingListBuilder`) and `ReceiptScanning.swift`. Receipts: `TextRecognizer.receiptRows` (Vision, observations grouped into rows) → Worker `parseReceipt` → `OnDeviceModel.parseReceipt` → `ReceiptTextParser` rules; the user reviews `ReceiptCandidate`s before saving. Staples are never deducted and count as at home unless `isOut`. "Add Meals from Plan" replaces the unchecked `fromPlan` shopping items; covered ones show under "Already at home". Portions: `PantryCooking.scale(for:)` = meal people (`guestCount`) ÷ `Recipe.servings` when both are set, else 1, ×2 for "Make Extra for Tomorrow" (`makesExtra`); shopping, cooking and the leftover planner all use it. `SchemaUpgradeTests` opens a V1 store under the current schema. Every unit bridge (add, take, shopping subtract, pack purchase, leftover planner) goes through `IngredientUnits` (catalog density, else the pack's; pieces ↔ grams via `gramsPerPiece`; "pack" = pack size), so they all agree. Known limit: the same meal cooked on two devices before they sync deducts twice (each device's `cookedAt` guard only sees its own state).

**Nothing left over:** `PackSizes` (bundled retail pack sizes for ~80 perishables + aliases the normalizer uses; user overrides in UserDefaults `packSizeOverrides`) → `LeftoverPlanner` (pure: per perishable, day by day, pantry first, whole packs bought, opened rests keep `openedKeepDays`; leftovers + score = share of bought packs used) → `LeftoverSuggester` (library recipes using ≥25 % of a leftover in a free lunch/dinner before it spoils; DietaryFilter, planned recipes skipped, ties by `RuleBasedRecommender.preference`). `LeftoverReport.build` feeds both from SwiftData for `LeftoversPanel` (Week Plan, My Plan only) and `TodayTile`. Checking off a plan row stocks the whole pack (`ShoppingListBuilder.boughtQuantity`), so the rest after cooking stays in the pantry; cooking caps its use-by at the opened keep-days, and opened rests no meal uses are listed as "in the pantry".

**Household vote:** `HouseholdMember` (Settings → Household; "Me" has the fixed id `HouseholdMember.meID` on every device, twins collapse in `HouseholdStore.roster`, never deleted) and `MealVote` (memberID, value +1/-1/0, createdAt, recipeID; cascade from `PlannedMeal.votes`). Clearing writes 0 instead of deleting; `VoteResolver` takes the latest row per member (tie → higher value). `RecordDeduplicator` moves votes off a meal twin before deleting it. Pure math in `HouseholdTaste.swift`: `TasteProfile` (recipe/tag/ingredient sums, 60-day half-life), `HouseholdTaste.score` = sum of members' predicted liking + boost for the fairness member (has voted, oldest last 👍, ≥3 days ago), `FairnessHint`. It feeds `RuleBasedRecommender.preference` (×1.5; so leftovers too), AI recommend `householdHints` (no names; Worker field) and the fairness hint (Plan + Today). Voting UI: card context menu "How Was It?" (meals up to today), "How was it?" row on compact day pages after `MealTiming.hour`, chips on cards. The debug seeder adds Me/Mia/Leo with a week of votes.

**Shared meal plan:** A separate CloudKit layer (not SwiftData) handles household sharing:
- `CloudKitSharingCoordinator` (singleton) manages the zone-level `CKShare` for the dedicated `KitchenOS.sharedPlan` zone — *not* SwiftData's `com.apple.coredata.cloudkit.zone`. The owner creates the share; participants accept via a URL. `ownsSharedPlan` / `isInSharedPlan` on the coordinator are the single source of truth for which side the device is on.
- `SharedPlanService` (singleton, `@Observable`) reads/writes to `sharedCloudDatabase` directly via CloudKit API — this data never touches SwiftData. It uses `CKFetchRecordZoneChangesOperation` (not `CKQuery`) to avoid needing queryable-field indices in production.
- NSPersistentCloudKitContainer stores records with a `CD_` prefix: entity `PlannedMeal` → record type `CD_PlannedMeal`, field `notes` → CloudKit key `CD_notes`.
- Meals are cached on disk per (scope, zone) with the zone change token (`SharedPlanCache`), so refreshes fetch deltas. A participant's zone ID and the owner's name are stored at accept (`JoinedPlan`); `zoneNotFound`/`userDeletedZone` on refresh means access was revoked and clears the joined state. Pure pieces live in `SharedPlanModel.swift` and are unit tested.
- The share is invite-only (`publicPermission = .none`): each invite is a one-time URL participant. Silent pushes come from `SharedPlanSubscriptions` (zone subscription for the owner, database subscription on the shared DB for participants). New `SharedMeal` fields (`thumbnail`, `guestCount`, `votes`) must be deployed to the production CloudKit schema.
- `SharedMeal.votes` is a JSON string `{ userRecordName: {name, value, at} }`. A vote edit always saves on the full record (never system fields only, or the map would be overwritten) and merges only its own key, newer `at` wins. Shared votes don't feed taste profiles (no participant ↔ member link).
- `WeekPlanView` toggles between `PlanSource.mine` (SwiftData, `MyDayMeals`) and `PlanSource.shared` (`SharedDayMeals`, backed by `SharedPlanService`). The toggle appears for both owners (`coordinator.currentShare != nil`) and participants (`sharedPlan.hasAcceptedShare`).

**Model ↔ DTO mapping:** `Mappers/RecipeTransfer.swift` is the only place that converts between `Recipe`/`Ingredient`/`Tag` and their `Transfer*` Codable counterparts. Export, shared-plan snapshots, import, opening a shared recipe, and saving one to the library all go through it — don't hand-roll the mapping again.

**Actor isolation:** the project builds with `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` (Swift 5 mode), so unannotated types are main-actor isolated. Pure computation that shouldn't block the UI (e.g. `RecipeJSONLDExtractor`) is marked `nonisolated` *and* dispatched via `Task.detached` — `nonisolated` alone still runs on the caller's executor.

**Services pattern:** All services are `@Observable` singletons accessed via `.shared`. They are injected into the SwiftUI environment in `KitchenOSApp` and consumed with `@Environment(ServiceType.self)`.

**External integrations:** No AI key or admin password ships in the app. Cloud AI ("MealOS Cloud": recipe extraction, recommendations, receipt parsing) and store publishing go through the `worker/` Cloudflare Worker via `MealOSAPIClient` (App Attest-signed, serialised requests; contracts in `worker/API.md`; monthly free quotas, `429 quota_exceeded` → fall back to the device). Only the Supabase URL + publishable key (store listing, `RecipeStoreService`) remain in `Config.xcconfig` → `Secrets`. Admin publishing (`AdminPublishService`) exists only in DEBUG builds and uses an admin token stored in the Keychain.

Simulator / debug: App Attest isn't available, so DEBUG simulator builds send the Worker's dev bypass from the `MEALOS_DEV_BYPASS` env var (or the same UserDefaults key, set with `xcrun simctl spawn booted defaults write com.danielgergely.KitchenOS MEALOS_DEV_BYPASS …`). Never commit the token. `LiveWorkerTests` runs only when `TEST_RUNNER_MEALOS_DEV_BYPASS` is set and spends real quota.

URL recipe import tries `RecipeJSONLDExtractor` (schema.org JSON-LD, free and on-device) first and only falls back to a model when a page has no structured data. Text import (`TextImportSheet`: paste, or a .txt/.md/.rtf/.html file — how Apple Notes recipes get in, since Notes has no API) goes through `AIService.extractRecipeFromText` and the same provider chain as photos, minus OCR. `RecipeLanguage` (Settings → Recipe Language) decides the language the model writes the extracted recipe in.

`AIProvider` (Settings → AI Engine) picks what `AIService` uses for extraction and recommendations:
- `.automatic` (default): photos go through `TextRecognizer` (Vision OCR), then `OnDeviceModel` (Apple Foundation Models, only where Apple Intelligence is available), then the Mac if `OllamaSettings.isConfigured`, then MealOS Cloud while quota lasts, then `RecipeTextParser` (plain rules, works everywhere). Recommendations use the Mac if configured, then MealOS Cloud, else `RuleBasedRecommender`.
- `.local`: always `OllamaClient` — an Ollama server, typically the owner's Mac reached over Tailscale. Requests send a JSON schema as `format` and `think: false` (thinking models otherwise take minutes). Don't use a `"null"`-only schema type; Ollama generates forever — omit the field instead.
- `.gemini` (shown as "MealOS Cloud"; raw value kept for stored settings): always the Worker; on quota/connectivity failure it falls back to the device and `AIService.takeCloudNotice()` tells the UI.

**Recipe Store purchases:** paid books are non-consumable IAPs whose product id is the listing's `storekit_id` (a paid book without one, or without a matching App Store product, shows "Not Available"). `BookPurchaseStore` (started from `KitchenOSApp`, skipped under XCTest) buys, listens to `Transaction.updates`, and downloads every book through the Worker's `/v1/store/download` (paid ones send the transaction JWS). A purchase is finished only after the book is imported, so a failed download stays in `Transaction.unfinished` and is retried at launch and after each listing fetch — except `403 purchase_device_limit`: the product id is remembered (UserDefaults `deviceLimitedBookProducts`) and only an explicit Download retries it. Refunds remove ownership, never the book. The scheme runs with `KitchenOSTests/MealOS.storekit` (two sample books); its locally signed transactions get `403 purchase_invalid` from the real Worker, so test real paid downloads with a Sandbox account or TestFlight. `BookPurchaseStoreTests` uses SKTestSession with a mocked downloader: `Product.purchase()` never returns in a hosted unit test, so the session buys and the result is passed in.

## SourceKit False Positives

SourceKit reports "Cannot find type X in scope" for cross-file same-module references (`MealType`, `Recipe`, `Day`, `CookingType`, `TransferRecipe`, etc.). These are false positives — the compiler resolves them correctly and builds succeed. Ignore SourceKit errors; trust `** BUILD SUCCEEDED **`.

## CloudKit Schema Notes

- Production CloudKit does **not** support `CKQuery` with `NSPredicate(value: true)` on NSPersistentCloudKitContainer-managed record types — you'll get `'recordName' is not queryable`. Use `CKFetchRecordZoneChangesOperation` instead.
- When creating a zone-level share after a reinstall (UserDefaults cleared), `CloudKitSharingCoordinator.fetchPersistedShare()` falls back to scanning the private zone via `CKFetchRecordZoneChangesOperation` to recover the existing `CKShare` before attempting to create a duplicate.
