import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2.57.4";

// Invoked only by the Supabase pg_cron -> pg_net job. A random token is stored
// in Vault, not in this repository; this endpoint never accepts CRM sessions.
const response = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
  status,
  headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store" },
});

const MAX_BATCHES = 4;
const BATCH_SIZE = 40;

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return response({ error: "Method not allowed" }, 405);
  const token = req.headers.get("x-crm-retention-key") ?? "";
  if (token.length < 48 || token.length > 256) return response({ error: "Unauthorized" }, 401);

  const url = Deno.env.get("SUPABASE_URL");
  const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !key) return response({ error: "Service unavailable" }, 503);
  const admin = createClient(url, key, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  // The permission check runs as service_role against a private Vault secret.
  // All maintenance RPCs are revoked from anon/authenticated/PUBLIC.
  const { data: authorized, error: authError } = await admin.rpc(
    "crm_retention_authorize", { p_token: token },
  );
  if (authError || authorized !== true) return response({ error: "Forbidden" }, 403);

  const runId = crypto.randomUUID();
  let claimed = 0, purged = 0, failed = 0, exhausted = false;
  const record = async (finished: boolean, errorMessage: string | null = null) =>
    admin.rpc("crm_retention_record_run", {
      p_id: runId, p_claimed: claimed, p_purged: purged,
      p_failed: failed, p_finished: finished, p_error: errorMessage,
    });

  try {
    const { error: startError } = await record(false);
    if (startError) throw new Error("Unable to create retention log");

    for (let batch = 0; batch < MAX_BATCHES; batch++) {
      const { data, error } = await admin.rpc("crm_retention_claim", { p_limit: BATCH_SIZE });
      if (error || !Array.isArray(data)) throw new Error("Unable to claim expired versions");
      if (data.length === 0) break;
      claimed += data.length;

      for (const item of data) {
        if (typeof item?.id !== "string" || typeof item?.path !== "string" ||
            typeof item?.claim_token !== "string" ||
            !/^[0-9a-f-]{36}$/i.test(item.id) ||
            !/^[0-9a-f-]{36}$/i.test(item.claim_token)) {
          failed++;
          console.error("CRM retention: invalid claim response");
          continue;
        }
        // Only paths selected by the database may be deleted. Never list and
        // delete arbitrary files based solely on Storage object age.
        let storageOk = false;
        let reason: string | null = null;
        try {
          const result = await admin.storage.from("task-assets").remove([item.path]);
          storageOk = !result.error;
          reason = result.error ? String(result.error.name ?? "Storage error").slice(0, 160) : null;
        } catch (e) {
          reason = e instanceof Error ? e.name.slice(0, 160) : "Storage request error";
        }
        const { data: finalized, error: finalizeError } = await admin.rpc(
          "crm_retention_finish", {
            p_version_id: item.id, p_claim_token: item.claim_token,
            p_success: storageOk, p_failure: reason,
          },
        );
        if (storageOk && !finalizeError && finalized === true) {
          purged++;
        } else {
          failed++;
          console.error("CRM retention: version not finalized", {
            versionId: item.id, storageOk, error: finalizeError?.code ?? reason ?? "state changed",
          });
        }
      }
      if (data.length < BATCH_SIZE) break;
      if (batch === MAX_BATCHES - 1) exhausted = true;
    }
    const { error: finishError } = await record(true, exhausted ? "Batch limit reached" : null);
    if (finishError) console.error("CRM retention: run log finalization failed", finishError.code);
    console.info("CRM retention completed", { runId, claimed, purged, failed, exhausted });
    return response({ ok: true, run_id: runId, claimed, purged, failed, backlog_possible: exhausted });
  } catch (e) {
    const errorMessage = e instanceof Error ? e.message : "Unexpected retention error";
    console.error("CRM retention failed", { runId, errorMessage });
    await record(true, errorMessage);
    return response({ error: "Retention failed", run_id: runId }, 503);
  }
});
