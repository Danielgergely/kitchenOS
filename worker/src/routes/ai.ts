import { chargeQuota, DeviceContext, reserveQuota } from "../device";
import { Env } from "../env";
import { generateJson, Part } from "../gemini";
import { HttpError, num, str, strArray } from "../http";
import {
  AREAS, FOOD_TYPES, languageName, receiptPrompt, receiptSchema, recipePrompt, recipeSchema,
  RecommendInput, recommendPrompt, recommendSchema, UNITS,
} from "../prompts";

export interface Deps {
  fetch: typeof fetch;
}

const IMAGE_TYPES = ["image/jpeg", "image/png", "image/webp", "image/heic"];
const MAX_TEXT = 400_000; // whole HTML pages are allowed for url imports
const MAX_IMAGE_B64 = 8_000_000;

const clampInt = (v: unknown, min: number, max: number, dflt: number) =>
  typeof v === "number" && Number.isFinite(v) ? Math.min(max, Math.max(min, Math.round(v))) : dflt;
const cleanStr = (v: unknown, max: number) => (typeof v === "string" ? v.trim().slice(0, max) : "");

// --- POST /v1/recipe/extract ---

export async function recipeExtract(body: any, env: Env, ctx: DeviceContext, deps: Deps) {
  const source = str(body.source, "source", { max: 10 });
  if (!["photo", "text", "url"].includes(source!)) throw new HttpError(400, "invalid_request", "source must be photo, text or url");
  const text = str(body.text, "text", { max: MAX_TEXT, optional: true });
  const image = str(body.imageBase64, "imageBase64", { max: MAX_IMAGE_B64, optional: true });
  const mime = str(body.imageMimeType, "imageMimeType", { max: 30, optional: true }) ?? "image/jpeg";
  if (image && (source !== "photo" || !IMAGE_TYPES.includes(mime)))
    throw new HttpError(400, "invalid_request", "imageBase64 needs source photo and a jpeg/png/webp/heic imageMimeType");
  if (!image && !text?.trim()) throw new HttpError(400, "invalid_request", "text (or imageBase64 for photos) is required");
  const tags = strArray(body.availableTags, "availableTags", 200, 60);
  const language = languageName(str(body.language, "language", { max: 40, optional: true }));

  await reserveQuota(ctx, "recipe");

  let from: string;
  const parts: Part[] = [];
  if (image) {
    from = "this image";
    parts.push({ text: recipePrompt(from, language, tags) }, { inlineData: { mimeType: mime, data: image } });
    if (text?.trim()) parts.push({ text: `Text recognised in the photo (may help):\n${text}` });
  } else if (source === "url") {
    from = "the provided website HTML";
    parts.push({ text: recipePrompt(from, language, tags) }, { text: text! });
  } else if (source === "photo") {
    from = "the text below, which was read from a photo of a recipe (there is no image URL, return null for imageUrl)";
    parts.push({ text: recipePrompt(from, language, tags) }, { text: text! });
  } else {
    from = "the recipe text below (there is no image, return null for imageUrl)";
    parts.push({ text: recipePrompt(from, language, tags) }, { text: text! });
  }

  const { data } = await generateJson<any>(env, parts, recipeSchema(tags), deps.fetch);
  const recipe = sanitizeRecipe(data, tags, source === "url");
  chargeQuota(ctx, "recipe");
  return recipe;
}

export function sanitizeRecipe(d: any, tags: string[], allowImageUrl: boolean) {
  if (!d || typeof d !== "object") throw new HttpError(502, "ai_bad_output", "AI returned no recipe");
  const type = FOOD_TYPES.includes(d.type) ? d.type : "Other";
  const imageUrl = allowImageUrl && typeof d.imageUrl === "string" && /^https?:\/\//.test(d.imageUrl) ? d.imageUrl.slice(0, 2000) : null;
  return {
    title: cleanStr(d.title, 300),
    summary: cleanStr(d.summary, 2000),
    instructions: cleanStr(d.instructions, 50_000),
    prepTime: clampInt(d.prepTime, 0, 10_000, 0),
    cookTime: clampInt(d.cookTime, 0, 10_000, 0),
    type,
    tags: Array.isArray(d.tags) ? [...new Set(d.tags.filter((t: unknown) => typeof t === "string" && (!tags.length || tags.includes(t))))] : [],
    ingredients: (Array.isArray(d.ingredients) ? d.ingredients : [])
      .filter((i: any) => i && typeof i.name === "string" && i.name.trim())
      .slice(0, 200)
      .map((i: any) => ({
        name: cleanStr(i.name, 200),
        amount: typeof i.amount === "number" && Number.isFinite(i.amount) && i.amount > 0 ? i.amount : 1,
        unit: UNITS.includes(i.unit) ? i.unit : "piece",
      })),
    imageUrl,
  };
}

// --- POST /v1/recommend ---

