import { describe, expect, it, vi } from "vitest";
import { assertionClientData } from "../src/device";
import { handle } from "../src/index";
import { buildAssertion, buildAttestation, geminiReply, req, signJws, storeKitChain, testEnv } from "./helpers";

const DEV = { "x-dev-bypass": "dev-token", "x-dev-device": "t1" };
const receiptBody = { lines: ["M-Bud Rahm 2.5dl 1.95", "Tragtasche 0.30", "TOTAL CHF 2.25"], locale: "de_CH", currency: "CHF", language: "en" };

const receiptItems = {
  items: [
    { name: "cream", amount: 2.5, unit: "dl", area: "fridge", keepsDays: 10, isFood: true, sourceLine: "M-Bud Rahm 2.5dl 1.95" },
    { name: "bag", amount: 1, unit: "bogus", area: "car", keepsDays: 99999, isFood: false, sourceLine: "Tragtasche 0.30" },
    { name: "  ", amount: 1, unit: "piece", area: "cupboard", keepsDays: 1, isFood: false, sourceLine: "" },
  ],
};

const gemini = (obj: unknown) => vi.fn(async () => geminiReply(obj)) as unknown as typeof fetch;

describe("health and auth", () => {
  it("health is public", async () => {
    const r = await handle(req("/v1/health", undefined, {}, "GET"), testEnv());
    expect(r.status).toBe(200);
    expect(await r.json()).toMatchObject({ ok: true });
  });

  it("AI endpoints need App Attest headers", async () => {
    const r = await handle(req("/v1/receipt/parse", receiptBody), testEnv(), { fetch: gemini(receiptItems) });
    expect(r.status).toBe(401);
    expect((await r.json()).error).toBe("unauthorized");
  });

  it("a wrong bypass token is rejected, and bypass is off when the secret is unset", async () => {
    const f = gemini(receiptItems);
    expect((await handle(req("/v1/receipt/parse", receiptBody, { "x-dev-bypass": "nope" }), testEnv(), { fetch: f })).status).toBe(401);
    expect((await handle(req("/v1/receipt/parse", receiptBody, DEV), testEnv({ DEV_BYPASS_TOKEN: undefined }), { fetch: f })).status).toBe(401);
    expect(f).not.toHaveBeenCalled();
  });

  it("unknown routes 404", async () => {
    expect((await handle(req("/v1/nope", {}), testEnv())).status).toBe(404);
  });
});

