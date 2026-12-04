import { describe, expect, it } from "vitest";
import { groupEditableRoles, groupRolesByCategory, reorderRoleCategories, sortRoleCategories } from "@/lib/role-groups";
import type { AppRole, AppRolePermission, RoleCategory } from "@/lib/types";

const role = (slug: string, name = slug): AppRole => ({
  slug, name, description: "", is_system: false, active: true,
  workflow_columns: ["intake.todo"], role_category_id: null, created_at: "2026-11-01T00:00:00Z",
});

const roles = [
  role("superuser"), role("pending"), role("leader", "Руководитель"),
  role("editor", "Редактор"), role("intern", "Стажёр"), role("viewer", "Наблюдатель"),
];

const grants: AppRolePermission[] = [
  ...Array.from({ length: 7 }, (_, index) => ({ role_slug: "leader", permission_key: `p${index}` })),
  ...Array.from({ length: 3 }, (_, index) => ({ role_slug: "editor", permission_key: `p${index}` })),
  { role_slug: "intern", permission_key: "p0" },
];

describe("role groups in administration", () => {
  it("hides protected superuser and pending roles from the editor", () => {
    const sections = groupEditableRoles(roles, grants, 10);
    const slugs = sections.flatMap((section) => section.roles.map(({ role }) => role.slug));
    expect(slugs).toEqual(["leader", "editor", "intern", "viewer"]);
    expect(slugs).not.toContain("superuser");
    expect(slugs).not.toContain("pending");
  });

  it("separates roles by the number of granted permissions", () => {
    const sections = groupEditableRoles(roles, grants, 10);
    expect(sections.map(({ key }) => key)).toEqual(["many", "medium", "few", "none"]);
    expect(sections.map(({ roles }) => roles[0]?.permissionCount)).toEqual([7, 3, 1, 0]);
  });

  it("sorts alphabetically within each section", () => {
    const sameGroup = [role("a", "Я"), role("b", "А")];
    const sameGrants = [
      { role_slug: "a", permission_key: "p1" },
      { role_slug: "b", permission_key: "p2" },
    ];
    expect(groupEditableRoles(sameGroup, sameGrants, 10, "name")[0]?.roles.map((item) => item.role.slug))
      .toEqual(["b", "a"]);
  });

  it("filters by name or code and excludes empty sections", () => {
    const sections = groupEditableRoles(roles, grants, 10, "permissions", "редактор");
    expect(sections).toHaveLength(1);
    expect(sections[0]?.roles.map((item) => item.role.slug)).toEqual(["editor"]);
    expect(groupEditableRoles(roles, grants, 10, "permissions", "missing")).toEqual([]);
  });

  it("deduplicates repeated permissions when counting", () => {
    const sections = groupEditableRoles([role("editor")], [
      { role_slug: "editor", permission_key: "tasks.view" },
      { role_slug: "editor", permission_key: "tasks.view" },
    ], 10);
    expect(sections[0]?.roles[0]?.permissionCount).toBe(1);
  });
});

