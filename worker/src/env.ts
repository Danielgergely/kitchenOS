export interface RateLimiter {
  limit(opts: { key: string }): Promise<{ success: boolean }>;
}

export interface Env {
  KV: KVNamespace;
  DEVICE_LIMITER?: RateLimiter;
  IP_LIMITER?: RateLimiter;

  // vars
  APP_ID: string; // TEAMID.bundleId
  BUNDLE_ID: string;
  GEMINI_MODELS: string; // comma separated fallback chain
  SUPABASE_URL?: string; // https://<ref>.supabase.co
  STORE_PUBLIC_BUCKET: string;
  STORE_PRIVATE_BUCKET: string;
  PLUS_SUBSCRIPTION_GROUP_ID: string; // "" or "placeholder" disables Plus
  APP_ATTEST_ALLOW_DEVELOPMENT: string; // "true" accepts development-environment keys

  // secrets
  GEMINI_API_KEY?: string;
  SUPABASE_SERVICE_KEY?: string;
  SUPABASE_PUBLISHABLE_KEY?: string;
  ADMIN_TOKEN?: string;
  DEV_BYPASS_TOKEN?: string;
}