describe("POST /v1/receipt/parse", () => {
  it("returns sanitized items from a mocked Gemini", async () => {
    const f = gemini(receiptItems);
    const r = await handle(req("/v1/receipt/parse", receiptBody, DEV), testEnv(), { fetch: f });
    expect(r.status).toBe(200);
    const { items } = await r.json();
    expect(items).toEqual([
      { name: "cream", amount: 2.5, unit: "dl", area: "fridge", keepsDays: 10, isFood: true, sourceLine: "M-Bud Rahm 2.5dl 1.95" },
      { name: "bag", amount: 1, unit: "piece", area: "cupboard", keepsDays: 3650, isFood: false, sourceLine: "Tragtasche 0.30" },
    ]);
    const [url, init] = (f as any).mock.calls[0];
    expect(url).toContain("/model-a:generateContent");
    expect(init.headers["x-goog-api-key"]).toBe("test-key");
    expect(url).not.toContain("test-key");
    const sent = JSON.parse(init.body);
    expect(sent.generationConfig.responseSchema.properties.items.items.properties.area.enum).toEqual(["fridge", "freezer", "cupboard", "spices"]);
    expect(sent.contents[0].parts[0].text).toContain("M-Bud Rahm 2.5dl");
    expect(sent.contents[0].parts[0].text).toContain("in English");
  });

  it("falls back to the next model when the first fails", async () => {
    const f = vi.fn(async (url: string) => (url.includes("model-a") ? new Response("busy", { status: 429 }) : geminiReply(receiptItems)));
    const r = await handle(req("/v1/receipt/parse", receiptBody, DEV), testEnv(), { fetch: f as any });
    expect(r.status).toBe(200);
    expect(f).toHaveBeenCalledTimes(2);
  });

  it("returns 502 and charges nothing when every model fails", async () => {
    const env = testEnv();
    const f = vi.fn(async () => new Response("down", { status: 500 }));
    const r = await handle(req("/v1/receipt/parse", receiptBody, DEV), env, { fetch: f as any });
    expect(r.status).toBe(502);
    const q = await handle(req("/v1/quota", undefined, DEV, "GET"), env);
    expect((await q.json()).receipt.used).toBe(0);
  });

  it("enforces the free quota of 3 a month with 429 details", async () => {
    const env = testEnv();
    const now = () => new Date("2026-12-21T10:00:00Z");
    for (let i = 0; i < 3; i++) {
      expect((await handle(req("/v1/receipt/parse", receiptBody, DEV), env, { fetch: gemini(receiptItems), now })).status).toBe(200);
    }
    const r = await handle(req("/v1/receipt/parse", receiptBody, DEV), env, { fetch: gemini(receiptItems), now });
    expect(r.status).toBe(429);
    expect(await r.json()).toMatchObject({ error: "quota_exceeded", quota: 3, used: 3, resetsAt: "2027-01-01T00:00:00.000Z" });
    // The bypass is pinned to one device: another X-Dev-Device name shares the same quota. Resets next month.
    expect((await handle(req("/v1/receipt/parse", receiptBody, { ...DEV, "x-dev-device": "t2" }), env, { fetch: gemini(receiptItems), now })).status).toBe(429);
    const jan = () => new Date("2027-01-02T10:00:00Z");
    expect((await handle(req("/v1/receipt/parse", receiptBody, DEV), env, { fetch: gemini(receiptItems), now: jan })).status).toBe(200);
  });

  it("validates input", async () => {
    const env = testEnv();
    const f = gemini(receiptItems);
    const cases: [unknown, number][] = [
      [{ locale: "de_CH" }, 400],
      [{ lines: [], locale: "de_CH" }, 400],
      [{ lines: "x", locale: "de_CH" }, 400],
      [{ lines: ["a"], locale: "de_CH; drop" }, 400],
      [{ lines: ["a"], currency: "CHFF" }, 400],
      [{ lines: Array(301).fill("a") }, 400],
      [{ lines: ["x".repeat(301)] }, 400],
    ];
    for (const [body, status] of cases) {
      const r = await handle(req("/v1/receipt/parse", body, DEV), env, { fetch: f });
      expect(r.status, JSON.stringify(body).slice(0, 60)).toBe(status);
    }
    expect((await handle(req("/v1/receipt/parse", "{not json", DEV), env, { fetch: f })).status).toBe(400);
    expect((await handle(req("/v1/receipt/parse", { lines: ["y".repeat(200)], pad: "z".repeat(200_000) }, DEV), env, { fetch: f })).status).toBe(413);
    expect(f).not.toHaveBeenCalled();
  });
});

describe("POST /v1/recipe/extract", () => {
  it("returns ExtractedRecipe with enums clamped and imageUrl dropped for text", async () => {
    const f = gemini({
      title: "Rösti", summary: "Crispy.", instructions: "Grate.\nFry.", prepTime: 10, cookTime: 20.4, type: "Breakfast",
      tags: ["Swiss", "Invented"], ingredients: [{ name: "potato", amount: 500, unit: "g" }, { name: "salt", amount: -1, unit: "pinch" }],
      imageUrl: "https://example.com/x.jpg",
    });
    const r = await handle(req("/v1/recipe/extract", { text: "Rösti: 500 g potatoes", source: "text", language: "de", availableTags: ["Swiss"] }, DEV), testEnv(), { fetch: f });
    expect(r.status).toBe(200);
    expect(await r.json()).toEqual({
      title: "Rösti", summary: "Crispy.", instructions: "Grate.\nFry.", prepTime: 10, cookTime: 20, type: "Other", tags: ["Swiss"],
      ingredients: [{ name: "potato", amount: 500, unit: "g" }, { name: "salt", amount: 1, unit: "piece" }], imageUrl: null,
    });
    const sent = JSON.parse((f as any).mock.calls[0][1].body);
    expect(sent.contents[0].parts[0].text).toContain("in German");
    expect(sent.generationConfig.responseSchema.properties.type.enum).toContain("Desert");
  });

  it("enforces 5 free extracts and rejects bad sources", async () => {
    const env = testEnv();
    const f = gemini({ title: "x", ingredients: [] });
    for (let i = 0; i < 5; i++) expect((await handle(req("/v1/recipe/extract", { text: "t", source: "url" }, DEV), env, { fetch: f })).status).toBe(200);
    expect((await handle(req("/v1/recipe/extract", { text: "t", source: "url" }, DEV), env, { fetch: f })).status).toBe(429);
    expect((await handle(req("/v1/recipe/extract", { text: "t", source: "fax" }, DEV), testEnv(), { fetch: f })).status).toBe(400);
    expect((await handle(req("/v1/recipe/extract", { imageBase64: "AAAA", source: "text" }, DEV), testEnv(), { fetch: f })).status).toBe(400);
  });
});