describe("custom role categories", () => {
  const categories: RoleCategory[] = [
    { id: "production", name: "Производство", created_at: "2026-11-15T00:00:00Z", sort_order: 1 },
    { id: "sales", name: "Продажи", created_at: "2026-11-15T00:00:00Z", sort_order: 0 },
  ];
  it("sorts role cards alphabetically within General regardless of permission count", () => {
    const sections = groupRolesByCategory(roles, categories, grants, "name");
    expect(sections[0]?.roles.map((item) => item.role.name))
      .toEqual(["Наблюдатель", "Редактор", "Руководитель", "Стажёр"]);
  });
  it("starts all unassigned roles in General and hides protected roles", () => {
    const sections = groupRolesByCategory(roles, categories, grants);
    expect(sections.map((s) => s.title)).toEqual(["Общая"]);
    expect(sections[0]?.roles.map((item) => item.role.slug)).toEqual(["leader", "editor", "intern", "viewer"]);
  });
  it("moves a role to its custom category while retaining its grants", () => {
    const moved = roles.map((r) => r.slug === "editor"
      ? { ...r, role_category_id: "production" } : r);
    const sections = groupRolesByCategory(moved, categories, grants);
    expect(sections.map((s) => s.title)).toEqual(["Общая", "Производство"]);
    expect(sections[1]?.roles.map((item) => item.role.slug)).toEqual(["editor"]);
    expect(sections[1]?.roles[0]?.permissionCount).toBe(3);
    expect(sections[0]?.roles.some((item) => item.role.slug === "editor")).toBe(false);
  });
  it("hides General when all editable roles are assigned to custom categories", () => {
    const assigned = roles.map((r) =>
      r.slug === "superuser" || r.slug === "pending"
        ? r
        : { ...r, role_category_id: "sales" },
    );
    const sections = groupRolesByCategory(assigned, categories, grants);
    expect(sections.map((s) => s.title)).toEqual(["Продажи"]);
    expect(sections[0]?.roles).toHaveLength(4);
  });

  it("shows an empty category immediately after a role is assigned to it", () => {
    const empty = groupRolesByCategory(roles, categories, grants);
    expect(empty.some((s) => s.id === "production")).toBe(false);
    const withRole = roles.map((r) =>
      r.slug === "intern" ? { ...r, role_category_id: "production" } : r,
    );
    const visible = groupRolesByCategory(withRole, categories, grants);
    expect(visible.find((s) => s.id === "production")?.roles.map((r) => r.role.slug)).toEqual(["intern"]);
  });

  it("returns roles from a deleted folder to General when category list changes", () => {
    const noLongerKnown = roles.map((r) => r.slug === "editor"
      ? { ...r, role_category_id: "old-category" } : r);
    const sections = groupRolesByCategory(noLongerKnown, categories, grants);
    expect(sections[0]?.roles.some((item) => item.role.slug === "editor")).toBe(true);
  });
  it("searches across role categories without empty sections", () => {
    const sections = groupRolesByCategory(roles, categories, grants, "name", "редактор");
    expect(sections.map((s) => s.title)).toEqual(["Общая"]);
    expect(sections[0]?.roles.map((item) => item.role.slug)).toEqual(["editor"]);
  });
});

describe("manual role category order", () => {
  const folders: RoleCategory[] = [
    { id: "b", name: "Бета", created_at: "2026-11-15T00:00:00Z", sort_order: 2 },
    { id: "a", name: "Альфа", created_at: "2026-11-15T00:00:00Z", sort_order: 0 },
    { id: "c", name: "Гамма", created_at: "2026-11-15T00:00:00Z", sort_order: 1 },
  ];

  it("shows the saved position instead of alphabetical order", () => {
    expect(sortRoleCategories(folders).map((category) => category.id)).toEqual(["a", "c", "b"]);
  });

  it("moves a folder to another position and normalizes saved positions", () => {
    const sorted = reorderRoleCategories(folders, "b", "a");
    expect(sorted.map((category) => category.id)).toEqual(["b", "a", "c"]);
    expect(sorted.map((category) => category.sort_order)).toEqual([0, 1, 2]);
  });

  it("keeps positions stable when dropping onto itself or unknown target", () => {
    expect(reorderRoleCategories(folders, "a", "a").map((category) => category.id))
      .toEqual(["a", "c", "b"]);
    expect(reorderRoleCategories(folders, "c", "missing").map((category) => category.id))
      .toEqual(["a", "c", "b"]);
  });

  it("shows nonempty role sections in the manually chosen order", () => {
    const assignedRoles = roles.map((r) => r.slug === "leader"
      ? { ...r, role_category_id: "b" }
      : r.slug === "editor"
        ? { ...r, role_category_id: "c" }
        : r);
    const sections = groupRolesByCategory(assignedRoles, folders, grants);
    expect(sections.map((section) => section.title)).toEqual(["Общая", "Гамма", "Бета"]);
  });
});
