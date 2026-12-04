import { gateway, LocalApiError, uploadLocalCommentImage, uploadLocalStylistStorageImage, currentLocalSession } from "./local-client";
import { optimizeImageForStorage } from "./image-optimization";
import type {KanbanScrollMode} from "./kanban-scroll-mode";
import type {
  AssetSlot, AssetVersion, Category, DesignSubmission, Profile, ReviewRejection,
  Task, TaskAction, TaskActivityRecord, TaskComment, TaskCommentPhoto, TaskStageComment, TaskEvent, StylistConclusion, TestResult,
} from "./types";

export const qk = {
  profile: (id: string) => ["profile", id] as const,
  profiles: ["profiles"] as const,
  categories: ["categories"] as const,
  tasks: ["tasks"] as const,
  task: (id: string) => ["task", id] as const,
  taskPart: (id: string, part: string) => ["task", id, part] as const,
  analytics: (month: string) => ["analytics", month] as const,
};
export async function errorMessage(err: unknown): Promise<string> {
  if (err instanceof Error) return err.message;
  return "Неизвестная ошибка";
}
export class AppError extends Error {}

export async function fetchProfile(userId: string): Promise<Profile | null> {
  const me = await gateway<Profile | null>("me");
  return me?.id === userId ? me : null;
}
export async function fetchProfiles(): Promise<Profile[]> {
  return gateway<Profile[]>("profiles");
}
export async function fetchCategories(): Promise<Category[]> {
  return gateway<Category[]>("categories");
}
/** Exhaust the server's access-checked cursor pages; never silently omit old tasks. */
export async function fetchTasks(): Promise<Task[]> {
  const all: Task[] = [];
  const sessionToken = currentLocalSession()?.token;
  let beforeNumber: string | undefined;
  const pageSize = 250;
  for (;;) {
    // Do not combine authorized pages from different accounts after login/logout.
    if(currentLocalSession()?.token !== sessionToken)
      throw new AppError("Сессия изменилась. Обновите список заявок");
    const batch = await gateway<Task[]>("tasks",
      beforeNumber ? { before_number: beforeNumber } : {});
    if(currentLocalSession()?.token !== sessionToken)
      throw new AppError("Сессия изменилась. Обновите список заявок");
    if (!Array.isArray(batch)) throw new AppError("Не удалось загрузить список заявок");
    all.push(...batch);
    if (batch.length < pageSize) return all;
    const number = batch.at(-1)?.number;
    if (typeof number !== "number" || !Number.isSafeInteger(number) ||
        (beforeNumber !== undefined && number >= Number(beforeNumber))) {
      throw new AppError("Не удалось продолжить загрузку заявок: некорректный курсор");
    }
    beforeNumber = String(number);
  }
}
export async function fetchTask(id: string): Promise<Task | null> {
  return gateway<Task | null>("task", { task_id: id });
}
export interface PhaseArchiveSummary {
 run_id:string;
 task_id:string;
 phase:"styling"|"creator"|"design"|"testing";
 iteration:number;
 assignee_id:string|null;
 captured_at:string;
 number:number;
 ld_article:string|null;
 priority:string;
 category_id:string;
}

export interface PhaseArchiveDetail {
 run_id:string;
 task_id:string;
 captured_at:string;
 event_cutoff_id:number|null;
 phase:PhaseArchiveSummary["phase"];
 iteration:number;
 assignee_id:string|null;
 completed_at:string;
 task_snapshot:Record<string,unknown>;
 file_versions:Array<Record<string,unknown>>;
 event_snapshot:{
  events:Array<Record<string,unknown>>;
  comments:Array<Record<string,unknown>>;
  stage_comments:Array<Record<string,unknown>>;
 };
}

/** Immutable phase archives do not inherit the live task's later history. */
export const fetchPhaseArchives = () =>
 gateway<PhaseArchiveSummary[]>("phase_archives");
export const fetchPhaseArchive = (runId:string) =>
 gateway<PhaseArchiveDetail|null>("phase_archive",{run_id:runId});


