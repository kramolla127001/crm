/** UI hints only: all actions and file access are additionally validated in PostgreSQL. */
import type { AssetKind, Profile, Role, Task, TaskAction, TaskStatus } from "./types";
import { isClosed } from "./format";
import { isQueuedTaskStage } from "./workflow-columns";

type Me = Pick<Profile, "id" | "role" | "active"> & { permissions?: string[] };
/** The server projects "*" only for the bound, active owner. A role name alone is not authority. */
export function isSystemOwner(me: Me | null | undefined): boolean {
 return !!me?.active && me.role==="superuser" && me.permissions?.includes("*")===true;
}
export function hasPermission(me: Me | null | undefined, key: string): boolean {
 return !!me?.active && (isSystemOwner(me) || !!me.permissions?.includes(key));
}
export const isProductionHead = (role?: Role | null) => role === "production_head" || role === "superuser";
export const isSalesRole = (role?: Role | null) => role === "sales_manager" || role === "sales_head";
export const isHeadRole = (role?: Role | null) => isProductionHead(role) || role === "sales_head";
export const canCreateTask = (me?: Me | null) => hasPermission(me, "tasks.create");
export const canManageEmployees = (me?: Me | null) => hasPermission(me, "employees.manage") || hasPermission(me, "employees.manage_sales");
/** Recovery is restricted to the bound owner. Delegation does not include unlock. */
export const canUnlockAccounts = (me?: Me | null) => isSystemOwner(me);
const CATEGORY_SECTION_PERMISSIONS = [
 "categories.view","categories.manage","categories.create","categories.edit_name",
 "categories.edit_description","categories.edit_instructions","categories.edit_deadline",
 "categories.edit_route","categories.set_active","categories.delete",
] as const;
/** Viewing the category directory and editing one field are independent rights. */
export const canManageCategories = (me?: Me | null) =>
 CATEGORY_SECTION_PERMISSIONS.some(key=>hasPermission(me,key));
/** Viewing the reference directory alone does not open Administration. */
export const canAdministerCategories = (me?: Me | null) =>
 CATEGORY_SECTION_PERMISSIONS.some(key=>key!=="categories.view" && hasPermission(me,key));
/** Both assigned managers share owner workflows; the initiator remains immutable. */
export function isResponsibleManager(
 task:Pick<Task,"created_by"|"manager_id"|"secondary_manager_id">,userId:string,
):boolean {
 return (task.manager_id??task.created_by)===userId || task.secondary_manager_id===userId;
}
/** Standalone Storage is independent from in-task photo library import. */
export const canViewStylistStorage = (me?: Me | null) => hasPermission(me, "storage.view");
/** Permission to create folders/upload photos, independent of gallery import. */
export const canManageStylistStorage = (me?: Me | null) =>
  hasPermission(me,"storage.view") && hasPermission(me,"storage.manage");
export const canViewAnalytics = (me?: Me | null) => hasPermission(me, "analytics.canonical_view");
export const canSeeComments = (me?: Me | null) => hasPermission(me, "comments.view");
export const seesOnlyApprovedAi = (me?: Me | null) =>
 !!me && hasPermission(me,"files.view_approved") && !hasPermission(me,"files.view_internal") && !hasPermission(me,"files.view_design");


const TASK_EDIT_FIELDS = {
 ld_article:"tasks.edit_article",
 product_url:"tasks.edit_product_url",
 description:"tasks.edit_description",
 priority:"tasks.edit_priority",
} as const;
export type EditableTaskField=keyof typeof TASK_EDIT_FIELDS;
const TASK_ASSIGN_FIELDS = {
 creator_id:"tasks.assign_creator",
 stylist_id:"tasks.assign_stylist",
 designer_id:"tasks.assign_designer",
} as const;
export type AssignableTaskField=keyof typeof TASK_ASSIGN_FIELDS;
const TASK_DATE_FIELDS = {
 started_at:"tasks.edit_start_date",
 completed_at:"tasks.edit_completion_date",
} as const;
export type EditableTaskDateField=keyof typeof TASK_DATE_FIELDS;

