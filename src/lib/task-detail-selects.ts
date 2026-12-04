import { PRIORITY_LABELS } from "@/lib/labels";
import { PRIORITIES, type Profile, type Task, type TaskAction, type TaskStatus } from "@/lib/types";
import { TASK_STATUS_DESTINATIONS,TASK_STATUS_IN_PLACE_CHOICES,currentTaskStatusDestination,statusDestinationAction,statusInPlaceAction,statusDestinationMatchesCategory } from "@/lib/task-status-destinations";
import { hasPermission,canEditTaskField,canAssignTaskField } from "@/lib/permissions";
import { workflowStageLabel } from "@/lib/workflow-columns";

export type TaskSidebarField =
  | "status" | "priority" | "manager_id" | "secondary_manager_id"
  | "creator_id" | "stylist_id" | "designer_id";

export interface SidebarChoice {
  value: string;
  label: string;
  /** Disabled entries are visible so the other Kanban stage is discoverable. */
  disabled?: boolean;
  disabledReason?: string;
}
export interface SidebarSelect {
  value: string;
  options: SidebarChoice[];
  editable: boolean;
  /** Ordinary employees may only invoke the existing stage-specific self-claim command. */
  claimAction?: "claim" | "claim_stylist" | "claim_design";
  /** The only authorized choice is the current user; render an action button, not a dropdown. */
  selfClaimOnly?: boolean;
}

/** Use the exact live Kanban column name for the corresponding process status.
 * A status override changes the coarse workflow status, not an arbitrary column
 * ID: styling defaults to its queue; the current queue/active stage is kept
 * only when rendering the task's present status.
 */
export function taskStatusDropdownLabel(
 status:TaskStatus,task:Pick<Task,"category"|"status"|"stylist_id"|"workflow_stage_id">,
 isStatusOverride=false,
):string {
 const current=status===task.status;
 return workflowStageLabel({
  status,category:task.category??null,
  // Normal styling handoff clears the assigned stylist and enters the queue.
  // A privileged manual status override preserves the existing assignment,
  // so PostgreSQL derives styling.active when someone is already assigned.
  stylist_id:current||isStatusOverride?task.stylist_id:null,
  workflow_stage_id:current?(task.workflow_stage_id??null):null,
  creator_id:null,designer_id:null,
 });
}

const jobPermission = {
  manager_id: "tasks.create",
  creator_id: "tasks.claim",
  stylist_id: "styling.finish",
  designer_id: "design.submit",
} as const;

const jobRole = {
  manager_id: "sales_manager",
  creator_id: "creator",
  stylist_id: "stylist",
  designer_id: "designer",
} as const;