describe("POST /v1/recommend", () => {
  const body = {
    context: { mealType: "Dinner", vibe: "cozy", includedIngredients: "" },
    preferences: { cookingSkillLevel: "Beginner", dietaryPreferences: "None", allergies: ["peanuts"], dislikedIngredients: [], favoriteIngredients: [], favoriteTags: [], planLeftovers: false },
    upcomingMeals: [], pastMeals: ["Pizza"],
    recipes: [
      { id: "A", title: "Soup", type: "Soup", totalMinutes: 30, summary: "s" },
      { id: "B", title: "Stew", type: "Main Dish", totalMinutes: 60, summary: "s" },
      { id: "C", title: "Salad", type: "Salad", totalMinutes: 10, summary: "s" },
    ],
  };
  it("drops ids not in the catalog and duplicates", async () => {
    const f = gemini([{ recipeId: "A", reason: "warm" }, { recipeId: "Z", reason: "x" }, { recipeId: "A", reason: "dup" }, { recipeId: "C", reason: "fresh" }]);
    const r = await handle(req("/v1/recommend", body, DEV), testEnv(), { fetch: f });
    expect(await r.json()).toEqual([{ recipeId: "A", reason: "warm" }, { recipeId: "C", reason: "fresh" }]);
    const prompt = JSON.parse((f as any).mock.calls[0][1].body).contents[0].parts[0].text;
    expect(prompt).toContain("Allergies: peanuts (STRICT");
    expect(prompt).toContain("[B] Stew (Main Dish, 60m): s");
  });
  it("adds household hints to the prompt", async () => {
    const f = gemini([{ recipeId: "A", reason: "warm" }]);
    const hint = "The household liked: Soup";
    await handle(req("/v1/recommend", { ...body, householdHints: [hint] }, DEV), testEnv(), { fetch: f });
    const prompt = JSON.parse((f as any).mock.calls[0][1].body).contents[0].parts[0].text;
    expect(prompt).toContain(`- ${hint}`);
    expect((await handle(req("/v1/recommend", { ...body, householdHints: "x" }, DEV), testEnv(), { fetch: gemini([]) })).status).toBe(400);
  });
  it("truncates overlong household hints instead of rejecting", async () => {
    const f = gemini([{ recipeId: "A", reason: "warm" }]);
    const r = await handle(req("/v1/recommend", { ...body, householdHints: ["x".repeat(900)] }, DEV), testEnv(), { fetch: f });
    expect(r.status).toBe(200);
    const prompt = JSON.parse((f as any).mock.calls[0][1].body).contents[0].parts[0].text;
    expect(prompt).toContain(`- ${"x".repeat(400)}`);
    expect(prompt).not.toContain("x".repeat(401));
  });
  it("requires recipes", async () => {
    expect((await handle(req("/v1/recommend", { ...body, recipes: [] }, DEV), testEnv(), { fetch: gemini([]) })).status).toBe(400);
  });
});

