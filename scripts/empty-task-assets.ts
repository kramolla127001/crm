/**
 * One-time maintenance command to empty the CRM photo bucket using the real
 * Supabase Storage API (never DELETE FROM storage.objects).
 *
 * Usage from a trusted workstation with Bun installed:
 *   SUPABASE_URL=... SUPABASE_SERVICE_ROLE_KEY=... \
 *     bun run scripts/empty-task-assets.ts --confirm-delete-all-crm-photos
 *
 * Use a server-side secret in the environment only: never commit or print it.
 * This removes ALL objects in task-assets, including orphaned old-task files.
 * It deliberately does NOT touch stylist-library, users, roles or categories.
 * Safety: abort if any CRM task exists; do not clear active task uploads.
 */
import { createClient } from "@supabase/supabase-js";

const bucket = "task-assets";
const confirmation = "--confirm-delete-all-crm-photos";
if (process.argv.slice(2).length !== 1 || process.argv[2] !== confirmation) {
  console.error(`Nothing deleted. Pass ${confirmation} to permanently clear ${bucket}.`);
  process.exit(2);
}
const endpoint = process.env.SUPABASE_URL;
const secret = process.env.SUPABASE_SERVICE_ROLE_KEY;
if (!endpoint || !secret) {
  console.error("SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY must be set.");
  process.exit(2);
}
const supabase = createClient(endpoint, secret, {
  auth: { autoRefreshToken: false, persistSession: false },
});
const {count,error:countError}=await supabase.from("tasks")
  .select("id",{count:"exact",head:true});
if(countError||count!==0){
 console.error("Cleanup cancelled: CRM tasks still exist or cannot be verified.",countError?.message??"");
 process.exit(1);
}
const { data, error } = await supabase.storage.emptyBucket(bucket);
if (error) {
  console.error(`Unable to empty ${bucket}: ${error.message}`);
  process.exit(1);
}
console.log(`Storage API confirmed emptyBucket(${bucket}) succeeded.`, data);