/** Display/permission hints only. PostgreSQL independently authorizes all writes. */
export function sidebarSelects(
  task: Task,
  me: Profile,
  employees: Profile[],
  actions: readonly TaskAction[],
  options: {stylistHasPhoto?:boolean}={},
): Record<TaskSidebarField, SidebarSelect> {
  // Show only the current stage and the destinations this user may reach now.
  // Keep the current value even if the task's category route has changed.
  const currentStatusChoice=currentTaskStatusDestination(task);
  const statusOptions:SidebarChoice[]=TASK_STATUS_DESTINATIONS.flatMap(option=>{
    const current=option.value===currentStatusChoice;
    if(!current&&!statusDestinationMatchesCategory(option.value,task.category?.route))return [];
    const action=current?null:statusDestinationAction(
      task,me,actions,option.value,options.stylistHasPhoto);
    return current||action?[{value:option.value,label:option.label}]:[];
  });
  for(const sameStage of TASK_STATUS_IN_PLACE_CHOICES){
    if(statusInPlaceAction(task,me,actions,sameStage.value))
     statusOptions.push({value:sameStage.value,label:sameStage.label});
  }
  const canEditPriority = actions.includes("update") && canEditTaskField(task,me,"priority");
  const canAssign = actions.includes("assign");
  // Manager reassignment is independent from permissions for other assignees.
  const canAssignManager = hasPermission(me, "tasks.assign_manager") &&
    task.status !== "completed" && task.status !== "cancelled";
  const canAddManager = hasPermission(me, "tasks.add_manager") &&
    task.status !== "completed" && task.status !== "cancelled";
  const assignable = (field: keyof typeof jobPermission) =>
    employees
      .filter(person => person.active &&
        (field==="manager_id" ? hasPermission(person,"tasks.create")
          : (hasPermission(person,jobPermission[field]) || person.role===jobRole[field])))
      .map(person => ({ value: person.id, label: person.full_name || person.login || person.id }));

  const managerId = task.manager_id ?? task.created_by ?? "";
  const roleField = (
    field: keyof typeof jobPermission,
    currentId: string | null,
    currentPerson: Profile | null | undefined,
    available: boolean,
    claimAction?: SidebarSelect["claimAction"],
  ): SidebarSelect => {
    const assignmentAllowed = field === "manager_id" ? canAssignManager :
      canAssign && canAssignTaskField(task,me,field);
    const choices = assignmentAllowed && available ? assignable(field) : [];
    // Only stage-specific self-claim, not generic assignment rights, can use
    // the single-action button. Never expose another employee as its target.
    // When a stylist is already assigned, the slot stays read-only.
    const selfClaimOnly = !assignmentAllowed && available && !!claimAction &&
      actions.includes(claimAction) && me.role === jobRole[field] && !currentId;
    if (selfClaimOnly) {
      choices.push({ value: me.id, label: "Назначить себя" });
    }
    if (currentId && !selfClaimOnly && !choices.some(person => person.value === currentId)) {
      choices.unshift({ value: currentId, label: currentPerson?.full_name || "Назначенный сотрудник" });
    }
    return {
      value: currentId || "",
      options: choices,
      editable: !!(assignmentAllowed && available && choices.length) || selfClaimOnly,
      ...(claimAction ? { claimAction } : {}),
      ...(selfClaimOnly ? { selfClaimOnly: true } : {}),
    };
  };

  return {
    status: {
      value: currentStatusChoice,
      // With no permitted transition, display the current status read-only.
      editable: statusOptions.some(option=>option.value!==currentStatusChoice),
      options: statusOptions,
    },
    priority: {
      value: task.priority,
      editable: canEditPriority,
      options: canEditPriority ? PRIORITIES.map(value => ({ value, label: PRIORITY_LABELS[value] })) : [],
    },
    manager_id: (() => {
      const field = roleField("manager_id", managerId, task.manager ?? task.initiator, canAssignManager);
      // Never offer an invalid duplicate of the second assignee.
      return { ...field, options: field.options.filter(option => option.value !== task.secondary_manager_id) };
    })(),
    secondary_manager_id: (() => {
      const current = task.secondary_manager_id ?? "";
      const choices = canAddManager
        ? assignable("manager_id").filter(person => person.value !== managerId)
        : [];
      if(current && !choices.some(person => person.value===current)) {
        choices.unshift({value:current,label:task.secondary_manager?.full_name ?? "Назначенный сотрудник"});
      }
      if (current && canAddManager) choices.unshift({value:"",label:"Убрать второго менеджера"});
      return {value:current,options:choices,editable:canAddManager && choices.length>0};
    })(),
    creator_id: roleField("creator_id", task.creator_id, task.creator, true, "claim"),
    stylist_id: roleField(
      "stylist_id", task.stylist_id, task.stylist,
      ["to_do", "in_progress", "stylist", "rework"].includes(task.status) ||
       (task.status==="review"&&task.stylist_reviewed_cycle!==task.current_cycle) ||
       !canAssign,
      "claim_stylist",
    ),
    designer_id: roleField("designer_id", task.designer_id, task.designer, true, "claim_design"),
  };
}