describe("App Attest end to end", () => {
  it("challenge -> register -> signed request; replay and missing device rejected", async () => {
    const env = testEnv();
    const ch = await (await handle(req("/v1/attest/challenge", {}), env)).json();
    const a = await buildAttestation({ challenge: ch.challenge });
    const reg = await handle(req("/v1/attest/register", { keyId: a.keyId, attestation: a.attestation, challenge: ch.challenge }), env, {
      fetch, attestRoots: [a.root.der],
    });
    expect(reg.status).toBe(200);
    // Challenge is single use.
    const again = await handle(req("/v1/attest/register", { keyId: a.keyId, attestation: a.attestation, challenge: ch.challenge }), env, {
      fetch, attestRoots: [a.root.der],
    });
    expect((await again.json()).error).toBe("challenge_invalid");

    const ts = String(Math.floor(Date.now() / 1000));
    const bodyText = JSON.stringify(receiptBody);
    const cd = await assertionClientData("POST", "/v1/receipt/parse", ts, new TextEncoder().encode(bodyText));
    const headers = { "x-device-key": a.keyId, "x-request-time": ts, "x-assertion": await buildAssertion(a.credKeys, cd, 1) };
    const ok = await handle(req("/v1/receipt/parse", bodyText, headers), env, { fetch: gemini(receiptItems) });
    expect(ok.status).toBe(200);
    const replay = await handle(req("/v1/receipt/parse", bodyText, headers), env, { fetch: gemini(receiptItems) });
    expect(replay.status).toBe(401);
    // Same assertion, different body: signature fails.
    const cd2 = await assertionClientData("POST", "/v1/receipt/parse", ts, new TextEncoder().encode(bodyText));
    const tampered = await handle(
      req("/v1/receipt/parse", { ...receiptBody, lines: ["evil"] }, { ...headers, "x-assertion": await buildAssertion(a.credKeys, cd2, 5) }),
      env, { fetch: gemini(receiptItems) },
    );
    expect(tampered.status).toBe(401);
    const stale = await handle(req("/v1/receipt/parse", bodyText, { ...headers, "x-request-time": "1000000000" }), env, { fetch: gemini(receiptItems) });
    expect(stale.status).toBe(401);

    const q = await (await handle(req("/v1/quota", undefined, {
      "x-device-key": a.keyId, "x-request-time": ts,
      "x-assertion": await buildAssertion(a.credKeys, await assertionClientData("GET", "/v1/quota", ts, new Uint8Array()), 9),
    }, "GET"), env)).json();
    expect(q).toMatchObject({ plan: "free", receipt: { quota: 3, used: 1 } });
  });
});