export function parseRecommendInput(b: any): RecommendInput {
  const c = b.context ?? {};
  const p = b.preferences ?? {};
  if (typeof c !== "object" || typeof p !== "object") throw new HttpError(400, "invalid_request", "context and preferences are required");
  if (!Array.isArray(b.recipes) || b.recipes.length === 0)
    throw new HttpError(400, "invalid_request", "recipes must be a non-empty array");
  if (b.recipes.length > 500) throw new HttpError(400, "invalid_request", "recipes has more than 500 items");
  return {
    context: {
      mealType: str(c.mealType, "context.mealType", { max: 40, min: 1 })!,
      timeOverride: num(c.timeOverride, "context.timeOverride", { min: 0, max: 10_000, optional: true, int: true }),
      vibe: str(c.vibe, "context.vibe", { max: 300, optional: true }) ?? "",
      includedIngredients: str(c.includedIngredients, "context.includedIngredients", { max: 300, optional: true }) ?? "",
    },
    preferences: {
      cookingSkillLevel: str(p.cookingSkillLevel, "preferences.cookingSkillLevel", { max: 40 })!,
      dietaryPreferences: str(p.dietaryPreferences, "preferences.dietaryPreferences", { max: 60 })!,
      allergies: strArray(p.allergies, "preferences.allergies", 50, 60),
      dislikedIngredients: strArray(p.dislikedIngredients, "preferences.dislikedIngredients", 100, 60),
      favoriteIngredients: strArray(p.favoriteIngredients, "preferences.favoriteIngredients", 100, 60),
      favoriteTags: strArray(p.favoriteTags, "preferences.favoriteTags", 100, 60),
      targetDailyCalories: num(p.targetDailyCalories, "preferences.targetDailyCalories", { min: 0, max: 20_000, optional: true, int: true }),
      planLeftovers: p.planLeftovers === true,
      maxPrepTimeMinutes: num(p.maxPrepTimeMinutes, "preferences.maxPrepTimeMinutes", { min: 0, max: 10_000, optional: true, int: true }),
    },
    upcomingMeals: strArray(b.upcomingMeals, "upcomingMeals", 100, 200),
    pastMeals: strArray(b.pastMeals, "pastMeals", 200, 200),
    householdHints: strArray(b.householdHints, "householdHints", 12, 4000).map((h) => h.slice(0, 400)),
    recipes: b.recipes.map((r: any, i: number) => {
      if (!r || typeof r !== "object") throw new HttpError(400, "invalid_request", `recipes[${i}] must be an object`);
      return {
        id: str(r.id, `recipes[${i}].id`, { max: 64, min: 1 })!,
        title: str(r.title, `recipes[${i}].title`, { max: 300 })!,
        type: str(r.type, `recipes[${i}].type`, { max: 40, optional: true }) ?? "Other",
        totalMinutes: num(r.totalMinutes, `recipes[${i}].totalMinutes`, { min: 0, max: 100_000, optional: true }) ?? 0,
        summary: (str(r.summary, `recipes[${i}].summary`, { max: 2000, optional: true }) ?? "").slice(0, 300),
      };
    }),
  };
}

export async function recommend(body: any, env: Env, ctx: DeviceContext, deps: Deps) {
  const input = parseRecommendInput(body);
  await reserveQuota(ctx, "recommend");
  const ids = [...new Set(input.recipes.map((r) => r.id))];
  const count = Math.min(3, ids.length);
  const { data } = await generateJson<any>(env, [{ text: recommendPrompt(input, count) }], recommendSchema(ids, count), deps.fetch);
  const seen = new Set<string>();
  const out = (Array.isArray(data) ? data : [])
    .filter((r: any) => r && typeof r.recipeId === "string" && ids.includes(r.recipeId) && !seen.has(r.recipeId) && seen.add(r.recipeId))
    .map((r: any) => ({ recipeId: r.recipeId, reason: cleanStr(r.reason, 600) }))
    .slice(0, count);
  if (!out.length) throw new HttpError(502, "ai_bad_output", "AI returned no valid recommendations");
  chargeQuota(ctx, "recommend");
  return out;
}

// --- POST /v1/receipt/parse ---

export async function receiptParse(body: any, env: Env, ctx: DeviceContext, deps: Deps) {
  const lines = strArray(body.lines, "lines", 300, 300).map((l) => l.replace(/[\u0000-\u001f]/g, " ").trim()).filter(Boolean);
  if (!lines.length) throw new HttpError(400, "invalid_request", "lines must contain receipt text");
  const locale = str(body.locale, "locale", { max: 20, optional: true }) ?? "en_US";
  if (!/^[A-Za-z]{2,3}([-_][A-Za-z0-9]{2,4})*$/.test(locale)) throw new HttpError(400, "invalid_request", "locale is not a locale identifier");
  const currency = str(body.currency, "currency", { max: 3, optional: true });
  if (currency && !/^[A-Za-z]{3}$/.test(currency)) throw new HttpError(400, "invalid_request", "currency must be an ISO code");
  const language = languageName(str(body.language, "language", { max: 40, optional: true }) ?? locale);

  await reserveQuota(ctx, "receipt");
  const { data } = await generateJson<any>(env, [{ text: receiptPrompt(lines, language, locale, currency) }], receiptSchema, deps.fetch);
  const items = sanitizeReceiptItems(data);
  chargeQuota(ctx, "receipt");
  return { items };
}

export function sanitizeReceiptItems(d: any) {
  const raw = Array.isArray(d?.items) ? d.items : [];
  return raw
    .filter((i: any) => i && typeof i.name === "string" && i.name.trim())
    .slice(0, 300)
    .map((i: any) => ({
      name: cleanStr(i.name, 80),
      amount: typeof i.amount === "number" && Number.isFinite(i.amount) && i.amount > 0 ? Math.round(i.amount * 1000) / 1000 : 1,
      unit: UNITS.includes(i.unit) ? i.unit : "piece",
      area: AREAS.includes(i.area) ? i.area : "cupboard",
      keepsDays: clampInt(i.keepsDays, 0, 3650, 7),
      isFood: i.isFood !== false,
      sourceLine: cleanStr(i.sourceLine, 300).replace(/^\d{1,3}: /, ""),
    }));
}