/** Legacy broad grants remain valid while roles move to field-scoped access. */
export function canEditTaskField(task:Task,me:Me|null|undefined,field:EditableTaskField):boolean {
 if(!me?.active || isClosed(task))return false;
 return hasPermission(me,"tasks.edit_all") ||
  (isResponsibleManager(task,me.id) && hasPermission(me,"tasks.edit_own")) ||
  hasPermission(me,TASK_EDIT_FIELDS[field]);
}
export function canAssignTaskField(task:Task,me:Me|null|undefined,field:AssignableTaskField):boolean {
 if(!me?.active || isClosed(task))return false;
 // Stylist cannot appoint or replace a stylist, even with generic grants.
 // An unassigned task may still be claimed through claim_stylist.
 if(field==="stylist_id"&&me.role==="stylist")return false;
 return hasPermission(me,"tasks.assign") || hasPermission(me,TASK_ASSIGN_FIELDS[field]);
}
export function canEditTaskDate(task:Task,me:Me|null|undefined,field:EditableTaskDateField):boolean {
 if(!me?.active)return false;
 return hasPermission(me,"tasks.edit_dates") || hasPermission(me,TASK_DATE_FIELDS[field]);
}

function context(task: Task, me: Me) {
 return {
  owner: isResponsibleManager(task,me.id),
  creator: !!task.creator_id && task.creator_id === me.id,
  stylist: !!task.stylist_id && task.stylist_id === me.id,
  designer: !!task.designer_id && task.designer_id === me.id,
  override: hasPermission(me,"workflow.override"),
  closed: isClosed(task),
 };
}
export function availableActions(task: Task, me: Me | null | undefined): TaskAction[] {
 if (!me?.active || me.role === "pending") return [];
 const c=context(task,me),s=task.status, actions:TaskAction[]=[];
 if (hasPermission(me,"tasks.status_override")) actions.push("change_status");
 if ((s==="to_do" || s==="in_progress") && hasPermission(me,"tasks.claim") &&
     (!task.creator_id || c.creator || c.override)) actions.push("claim");
 // The AI creator may request a stylist immediately when accepting a to_do task.
 // A new creator must also be allowed to claim that task; an already assigned
 // creator can choose styling without re-claiming it.
 if ((s==="in_progress" && (c.creator||c.override) ||
      s==="to_do" && (c.creator||c.override||(!task.creator_id && hasPermission(me,"tasks.claim")))) &&
     task.current_cycle===0 && hasPermission(me,"styling.request")) actions.push("set_stylist");
 if ((!task.stylist_id && s==="stylist" &&
       hasPermission(me,"styling.claim") && hasPermission(me,"styling.finish")) ||
     (s==="review" && !task.stylist_id &&
       hasPermission(me,"styling.claim_review") && hasPermission(me,"styling.review") &&
       task.stylist_reviewed_cycle!==task.current_cycle) ||
     (s==="stylist" && task.stylist_id===me.id && task.workflow_stage_id==="styling.queue" &&
      hasPermission(me,"styling.finish"))) actions.push("claim_stylist");
 if (s==="stylist" && (c.stylist||c.override) &&
     hasPermission(me,"styling.finish")) actions.push("finish_stylist");
 if (["in_progress","rework"].includes(s) && (c.creator||c.override) && hasPermission(me,"ai.submit")) actions.push("submit_ai");
 // A stylist must self-claim a free review; even workflow overrides cannot
 // approve an AI set in the name of another assigned stylist.
 if (s==="review" && c.stylist && hasPermission(me,"styling.review") &&
     task.stylist_reviewed_cycle!==task.current_cycle) actions.push("stylist_review");
 if (s==="review" && hasPermission(me,"ai.approve")) actions.push("approve_ai");
 // AI rejection is a management-only permission, never a stylist review action.
 if (s==="review" && me.role!=="stylist" && hasPermission(me,"ai.reject")) actions.push("reject_ai");
 if (s==="ready" && (c.owner||c.override) && hasPermission(me,"testing.start")) actions.push("start_test");
 if (s==="testing" && (c.owner||c.override) && hasPermission(me,"testing.finish")) actions.push("finish_test");
 if (s==="testing" && (c.owner||c.override) &&
     (hasPermission(me,"files.upload_test") || hasPermission(me,"testing.finish")))
  actions.push("update_testing_notes");
 // Approved AI images enter Ready. A design-route task can be picked up
 // from that queue by a designer, which atomically starts the Design stage.
 if ((["design","design_rework"].includes(s) ||
       (s==="ready" && task.category?.route==="design")) &&
     (!task.designer_id || (s==="ready" && c.designer)) &&
     hasPermission(me,"design.claim") && hasPermission(me,"design.submit")) actions.push("claim_design");
 if (["design","design_rework"].includes(s) && (c.designer||c.override) &&
     hasPermission(me,"design.submit")) actions.push("submit_design");
 if (s==="design_review" && hasPermission(me,"design.approve")) actions.push("approve_design");
 if (s==="design_review" && hasPermission(me,"design.reject")) actions.push("reject_design");
 if (!c.closed && (["creator_id","stylist_id","designer_id"] as AssignableTaskField[])
   .some(field=>canAssignTaskField(task,me,field))) actions.push("assign");
 if (!c.closed && (Object.keys(TASK_EDIT_FIELDS) as EditableTaskField[])
   .some(field=>canEditTaskField(task,me,field))) actions.push("update");
 if (!c.closed && hasPermission(me,"tasks.deadline")) actions.push("deadline");
 if (canEditTaskDate(task,me,"started_at")||canEditTaskDate(task,me,"completed_at")) actions.push("edit_dates");
 if (!c.closed && (hasPermission(me,"tasks.cancel_all") || (c.owner && hasPermission(me,"tasks.cancel_own")))) actions.push("cancel");
 return actions;
}
const DRIVING_ACTIONS:TaskAction[]=["claim","claim_stylist","claim_design","finish_stylist","submit_ai","stylist_review","approve_ai","start_test","finish_test","submit_design","approve_design"];
export function needsMyAction(task:Task,me:Me|null|undefined) {
 return availableActions(task,me).some(a=>DRIVING_ACTIONS.includes(a) &&
   !(a==="stylist_review" && task.stylist_reviewed_cycle===task.current_cycle));
}
/**
 * UI hint mirroring the PostgreSQL asset_command/add_version policy.
 * Uploading a NEW slot still works on its normal stage. Updating an existing
 * AI/design slot is possible only during the corresponding rework stage,
 * including a corrected photo still pending review after a mistaken upload.
 * Approved photos remain immutable. Authorization is enforced in SQL.
 */
