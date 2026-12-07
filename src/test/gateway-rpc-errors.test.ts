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
  it("maps only the exact WIP diagnostic to a sanitized conflict", async () => {
    const response = safeRpcResponse({ code: "P0001", message: "private bucket and occupancy details", details: "CRM_WIP_LIMIT" });
    expect(response.status).toBe(409);
    const payload = await response.json();
    expect(payload).toMatchObject({ code: "CRM_WIP_LIMIT" });
    expect(JSON.stringify(payload)).not.toContain("private bucket");
    const unrelated = safeRpcResponse({ code: "P0001", message: "Capacity limit reached" });
    expect((await unrelated.json()).code).not.toBe("CRM_WIP_LIMIT");
  });
  it("preserves the known duplicate-request conflict code", async () => {
    const response = taskConflictResponse({ code: "23505", message: "tasks_active_article_category" });
    expect(response.status).toBe(409);
    expect(await response.json()).toMatchObject({ code: "TASK_ACTIVE_ARTICLE_DUPLICATE" });
  });
});
