// Prompts and response schemas. Enum values mirror the app's Swift enums
// (Unit in Models/Ingredient.swift, FoodType in Models/FoodType.swift) verbatim,
// including "Desert", because the app decodes them by raw value.

export const UNITS = ["mg", "g", "kg", "ml", "dl", "l", "piece", "slice", "pack", "tsp", "tbsp", "cup", "lbs", "oz"] as const;
export const FOOD_TYPES = ["Starter", "Soup", "Salad", "Main Dish", "Desert", "Snack", "Side", "Other"] as const;
export const AREAS = ["fridge", "freezer", "cupboard", "spices"] as const;

const LANGUAGE_CODES: Record<string, string> = {
  en: "English", de: "German", fr: "French", it: "Italian", es: "Spanish", hu: "Hungarian",
  nl: "Dutch", pt: "Portuguese", pl: "Polish", sv: "Swedish", da: "Danish", no: "Norwegian", nb: "Norwegian",
};

/** Accepts a language name ("German") or a code/locale ("de", "de_CH", "de-CH"). */
export function languageName(input: string | undefined, fallback = "English"): string {
  if (!input) return fallback;
  const code = input.toLowerCase().split(/[-_]/)[0];
  if (LANGUAGE_CODES[code]) return LANGUAGE_CODES[code];
  return /^[\p{L} ]{2,30}$/u.test(input) ? input : fallback;
}

// --- Recipe extraction (ported from AIService.getRecipeExtractionAIPrompt) ---

export function recipePrompt(extractFrom: string, language: string, tags: string[]): string {
  const tagList = tags.length ? tags.join(", ") : "None available";
  return `You are a recipe extraction assistant.
Extract the recipe from ${extractFrom}.

LANGUAGE: Output ALL text — title, summary, instructions, and every ingredient
name — in ${language}. If the source recipe is written in another language,
translate it into ${language}. Be consistent: never mix languages within the result.

Return a JSON object with the following keys:
- title (String)
- summary (String, a short 1-2 sentence description)
- instructions (String, formatted step-by-step with line breaks)
- prepTime (Int, minutes only)
- cookTime (Int, minutes only)
- type (String, choose exactly one from this list: ${FOOD_TYPES.join(", ")})
- tags (Array of Strings, select relevant tags ONLY from this list: ${tagList})
- ingredients (Array of objects with 'name' (String), 'amount' (Double), 'unit' (String, choose exactly one from this list: ${UNITS.join(", ")}))
- imageUrl (String, the absolute URL of the main recipe image found in the HTML. Look for og:image meta tags or main article images. Return null if none found.)`;
}

export function recipeSchema(tags: string[]) {
  return {
    type: "OBJECT",
    properties: {
      title: { type: "STRING" },
      summary: { type: "STRING" },
      instructions: { type: "STRING" },
      prepTime: { type: "INTEGER" },
      cookTime: { type: "INTEGER" },
      type: { type: "STRING", enum: [...FOOD_TYPES] },
      tags: { type: "ARRAY", items: tags.length ? { type: "STRING", enum: tags } : { type: "STRING" } },
      ingredients: {
        type: "ARRAY",
        items: {
          type: "OBJECT",
          properties: {
            name: { type: "STRING" },
            amount: { type: "NUMBER" },
            unit: { type: "STRING", enum: [...UNITS] },
          },
          required: ["name", "amount", "unit"],
        },
      },
      imageUrl: { type: "STRING", nullable: true },
    },
    required: ["title", "summary", "instructions", "prepTime", "cookTime", "type", "tags", "ingredients"],
  };
}

// --- Recommendations (ported from AIService.recommendFromLibrary) ---

export interface RecommendInput {
  context: { mealType: string; timeOverride?: number; vibe: string; includedIngredients: string };
  preferences: {
    cookingSkillLevel: string;
    dietaryPreferences: string;
    allergies: string[];
    dislikedIngredients: string[];
    favoriteIngredients: string[];
    favoriteTags: string[];
    targetDailyCalories?: number;
    planLeftovers: boolean;
    maxPrepTimeMinutes?: number;
  };
  upcomingMeals: string[];
  pastMeals: string[];
  householdHints?: string[];
  recipes: { id: string; title: string; type: string; totalMinutes: number; summary: string }[];
}