export function canReplaceAsset(
 kind: AssetKind,
 uploadEnabled: boolean,
 reviewState: "pending" | "approved" | "rejected",
 taskStatus: TaskStatus,
): boolean {
 if (!uploadEnabled) return false;
 if (kind === "ai") return taskStatus === "rework" && reviewState !== "approved";
 if (kind === "design") return taskStatus === "design_rework" && reviewState !== "approved";
 if (kind === "test_screenshot") return taskStatus === "testing";
 return false; // manager and stylist references: add new slots instead
}

/**
 * A file's assigned producer (or workflow admin) may remove it from active
 * materials, including on a later stage. The server independently determines
 * whether the original binary may be permanently purged.
 */
export function canRemoveAsset(task: Task, me: Me | null | undefined, kind: AssetKind): boolean {
 if(!me?.active || me.role==="pending")return false;
 const override=hasPermission(me,"workflow.override");
 switch(kind){
 case "manager_reference":
  return hasPermission(me,"files.upload_manager") && (isResponsibleManager(task,me.id) || override);
 case "stylist_reference":
  return hasPermission(me,"files.upload_stylist") && (task.stylist_id===me.id || override);
 case "ai":
  return hasPermission(me,"files.upload_ai") && (task.creator_id===me.id || override);
 case "design":
  return hasPermission(me,"files.upload_design") && (task.designer_id===me.id || override);
 case "test_screenshot":
  return hasPermission(me,"files.upload_test") && (isResponsibleManager(task,me.id) || override);
 }
}

export function uploadableKinds(task: Task, me: Me | null | undefined): AssetKind[] {
 if(!me?.active||me.role==="pending"||isClosed(task)||isQueuedTaskStage(task))return [];
 const c=context(task,me),s=task.status, out:AssetKind[]=[];
 if((c.owner||c.override)&&hasPermission(me,"files.upload_manager"))out.push("manager_reference");
 // Stylist references can be added only after work actually starts, never in the queue.
 if(s==="stylist" && task.workflow_stage_id==="styling.active" &&
    (c.stylist||c.override) && hasPermission(me,"files.upload_stylist"))out.push("stylist_reference");
 if(["in_progress","rework"].includes(s)&&(c.creator||c.override)&&hasPermission(me,"files.upload_ai"))out.push("ai");
 if(["design","design_rework"].includes(s)&&(c.designer||c.override)&&hasPermission(me,"files.upload_design"))out.push("design");
 if(s==="testing"&&(c.owner||c.override)&&hasPermission(me,"files.upload_test"))out.push("test_screenshot");
 return out;
}
