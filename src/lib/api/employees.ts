import { gateway } from "../local-client";
import type { Profile } from "../types";
import type { KanbanScrollMode } from "../kanban-scroll-mode";

export async function fetchProfile(userId: string): Promise<Profile | null> {
  const me = await gateway<Profile | null>("me");
  return me?.id === userId ? me : null;
}
export async function fetchProfiles(): Promise<Profile[]> {
  return gateway<Profile[]>("profiles");
}

export async function manageEmployee(userId: string, role: string, active: boolean) {
  await gateway("manage_employee", { user_id: userId, role, active });
}
export interface EmployeeAccountData {
  user_id: string;
  full_name: string;
  telegram: string;
  telegram_id: string;
}
export async function updateEmployeeAccount(input: EmployeeAccountData): Promise<{
  id: string; login: string; full_name: string; telegram: string; telegram_id: string | null;
}> {
  return gateway("staff_update", { ...input });
}
export async function createEmployee(data: {
  login: string; password: string; full_name: string; telegram: string; telegram_id: string; role: string;
}) {
  return gateway<{ id: string }>("staff_create", data);
}
export async function resetEmployeePassword(userId: string, newPassword: string) {
  return gateway("reset_password", { user_id: userId, new_password: newPassword });
}
export async function updateOwnProfile(input: {
  full_name: string;
  telegram: string;
  /** Omitted for the compact profile editor; server preserves the existing ID. */
  telegram_id?: string;
}): Promise<{ id: string; login: string; full_name: string; telegram: string; telegram_id: string | null }> {
  return gateway("profile_update", input);
}

/** Write only the authenticated user's own scroll preference via the CRM session. */
export function updateOwnKanbanScrollMode(mode:KanbanScrollMode){
 return gateway<{mode:KanbanScrollMode}>("kanban_scroll_update",{mode});
}
export async function changeOwnPassword(oldPassword: string, newPassword: string) {
  return gateway("change_password", { old_password: oldPassword, new_password: newPassword });
}