export function recommendPrompt(i: RecommendInput, count: number): string {
  const p = i.preferences;
  const list = (a: string[], none: string) => (a.length ? a.join(", ") : none);
  const maxTime = i.context.timeOverride ?? p.maxPrepTimeMinutes ?? 60;
  const catalog = i.recipes.map((r) => `[${r.id}] ${r.title} (${r.type}, ${r.totalMinutes}m): ${r.summary}`).join("\n");
  const n = count === 3 ? "THREE" : String(count);
  return `You are an expert culinary assistant inside the iPad app MealOS.
Select the ${n} BEST recipe from the user's provided catalog that fits their current request and baseline preferences.

USER BASELINE:
- Skill Level: ${p.cookingSkillLevel}
- Diet: ${p.dietaryPreferences}
- Allergies: ${list(p.allergies, "None")} (STRICT: DO NOT INCLUDE THESE)
- Dislikes: ${list(p.dislikedIngredients, "None")}
- Favorite Ingredients: ${list(p.favoriteIngredients, "No specific favorites recorded")}
- Favorite Styles/Tags: ${list(p.favoriteTags, "None")}
${p.targetDailyCalories != null ? `- Target Daily Calories: ${p.targetDailyCalories} kcal` : ""}
${p.planLeftovers ? "- PREFERENCE: The user likes leftovers, so scale portions or suggest dishes that store well." : ""}

CURRENT REQUEST:
- Meal Type: ${i.context.mealType}
- Max Total Time (Prep + Cook): ${maxTime} minutes
${i.context.vibe ? `- Vibe/Style requested: ${i.context.vibe}` : ""}
${i.context.includedIngredients ? `- MUST INCLUDE: ${i.context.includedIngredients}` : ""}

CONTEXT:
- UPCOMING MEALS (DO NOT RECOMMEND): ${list(i.upcomingMeals, "None")}
- RECENTLY EATEN: ${list(i.pastMeals, "No history")}
${(i.householdHints ?? []).map((h) => `- ${h}`).join("\n")}

CRITICAL INSTRUCTION: Analyze the "RECENTLY EATEN" list. Do not recommend a meal they just had a few days ago unless the "Must Include" specifically overrides it. Aim to provide variety while respecting their taste profile.

USER'S RECIPE CATALOG:
${catalog}

Return a JSON ARRAY containing EXACTLY ${count} objects matching this structure:
[
  {
    "recipeId": "String, exact UUID from the catalog",
    "reason": "String, a 1-2 sentence appetizing explanation of why this fits perfectly"
  }
]`;
}

export function recommendSchema(ids: string[], count: number) {
  return {
    type: "ARRAY",
    minItems: count,
    maxItems: count,
    items: {
      type: "OBJECT",
      properties: { recipeId: { type: "STRING", enum: ids }, reason: { type: "STRING" } },
      required: ["recipeId", "reason"],
    },
  };
}

// --- Receipt parsing ---

