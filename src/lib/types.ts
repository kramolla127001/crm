export const ROLES = [
  "production_head",
  "sales_head",
  "sales_manager",
  "creator",
  "stylist",
  "designer",
  "pending",
] as const;
export type Role = string;
import type {KanbanScrollMode} from "./kanban-scroll-mode";

export const TASK_STATUSES = [
  "to_do",
  "in_progress",
  "stylist",
  "review",
  "rework",
  "ready",
  "testing",
  "design",
  "design_review",
  "design_rework",
  "completed",
  "cancelled",
] as const;
export type TaskStatus = (typeof TASK_STATUSES)[number];

/** Nine canonical main statuses; task.status is the finer transition substate. */
export const MAIN_STATUSES = [
 "to_do","styling","creator_work","creator_review","design_work",
 "design_review","testing_work","completed","cancelled",
] as const;
export type MainStatus = typeof MAIN_STATUSES[number];

export const PRIORITIES = ["Low", "Medium", "High"] as const;
export type Priority = (typeof PRIORITIES)[number];

export const ASSET_KINDS = [
  "manager_reference",
  "stylist_reference",
  "ai",
  "design",
  "test_screenshot",
] as const;
export type AssetKind = (typeof ASSET_KINDS)[number];

export type ReviewState = "pending" | "approved" | "rejected";
export type CategoryRoute = "testing" | "design";

export interface Profile {
  id: string;
  full_name: string | null;
  telegram: string | null;
  /** Optional numeric Telegram user ID, separate from @username. */
  telegram_id?: string | null;
  role: Role;
  login?: string;
  permissions?: string[];
  /** Decimal server authorization configuration revision, never a JS number. */
  access_revision?: string;
  active: boolean;
  /** Personal server-stored Kanban setting. Older profiles use "columns". */
  kanban_scroll_mode?: KanbanScrollMode;
  created_at?: string;
}

export interface Category {
  id: string;
  name: string;
  description: string | null;
  instructions: string | null;
  deadline_days: number;
  route: CategoryRoute;
  active: boolean;
  /** Archived categories remain embedded in existing task responses. */
  deleted_at?: string | null;
}

export interface Task {
  id: string;
  number: number;
  category_id: string;
  product_url: string | null;
  ld_article: string | null;
  description: string | null;
  requested_photos: number; // Legacy expected quantity; no longer user-editable
  photo_count: number; // Auto-recounted current image slots in PostgreSQL
  ai_photo_count: number; // Auto-recounted current AI creator images only
  source_url: string | null;
  priority: Priority;
  created_by: string | null;
  /** Optional manager assignment, independent of the immutable initiator. */
  manager_id?: string | null;
  /** Optional second responsible manager, distinct from the effective primary. */
  secondary_manager_id?: string | null;
  creator_id: string | null;
  stylist_id: string | null;
  designer_id: string | null;
  status: TaskStatus;
  /** Authenticated employee who most recently moved this task into Cancelled. */
  cancelled_by?: string | null;
  /** Hydrated profile for the cancellation actor, if visible to this user. */
  cancelled_by_profile?: Profile | null;
  /** PostgreSQL-generated nine-status classification of the current live stage. */
  main_status?: MainStatus;
  /** Canonical, persisted Kanban stage. Every non-summary column has its own ID. */
  workflow_stage_id?: string | null;
  /** Independent visual task marker; never changes its workflow stage. */
  is_flagged?: boolean;
  /** Reason shown when hovering the flag; historical reasons live in the event log. */
  flag_reason?: string | null;
  flagged_by?: string | null;
  flagged_at?: string | null;
  stylist_required: boolean | null;
  /** Computed by the server from stylist photos or stage-transition history. */
  stylist_stage_passed?: boolean;
  /** Stylist checked all current AI photos on this exact review cycle. */
  stylist_reviewed_cycle?: number | null;
  current_cycle: number;
  design_cycle: number;
  deadline_at: string | null;
  started_at: string | null;
  ai_approved_at: string | null;
  completed_at: string | null;
  /** Text saved independently of testing screenshots and the completion report. */
  testing_notes?: string | null;
  created_at: string;
  updated_at: string;
  version: number;
  category?: Category | null;
  initiator?: Profile | null;
  manager?: Profile | null;
  secondary_manager?: Profile | null;
  creator?: Profile | null;
  stylist?: Profile | null;
  designer?: Profile | null;
}

export interface AssetVersion {
  id: string;
  slot_id: string;
  version_number: number;
  storage_path: string;
  filename: string;
  mime_type: string | null;
  created_at: string;
  created_by: string | null;
  /** Uploader display name from the authorized version response. */
  author_name?: string | null;
  /** When Storage bytes were purged; metadata and review audit remain. */
  file_purged_at?: string | null;
}

export interface AssetSlot {
  id: string;
  task_id: string;
  kind: AssetKind;
  slot_number: number;
  review_state: ReviewState;
  current_version_id: string | null;
  created_at: string;
  versions: AssetVersion[];
  current: AssetVersion | null;
}

/** Sanitized stylist review, available to viewers of its task. */
export interface StylistConclusion {
 id:string;
 actor_id:string|null;
 created_at:string;
 comment:string;
 cycle:string|null;
}

/** Sanitized activity record; full event snapshots remain protected by history.view. */
export interface TaskActivityRecord {
 id:string;
 task_id:string;
 actor_id:string|null;
 action:string;
 details:Record<string,unknown>|null;
 created_at:string;
}

export interface TaskEvent {
  id: string;
  task_id: string;
  actor_id: string | null;
  action: string;
  details: Record<string, unknown> | null;
  created_at: string;
}

export interface ReviewRejection {
  id: string;
  task_id: string;
  slot_id: string | null;
  cycle: number;
  stage: string;
  reason: string;
  comment: string | null;
  created_at: string;
}

export interface TestResult {
  id: string;
  task_id: string;
  used_main: boolean | null;
  notes: string | null;
  created_at: string;
}

export interface DesignSubmission {
  id: string;
  task_id: string;
  cycle: number;
  notes: string | null;
  created_at: string;
}

/** A private photo attached to a single stage comment. Signed URLs are fetched separately. */
export interface TaskCommentPhoto {
  id?: string;
  storage_path: string;
  filename: string;
  mime_type: string;
  byte_size: number;
}

export interface TaskStageComment {
  id: string;
  task_id: string;
  /** Unique visit to a workflow status; never a shared status name. */
  stage_id: string;
  author_id: string | null;
  body: string;
  created_at: string;
  photos?: TaskCommentPhoto[];
}

export interface TaskComment {
  id: string;
  task_id: string;
  author_id: string | null;
  body: string;
  created_at: string;
}

export type TaskAction =
  | "change_status"
  | "claim"
  | "claim_stylist"
  | "claim_design"
  | "set_stylist"
  | "route_styling"
  | "finish_stylist"
  | "submit_ai"
  | "stylist_review"
  | "approve_ai"
  | "reject_ai"
  | "start_test"
  | "finish_test"
  | "update_testing_notes"
  | "assign"
  | "submit_design"
  | "approve_design"
  | "reject_design"
  | "update"
  | "deadline"
  | "edit_dates"
  | "cancel";
export interface AppRole { slug:string; name:string; description:string; is_system:boolean; active:boolean; created_at:string; workflow_columns?:string[]; role_category_id: string | null; }
export interface RoleCategory { id: string; name: string; created_at: string; sort_order: number; }
export interface AppPermission { key:string; label:string; group_name:string; }
export interface AppRolePermission { role_slug:string; permission_key:string; }
