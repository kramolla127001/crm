import "jsr:@supabase/functions-js/edge-runtime.d.ts";

/**
 * Legacy Supabase Auth/JWT endpoint, intentionally retired.
 * Use crm-gateway with a standalone app_users login session instead.
 */
Deno.serve((req) => {
  if (req.method === "OPTIONS") return new Response(null, {
    status: 204,
    headers: {
      "Access-Control-Allow-Origin": "*",
      "Access-Control-Allow-Headers": "apikey, authorization, content-type, x-client-info",
      "Access-Control-Allow-Methods": "POST, OPTIONS",
    },
  });
  return new Response(JSON.stringify({ error: "Legacy endpoint disabled. Use crm-gateway." }), {
    status: 410,
    headers: { "Content-Type": "application/json", "Access-Control-Allow-Origin": "*" },
  });
});
