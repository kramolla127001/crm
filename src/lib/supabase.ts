/**
 * CRM uses Supabase only as database, storage and Edge hosting.
 * Employees are NOT Supabase Auth users. All browser data operations go through
 * the crm-gateway Edge Function with independent opaque local sessions.
 *
 * This file intentionally does not create a Supabase Auth client.
 */
function requireEnv(name: string, value: unknown): string {
  if (typeof value !== "string" || !value.trim()) {
    throw new Error(`Missing required CRM environment variable: ${name}`);
  }
  return value.trim();
}

export const SUPABASE_URL = requireEnv(
  "VITE_SUPABASE_URL",
  import.meta.env["VITE_SUPABASE_URL"],
);
export const SUPABASE_PUBLISHABLE_KEY = requireEnv(
  "VITE_SUPABASE_PUBLISHABLE_KEY",
  import.meta.env["VITE_SUPABASE_PUBLISHABLE_KEY"],
);
export const ASSET_BUCKET = "task-assets";