describe("POST /v1/store/download", () => {
  const ID = "0b7f5a52-8a4f-4c3a-9a43-5b0f6b1a2c3d";
  const supabase = (row: object | null, signed: Record<string, string | null> = {}) =>
    vi.fn(async (url: string) => {
      if (url.includes("/rest/v1/recipe_books")) return new Response(JSON.stringify(row ? [row] : []));
      if (url.includes("/object/public/")) return new Response(null, { status: url.includes(ID.toUpperCase()) ? 200 : 400 });
      const m = url.match(/object\/sign\/([^/]+)\//);
      if (m) {
        const s = signed[m[1]];
        return s ? new Response(JSON.stringify({ signedURL: s })) : new Response("{}", { status: 400 });
      }
      return new Response("unexpected", { status: 500 });
    }) as any;

  const paid = { id: ID, title: "Italian", price: 4, storekit_id: "book.italian", is_published: true };

  it("free book without service key returns the public URL derived from the id", async () => {
    const r = await handle(req("/v1/store/download", { bookId: ID }, DEV), testEnv(), { fetch: supabase({ ...paid, price: 0 }) });
    // Legacy uploads use the uppercase uuid.
    expect(await r.json()).toMatchObject({ url: `https://proj.supabase.co/storage/v1/object/public/store_assets/books/${ID.toUpperCase()}.json` });
  });

  it("paid book needs a transaction", async () => {
    const r = await handle(req("/v1/store/download", { bookId: ID }, DEV), testEnv({ SUPABASE_SERVICE_KEY: "svc" }), { fetch: supabase(paid) });
    expect(r.status).toBe(402);
  });

  it("paid book with a valid JWS returns a signed private URL", async () => {
    const chain = await storeKitChain();
    const jws = await signJws({ bundleId: "com.danielgergely.KitchenOS", productId: "book.italian", transactionId: "1", signedDate: Date.now() }, chain);
    const f = supabase(paid, { store_books: `/object/sign/store_books/books/${ID}.json?token=t` });
    const r = await handle(req("/v1/store/download", { bookId: ID, signedTransaction: jws }, DEV), testEnv({ SUPABASE_SERVICE_KEY: "svc" }), {
      fetch: f, jwsRoots: [chain.root.der],
    });
    expect(r.status).toBe(200);
    expect((await r.json()).url).toBe(`https://proj.supabase.co/storage/v1/object/sign/store_books/books/${ID}.json?token=t`);
  });

  it("rejects wrong product, other app, refunds, untrusted chains", async () => {
    const chain = await storeKitChain();
    const env = testEnv({ SUPABASE_SERVICE_KEY: "svc" });
    const base = { bundleId: "com.danielgergely.KitchenOS", productId: "book.italian", signedDate: Date.now() };
    for (const p of [{ ...base, productId: "book.cheap" }, { ...base, bundleId: "com.evil" }, { ...base, revocationDate: Date.now() }]) {
      const r = await handle(req("/v1/store/download", { bookId: ID, signedTransaction: await signJws(p, chain) }, DEV), env, {
        fetch: supabase(paid, { store_books: "/x" }), jwsRoots: [chain.root.der],
      });
      expect(r.status).toBe(403);
    }
    const r = await handle(req("/v1/store/download", { bookId: ID, signedTransaction: await signJws(base, chain) }, DEV), env, {
      fetch: supabase(paid, { store_books: "/x" }),
    });
    expect(r.status).toBe(403);
  });

  it("validates the id and hides unpublished books", async () => {
    expect((await handle(req("/v1/store/download", { bookId: "../../etc" }, DEV), testEnv(), { fetch: supabase(null) })).status).toBe(400);
    expect((await handle(req("/v1/store/download", { bookId: ID }, DEV), testEnv(), { fetch: supabase({ ...paid, is_published: false }) })).status).toBe(404);
  });
});

describe("admin", () => {
  const body = { title: "Pasta Night", price: 3, backup: { books: [{}], recipes: [{}, {}] } };
  it("rejects missing or wrong token", async () => {
    expect((await handle(req("/v1/admin/publish", body), testEnv())).status).toBe(401);
    expect((await handle(req("/v1/admin/publish", body, { authorization: "Bearer wrong" }), testEnv())).status).toBe(401);
    expect((await handle(req("/v1/admin/check", {}, { authorization: "Bearer admin-token" }), testEnv())).status).toBe(200);
  });
  it("reports not_configured without the service key", async () => {
    const r = await handle(req("/v1/admin/publish", body, { authorization: "Bearer admin-token" }), testEnv());
    expect(r.status).toBe(503);
    expect((await r.json()).error).toBe("not_configured");
  });
  it("publishes a paid book to the private bucket only", async () => {
    const calls: string[] = [];
    const f = vi.fn(async (url: string, init: any) => {
      calls.push(url);
      if (url.includes("/rest/v1/recipe_books")) return new Response(JSON.stringify([JSON.parse(init.body)]));
      return new Response("{}");
    }) as any;
    const r = await handle(req("/v1/admin/publish", body, { authorization: "Bearer admin-token" }), testEnv({ SUPABASE_SERVICE_KEY: "svc" }), { fetch: f });
    expect(r.status).toBe(200);
    const out = await r.json();
    expect(out.storekitId).toBe("book.pasta_night");
    expect(out.book.json_download_url).toBeNull();
    expect(out.book.recipe_count).toBe(2);
    expect(calls.some((u) => u.includes("/object/store_books/books/"))).toBe(true);
    expect(calls.some((u) => u.includes("/object/store_assets/books/"))).toBe(false);
  });
});
