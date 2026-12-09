import { describe, expect, it } from "vitest";
import {
  PERMISSION_CATALOG,
  hasExplicitPermission,
  isRegisteredPermission,
  type EffectivePermissionContext,
} from "@/lib/permission-catalog";

const enabled: EffectivePermissionContext = {
  accountActive: true,
  roleActive: true,
  permissions: ["tasks.create", "security.unlock_accounts", "catalog.view"],
};

describe("Transitional permission registry", () => {
  it("preserves required business capabilities without freezing the registry size", () => {
    const keys = PERMISSION_CATALOG.map(item => item.key);
    expect(new Set(keys).size).toBe(keys.length);
    expect(keys).toEqual([...keys].sort());
    for (const key of ["analytics.canonical_view", "analytics.publish_reports", "analytics.publish_dashboards", "catalog.view", "catalog.create", "catalog.edit", "catalog.delete", "tasks.create", "tasks.view_details", "tasks.edit_description", "requests.transition", "requests.edit_fields", "requests.approve_transition", "requests.wip_override", "requests.wip_audit_view"]) {
      expect(isRegisteredPermission(key)).toBe(true);
    }
    for (const item of PERMISSION_CATALOG) {
      expect(item.key).toMatch(/^[a-z][a-z0-9_]*\.[a-z][a-z0-9_]*$/);
      expect(item.label.trim()).not.toBe("");
      expect(item.group.trim()).not.toBe("");
    }
  });

  it("keeps WIP audit access separate from override and ordinary history", () => {
    expect(isRegisteredPermission("requests.edit_fields")).toBe(true);
    expect(hasExplicitPermission({ ...enabled, permissions: ["tasks.view_details"] }, "requests.edit_fields")).toBe(false);
    expect(isRegisteredPermission("requests.approve_transition")).toBe(true);
    const completionOwner = { ...enabled, role: "superuser", permissions: [] };
    expect(hasExplicitPermission(completionOwner, "requests.approve_transition")).toBe(false);
    expect(hasExplicitPermission({ ...enabled, permissions: ["requests.transition"] }, "requests.approve_transition")).toBe(false);
    expect(isRegisteredPermission("requests.wip_audit_view")).toBe(true);
    expect(hasExplicitPermission({ ...enabled, permissions: ["requests.wip_override","history.view"] }, "requests.wip_audit_view")).toBe(false);
    expect(hasExplicitPermission({ ...enabled, permissions: ["requests.wip_audit_view"] }, "requests.wip_audit_view")).toBe(true);
  });

  it("keeps aggregate analytics independent from card and history grants",()=>{
    expect(hasExplicitPermission({...enabled,permissions:["tasks.view_details","history.view"]},"analytics.canonical_view")).toBe(false);
    const reporting={...enabled,permissions:["analytics.canonical_view"]};
    expect(hasExplicitPermission(reporting,"analytics.canonical_view")).toBe(true);
    expect(hasExplicitPermission(reporting,"tasks.view_details")).toBe(false);
    expect(hasExplicitPermission(reporting,"history.view")).toBe(false);
  });
  it("separates analytics viewing, report publishing and dashboard publishing",()=>{
    const report={...enabled,permissions:["analytics.canonical_view","analytics.publish_reports"]};
    expect(hasExplicitPermission(report,"analytics.publish_reports")).toBe(true);
    expect(hasExplicitPermission(report,"analytics.publish_dashboards")).toBe(false);
    expect(hasExplicitPermission({...enabled,permissions:["analytics.canonical_view"]},"analytics.publish_reports")).toBe(false);
  });
  it("does not grant WIP override implicitly", () => {
    expect(isRegisteredPermission("requests.wip_override")).toBe(true);
    const owner = { ...enabled, role: "superuser" };
    expect(hasExplicitPermission(owner, "requests.wip_override")).toBe(false);
    expect(hasExplicitPermission({ ...enabled, permissions: ["requests.transition"] }, "requests.wip_override")).toBe(false);
    expect(hasExplicitPermission({ ...enabled, permissions: ["requests.wip_override"] }, "requests.wip_override")).toBe(true);
  });

  it("evaluates the same explicit grants independently of the role identifier", () => {
    const operator = { ...enabled, role: "custom_operator" };
    const technician = { ...enabled, role: "technical_specialist" };
    for (const context of [operator, technician]) {
      expect(hasExplicitPermission(context, "security.unlock_accounts")).toBe(true);
      expect(hasExplicitPermission(context, "tasks.create")).toBe(true);
      expect(hasExplicitPermission(context, "tasks.delete")).toBe(false);
    }
  });

  it("does not grant access implicitly to a role called superuser", () => {
    const owner = { ...enabled, role: "superuser", permissions: [] };
    expect(hasExplicitPermission(owner, "tasks.delete")).toBe(false);
  });

  it("denies missing grants, unknown keys and absent sessions", () => {
    expect(hasExplicitPermission(enabled, "catalog.delete")).toBe(false);
    expect(hasExplicitPermission({ ...enabled, permissions: ["unregistered.action"] }, "unregistered.action")).toBe(false);
    expect(hasExplicitPermission(null, "tasks.create")).toBe(false);
    expect(hasExplicitPermission(undefined, "tasks.create")).toBe(false);
  });

  it("denies disabled accounts and disabled roles even when the grant exists", () => {
    expect(hasExplicitPermission({ ...enabled, accountActive: false }, "tasks.create")).toBe(false);
    expect(hasExplicitPermission({ ...enabled, roleActive: false }, "tasks.create")).toBe(false);
  });

  it("does not treat a wildcard or a similarly named permission as a grant", () => {
    const context = { ...enabled, permissions: ["*", "tasks.*", "tasks.view_all"] };
    expect(hasExplicitPermission(context, "tasks.create")).toBe(false);
    expect(hasExplicitPermission(context, "tasks.view_own")).toBe(false);
    expect(hasExplicitPermission(context, "tasks.view_all")).toBe(true);
  });
});
