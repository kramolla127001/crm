export const headers = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "apikey, authorization, content-type, x-client-info, x-crm-session",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Cache-Control": "no-store",
};
export const respond = (value: unknown, status = 200, extraHeaders:Record<string,string>={}) => new Response(JSON.stringify(value), {
  status, headers: { ...headers, ...extraHeaders, "Content-Type": "application/json; charset=utf-8" },
});
