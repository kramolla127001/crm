import { NONE, val, type Field, type Values } from "@/components/tasks/detail/command-dialog";
import type { Task, TaskAction } from "@/lib/types";

const editableTaskFields = ["ld_article", "product_url", "description", "priority"] as const;
const editableStaffFields = ["creator_id", "designer_id", "stylist_id"] as const;
const editableDateFields = ["started_at", "completed_at"] as const;

/**
 * A pencil edits precisely the selected value, not the whole multi-field
 * workflow form. The underlying task_transition SQL supports partial
 * payloads for update/assign; untouched columns stay unchanged.
 */
export function fieldsForTaskEditor(
  action: TaskAction,
  fieldName: string,
  task: Task,
  actionFields: readonly Field[],
): Field[] {
  if (action === "update") {
    if (!editableTaskFields.some(name => name === fieldName)) return [];
    return actionFields.filter(field => field.name === fieldName);
  }
  if (action === "edit_dates") {
    if (!editableDateFields.some(name => name === fieldName)) return [];
    return actionFields.filter(field => field.name === fieldName);
  }
  if (action === "assign") {
    if (!editableStaffFields.some(name => name === fieldName)) return [];
    const field = actionFields.find(option => option.name === fieldName);
    if (!field) return [];
    const currentValue = fieldName === "creator_id" ? task.creator_id :
      fieldName === "designer_id" ? task.designer_id : task.stylist_id;
    return [{...field, required: true, defaultValue: currentValue ?? NONE}];
  }
  // Status changes retain their optional reason, deadline changes retain
  // the mandatory reason required by the server.
  return actionFields.slice();
}

/** Return null for commands that use their established multi-field payload. */
export function payloadForTaskEditor(
  action: TaskAction,
  fieldName: string,
  values: Values,
): Record<string, unknown> | null {
  if (action === "update" && editableTaskFields.some(name => name === fieldName)) {
    return {[fieldName]: val.str(values[fieldName])};
  }
  if (action === "edit_dates" && editableDateFields.some(name => name === fieldName)) {
    return {[fieldName]: val.iso(values[fieldName]) ?? null};
  }
  if (action === "assign" && editableStaffFields.some(name => name === fieldName)) {
    const id = val.str(values[fieldName]);
    if (!id) throw new Error("Выберите сотрудника");
    return {[fieldName]: id};
  }
  return null;
}
