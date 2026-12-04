import { describe, expect, it } from "vitest";
import { headers, respond } from "../../supabase/functions/crm-gateway/http";
import { rpcErrorStatus, safeRpcResponse, taskConflictResponse } from "../../supabase/functions/crm-gateway/rpc-errors";

describe("Gateway response contract", () => {
  it("allows CRM session headers and keeps API responses uncached", () => {
    expect(headers["Access-Control-Allow-Headers"]).toContain("x-crm-session");
    expect(headers["Access-Control-Allow-Methods"]).toContain("OPTIONS");
    expect(respond({ data: true }).headers.get("Cache-Control")).toBe("no-store");
  });
  it("maps authentication, authorization and conflicts to stable HTTP statuses", () => {
    expect(rpcErrorStatus({ code: "28000" })).toBe(401);
    expect(rpcErrorStatus({ code: "42501" })).toBe(403);
    expect(rpcErrorStatus({ code: "23505" })).toBe(409);
  });
  it("does not expose raw database diagnostics to browser clients", async () => {
    const response = safeRpcResponse({ code: "42501", message: "private database diagnostics" });
    expect(response.status).toBe(403);
    expect(JSON.stringify(await response.json())).not.toContain("private database diagnostics");
  });
  it("preserves the known duplicate-request conflict code", async () => {
    const response = taskConflictResponse({ code: "23505", message: "tasks_active_article_category" });
    expect(response.status).toBe(409);
    expect(await response.json()).toMatchObject({ code: "TASK_ACTIVE_ARTICLE_DUPLICATE" });
  });
});
