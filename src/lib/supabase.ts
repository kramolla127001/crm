/**
 * CRM uses Supabase only as database, storage and Edge hosting.
 * Employees are NOT Supabase Auth users. All browser data operations go through
 * the crm-gateway Edge Function with independent opaque local sessions.
 *
 * This file intentionally does not create a Supabase Auth client.
 */
const FALLBACK_SUPABASE_URL = "https://qdhllupqrjwoyawkkmam.supabase.co";
const FALLBACK_SUPABASE_PUBLISHABLE_KEY = "sb_publishable_q8nfwBLKngHAUReclDqONQ_1U8EuyrC";
export const SUPABASE_URL: string =
  (import.meta.env["VITE_SUPABASE_URL"] as string | undefined) || FALLBACK_SUPABASE_URL;
export const SUPABASE_PUBLISHABLE_KEY: string =
  (import.meta.env["VITE_SUPABASE_PUBLISHABLE_KEY"] as string | undefined) ||
  FALLBACK_SUPABASE_PUBLISHABLE_KEY;
export const ASSET_BUCKET = "task-assets";