export function hydrateTask(t: Task, profiles: Map<string, Profile>, categories: Map<string, Category>): Task {
  const findProfile = (id: string | null) => id ? profiles.get(id) ?? null : null;
  return {
    ...t, category: t.category ?? categories.get(t.category_id) ?? null,
    initiator: t.initiator ?? findProfile(t.created_by),
    manager: t.manager ?? findProfile(t.manager_id ?? t.created_by) ?? t.initiator ?? null,
    secondary_manager: t.secondary_manager ?? findProfile(t.secondary_manager_id ?? null),
    creator: t.creator ?? findProfile(t.creator_id),
    stylist: t.stylist ?? findProfile(t.stylist_id),
    designer: t.designer ?? findProfile(t.designer_id),
    cancelled_by_profile: t.cancelled_by_profile ??
      findProfile(t.cancelled_by ?? null),
  };
}
export async function fetchSlots(taskId: string): Promise<AssetSlot[]> {
  const [slots, versions] = await Promise.all([
    gateway<Omit<AssetSlot, "versions" | "current">[]>("slots", { task_id: taskId }),
    gateway<AssetVersion[]>("versions", { task_id: taskId }),
  ]);
  const bySlot = new Map<string, AssetVersion[]>();
  for (const version of versions) {
    const list = bySlot.get(version.slot_id) ?? [];
    list.push(version);
    bySlot.set(version.slot_id, list);
  }
  return slots.map((s) => {
    const vs = bySlot.get(s.id) ?? [];
    const current = vs.find((v) => v.id === s.current_version_id) ?? null;
    return { ...s, versions: vs, current };
  });
}
/**
 * PostgreSQL task_events.id is BIGINT and JSON encodes it as a number.
 * The UI uses string IDs in timelines, stage visit keys and comparisons.
 * Normalize at the API boundary rather than trusting TypeScript's cast.
 */
type WireEventId<T extends { id: string }> = Omit<T,"id"> & { id: string | number };
export function normalizeTaskActivityIds(rows: readonly WireEventId<TaskActivityRecord>[]): TaskActivityRecord[] {
 return rows.map(row=>({...row,id:String(row.id)}));
}
export const fetchEvents = async (taskId: string): Promise<TaskEvent[]> => {
 const rows=await gateway<WireEventId<TaskEvent>[]>("events",{task_id:taskId});
 return rows.map(row=>({...row,id:String(row.id)}));
};
export const fetchTaskActivity = async (taskId:string): Promise<TaskActivityRecord[]> => {
 const rows=await gateway<WireEventId<TaskActivityRecord>[]>("task_activity",{task_id:taskId});
 return normalizeTaskActivityIds(rows);
};
/** Independent, permission-checked audit reads. The basic activity is a stage-only feed. */
export const fetchTaskHistory = async(taskId:string):Promise<TaskActivityRecord[]> =>
 normalizeTaskActivityIds(await gateway<WireEventId<TaskActivityRecord>[]>("task_history",{task_id:taskId}));
export const fetchTaskLogs = async(taskId:string):Promise<TaskActivityRecord[]> =>
 normalizeTaskActivityIds(await gateway<WireEventId<TaskActivityRecord>[]>("task_logs",{task_id:taskId}));
export const fetchStylistConclusions = (taskId: string) =>
 gateway<StylistConclusion[]>("stylist_conclusions", { task_id: taskId });
export const fetchRejections = (taskId: string) => gateway<ReviewRejection[]>("rejections", { task_id: taskId });
export const fetchTestResults = (taskId: string) => gateway<TestResult[]>("test_results", { task_id: taskId });
export const fetchDesignSubmissions = (taskId: string) => gateway<DesignSubmission[]>("design_submissions", { task_id: taskId });
export const fetchComments = (taskId: string) => gateway<TaskComment[]>("comments", { task_id: taskId });
export async function addComment(taskId: string, _authorId: string, body: string) {
  await gateway("add_comment", { task_id: taskId, body });
}
/** Stage threads are stored separately from global task comments and event logs. */
export const fetchStageComments = (taskId: string) =>
  gateway<TaskStageComment[]>("stage_comments", { task_id: taskId });

