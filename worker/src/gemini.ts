import { Env } from "./env";
import { HttpError } from "./http";

export type Part = { text: string } | { inlineData: { mimeType: string; data: string } };

const ENDPOINT = "https://generativelanguage.googleapis.com/v1beta/models";
const PER_MODEL_TIMEOUT_MS = 30_000;
const TOTAL_BUDGET_MS = 75_000;

export interface GeminiResult<T> {
  data: T;
  model: string;
}

/** Calls the model chain in order; the next model is tried on any failure. Never logs the key or content. */
export async function generateJson<T>(env: Env, parts: Part[], responseSchema: object, fetchImpl: typeof fetch = fetch): Promise<GeminiResult<T>> {
  if (!env.GEMINI_API_KEY) throw new HttpError(503, "not_configured", "AI is not configured");
  const models = env.GEMINI_MODELS.split(",").map((m) => m.trim()).filter(Boolean);
  const started = Date.now();
  let lastStatus = 0;
  for (const model of models) {
    const remaining = TOTAL_BUDGET_MS - (Date.now() - started);
    if (remaining < 3_000) break;
    try {
      const res = await fetchImpl(`${ENDPOINT}/${encodeURIComponent(model)}:generateContent`, {
        method: "POST",
        headers: { "content-type": "application/json", "x-goog-api-key": env.GEMINI_API_KEY },
        body: JSON.stringify({
          contents: [{ role: "user", parts }],
          generationConfig: { responseMimeType: "application/json", responseSchema, temperature: 0.2 },
        }),
        signal: AbortSignal.timeout(Math.min(PER_MODEL_TIMEOUT_MS, remaining)),
      });
      lastStatus = res.status;
      if (!res.ok) {
        console.warn(JSON.stringify({ evt: "gemini_fail", model, status: res.status }));
        continue;
      }
      const body: any = await res.json();
      const text = (body?.candidates?.[0]?.content?.parts ?? []).map((p: any) => p?.text ?? "").join("");
      if (!text) {
        console.warn(JSON.stringify({ evt: "gemini_empty", model, finish: body?.candidates?.[0]?.finishReason ?? null }));
        continue;
      }
      return { data: JSON.parse(text) as T, model };
    } catch (e) {
      console.warn(JSON.stringify({ evt: "gemini_error", model, kind: (e as Error)?.name ?? "Error" }));
    }
  }
  throw new HttpError(502, "ai_unavailable", "All AI models failed, try again later", lastStatus ? { upstreamStatus: lastStatus } : {});
}
