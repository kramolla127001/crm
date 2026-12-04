import { gateway } from "../local-client";

export async function manageRole(input: {
  action: "create"|"update"|"delete"; slug: string; name: string;
  description: string; permissions: string[]; active: boolean; workflow_columns?: string[]; role_category_id: string | null;
}) {
  return gateway("manage_role", input);
}

// Role folders are distinct from task categories and do not affect authorization.
export interface RoleCategoryCommand {
  action: "create" | "rename" | "delete" | "move" | "reorder";
  id?: string;
  name?: string;
  role_slug?: string;
  ids?: string[];
}
export async function manageRoleCategory(command: RoleCategoryCommand) {
  return gateway<{ id?: string; ok?: boolean }>("role_category_manage", { ...command });
}