export function receiptPrompt(lines: string[], language: string, locale: string, currency?: string): string {
  return `You turn the lines of a grocery store receipt into pantry items for a home cooking app.
The lines were read from a photo by on-device OCR, so expect typos, merged columns, prices,
quantities like "2 x 1.95" on their own line, and broken words.

Receipt locale: ${locale}${currency ? `, currency ${currency}` : ""}.
Write every item name in ${language}.

For each PRODUCT bought, return one item:
- name: the generic ingredient a cook would recognise, singular, lower case, in ${language},
  without brand, store label, packaging, size or marketing words.
  Examples: "M-Bud Rahm 2.5dl" -> "cream"; "Coop Naturaplan Bio Rüebli 1kg" -> "carrot";
  "Prix Garantie Spaghetti 500g" -> "spaghetti"; "Vollmilch UHT 1L" -> "whole milk";
  "Cailler Milch-Nuss 100g" -> "milk chocolate"; "Le Gruyère AOP rézent" -> "gruyère";
  "M-Classic Pouletbrust" -> "chicken breast"; "Qualité&Prix Penne" -> "penne"; "Zitronen Netz" -> "lemon";
  "Lindt Excellence 70%" -> "dark chocolate"; "Hinterschinken geschn." -> "ham".
  If ${language} is not English, translate these examples accordingly (e.g. German: "Rahm", "Karotte").
- amount and unit: the total quantity bought, using ONLY these units: ${UNITS.join(", ")}.
  Read sizes from the product text: "2.5dl" -> 2.5 dl, "500g" -> 500 g, "1L"/"1lt" -> 1 l, "6x1.5l" -> 9 l,
  "4 Stk"/"4St"/"4 pcs" -> 4 piece. A line holding only a count and unit price ("2 x 1.40", "2 Stk à 1.40", "3x") belongs to the
  neighbouring product line (usually the one directly above it): multiply that product's quantity by the count
  (e.g. "Rüebli 1kg" followed by "2 x 1.40" -> 2 kg) and never return the count line as its own item.
  Weighed goods ("0.734 kg x 3.90/kg", "Gewicht 0.512kg") -> that weight in kg. If no size is known, use amount = count and unit "piece".
- area: where it is normally stored at home: "fridge" (dairy, fresh meat and fish, cold cuts, eggs in CH,
  opened sauces, fresh herbs, most fresh vegetables such as carrots, salad, peppers, courgettes, berries),
  "freezer" (frozen goods: "TK", "tiefgekühlt", "surgelé", "Glace"),
  "spices" (dried herbs, spices, salt, pepper, stock cubes, vanilla), otherwise "cupboard" (pasta, rice,
  flour, sugar, cans, oil, bread, UHT milk, drinks, and produce kept at room temperature: potatoes, onions,
  garlic, tomatoes, bananas, apples, citrus).
- keepsDays: a realistic estimate of how many days the unopened product keeps in that area
  (fresh fish 2, minced meat 2, fresh chicken 3, milk 7, cream 10, yoghurt 14, hard cheese 60, eggs 21,
  salad 5, berries 4, bananas 6, apples 30, potatoes 30, bread 3, frozen 180, pasta/rice/cans 365,
  spices 730).
- isFood: true for things you eat or drink. false for charged lines that are not food: bags ("Tragtasche",
  "Sac", "Papiersack"), deposit ("Depot", "Pfand", "consigne"), discounts and promotions ("Rabatt", "Aktion",
  "Rabais", "-20%", "Cumulus", "Supercard", "Bon"), and non-food products (detergent, toilet paper, cosmetics,
  batteries, flowers, pet food, magazines). Give these a short plain name ("bag", "deposit", "discount",
  "toilet paper") so the app can show what was skipped.
Do NOT return lines that are not purchases at all: store name and address, dates, cashier, totals and subtotals
("Total", "Summe", "Zwischensumme", "TOTAL CHF"), payment and change ("Twint", "Karte", "Bar", "Rückgeld", "Visa",
"Mastercard", "Postcard"), VAT ("MWST", "TVA", "inkl."), loyalty point balances.
- sourceLine: the receipt line (or lines joined with " / ") the item came from, copied exactly, without the
  "N: " line number shown below.

Common receipt abbreviations: Migros "M-Bud"/"M-Budget", "M-Classic", "Bio", "Ftg."=fettarm=low-fat; Coop "Prix Garantie",
"Naturaplan", "Qualité&Prix", "Fine Food", "Betty Bossi"; Aldi Suisse/Lidl Swiss store brands
("Milbona", "Crivit" is non-food), "Stk"=Stück=piece, "Pkg"/"Pack"=pack, "Fl"=Flasche=bottle, "Bt"/"Btl"=bag, "geschn."=sliced,
"gem."=ground, "Bio"=organic (drop it from the name), "AOP"/"IP-Suisse"/"Swissness" labels (drop),
French: "crème entière", "lait", "beurre", "pce", "bte"=can, "sach."=bag.
Merge a product split across two OCR lines. Do not invent products that are not on the receipt.
Return {"items": [...]} in receipt order.

RECEIPT LINES:
${lines.map((l, i) => `${i + 1}: ${l}`).join("\n")}`;
}

export const receiptSchema = {
  type: "OBJECT",
  properties: {
    items: {
      type: "ARRAY",
      items: {
        type: "OBJECT",
        properties: {
          name: { type: "STRING" },
          amount: { type: "NUMBER" },
          unit: { type: "STRING", enum: [...UNITS] },
          area: { type: "STRING", enum: [...AREAS] },
          keepsDays: { type: "INTEGER" },
          isFood: { type: "BOOLEAN" },
          sourceLine: { type: "STRING" },
        },
        required: ["name", "amount", "unit", "area", "keepsDays", "isFood", "sourceLine"],
      },
    },
  },
  required: ["items"],
};