/** Validate and upload photo bytes through CRM authorization, not anonymous Storage. */
export async function uploadCommentPhoto(taskId: string, stageId: string, file: File): Promise<TaskCommentPhoto> {
  if (file.size < 1 || file.size > 15 * 1024 * 1024) throw new AppError("Максимальный размер фотографии 15 МБ");
  if (!["image/jpeg", "image/png", "image/webp", "image/gif"].includes(file.type)) {
    throw new AppError("Допустимы JPG, PNG, WebP и GIF");
  }
  const storedFile = await optimizeImageForStorage(file, "comment");
  return uploadLocalCommentImage(taskId, stageId, storedFile);
}

export async function addStageComment(
  taskId: string, stageId: string, body: string, photos?: TaskCommentPhoto[],
) {
  return gateway<TaskStageComment>("add_stage_comment", {
    task_id: taskId, stage_id: stageId, body,
    ...(photos !== undefined ? { photos } : {}),
  });
}

export interface CatalogProductSuggestion {
 id:string; article:string; product_url:string;
 /** External website category: does not control the CRM funnel. */
 category:string;
}
/** Restricted to active catalog records and users who can create tasks. */
export const searchCatalogProducts=(query:string)=>
 gateway<CatalogProductSuggestion[]>("product_suggest",{query});
export interface CreateTaskPayload {
 category_id:string; ld_article:string; description:string; priority:string;
}
export async function createTask(payload: CreateTaskPayload): Promise<Task> {
  const result = await gateway<{ task?: Task }>("task_command", { type: "create", payload });
  if (!result?.task) throw new AppError("Сервер не вернул созданную заявку");
  return result.task;
}
/** Commit a pre-uploaded manager-reference draft atomically with task creation.
 * If creation validation fails, the draft and its uploaded photos remain
 * available for correction and retry, without creating an incomplete task.
 */
export async function createTaskWithDraft(payload:CreateTaskPayload,draftId:string):Promise<Task>{
 const result=await gateway<{task?:Task}>("task_draft_commit",{
  draft_id:draftId,payload,
 });
 if(!result?.task)throw new AppError("Сервер не вернул созданную заявку");
 return result.task;
}
/** Manager assignment is permission-checked separately; created_by never changes. */
export async function assignTaskManager(taskId: string, managerId: string, expectedVersion: number) {
  return gateway<{ task?: Task }>("manager_assign", {
    task_id: taskId, manager_id: managerId, expected_version: expectedVersion,
  });
}
/** Permission-gated visual marker, independent from status/workflow actions. */
export async function setTaskFlag(taskId: string, flagged: boolean, reason: string | null, expectedVersion: number) {
  return gateway<{task: Task}>("task_flag_set", {
    task_id: taskId, flagged, reason, expected_version: expectedVersion,
  });
}

export async function runTaskAction(taskId: string, action: TaskAction, payload: Record<string, unknown> = {}) {
  return gateway<{ task?: Task }>("task_command", { type: "action", task_id: taskId, action, payload });
}
export async function assetCommand(taskId: string, command: "create_slot"|"add_version", payload: Record<string, unknown>) {
  return gateway<{ slot_id?: string; version_number?: number }>("asset_command", { task_id: taskId, command, payload });
}

/** Second manager assignment is authorized independently from the primary slot. */
export async function assignSecondaryTaskManager(
  taskId: string, managerId: string | null, expectedVersion: number,
) {
  return gateway<{ task?: Task }>("secondary_manager_assign", {
    task_id: taskId, manager_id: managerId, expected_version: expectedVersion,
  });
}

/** Activate a previously uploaded, non-purged version without re-uploading bytes. */
export async function selectAssetVersion(taskId: string, slotId: string, versionId: string) {
  return gateway<{slot_id:string;version_id:string;version_number:number}>(
    "asset_version_select", {task_id:taskId,slot_id:slotId,version_id:versionId});
}

