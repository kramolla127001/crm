import type { AppRole, AppRolePermission, RoleCategory } from "./types";

export type RoleSortMode = "permissions" | "name";
export type RoleGroupKey = "many" | "medium" | "few" | "none";

export interface RoleListEntry {
  role: AppRole;
  permissionCount: number;
  permissionKeys: string[];
}

export interface RoleListSection {
  key: RoleGroupKey;
  title: string;
  description: string;
  roles: RoleListEntry[];
}

const SECTIONS: ReadonlyArray<Omit<RoleListSection, "roles">> = [
  { key: "many", title: "Много разрешений", description: "От половины доступных разрешений" },
  { key: "medium", title: "Среднее количество", description: "От 20% до 49% доступных разрешений" },
  { key: "few", title: "Ограниченный набор", description: "Менее 20% доступных разрешений" },
  { key: "none", title: "Без разрешений", description: "Действия не разрешены настройками роли" },
];

/**
 * Groups are for navigation only: the amount of permissions does not establish
 * a security hierarchy. Real access is defined by each individual grant.
 */
export function groupEditableRoles(
  roles: readonly AppRole[],
  grants: readonly AppRolePermission[],
  totalPermissionCount: number,
  sortBy: RoleSortMode = "permissions",
  search = "",
): RoleListSection[] {
  const byRole = new Map<string, Set<string>>();
  for (const grant of grants) {
    const keys = byRole.get(grant.role_slug) ?? new Set<string>();
    keys.add(grant.permission_key);
    byRole.set(grant.role_slug, keys);
  }

  const lower = search.trim().toLocaleLowerCase("ru-RU");
  const rows = roles
    // Protected roles remain in the database and staff flows, just not in the
    // editor because they cannot be changed here.
    .filter((role) => role.slug !== "superuser" && role.slug !== "pending")
    .filter((role) =>
      !lower || [role.name, role.slug, role.description]
        .some((value) => value.toLocaleLowerCase("ru-RU").includes(lower)))
    .map((role): RoleListEntry => {
      const permissionKeys = [...(byRole.get(role.slug) ?? [])];
      return { role, permissionCount: permissionKeys.length, permissionKeys };
    });

  const thresholdMany = Math.max(1, Math.ceil(totalPermissionCount * 0.5));
  const thresholdMedium = Math.max(1, Math.ceil(totalPermissionCount * 0.2));
  const getSection = (entry: RoleListEntry): RoleGroupKey =>
    entry.permissionCount === 0 ? "none" :
    entry.permissionCount >= thresholdMany ? "many" :
    entry.permissionCount >= thresholdMedium ? "medium" : "few";

  return SECTIONS.map((section): RoleListSection => ({
    ...section,
    roles: rows.filter((entry) => getSection(entry) === section.key)
      .sort((a, b) => sortBy === "name"
        ? a.role.name.localeCompare(b.role.name, "ru-RU")
        : b.permissionCount - a.permissionCount ||
          a.role.name.localeCompare(b.role.name, "ru-RU")),
  })).filter((section) => section.roles.length > 0);
}


/** Stable, manually configured order for user-created folders. */
export function sortRoleCategories(categories: readonly RoleCategory[]): RoleCategory[] {
  return [...categories].sort((a, b) =>
    a.sort_order - b.sort_order ||
    a.created_at.localeCompare(b.created_at) ||
    a.id.localeCompare(b.id),
  );
}

/** Move a folder to the target position, returning normalized positions. */
export function reorderRoleCategories(
  categories: readonly RoleCategory[],
  movedId: string,
  targetId: string,
): RoleCategory[] {
  const arranged = sortRoleCategories(categories);
  const from = arranged.findIndex((category) => category.id === movedId);
  const to = arranged.findIndex((category) => category.id === targetId);
  if (from < 0 || to < 0 || from === to) return arranged;
  const [moved] = arranged.splice(from, 1);
  if (!moved) return arranged;
  arranged.splice(to, 0, moved);
  return arranged.map((category, index) => ({ ...category, sort_order: index }));
}

/** Custom role folders. NULL maps to the virtual, undeletable "Общая" folder. */
export interface RoleFolderSection {
  id: string | null;
  title: string;
  roles: RoleListEntry[];
}

export function groupRolesByCategory(
  roles: readonly AppRole[],
  categories: readonly RoleCategory[],
  grants: readonly AppRolePermission[],
  sortBy: RoleSortMode = "permissions",
  search = "",
): RoleFolderSection[] {
  const granted = new Map<string, Set<string>>();
  for (const grant of grants) {
    const keys = granted.get(grant.role_slug) ?? new Set<string>();
    keys.add(grant.permission_key);
    granted.set(grant.role_slug, keys);
  }
  const term = search.trim().toLocaleLowerCase("ru-RU");
  const entries: RoleListEntry[] = roles
    .filter((r) => r.slug !== "superuser" && r.slug !== "pending")
    .filter((r) => !term || [r.name, r.slug, r.description]
      .some((value) => value.toLocaleLowerCase("ru-RU").includes(term)))
    .map((role) => {
      const permissionKeys = [...(granted.get(role.slug) ?? [])];
      return { role, permissionKeys, permissionCount: permissionKeys.length };
    });

  const sortEntries = (items: RoleListEntry[]) => items.sort((a, b) => sortBy === "name"
    ? a.role.name.localeCompare(b.role.name, "ru-RU")
    : b.permissionCount - a.permissionCount ||
      a.role.name.localeCompare(b.role.name, "ru-RU"));

  const knownIds = new Set(categories.map((c) => c.id));
  const folders: RoleFolderSection[] = [
    {
      id: null, title: "Общая",
      roles: sortEntries(entries.filter((item) =>
        item.role.role_category_id === null || !knownIds.has(item.role.role_category_id))),
    },
    ...sortRoleCategories(categories)
      .map((category): RoleFolderSection => ({
        id: category.id,
        title: category.name,
        roles: sortEntries(entries.filter((item) => item.role.role_category_id === category.id)),
      })),
  ];

  // Hide empty folders in the role list, including the default "Общая".
  // Keep categories in the management list and move dropdown so roles can
  // still be assigned to an empty folder; it appears as soon as it has a role.
  return folders.filter((folder) => folder.roles.length > 0);
}