/** Best-effort cleanup of our own still-unattached stage-comment images. */
export async function cleanupCommentPhotos(paths: string[]): Promise<void> {
  if (paths.length) await gateway("comment_photo_cleanup", {paths});
}

/** Bulk signed Kanban previews: up to 100 already-access-checked tasks per call. */
export async function fetchKanbanCovers(taskIds: readonly string[]): Promise<Record<string,string>> {
  const result: Record<string,string> = {};
  for(let i=0;i<taskIds.length;i+=100) {
    const batch=await gateway<Record<string,string>>("kanban_covers",
      {task_ids:taskIds.slice(i,i+100)});
    Object.assign(result,batch);
  }
  return result;
}

/** Cancel an unregistered upload without affecting already saved image versions. */
export async function cancelAssetUpload(taskId: string, slotId: string, path?: string) {
  return gateway<{ cancelled: boolean; registered?: boolean }>("asset_upload_cancel", {
    task_id: taskId, slot_id: slotId, ...(path ? { path } : {}),
  });
}

/** Irreversibly deletes a task, its related database records and all Storage objects.
 * The server validates the CRM session and the tasks.delete permission. */
export async function permanentlyDeleteTask(taskId: string): Promise<{ id: string; number: number }> {
  return gateway<{ id: string; number: number }>("task_delete", { task_id: taskId });
}

/** The backend chooses permanent removal vs. non-destructive archival. */
export async function removeAsset(taskId: string, slotId: string): Promise<{ mode: "hard" | "soft" }> {
  return gateway<{ mode: "hard" | "soft" }>("asset_remove", { task_id: taskId, slot_id: slotId });
}
/** Shared stylist reference library (private Supabase Storage via CRM Gateway). */
export interface StylistLibraryFolder {type:"folder";name:string;path:string;storage_name?:string}
export interface StylistLibraryBreadcrumb {path:string;name:string}
export interface StylistLibraryFile {
 type:"file";name:string;storage_name?:string;path:string;size:number;mime_type:string;
 updated_at:string|null;preview_url:string|null;
}
export interface StylistLibraryPage {
 ok:boolean;folder:string;offset:number;has_more:boolean;
 suggested_folder?:string|null;
 breadcrumbs?:StylistLibraryBreadcrumb[];
 folders:StylistLibraryFolder[];files:StylistLibraryFile[];
}
export interface StylistLibraryImportResult {
 added:string[];
 failures:{path:string;message:string}[];
}
export const fetchStylistLibrary=(taskId:string,folder:string,offset:number,search:string)=>
 gateway<StylistLibraryPage>("stylist_library_list",{
  task_id:taskId,folder,offset,search,
 });
/** Read-only explorer with its own storage.view grant, independent of a task. */
export const fetchStylistStorage=(folder:string,offset:number,search:string)=>
  gateway<StylistLibraryPage>("stylist_storage_list",{folder,offset,search});
export const createStylistStorageFolder=(folder:string,name:string)=>
  gateway<{ok:boolean;path:string;name:string}>("stylist_storage_mkdir",{folder,name});
export const uploadStylistStorageFile=uploadLocalStylistStorageImage;
export const attachStylistLibraryPhotos=(taskId:string,paths:readonly string[])=>
 gateway<StylistLibraryImportResult>("stylist_library_attach",{task_id:taskId,paths});

export async function signedUrl(path: string, download?: string) {
  const data = await gateway<{ signedUrl: string }>("asset_url", { path, ...(download ? { download } : {}) });
  if (!data?.signedUrl) throw new AppError("Не удалось открыть изображение");
  return data.signedUrl;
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
export async function saveCategory(cat: Partial<Category> & { id?: string }) {
  await gateway("category_save", cat as Record<string, unknown>);
}
export async function deleteCategory(id: string): Promise<void> {
  const result = await gateway<{ ok: boolean }>("category_delete", { id });
  if (!result?.ok) throw new AppError("Не удалось подтвердить удаление категории");
}
export const fetchRejectionsBetween = (from: string, to: string) =>
  gateway<ReviewRejection[]>("rejections_between", { from, to });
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

export { LocalApiError };
